// Clean consumer fixture: analyzes exit-0 under every pqt_dart gate at
// default settings (no pqt_dart.yaml here — the defaults themselves are
// what the clean project proves quiet). All declarations are public with
// no doc comments: the doc-comment gate's existence check covers private
// declarations only (public existence is delegated to the standard lint).

import 'dart:async';

Future<void> cleanWork() async {}

int simpleSum(int x) {
  var total = 0;
  if (x > 0) {
    total = x;
  }
  return total;
}

Future<void> cleanAwaits() async {
  await cleanWork();
  await cleanWork();
}

class CleanHelper {
  int counter = 0;

  void bump() {
    counter++;
  }

  void bumpTwice() {
    counter++;
    counter++;
  }
}

Future<void> cleanMain() async {
  final helper = CleanHelper();
  helper.bump();
  helper.bumpTwice();
  await cleanWork();
}
