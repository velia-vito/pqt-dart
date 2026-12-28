// Dirty consumer fixture: trips a curated set of pqt_dart gates at
// predictable counts (the integration test locks them). Config tuning
// lives in pqt_dart.yaml (small limits -> minimal fixture code).

import 'dart:async';

// TODO: first marker
// FIXME: second marker
// HACK: third marker

final xs = [1, 2, 3];
final ys = [4, 5, 6];

Future<void> work(int n) async {}

// pqt_await_in_loop: firstAwaits fires; secondAwaits is suppressed by the
// ignore comment placed directly above the reported await expression.
Future<void> firstAwaits() async {
  for (final i in xs) {
    await work(i);
  }
}

Future<void> secondAwaits() async {
  for (final i in ys) {
    // ignore: pqt_dart/pqt_await_in_loop
    await work(i);
  }
}

// pqt_cognitive_complexity (> 15) and pqt_nesting (> 4).
int deep(int x) {
  var total = 0;
  if (x > 0) {
    for (var i = 0; i < x; i++) {
      while (i < 10) {
        if (i % 2 == 0) {
          for (var j = 0; j < i; j++) {
            if (j % 3 == 0) {
              total += j;
            } else {
              total -= j;
            }
          }
        }
        i++;
      }
    }
  } else if (x < -10) {
    total = 0;
  }
  return total;
}

// pqt_flag_arguments: 2 > 1.
void flags(bool a, bool b) {}

// pqt_argument_count: 6 > 5.
void manyParams(int a, int b, int c, int d, int e, int f) {}

// pqt_swallowed_errors: empty catch.
void swallow() {
  try {
    work(1);
  } catch (e) {}
}

// pqt_duplication: identical bodies (min_tokens 10 via pqt_dart.yaml).
int dupA(int q) {
  final result = q + 1;
  final other = q * 2;
  return result + other;
}

int dupB(int q) {
  final result = q + 1;
  final other = q * 2;
  return result + other;
}

// pqt_class_cohesion: 3 disconnected components > 2.
class Cohesion {
  int a = 0;
  int b = 0;
  int c = 0;

  void useA() {
    a++;
  }

  void useB() {
    b++;
  }

  void useC() {
    c++;
  }
}

// Helper methods for pqt_response_for_class: 1 shared-field component
// (cohesion-quiet) and the call targets for Calls.
class Helper {
  int counter = 0;

  void h1() {
    counter++;
  }

  void h2() {
    counter++;
  }

  void h3() {
    counter++;
  }
}

// pqt_response_for_class: own {one, two} + called {h1, h2, h3} = 5 > 3.
class Calls {
  final Helper helper = Helper();

  void one() {
    helper.h1();
    helper.h2();
  }

  void two() {
    helper.h3();
  }
}
