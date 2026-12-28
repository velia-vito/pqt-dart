import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/error/error.dart';

import '../config.dart';
import '../support/rule_scaffold.dart';
import 'class_gate.dart';
import 'function_gate.dart';

/// Enforces the doc-comment quality gate (delta-only: the checks existing
/// lints do not cover).
///
/// Two checks:
///
/// * **Adjacency** (always on): whenever a declaration has an associated
///   doc comment, it must be the *last comment immediately above* the
///   declaration. A blank line or an intervening comment between the doc
///   and the declaration violates the gate. Annotations are not comments:
///   the doc must be adjacent to the declaration's metadata (or to the
///   code when there is no metadata), so
///
///   ```dart
///   /// Doc.
///   @Ann()
///   void f() {}
///   ```
///
///   is clean, while a blank line or a `// note` between the doc and the
///   declaration is not. This check applies to private and public
///   declarations alike and is independent of `check_private`.
///
/// * **Existence** (gated by `doc_comment.check_private`, default true):
///   private or local declarations require an associated doc comment.
///   "Private" means the declaration's name starts with `_`, or it is a
///   member of a private class/enum/mixin/extension, or it is an
///   unnamed extension (or a member of one — an unnamed extension has
///   no public name to make it public API), or (for formal parameters)
///   the enclosing named declaration is private or local. A field or
///   top-level variable list is judged private when ANY of its
///   variables is private, and reported at its first variable.
///   Local declarations (function-body-local functions and anything
///   enclosed in them) always count. Public existence is delegated to
///   `public_member_api_docs` and comment style to
///   `slash_for_doc_comments` — this rule stays out of both.
///
/// Scope: every declaration kind that supports doc comments — functions
/// (top-level and local), methods (including getters, setters and
/// operators), constructors, fields, top-level variables, classes, enums,
/// enums constants, mixins, extensions, typedefs, and formal parameters
/// (regular, field-formal and super). Extension types participate in the
/// adjacency check only: their name API is not stable enough to identify
/// a private name reliably.
///
/// Super formal parameters are exempt: analyzer 14.x does not attach a
/// doc comment to the super formal AST node even when an adjacent `///`
/// doc is present (measured), so the requirement is inexpressible in the
/// AST — a constructor forwarding through super formals documents its
/// parameters in the base class's field docs instead.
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

  /// Creates the rule.
  ///
  /// When the optional config argument is omitted, the project's
  /// `pqt_dart.yaml` is consulted at analysis time.
  ///
  /// [config] overrides the project configuration when provided.
  DocCommentRule([
    /// The gate configuration to use instead of the project's.
    PqtConfig? config,
  ]) : super(code, 'Doc comment adjacency and presence.', config);

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    final config = openGateConfig(context, 'doc_comment');
    if (config == null) return;
    final state = (
      rule: this,
      checkPrivateDocs: config.checkPrivateDocs,
      context: context,
    );
    registry.addCompilationUnit(
      this,
      PqtUnitCallbackVisitor(
        (
          /// The visited compilation unit.
          CompilationUnit unit,
        ) => walkAstNodes(
          unit,
          (
            /// Current AST node.
            AstNode node,
          ) => _visitDocNode(node, state),
        ),
      ),
    );
  }
}

/// Active run state passed through doc-comment checks.
typedef _DocState = ({
  DocCommentRule rule,
  bool checkPrivateDocs,
  RuleContext context,
});

/// Dispatches [node] to the matching doc-comment check.
void _visitDocNode(
  /// Current AST node.
  AstNode node,

  /// Active run state.
  _DocState state,
) {
  if (node is FunctionDeclaration) {
    if (_isLocalFunction(node)) {
      _checkLocalFunction(state, node);
    } else {
      _check(state, node);
    }
  } else if (node is RegularFormalParameter || node is FieldFormalParameter) {
    // Super formal parameters are exempt (D2-W0 adjudication): analyzer
    // 14.x returns null documentationComment on SuperFormalParameter
    // even when an adjacent `///` doc is present, so the requirement is
    // inexpressible in the AST.
    _checkParameter(state, node as AnnotatedNode);
  } else if (_isCheckedDeclaration(node)) {
    _check(state, node as AnnotatedNode);
  }
}

/// Whether [node] is one of the non-function, non-parameter declaration
/// kinds covered by the doc-comment gate.
bool _isCheckedDeclaration(
  /// Candidate AST node.
  AstNode node,
) => switch (node) {
  MethodDeclaration() ||
  ConstructorDeclaration() ||
  ClassDeclaration() ||
  EnumDeclaration() ||
  MixinDeclaration() ||
  ExtensionDeclaration() ||
  ExtensionTypeDeclaration() ||
  ClassTypeAlias() ||
  GenericTypeAlias() ||
  FunctionTypeAlias() ||
  EnumConstantDeclaration() ||
  TopLevelVariableDeclaration() ||
  FieldDeclaration() => true,
  _ => false,
};

// -------------------------------------------------------------------
// The two checks.
// -------------------------------------------------------------------

/// Checks adjacency when [docEnd] is present.
void _checkAdjacency(
  /// Active run state.
  _DocState state,

  /// The declaration node to check.
  AnnotatedNode node,

  /// Offset just past the doc comment's last token.
  int docEnd,
) {
  if (!_isAdjacentGap(state, docEnd, _targetOffset(node))) {
    _report(
      state,
      node,
      'a doc comment must be the last comment directly above the declaration',
    );
  }
}

/// If [node] has an attached doc comment, checks its adjacency and returns true.
bool _handledAttachedDoc(
  /// Active run state.
  _DocState state,

  /// The declaration node to check.
  AnnotatedNode node,
) {
  final doc = node.documentationComment;
  if (doc == null) return false;
  _checkAdjacency(state, node, doc.tokens.last.end);
  return true;
}

/// Applies the doc-comment gate to [node]: a present doc comment must
/// be adjacent, and a missing one is reported for private declarations
/// when check_private is enabled.
void _check(
  /// Active run state.
  _DocState state,

  /// The declaration node to check.
  AnnotatedNode node,
) {
  if (_handledAttachedDoc(state, node)) return;
  if (!state.checkPrivateDocs) return;
  if (_isPrivate(node)) {
    _report(state, node, 'a private declaration has no doc comment');
  }
}

/// Local functions (function-body declarations) never get their doc
/// comment associated on analyzer 14.7.0 (`documentationComment` is
/// null even for an adjacent doc), but the doc comment IS reachable
/// from the first code token's `precedingComments` chain. The chain
/// is walked to its LAST comment (the one closest to the code): a
/// multi-line doc block must be judged from its final line, or the
/// adjacency gap scan sees the block's own remaining `///` lines and
/// false-fires (red-team surface: two-line local-function docs).
/// A doc-style last comment means "documented" (adjacency still
/// checked); anything else (plain comment or no comment) means
/// "undocumented".
///
/// Annotated local functions (T8-B3 gap fix): their doc comment
/// attaches to the annotation's `@` token, NOT to the code token
/// behind the metadata, so the chain is scanned from `atSign` when
/// metadata is present. The adjacency target stays the metadata
/// offset (see [_targetOffset]), keeping doc-then-annotation clean.
void _checkLocalFunction(
  /// Active run state.
  _DocState state,

  /// The local function declaration to check.
  FunctionDeclaration node,
) {
  final anchor = node.metadata.isNotEmpty
      ? node.metadata.first.atSign
      : node.firstTokenAfterCommentAndMetadata;
  final head = _lastCommentAbove(anchor);
  if (head != null && _isDocStyle(head)) {
    _checkAdjacency(state, node, head.end);
    return;
  }
  if (!state.checkPrivateDocs) return;
  _report(state, node, 'a private declaration has no doc comment');
}

/// The last comment token above [code] (the one closest to it), or
/// `null` when no comment precedes the token.
Token? _lastCommentAbove(
  /// The code token whose preceding comment chain is scanned.
  Token code,
) {
  Token? last;
  for (Token? t = code.precedingComments; t != null; t = t.next) {
    if (!t.lexeme.startsWith('//') && !t.lexeme.startsWith('/*')) break;
    if (last == null || t.end > last.end) last = t;
  }
  return last;
}

/// Applies the doc-comment gate to a formal parameter [node]:
/// adjacency is checked for a present doc comment, and missing ones
/// are reported for private parameters and parameters of private or
/// local functions. Super formal parameters never reach this check.
void _checkParameter(
  /// Active run state.
  _DocState state,

  /// The formal parameter node to check.
  AnnotatedNode node,
) {
  if (_handledAttachedDoc(state, node)) return;
  if (!state.checkPrivateDocs) return;
  if (_isExemptInlineOrOverrideParameter(node)) return;
  final name = _nameToken(node);
  if (name != null && name.lexeme.startsWith('_')) {
    _report(state, node, 'a private declaration has no doc comment');
    return;
  }
  // Parameters of private or local functions are private API too.
  final enclosing = _enclosingNamedDeclaration(node);
  if (enclosing != null &&
      ((enclosing is FunctionDeclaration && _isLocalFunction(enclosing)) ||
          _isPrivate(enclosing))) {
    _report(state, node, 'a private declaration has no doc comment');
  }
}

/// Whether [param] belongs to an inline closure/lambda, an inline
/// function type (`typedef` / callback signature), or an `@override`
/// method whose signature is inherited from a supertype.
bool _isExemptInlineOrOverrideParameter(
  /// Formal parameter node being checked.
  AnnotatedNode param,
) {
  final list = param.parent;
  if (list is! FormalParameterList) return false;
  final owner = list.parent;
  if (owner is GenericFunctionType) return true;
  if (owner is FunctionExpression && owner.parent is! FunctionDeclaration) {
    return true;
  }
  if (owner is MethodDeclaration && hasOverrideAnnotation(owner)) {
    return true;
  }
  return false;
}

/// The offset the doc comment must be adjacent to: the first metadata
/// token when present, else the first code token.
int _targetOffset(
  /// The declaration whose doc-comment target offset is computed.
  AnnotatedNode node,
) {
  final metadata = node.metadata;
  return metadata.isNotEmpty
      ? metadata.first.offset
      : node.firstTokenAfterCommentAndMetadata.offset;
}

/// Whether [token] is doc-comment style (`///` or `/**...*/`).
bool _isDocStyle(
  /// The token to classify.
  Token token,
) {
  final lexeme = token.lexeme;
  return lexeme.startsWith('///') || lexeme.startsWith('/**');
}

/// Whether a doc comment ending at [docEnd] is the last comment
/// directly above the declaration target at [targetOffset].
///
/// Everything between the two is whitespace or comments (strings
/// cannot occur there), so scanning the gap text for comment markers
/// is exact. A blank line shows up as two newlines. Fails open when
/// the unit content is unavailable.
///
/// Ignore-in-gap allowance (T8-B3): an `// ignore:` directive comment
/// in the gap does NOT break adjacency, and its terminating newline
/// does not count toward the blank-line rule — the doc stays adjacent
/// THROUGH the directive. The analyzer's ignore machinery suppresses
/// this very diagnostic from the line below a standalone ignore
/// comment, so flagging the comment would be double reporting; any
/// other comment still breaks adjacency, and blank lines around the
/// directive still violate.
bool _isAdjacentGap(
  /// Active run state.
  _DocState state,

  /// Offset just past the doc comment's last token.
  int docEnd,

  /// Offset of the declaration the doc must be adjacent to.
  int targetOffset,
) {
  final content = state.context.currentUnit?.content;
  if (content == null) return true;
  if (docEnd > targetOffset) return true;
  final gap = content.substring(docEnd, targetOffset);
  final lines = gap.split('\n');
  var newlines = 0;
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    if (_breaksAdjacency(line)) return false;
    // An ignore-directive line is tolerated: its terminating newline
    // is not counted, so `doc + ignore line + declaration` keeps the
    // newline count at 1 (adjacent through the directive).
    if (_isIgnoreDirective(line)) continue;
    if (i < lines.length - 1) {
      newlines++;
      if (newlines > 1) return false;
    }
  }
  return true;
}

/// The body of the first comment on [line] (the text after the first
/// `//` or `/*` marker), or `null` when the line carries no comment.
String? _firstCommentBody(
  /// One line of the gap between a doc comment and its declaration.
  String line,
) {
  final lineComment = line.indexOf('//');
  final blockComment = line.indexOf('/*');
  if (lineComment < 0 && blockComment < 0) return null;
  if (lineComment >= 0 && (blockComment < 0 || lineComment < blockComment)) {
    return line.substring(lineComment + 2);
  }
  return line.substring(blockComment + 2);
}

/// Whether [line]'s first comment is an `ignore:` directive (T8-B3
/// ignore-in-gap allowance).
bool _isIgnoreDirective(
  /// One line of the gap between a doc comment and its declaration.
  String line,
) {
  final body = _firstCommentBody(line);
  return body != null && body.trimLeft().startsWith('ignore:');
}

/// Whether one [line] of the gap breaks adjacency: it carries a
/// comment that is not an `ignore:` directive.
bool _breaksAdjacency(
  /// One line of the gap between a doc comment and its declaration.
  String line,
) => _firstCommentBody(line) != null && !_isIgnoreDirective(line);

// -------------------------------------------------------------------
// Privacy and reporting helpers.
// -------------------------------------------------------------------

/// Whether [node] is private API: a leading-underscore name, a member
/// of a private class-like type, an unnamed constructor inside a
/// private class, an unnamed extension (or a member of one), or a
/// variable list containing any private variable.
///
/// Split into [_ownerIsPrivateType] and [_hasPrivateVariable] (T8-B3:
/// the gate fixes had grown this function past the project's own
/// halstead/cognitive/cyclomatic dogfood limits).
bool _isPrivate(
  /// The declaration to test.
  AnnotatedNode node,
) {
  // An unnamed constructor is private exactly when its class is.
  if (node is ConstructorDeclaration && node.name == null) {
    return _ownerIsPrivateType(node);
  }
  // An unnamed extension (T8-B3 gap fix) has no public name to make
  // it public API, so the extension itself is private API.
  if (node is ExtensionDeclaration && node.name == null) return true;
  final name = _nameToken(node);
  if (name != null && name.lexeme.startsWith('_')) return true;
  // A declaration list is private when ANY of its variables is (T8-B3
  // multi-variable gap fix); see [_hasPrivateVariable].
  if (_hasPrivateVariable(node)) return true;
  // Members of a private class-like type are private API; see
  // [_ownerIsPrivateType].
  return _ownerIsPrivateType(node);
}

/// Whether [node]'s owner is a private class-like type — a private
/// class/enum/mixin/extension (leading-underscore name), or an
/// unnamed extension (T8-B3 gap fix: it has no public name, so its
/// members are private API). An unnamed constructor is covered too:
/// its owner can only be a class, so the class's name decides.
bool _ownerIsPrivateType(
  /// The declaration whose owner privacy is checked.
  AnnotatedNode node,
) {
  // Members hang off a ClassBody or EnumBody, so look through it.
  final owner = _declaringType(node.parent);
  if (owner is ClassDeclaration ||
      owner is EnumDeclaration ||
      owner is MixinDeclaration ||
      owner is ExtensionDeclaration) {
    if (owner is ExtensionDeclaration && owner.name == null) return true;
    final ownerName = _nameToken(owner);
    if (ownerName != null && ownerName.lexeme.startsWith('_')) {
      return true;
    }
  }
  return false;
}

/// Whether [node] is a field or top-level variable list carrying at
/// least one private (leading-underscore) variable. A doc comment
/// covers the whole list, so one private variable makes the
/// declaration private API (T8-B3 multi-variable gap fix); reporting
/// still names the first variable (see [_report]).
bool _hasPrivateVariable(
  /// The declaration whose variable list is scanned.
  AnnotatedNode node,
) {
  final NodeList<VariableDeclaration>? list = switch (node) {
    FieldDeclaration(:final fields) => fields.variables,
    TopLevelVariableDeclaration(:final variables) => variables.variables,
    _ => null,
  };
  if (list == null) return false;
  for (final variable in list) {
    if (variable.name.lexeme.startsWith('_')) return true;
  }
  return false;
}

/// The class-like declaration that owns [parent] (looking through a
/// [ClassBody] or an [EnumBody], which are the direct parents of class
/// members and of enum constants and enum methods — T8-B3 enum
/// privacy gap fix: without the EnumBody passthrough, members of a
/// private enum escaped the owner-privacy check).
AstNode? _declaringType(
  /// The node whose declaring class-like type is wanted.
  AstNode? parent,
) {
  if (parent is ClassBody) return parent.parent;
  if (parent is EnumBody) return parent.parent;
  return parent;
}

/// Whether [node] is declared inside a function body (its parent is a
/// FunctionDeclarationStatement).
bool _isLocalFunction(
  /// The function declaration to test.
  FunctionDeclaration node,
) => node.parent is FunctionDeclarationStatement;

/// The nearest enclosing named function/method/constructor declaration.
AnnotatedNode? _enclosingNamedDeclaration(
  /// The parameter node whose enclosing named declaration is wanted.
  AnnotatedNode node,
) {
  AstNode? current = node;
  while (true) {
    final parent = current?.parent;
    if (parent == null) return null;
    if (parent is MethodDeclaration ||
        parent is FunctionDeclaration ||
        parent is ConstructorDeclaration) {
      // All three are AnnotatedNodes; the cast keeps the walk going
      // without relying on disjunct promotion.
      return parent as AnnotatedNode;
    }
    current = parent;
  }
}

/// The name token that identifies [node] for privacy checks, or `null`
/// when the kind has no single name (fields and variable lists use
/// their first variable; extension types have no stable name API).
Token? _nameToken(
  /// The node whose identifying name token is wanted.
  AstNode? node,
) {
  if (node == null || node is ExtensionTypeDeclaration) return null;
  if (node is AnnotatedNode) {
    final className = classNameToken(node);
    if (className != null) return className;
  }
  if (node is TypeAlias) return node.name;
  if (node is FormalParameter) return node.name;
  return _memberOrVariableName(node);
}

/// Name token for functions, class members, enum constants, and variables.
Token? _memberOrVariableName(
  /// Candidate AST node.
  AstNode node,
) => switch (node) {
  FunctionDeclaration(:final name) => name,
  MethodDeclaration(:final name) => name,
  ConstructorDeclaration(:final name) => name,
  EnumConstantDeclaration(:final name) => name,
  FieldDeclaration(:final fields) when fields.variables.isNotEmpty =>
    fields.variables.first.name,
  TopLevelVariableDeclaration(:final variables)
      when variables.variables.isNotEmpty =>
    variables.variables.first.name,
  _ => null,
};

/// Reports [reason] at the node's name token, or at its annotated
/// position. The message names the declaration when its name is
/// known, so the diagnostic is self-contained without locating it:
/// "Doc comment violation: '_foo': a private declaration has no doc
/// comment".
void _report(
  /// Active run state.
  _DocState state,

  /// The declaration being reported.
  AnnotatedNode node,

  /// Lowercase reason text passed to the lint.
  String reason,
) {
  final Token? name = _nameToken(node);
  final String message = (name != null && !name.isSynthetic)
      ? "'${name.lexeme}': $reason"
      : reason;
  // Unnamed and named constructors both mark their name position with
  // `errorRange` (the class name, and the full `C.name` respectively).
  if (node is ConstructorDeclaration) {
    state.rule.reportAtSourceRange(node.errorRange, arguments: [message]);
    return;
  }
  if (name != null && !name.isSynthetic) {
    state.rule.reportAtToken(name, arguments: [message]);
  } else {
    // Extension types (and any other kind without a name token) report
    // at the declaration itself.
    state.rule.reportAtNode(node, arguments: [message]);
  }
}
