import 'package:analyzer/dart/element/element.dart';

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
