import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';

/// Packages that make up Flutter.
const Set<String> _flutterPackages = <String>{
  'flutter',
  'flutter_test',
  'material_ui',
  'cupertino_ui',
};

/// Whether [element] comes with the Dart SDK or with Flutter.
bool isPlatformElement(
  /// Candidate element.
  Element element,
) =>
    (element.library?.uri.isScheme('dart') ?? false) ||
    _isFlutterElement(element);

/// Whether [element] comes with Flutter, `dart:ui` included.
bool _isFlutterElement(
  /// Candidate element.
  Element element,
) {
  final uri = element.library?.uri;
  if (uri == null) return false;
  if (uri.isScheme('dart')) return uri.path == 'ui';
  return uri.isScheme('package') &&
      _flutterPackages.contains(uri.pathSegments.first);
}

/// Whether [call] is a piece of a widget tree: it creates an object of
/// Flutter's (`EdgeInsets.all(8)`), or returns a widget, whoever wrote it.
bool isWidgetTreePiece(
  /// A call or an instance creation.
  Expression call,
) {
  final type = call.staticType;
  if (type is! InterfaceType) return false;
  final isCreation =
      call is InstanceCreationExpression ||
      call is DotShorthandConstructorInvocation;
  return isCreation && _isFlutterElement(type.element) ||
      _isWidget(type.element);
}

/// Whether [element] is Flutter's `Widget` or a subtype of it.
bool _isWidget(
  /// The element of a type.
  InterfaceElement element,
) => [element, for (final type in element.allSupertypes) type.element].any(
  (
    /// The type itself or one of its supertypes.
    InterfaceElement candidate,
  ) => candidate.name == 'Widget' && _isFlutterElement(candidate),
);
