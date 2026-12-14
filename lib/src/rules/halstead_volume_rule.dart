import 'dart:math' as math;

import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/error/error.dart';
import 'package:analyzer/source/source_range.dart';

import '../config.dart';
import '../pqt_config_access.dart';
import 'function_scope.dart';

/// Reports functions whose Halstead volume exceeds the configured limit
/// (`halstead_volume.limit`, default 1000).
///
/// Tokenization semantics:
///
/// * The token stream is the declaration's own span, from its first CODE
///   token ([AnnotatedNode.firstTokenAfterCommentAndMetadata]) through
///   [AstNode.end]. Doc comments and annotations are excluded — on
///   analyzer 14.7.0 a documented declaration's [AstNode.beginToken] IS
///   its doc-comment token (whose `next` is null; comments never join the
///   main chain), so starting there would measure nothing.
/// * Tokens of nested *named* functions are excluded — those declarations
///   are measured on their own. Closure tokens count toward the enclosing
///   function.
/// * Standalone function expressions — the outermost closure not lexically
///   inside a named function declaration — are measured on their own; the
///   diagnostic points at the whole expression.
/// * Operands are identifiers, literals (int, double, hexadecimal, string)
///   and the `true`/`false`/`null` keywords; every other token is an
///   operator.
/// * With N = N1 + N2 (total operator and operand occurrences) and n =
///   distinct operator lexemes + distinct operand lexemes, the volume is
///   V = N * log2(n); V is 0 when n = 0.
class HalsteadVolumeRule extends AnalysisRule {
  /// The diagnostic code reported by this rule.
  static const LintCode code = LintCode(
    'pqt_halstead_volume',
    'Function has Halstead volume {0}, exceeding the limit of {1}.',
    correctionMessage: 'Split the function into smaller ones.',
    severity: DiagnosticSeverity.WARNING,
  );

  final PqtConfig? _config;

  /// Creates the rule.
  ///
  /// When the optional config argument is omitted, the project's
  /// `pqt_dart.yaml` is consulted at analysis time. The argument is
  /// positional so the private field can use an initializing formal.
  HalsteadVolumeRule([this._config])
    : super(
        name: 'pqt_halstead_volume',
        description: 'Halstead volume per function.',
      );

  @override
  DiagnosticCode get diagnosticCode => code;

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    final config = _config ?? pqtConfigFor(context);
    if (!config.isEnabled('halstead_volume')) return;
    final limit = config.limit('halstead_volume')!;
    final visitor = _Visitor(this, limit);
    registry.addFunctionDeclaration(this, visitor);
    registry.addMethodDeclaration(this, visitor);
    registry.addConstructorDeclaration(this, visitor);
    registry.addFunctionExpression(this, visitor);
  }
}

class _Visitor extends SimpleAstVisitor<void> {
  final HalsteadVolumeRule rule;
  final int limit;

  _Visitor(this.rule, this.limit);

  @override
  void visitFunctionDeclaration(FunctionDeclaration node) {
    // The whole declaration is measured — signature tokens count too.
    _measure(node, nameToken: node.name);
  }

  @override
  void visitMethodDeclaration(MethodDeclaration node) {
    _measure(node, nameToken: node.name);
  }

  @override
  void visitConstructorDeclaration(ConstructorDeclaration node) {
    // An unnamed constructor's `name` is null (its name is the class name);
    // `errorRange` marks the constructor's name for both named and unnamed
    // forms, so the diagnostic always points at the declaration's name.
    _measure(node, sourceRange: node.errorRange);
  }

  @override
  void visitFunctionExpression(FunctionExpression node) {
    // A closure inside a named declaration folds into that declaration's
    // span; only the outermost standalone closure gets its own measure.
    if (!isStandaloneFunctionExpression(node)) return;
    _measure(node);
  }

  void _measure(AstNode node, {Token? nameToken, SourceRange? sourceRange}) {
    final volume = _Volume(node).run();
    if (volume > limit) {
      if (sourceRange != null) {
        rule.reportAtSourceRange(
          sourceRange,
          arguments: [volume.toStringAsFixed(2), limit],
        );
      } else if (nameToken != null && !nameToken.isSynthetic) {
        rule.reportAtToken(
          nameToken,
          arguments: [volume.toStringAsFixed(2), limit],
        );
      } else {
        rule.reportAtNode(node, arguments: [volume.toStringAsFixed(2), limit]);
      }
    }
  }
}

/// Computes the Halstead volume of one declaration's token stream.
class _Volume {
  final AstNode _declaration;

  _Volume(this._declaration);

  double run() {
    // Nested named declarations keep their tokens out of this stream.
    final excluded = <SourceRange>[];
    _collectExcluded(_declaration, excluded);

    var length = 0; // N: total token occurrences.
    final operandLexemes = <String>{};
    final operatorLexemes = <String>{};

    // Start at the first code token: for documented declarations the
    // beginToken is the doc comment, whose `next` is null.
    Token? token;
    if (_declaration is AnnotatedNode) {
      token = _declaration.firstTokenAfterCommentAndMetadata;
    } else {
      token = _declaration.beginToken;
    }
    for (
      ;
      token != null && token.offset < _declaration.end;
      token = token.next
    ) {
      if (token.isSynthetic || token is CommentToken) continue;
      if (_isExcluded(token, excluded)) continue;
      length += 1;
      if (_isOperand(token)) {
        operandLexemes.add(token.lexeme);
      } else {
        operatorLexemes.add(token.lexeme);
      }
    }

    // n: distinct operand lexemes + distinct operator lexemes.
    final distinct = operandLexemes.length + operatorLexemes.length;
    if (distinct == 0) return 0;
    // V = N * log2(n).
    return length * (math.log(distinct) / math.ln2);
  }

  /// Records the source ranges of every nested named declaration inside
  /// [node] (without descending into them — their whole subtree is out).
  void _collectExcluded(AstNode node, List<SourceRange> out) {
    for (final child in node.childEntities.whereType<AstNode>()) {
      if (child is FunctionDeclaration ||
          child is MethodDeclaration ||
          child is ConstructorDeclaration ||
          child is FunctionDeclarationStatement) {
        out.add(SourceRange(child.offset, child.length));
      } else {
        _collectExcluded(child, out);
      }
    }
  }

  static bool _isExcluded(Token token, List<SourceRange> excluded) {
    for (final range in excluded) {
      if (token.offset >= range.offset && token.offset < range.end) {
        return true;
      }
    }
    return false;
  }

  /// Operands: identifiers, literals, and the true/false/null keywords.
  /// Everything else is an operator.
  static bool _isOperand(Token token) {
    final type = token.type;
    return type == TokenType.IDENTIFIER ||
        type == TokenType.INT ||
        type == TokenType.INT_WITH_SEPARATORS ||
        type == TokenType.DOUBLE ||
        type == TokenType.DOUBLE_WITH_SEPARATORS ||
        type == TokenType.HEXADECIMAL ||
        type == TokenType.HEXADECIMAL_WITH_SEPARATORS ||
        type == TokenType.STRING ||
        type == Keyword.TRUE ||
        type == Keyword.FALSE ||
        type == Keyword.NULL;
  }
}
