import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/error/error.dart';

import '../config.dart';
import '../pqt_config_access.dart';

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
class DocCommentRule extends AnalysisRule {
  /// The diagnostic code reported by this rule.
  static const LintCode code = LintCode(
    'pqt_doc_comment',
    'Doc comment violation: {0}.',
    correctionMessage:
        'Add a doc comment directly above the declaration, or adjust the '
        'doc_comment gate.',
    severity: DiagnosticSeverity.WARNING,
  );

  /// The active gate configuration; resolved lazily when omitted.
  final PqtConfig? _config;

  /// Creates the rule.
  ///
  /// When the optional config argument is omitted, the project's
  /// `pqt_dart.yaml` is consulted at analysis time. The argument is
  /// positional so the private field can use an initializing formal.
  ///
  /// [config] overrides the project configuration when provided.
  DocCommentRule([
    /// The gate configuration to use instead of the project's.
    this._config,
  ]) : super(
         name: 'pqt_doc_comment',
         description: 'Doc comment adjacency and presence.',
       );

  @override
  DiagnosticCode get diagnosticCode => code;

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    final config = _config ?? pqtConfigFor(context);
    if (!config.isEnabled('doc_comment') || !fileInScope(context, config)) {
      return;
    }
    final visitor = _Visitor(this, config.checkPrivateDocs, context);
    registry.addFunctionDeclaration(this, visitor);
    registry.addMethodDeclaration(this, visitor);
    registry.addConstructorDeclaration(this, visitor);
    registry.addClassDeclaration(this, visitor);
    registry.addEnumDeclaration(this, visitor);
    registry.addMixinDeclaration(this, visitor);
    registry.addExtensionDeclaration(this, visitor);
    registry.addExtensionTypeDeclaration(this, visitor);
    registry.addClassTypeAlias(this, visitor);
    registry.addGenericTypeAlias(this, visitor);
    registry.addFunctionTypeAlias(this, visitor);
    registry.addEnumConstantDeclaration(this, visitor);
    registry.addTopLevelVariableDeclaration(this, visitor);
    registry.addFieldDeclaration(this, visitor);
    registry.addRegularFormalParameter(this, visitor);
    registry.addFieldFormalParameter(this, visitor);
    registry.addSuperFormalParameter(this, visitor);
  }
}

/// Visits every declaration kind the doc-comment gate covers.
class _Visitor extends SimpleAstVisitor<void> {
  /// The rule instance whose diagnostics are reported.
  final DocCommentRule rule;

  /// Whether private declarations also require doc comments.
  final bool checkPrivateDocs;

  /// The analysis context used to locate source positions.
  final RuleContext context;

  /// Creates the visitor for one rule run.
  _Visitor(
    /// The rule whose diagnostics are reported.
    this.rule,

    /// Whether private declarations also require doc comments.
    this.checkPrivateDocs,

    /// The analysis context used to locate source positions.
    this.context,
  );

  // -------------------------------------------------------------------
  // Dispatch: one entry point per declaration kind.
  // -------------------------------------------------------------------

  /// Checks a function declaration; declarations inside a function body
  /// are routed to the local-function check.
  @override
  void visitFunctionDeclaration(
    /// The visited function declaration node.
    FunctionDeclaration node,
  ) {
    if (node.parent is FunctionDeclarationStatement) {
      _checkLocalFunction(node);
      return;
    }
    _check(node);
  }

  /// Applies the doc-comment gate to a method declaration.
  @override
  void visitMethodDeclaration(
    /// The visited method declaration node.
    MethodDeclaration node,
  ) => _check(node);

  /// Applies the doc-comment gate to a constructor declaration.
  @override
  void visitConstructorDeclaration(
    /// The visited constructor declaration node.
    ConstructorDeclaration node,
  ) => _check(node);

  /// Applies the doc-comment gate to a class declaration.
  @override
  void visitClassDeclaration(
    /// The visited class declaration node.
    ClassDeclaration node,
  ) => _check(node);

  /// Applies the doc-comment gate to an enum declaration.
  @override
  void visitEnumDeclaration(
    /// The visited enum declaration node.
    EnumDeclaration node,
  ) => _check(node);

  /// Applies the doc-comment gate to a mixin declaration.
  @override
  void visitMixinDeclaration(
    /// The visited mixin declaration node.
    MixinDeclaration node,
  ) => _check(node);

  /// Applies the doc-comment gate to an extension declaration.
  @override
  void visitExtensionDeclaration(
    /// The visited extension declaration node.
    ExtensionDeclaration node,
  ) => _check(node);

  /// Applies the doc-comment gate to an extension type declaration.
  @override
  void visitExtensionTypeDeclaration(
    /// The visited extension type declaration node.
    ExtensionTypeDeclaration node,
  ) => _check(node);

  /// Applies the doc-comment gate to a class type alias.
  @override
  void visitClassTypeAlias(
    /// The visited class type alias node.
    ClassTypeAlias node,
  ) => _check(node);

  /// Applies the doc-comment gate to a generic type alias.
  @override
  void visitGenericTypeAlias(
    /// The visited generic type alias node.
    GenericTypeAlias node,
  ) => _check(node);

  /// Applies the doc-comment gate to a function type alias.
  @override
  void visitFunctionTypeAlias(
    /// The visited function type alias node.
    FunctionTypeAlias node,
  ) => _check(node);

  /// Applies the doc-comment gate to an enum constant declaration.
  @override
  void visitEnumConstantDeclaration(
    /// The visited enum constant declaration node.
    EnumConstantDeclaration node,
  ) => _check(node);

  /// Applies the doc-comment gate to a top-level variable declaration.
  @override
  void visitTopLevelVariableDeclaration(
    /// The visited top-level variable declaration node.
    TopLevelVariableDeclaration node,
  ) => _check(node);

  /// Applies the doc-comment gate to a field declaration.
  @override
  void visitFieldDeclaration(
    /// The visited field declaration node.
    FieldDeclaration node,
  ) => _check(node);

  /// Applies the doc-comment gate to a regular formal parameter.
  @override
  void visitRegularFormalParameter(
    /// The visited regular formal parameter node.
    RegularFormalParameter node,
  ) => _checkParameter(node);

  /// Applies the doc-comment gate to a field formal parameter.
  @override
  void visitFieldFormalParameter(
    /// The visited field formal parameter node.
    FieldFormalParameter node,
  ) => _checkParameter(node);

  /// Exempts super formal parameters from the shared parameter check:
  /// analyzer 14.x returns null documentationComment on a SuperFormal-
  /// Parameter even when an adjacent `///` doc is present (measured),
  /// so the requirement is inexpressible in the AST. The ctor semantics
  /// are documented by the base class's field docs (e.g. PqtUnitVisitor).
  @override
  void visitSuperFormalParameter(
    /// The visited super formal parameter node.
    SuperFormalParameter node,
  ) {
    // Super formal exemption (D2-W0 adjudication): the gate fired on
    // the well-documented pilot _Visitor constructors (debt_markers
    // 84/87/91, sloc 71/74/78) because the doc never attaches to the
    // node; a requirement the AST cannot express is unenforceable, so
    // super formals skip the check entirely.
  }

  // -------------------------------------------------------------------
  // The two checks.
  // -------------------------------------------------------------------

  /// Applies the doc-comment gate to [node]: a present doc comment must
  /// be adjacent, and a missing one is reported for private declarations
  /// when check_private is enabled.
  void _check(
    /// The declaration node to check.
    AnnotatedNode node,
  ) {
    final doc = node.documentationComment;
    if (doc != null) {
      // Adjacency applies regardless of check_private.
      if (!_isAdjacentGap(doc.tokens.last.end, _targetOffset(node))) {
        _report(
          node,
          'a doc comment must be the last comment directly above the '
          'declaration',
        );
      }
      return;
    }
    if (!checkPrivateDocs) return;
    if (_isPrivate(node)) {
      _report(node, 'a private declaration has no doc comment');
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
    /// The local function declaration to check.
    FunctionDeclaration node,
  ) {
    final anchor = node.metadata.isNotEmpty
        ? node.metadata.first.atSign
        : node.firstTokenAfterCommentAndMetadata;
    final head = _lastCommentAbove(anchor);
    if (head != null && _isDocStyle(head)) {
      if (!_isAdjacentGap(head.end, _targetOffset(node))) {
        _report(
          node,
          'a doc comment must be the last comment directly above the '
          'declaration',
        );
      }
      return;
    }
    if (!checkPrivateDocs) return;
    _report(node, 'a private declaration has no doc comment');
  }

  /// The last comment token above [code] (the one closest to it), or
  /// `null` when no comment precedes the token.
  static Token? _lastCommentAbove(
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
  /// local functions. Super formal parameters never reach this check —
  /// [visitSuperFormalParameter] exempts them at dispatch.
  void _checkParameter(
    /// The formal parameter node to check.
    AnnotatedNode node,
  ) {
    final doc = node.documentationComment;
    if (doc != null) {
      if (!_isAdjacentGap(doc.tokens.last.end, _targetOffset(node))) {
        _report(
          node,
          'a doc comment must be the last comment directly above the '
          'declaration',
        );
      }
      return;
    }
    if (!checkPrivateDocs) return;
    final name = _nameToken(node);
    if (name != null && name.lexeme.startsWith('_')) {
      _report(node, 'a private declaration has no doc comment');
      return;
    }
    // Parameters of private or local functions are private API too.
    final enclosing = _enclosingNamedDeclaration(node);
    if (enclosing != null &&
        ((enclosing is FunctionDeclaration && _isLocalFunction(enclosing)) ||
            _isPrivate(enclosing))) {
      _report(node, 'a private declaration has no doc comment');
    }
  }

  /// The offset the doc comment must be adjacent to: the first metadata
  /// token when present, else the first code token.
  static int _targetOffset(
    /// The declaration whose doc-comment target offset is computed.
    AnnotatedNode node,
  ) {
    final metadata = node.metadata;
    return metadata.isNotEmpty
        ? metadata.first.offset
        : node.firstTokenAfterCommentAndMetadata.offset;
  }

  /// Whether [token] is doc-comment style (`///` or `/**...*/`).
  static bool _isDocStyle(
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
    /// Offset just past the doc comment's last token.
    int docEnd,

    /// Offset of the declaration the doc must be adjacent to.
    int targetOffset,
  ) {
    final content = context.currentUnit?.content;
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
  static String? _firstCommentBody(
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
  static bool _isIgnoreDirective(
    /// One line of the gap between a doc comment and its declaration.
    String line,
  ) {
    final body = _firstCommentBody(line);
    return body != null && body.trimLeft().startsWith('ignore:');
  }

  /// Whether one [line] of the gap breaks adjacency: it carries a
  /// comment that is not an `ignore:` directive.
  static bool _breaksAdjacency(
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
  static bool _hasPrivateVariable(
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
  static AstNode? _declaringType(
    /// The node whose declaring class-like type is wanted.
    AstNode? parent,
  ) {
    if (parent is ClassBody) return parent.parent;
    if (parent is EnumBody) return parent.parent;
    return parent;
  }

  /// Whether [node] is declared inside a function body (its parent is a
  /// FunctionDeclarationStatement).
  static bool _isLocalFunction(
    /// The function declaration to test.
    FunctionDeclaration node,
  ) => node.parent is FunctionDeclarationStatement;

  /// The nearest enclosing named function/method/constructor declaration.
  static AnnotatedNode? _enclosingNamedDeclaration(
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
  static Token? _nameToken(
    /// The node whose identifying name token is wanted.
    AstNode? node,
  ) {
    return switch (node) {
      FunctionDeclaration(:final name) => name,
      MethodDeclaration(:final name) => name,
      ConstructorDeclaration(:final name) => name,
      ClassDeclaration(:final namePart) => namePart.typeName,
      EnumDeclaration(:final namePart) => namePart.typeName,
      MixinDeclaration(:final name) => name,
      ExtensionDeclaration(:final name) => name,
      ClassTypeAlias(:final name) => name,
      GenericTypeAlias(:final name) => name,
      FunctionTypeAlias(:final name) => name,
      EnumConstantDeclaration(:final name) => name,
      RegularFormalParameter(:final name) => name,
      FieldFormalParameter(:final name) => name,
      SuperFormalParameter(:final name) => name,
      FieldDeclaration(:final fields) when fields.variables.isNotEmpty =>
        fields.variables.first.name,
      TopLevelVariableDeclaration(:final variables)
          when variables.variables.isNotEmpty =>
        variables.variables.first.name,
      _ => null,
    };
  }

  /// Reports [reason] at the node's name token, or at its annotated
  /// position. The message names the declaration when its name is
  /// known, so the diagnostic is self-contained without locating it:
  /// "Doc comment violation: '_foo': a private declaration has no doc
  /// comment".
  void _report(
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
      rule.reportAtSourceRange(node.errorRange, arguments: [message]);
      return;
    }
    if (name != null && !name.isSynthetic) {
      rule.reportAtToken(name, arguments: [message]);
    } else {
      // Extension types (and any other kind without a name token) report
      // at the declaration itself.
      rule.reportAtNode(node, arguments: [message]);
    }
  }
}
