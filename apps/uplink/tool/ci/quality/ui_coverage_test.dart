// Standalone runner so this package only needs the analyzer.
import 'ui_coverage.dart';

void main() {
  const path = 'lib/ui/example.dart';
  const source = '''
class Example extends StatefulWidget {
  const Example();
  @override
  State<Example> createState() => _ExampleState();
}
class _ExampleState extends State<Example> {
  @override
  Widget build(BuildContext c) {
    return const Box();
  }
}
class Painter extends CustomPainter {
  @override
  void paint(Canvas c, Size s) => c.save();
}
''';
  const id = '$path#_ExampleState.build';
  void check(bool ok) {
    if (!ok) throw StateError('UI coverage check failed');
  }

  final first = audit(
    {path: source},
    {
      path: {2: 1, 9: 0},
    },
  );
  check(first['methods'][id]['hit'] == 0);
  check(first['methods']['$path#Painter.paint']['lines'] == 0);
  check(first['methods'].length == 2);
  final constant = audit(
    {path: source, 'lib/ui/colors.dart': 'class Colors { static const red = 1; }', 'lib/ui/barrel.dart': "export 'colors.dart';"},
    {
      path: {7: 1},
    },
  );
  check(constant['methods'][id]['entryLine'] == 7);
  check(constant['methods'][id]['hit'] == 1);
  check(constant['files']['lib/ui/colors.dart']['declarationsOnly'] == true);
  check(constant['files']['lib/ui/barrel.dart']['declarationsOnly'] == true);
  final reached = audit(
    {path: source},
    {
      path: {9: 3},
    },
    previous: first,
  );
  check(reached['methods'][id]['hit'] == 1);
  check(passes(reached));
  check(!passes(reached, requireMethods: true));
  final both = audit({path: source}, {
    path: {2: 0, 9: 3, 14: 1},
  });
  check(passes(both, requireMethods: true));
  check(!passes(both, strict: true));
  check(refused(both, strict: true).single == 'Lines not run: $path:2');
  final complete = audit({path: source, 'lib/ui/barrel.dart': "export 'example.dart';"}, {
    path: {2: 1, 9: 3, 14: 1},
  });
  check(passes(complete, strict: true));
  check(refused(complete, strict: true).isEmpty);
  final absent = audit({path: source, 'lib/ui/actions.dart': 'void run() => print("run");'}, {
    path: {2: 1, 9: 3, 14: 1},
  });
  check(passes(absent, requireMethods: true));
  check(!passes(absent, strict: true));
  check(refused(absent, requireMethods: true).isEmpty);
  check(refused(absent, strict: true).single == 'No line data: lib/ui/actions.dart');
  final lost = audit({path: source}, {}, previous: reached);
  check(lost['regressions'].single == id);
  check(refused(lost).single == 'Render method not reached again: $id');
  final next = audit({path: source, 'lib/new.dart': source}, {}, previous: lost);
  check(next['regressions'].length == 3);
  check(summary(next).contains('4 without line data'));
}
