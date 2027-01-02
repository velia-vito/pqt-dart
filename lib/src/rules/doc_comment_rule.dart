import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/error/error.dart';

import '../config.dart';
import '../support/ast_tree.dart';
import '../support/rule_scaffold.dart';
import 'class_gate.dart';

/// Checks doc comments for what no existing lint does (`doc_comment`):
///
/// * A doc comment stands directly above its declaration or the annotations of
///   it, without a blank line or another comment between them. This is for
///   private and public declarations alike.
/// * A private declaration has one, unless `check_private` is off. Private is
///   what starts with `_`, members of a private type, unnamed extensions and
///   their members, local functions, and the parameters of all these. A list of
///   variables is private when one of them is. Public declarations are left to
///   `public_member_api_docs`.
///
/// Some parameters need none: those of closures, of function types and of an
/// `@override`, and `super.x`, for which the analyzer never finds the comment.
/// The name of an extension type does not make it private.
class DocCommentRule extends PqtGateRule {
  /// The diagnostic code reported by this rule.
  static const LintCode code = LintCode(
    'pqt_doc_comment',
    'Doc comment violation: {0}.',
    correctionMessage:
        'Add a doc comment directly above the declaration, or adjust the '
        'doc_comment gate.',
    severity: DiagnosticSeverity.WARNING,
  );

  /// Creates the rule. Without [config], the settings of the package apply.
  DocCommentRule([PqtConfig? config])
    : super(
        'doc_comment',
        code,
        description: 'Doc comment adjacency and presence.',
        config: config,
        check: (gate, unit) => unit.walk((node) {
          if (_canHaveDoc(node)) _check(gate, node as AnnotatedNode);
        }),
      );
}

/// Whether [node] is a declaration that the rule looks at.
bool _canHaveDoc(
  /// Any node.
  AstNode node,
) =>
    isClassLikeDeclaration(node) ||
    switch (node) {
      FunctionDeclaration() ||
      MethodDeclaration() ||
      ConstructorDeclaration() ||
      TypeAlias() ||
      EnumConstantDeclaration() ||
      TopLevelVariableDeclaration() ||
      FieldDeclaration() ||
      RegularFormalParameter() ||
      FieldFormalParameter() => true,
      _ => false,
    };

/// Reports [node] when its doc comment is missing or too far away.
void _check(
  /// The open gate.
  Gate gate,

  /// The declaration to check.
  AnnotatedNode node,
) {
  final doc = _docOf(node);
  if (doc != null) {
    final source = gate.context.currentUnit?.content;
    final start =
        node.metadata.firstOrNull?.offset ??
        node.firstTokenAfterCommentAndMetadata.offset;
    if (source == null || doc.end > start) return;
    if (!_isAdjacent(source.substring(doc.end, start))) {
      _report(
        gate,
        node,
        'a doc comment must be the last comment directly above the declaration',
      );
    }
  } else if (gate.config.checkPrivateDocs && _needsDoc(node)) {
    _report(gate, node, 'a private declaration has no doc comment');
  }
}

/// The last token of the doc comment of [node]. The analyzer does not look for
/// one above a local function, so there it is the last comment of any kind, if
/// that is written like a doc comment.
Token? _docOf(
  /// The declaration to check.
  AnnotatedNode node,
) {
  if (!_isLocal(node)) return node.documentationComment?.tokens.last;
  Token? last =
      (node.metadata.firstOrNull?.atSign ??
              node.firstTokenAfterCommentAndMetadata)
          .precedingComments;
  while (last?.next != null) {
    last = last!.next;
  }
  final isDoc = last != null && last.lexeme.startsWith(RegExp(r'///|/\*\*'));
  return isDoc ? last : null;
}

/// Finds the start of a comment in a line.
final RegExp _commentStart = RegExp(r'//|/\*');

/// Whether [gap] only has an end of line in it. Lines with an `// ignore:` are
/// skipped: that comment has to stand right above the declaration too.
bool _isAdjacent(
  /// The text between a doc comment and its declaration.
  String gap,
) {
  final lines = gap.split('\n');
  final last = lines.removeLast();

  /// Whether a line is an `// ignore:`.
  bool isIgnore(
    /// A line of the gap.
    String line,
  ) {
    final comment = _commentStart.firstMatch(line);
    return comment != null &&
        line.substring(comment.end).trimLeft().startsWith('ignore:');
  }

  /// Whether a line has another comment.
  bool isForeign(
    /// A line of the gap.
    String line,
  ) => line.contains(_commentStart) && !isIgnore(line);
  return !isForeign(last) &&
      !lines.any(isForeign) &&
      lines.where((line) => !isIgnore(line)).length <= 1;
}

/// Whether [node] has to have a doc comment.
bool _needsDoc(
  /// The declaration to check.
  AnnotatedNode node,
) {
  if (node is! FormalParameter) return _isPrivate(node);
  final owner = node.parent?.parent;
  if (owner is GenericFunctionType) return false;
  if (owner is FunctionExpression && owner.parent is! FunctionDeclaration) {
    return false;
  }
  if (owner is MethodDeclaration && hasOverrideAnnotation(owner)) return false;
  final function = node.ancestors
      .where(
        (it) => isNamedFunction(it) && it is! PrimaryConstructorDeclaration,
      )
      .firstOrNull;
  return _hasPrivateName(node) ||
      function != null && _isPrivate(function as AnnotatedNode);
}

/// Whether [node] is a function inside of another one.
bool _isLocal(
  /// The declaration to check.
  AnnotatedNode node,
) => node.parent is FunctionDeclarationStatement;

/// Whether [node] is no public API. An unnamed constructor is as private as its
/// class.
bool _isPrivate(
  /// The declaration to check.
  AnnotatedNode node,
) {
  final body = node.parent;
  final owner = body is ClassBody || body is EnumBody ? body?.parent : body;
  return _isLocal(node) || _hasPrivateName(node) || _hasPrivateName(owner);
}

/// Whether [node] has a name with `_`, or is an extension without one.
bool _hasPrivateName(
  /// A declaration, or what is around it.
  AstNode? node,
) => switch (node) {
  FieldDeclaration(fields: VariableDeclarationList(:final variables)) ||
  TopLevelVariableDeclaration(
    variables: VariableDeclarationList(:final variables),
  ) => variables.any((variable) => variable.name.lexeme.startsWith('_')),
  ExtensionDeclaration(name: null) => true,
  _ => _nameOf(node)?.lexeme.startsWith('_') ?? false,
};

/// The name that [node] is reported at, if it has one: the first of several
/// variables, and none for an extension type.
Token? _nameOf(
  /// A declaration, or what is around it.
  AstNode? node,
) => switch (node) {
  null || ExtensionTypeDeclaration() => null,
  FunctionDeclaration(:final name) ||
  MethodDeclaration(:final name) ||
  EnumConstantDeclaration(:final name) ||
  TypeAlias(:final name) => name,
  ConstructorDeclaration(:final name) => name,
  FormalParameter(:final name) => name,
  FieldDeclaration(fields: VariableDeclarationList(:final variables)) ||
  TopLevelVariableDeclaration(
    variables: VariableDeclarationList(:final variables),
  ) => variables.firstOrNull?.name,
  _ => classNameToken(node),
};

/// Reports [node] with the [reason].
void _report(
  /// The open gate.
  Gate gate,

  /// The declaration.
  AnnotatedNode node,

  /// What is wrong with it.
  String reason,
) {
  final name = _nameOf(node);
  final hasName = name != null && !name.isSynthetic;
  final arguments = [hasName ? "'${name.lexeme}': $reason" : reason];
  if (node is ConstructorDeclaration) {
    gate.rule.reportAtSourceRange(node.errorRange, arguments: arguments);
  } else {
    reportAtName(gate, node, name, arguments);
  }
}
