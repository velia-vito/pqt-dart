import 'dart:math' as math;

import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';

import 'ast_tree.dart';

/// A token that is compared: its text and its place in the file.
class SourceToken {
  /// The text of the token.
  final String lexeme;

  /// Where it starts.
  final int offset;

  /// How long it is.
  final int length;

  /// Whether it is a name that somebody has chosen, and no keyword.
  final bool isIdentifier;

  /// Whether Dart, a supertype or a framework dictates it, so that repeating it
  /// cannot be avoided.
  final bool isImposed;

  /// Creates a token.
  SourceToken(
    this.lexeme,
    this.offset,
    this.length, {
    this.isIdentifier = false,
    this.isImposed = false,
  });
}

/// Version of the fingerprints, which is written into the cache. It has to go
/// up whenever [extractTokens], [isIgnoredWindow] or [computeGrams] change what
/// they return, so that older ones are not compared with newer ones.
const int fingerprintFormatVersion = 5;

/// Start value of an FNV-1a hash.
const int _fnvBasis = 0xcbf29ce484222325;

/// Factor of an FNV-1a hash.
const int _fnvPrime = 0x100000001b3;

/// FNV-1a hash of [input] with 64 bits. Unlike `hashCode`, it is the same in
/// every version of Dart, which the cache depends on.
int stableHash(String input) {
  var hash = _fnvBasis;
  for (var i = 0; i < input.length; i++) {
    hash = (hash ^ input.codeUnitAt(i)) * _fnvPrime;
  }
  return hash;
}

/// Extracts the tokens of [unit] that are compared: its code in source order,
/// without directives. Imports are no code shape: two files with the same
/// declarations match whatever they import.
List<SourceToken> extractTokens(CompilationUnit unit) {
  final imposed = [
    for (final member in unit.nodesWhere(_isMember, isEdge: _isMember))
      if (_imposedEndOf(member) case final end?) (member.offset, end),
  ];
  final tokens = <SourceToken>[];
  // Both lists are in source order, so one cursor does.
  var next = 0;
  for (final token in unit.tokens) {
    if (unit.directives.any((directive) => directive.covers(token))) continue;
    while (next < imposed.length && imposed[next].$2 <= token.offset) {
      next++;
    }
    tokens.add(
      SourceToken(
        token.lexeme,
        token.offset,
        token.length,
        isIdentifier: token.type == TokenType.IDENTIFIER,
        isImposed: next < imposed.length && imposed[next].$1 <= token.offset,
      ),
    );
  }
  return tokens;
}

/// Whether [node] is a function, a field or an enum value.
bool _isMember(
  /// Any node.
  AstNode node,
) =>
    isNamedFunction(node) ||
    node is FieldDeclaration ||
    node is EnumConstantDeclaration;

/// Members that every data type writes the same way.
const Set<String> _dataMembers = <String>{
  '==',
  'hashCode',
  'toString',
  'toJson',
  'fromJson',
  'copyWith',
};

/// Where the part of [member] ends that no refactoring could remove, or null if
/// there is none:
///
/// * all of an enum value, a field without a value, the [_dataMembers], and a
///   function that only copies an object field by field;
/// * all of a member without a body (`external`, abstract, a constructor), and
///   the signature of an `@override`;
/// * all of a getter that only forwards to another member.
int? _imposedEndOf(
  /// A function, a field or an enum value.
  AstNode member,
) {
  final body = switch (member) {
    FunctionDeclaration(:final functionExpression) => functionExpression.body,
    MethodDeclaration(:final body) => body,
    ConstructorDeclaration(:final body) => body,
    _ => null,
  };
  if (body is EmptyFunctionBody || _isImposed(member, body)) return member.end;
  return hasOverrideAnnotation(member) ? body?.offset : null;
}

/// Whether all of [member] is dictated although it may have a [body].
bool _isImposed(
  /// A function, a field or an enum value.
  AstNode member,

  /// What it runs, if it does.
  FunctionBody? body,
) => switch (member) {
  EnumConstantDeclaration() => true,
  FieldDeclaration(:final fields) => fields.variables.every(
    (field) => field.initializer == null,
  ),
  ConstructorDeclaration(:final name) => _dataMembers.contains(name?.lexeme),
  MethodDeclaration(:final name) =>
    _dataMembers.contains(name.lexeme) ||
        _isForwardingGetter(member) ||
        _isFieldCopier(body),
  _ => _isFieldCopier(body),
};

/// Whether [body] only creates an object whose named arguments are mostly the
/// fields of the same name of another one.
bool _isFieldCopier(
  /// The body of a function.
  FunctionBody? body,
) {
  if (body is! ExpressionFunctionBody) return false;
  final call = body.expression;
  if (call is! MethodInvocation && call is! InstanceCreationExpression) {
    return false;
  }
  final arguments = call.nodesWhere((node) => node is NamedArgument);
  final copied = arguments.where(
    (node) => switch (node) {
      NamedArgument(
        :final name,
        argumentExpression: PrefixedIdentifier(:final identifier),
      ) =>
        identifier.name == name.lexeme,
      NamedArgument(
        :final name,
        argumentExpression: PropertyAccess(:final propertyName),
      ) =>
        propertyName.name == name.lexeme,
      _ => false,
    },
  );
  return copied.length * 2 > arguments.length;
}

/// Whether [node] is a getter that only returns another member.
bool _isForwardingGetter(
  /// The method to test.
  MethodDeclaration node,
) {
  final body = node.body;
  if (!node.isGetter || body is! ExpressionFunctionBody) return false;
  final value = body.expression;
  return value is Identifier || value is PropertyAccess;
}

/// Keywords that make up the shape of the logic.
final Set<String> _controlFlow =
    'if else for while do switch case default try catch finally'
        .split(' ')
        .toSet();

/// What stands for a name that somebody has chosen. No token looks like it.
const String _placeholder = '⟨id⟩';

/// The text of [token], or a placeholder for a name.
String _shapeOf(
  /// The token to compare.
  SourceToken token,
) => token.isIdentifier ? _placeholder : token.lexeme;

/// Computes a fingerprint for each window of [k] tokens, by the index of its
/// first one.
///
/// Names do not matter, but how they are replaced depends on the window. With
/// control flow in it, all of them look the same: the same branches and loops
/// over other variables are still the same logic. Without, each is replaced by
/// the order of its first use, so that only a consistent renaming matches: calls
/// and assignments all look alike, and what makes them a copy is that the same
/// names come back in the same places.
List<int> computeGrams(List<SourceToken> tokens, int k) {
  if (k < 1) throw ArgumentError.value(k, 'k', 'must be >= 1');
  final hashes = [for (final token in tokens) stableHash(_shapeOf(token))];
  final ordinals = [for (var i = 0; i < k; i++) stableHash('$_placeholder$i')];
  final grams = <int>[];
  var lastControlFlow = -1;
  for (var end = 0; end < tokens.length; end++) {
    if (_isControlFlow(tokens[end])) lastControlFlow = end;
    final start = end - k + 1;
    if (start < 0) continue;
    final window = hashes.sublist(start, end + 1);
    if (lastControlFlow < start) _number(window, tokens.skip(start), ordinals);
    grams.add(_fold(window));
  }
  return grams;
}

/// Whether [token] is a part of the shape of the logic.
bool _isControlFlow(
  /// The token to test.
  SourceToken token,
) => !token.isIdentifier && _controlFlow.contains(token.lexeme);

/// Replaces the hash of each name in [window] by its order of first use.
void _number(
  /// The hashes of a window.
  List<int> window,

  /// The tokens from its start on.
  Iterable<SourceToken> tokens,

  /// The hash for the first name, the second and so on.
  List<int> ordinals,
) {
  final order = <String, int>{};
  for (final (i, token) in tokens.take(window.length).indexed) {
    if (!token.isIdentifier) continue;
    window[i] = ordinals[order.putIfAbsent(token.lexeme, () => order.length)];
  }
}

/// Combines [hashes] into one, byte by byte.
int _fold(
  /// The hashes of a window.
  List<int> hashes,
) {
  const byte = (highest: 56, bits: 8, mask: 0xff);
  var folded = _fnvBasis;
  for (final hash in hashes) {
    for (var shift = byte.highest; shift >= 0; shift -= byte.bits) {
      folded = (folded ^ ((hash >> shift) & byte.mask)) * _fnvPrime;
    }
  }
  return folded;
}

/// Longest cycle that [isRepetitiveWindow] looks for. `required this.x,` has 5
/// tokens, and `final String a; final String? b;` has 9.
const int _longestCycle = 12;

/// How often a cycle has to fit into a window.
const int _leastCycles = 3;

/// Whether the window of [k] tokens from [start] on is nothing but the same few
/// tokens again and again, such as fields, parameters or the items of a list.
bool isRepetitiveWindow(List<SourceToken> tokens, int start, int k) {
  final end = start + k;
  if (end > tokens.length) return false;
  final longest = math.min(k ~/ _leastCycles, _longestCycle);
  for (var cycle = 1; cycle <= longest; cycle++) {
    var i = start + cycle;
    while (i < end && _shapeOf(tokens[i]) == _shapeOf(tokens[i - cycle])) {
      i++;
    }
    if (i == end) return true;
  }
  return false;
}

/// Whether the window of [k] tokens from [start] on is never compared: some of
/// it is imposed, or it [isRepetitiveWindow].
bool isIgnoredWindow(List<SourceToken> tokens, int start, int k) =>
    tokens.skip(start).take(k).any((token) => token.isImposed) ||
    isRepetitiveWindow(tokens, start, k);

/// The fingerprints of all windows of [k] tokens that may be compared.
List<int> comparableGrams(List<SourceToken> tokens, int k) {
  final grams = computeGrams(tokens, k);
  return [
    for (var i = 0; i < grams.length; i++)
      if (!isIgnoredWindow(tokens, i, k)) grams[i],
  ];
}
