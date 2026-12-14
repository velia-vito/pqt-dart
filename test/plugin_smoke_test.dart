import 'package:pqt_dart/main.dart';
import 'package:pqt_dart/src/pqt_plugin.dart';
import 'package:test/test.dart';

void main() {
  test('plugin exposes the required top-level instance', () {
    expect(plugin, isA<PqtDartPlugin>());
    expect(plugin.name, 'pqt_dart');
  });
}
