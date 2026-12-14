/// Fixture library used to prove pqt_dart rules fire through `dart analyze`.
///
/// The spike-era fixture deliberately contains no top-level function
/// declarations so that analyzing this repository stays clean; real gates
/// will ship with dedicated dirty fixtures under `test/fixtures/` instead.
library;

/// A class whose members the gates will eventually inspect.
class Example {
  /// Does nothing.
  void nothing() {}
}
