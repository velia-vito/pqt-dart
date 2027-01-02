import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/element/element.dart';

import '../support/ast_tree.dart';
import '../support/rule_scaffold.dart';

/// The parts of a function that the rules measure.
typedef FunctionShape = ({
  AstNode owner,
  AstNode? body,
  FormalParameterList? parameters,
  Token? name,
});

/// Measures one function and reports it if it is over the limit.
typedef FunctionCheck = void Function(Gate gate, FunctionShape shape);

/// Base of the gates that measure functions: every one with a name on its own,
/// with the closures in it. A closure outside of them is measured as well, or
/// every closure for itself with `measuresClosures`.
class PqtFunctionRule extends PqtGateRule {
  /// Creates a rule that calls [check] for each function.
  PqtFunctionRule(
    super.gate,
    super.code, {
    required super.description,
    required FunctionCheck check,
    super.config,
    super.skipsTests,
    bool measuresClosures = false,
  }) : super(
         check: (gate, unit) => unit.walk((node) {
           final shape = _shapeOf(node);
           if (shape == null) return;
           if (node is FunctionExpression &&
               !measuresClosures &&
               node.ancestors.any(isFunction)) {
             return;
           }
           check(gate, shape);
         }),
       );
}

/// Returns the parts of [node] if it is a function. The expression inside of a
/// declaration belongs to that declaration.
FunctionShape? _shapeOf(
  /// Any node.
  AstNode node,
) => switch (node) {
  FunctionDeclaration(
    functionExpression: FunctionExpression(:final body, :final parameters),
    :final name,
  ) ||
  MethodDeclaration(
    :final body,
    :final parameters,
    :final name,
  ) => (owner: node, body: body, parameters: parameters, name: name),
  ConstructorDeclaration(:final body, :final parameters, :final name) => (
    owner: node,
    body: body,
    parameters: parameters,
    name: name,
  ),
  PrimaryConstructorDeclaration(
    :final body,
    formalParameters: final parameters,
    :final constructorName,
  ) =>
    (
      owner: node,
      body: body,
      parameters: parameters,
      name: constructorName?.name,
    ),
  FunctionExpression(:final body, :final parameters)
      when node.parent is! FunctionDeclaration =>
    (owner: node, body: body, parameters: parameters, name: null),
  _ => null,
};

/// The function's name for messages: an unnamed constructor goes by its class,
/// and everything else without a name by its line.
String _labelOf(
  /// The open gate.
  Gate gate,

  /// The function.
  FunctionShape shape,
) {
  final (:owner, :name, body: _, parameters: _) = shape;
  final lexeme =
      name?.lexeme ??
      (owner is FunctionExpression
          ? null
          : owner
                .thisOrAncestorOfType<ClassDeclaration>()
                ?.namePart
                .typeName
                .lexeme);
  if (lexeme != null && lexeme.isNotEmpty) return lexeme;
  final unit = (gate.context.currentUnit ?? gate.context.definingUnit).unit;
  final line = unit.lineInfo.getLocation(owner.offset).lineNumber;
  return '${owner is FunctionExpression ? 'closure' : 'function'} at line $line';
}

/// Reports [shape] with [value], which is over [limit] or else the limit of the
/// [gate].
void reportFunction(
  Gate gate,
  FunctionShape shape,
  Object value, {
  int? limit,
}) {
  final arguments = [_labelOf(gate, shape), value, limit ?? gate.limit];
  final range = switch (shape.owner) {
    ConstructorDeclaration(:final errorRange) => errorRange,
    PrimaryConstructorDeclaration(:final errorRange) => errorRange,
    _ => null,
  };
  if (range == null) {
    reportAtName(gate, shape.owner, shape.name, arguments);
  } else {
    gate.rule.reportAtSourceRange(range, arguments: arguments);
  }
}

/// Returns a check that reports functions whose body measures over the limit.
FunctionCheck bodyCheck(int Function(AstNode body) measure) => (gate, shape) {
  final body = shape.body;
  if (body == null) return;
  final value = measure(body);
  if (value > gate.limit) reportFunction(gate, shape, value);
};

/// Reports each of the [found] nodes when there are more than allowed in the
/// function.
void reportEach(Gate gate, FunctionShape shape, List<AstNode> found) {
  if (found.length <= gate.limit) return;
  final arguments = [_labelOf(gate, shape), found.length, gate.limit];
  for (final node in found) {
    gate.rule.reportAtNode(node, arguments: arguments);
  }
}

/// The nodes of a function that pass [test], with those in its closures but not
/// those in local functions.
List<AstNode> nodesIn(FunctionShape shape, AstNodePredicate test) =>
    shape.owner.nodesWhere(
      test,
      isEdge: (node) => node != shape.owner && node is FunctionDeclaration,
    );

/// Returns a check that counts the parameters that pass [test], and reports
/// more of them than `limit`, or than `positional_limit` or `named_limit` if
/// one is set.
///
/// What is dictated from elsewhere is left out: the parameters of an
/// `@override` and of `copyWith`, and named ones that only fill a field.
FunctionCheck parameterCheck(bool Function(FormalParameter parameter) test) =>
    (gate, shape) {
      final (:owner, :parameters, body: _, name: _) = shape;
      if (parameters == null || hasOverrideAnnotation(owner)) return;
      if (owner is MethodDeclaration && owner.name.lexeme == 'copyWith') return;
      final counted = parameters.parameters.where(
        (parameter) => !_isNamedField(parameter) && test(parameter),
      );
      final named = counted.where((parameter) => parameter.isNamed).length;
      _reportParameters(gate, shape, counted.length - named, named);
    };

/// Reports [shape] when it has too many parameters, together or of one kind.
void _reportParameters(
  /// The open gate.
  Gate gate,

  /// The function.
  FunctionShape shape,

  /// How many are positional.
  int positional,

  /// How many are named.
  int named,
) {
  final key = gate.rule.gate;
  final positionalLimit = gate.config.positionalLimit(key);
  final namedLimit = gate.config.namedLimit(key);
  if (positionalLimit == null && namedLimit == null) {
    final total = positional + named;
    if (total > gate.limit) reportFunction(gate, shape, total);
  } else if (positionalLimit != null && positional > positionalLimit) {
    final value = '$positional positional';
    reportFunction(gate, shape, value, limit: positionalLimit);
  } else if (namedLimit != null && named > namedLimit) {
    reportFunction(gate, shape, '$named named', limit: namedLimit);
  }
}

/// Whether [parameter] is named and only fills a field: `this.x`, `super.x`, a
/// declaring parameter of a primary constructor, or `: _x = x`.
///
/// A data type or a widget has as many of them as it has fields, and each is
/// named where it is given, so neither their number nor a `bool` among them
/// makes the call hard to read.
bool _isNamedField(
  /// The parameter to classify.
  FormalParameter parameter,
) {
  if (!parameter.isNamed) return false;
  final element = parameter.declaredFragment?.element;
  final owner = parameter.thisOrAncestorOfType<ConstructorDeclaration>();
  return element is FieldFormalParameterElement ||
      element is SuperFormalParameterElement ||
      element != null &&
          owner != null &&
          owner.initializers.any(
            (initializer) => switch (initializer) {
              ConstructorFieldInitializer(
                expression: SimpleIdentifier(element: final stored),
              ) =>
                stored == element,
              _ => false,
            },
          );
}
