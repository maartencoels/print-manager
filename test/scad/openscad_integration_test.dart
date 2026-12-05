import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:print_browser/formats/stl.dart';
import 'package:print_browser/scad/openscad_renderer.dart';
import 'package:print_browser/scad/param_sets.dart';

void main() {
  final exe =
      '${Directory.current.path}/vendor/openscad/OpenSCAD.app'
      '/Contents/MacOS/OpenSCAD';
  final present = File(exe).existsSync();

  late Directory tmp;
  late OpenScadRenderer r;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('scad_integration');
    r = OpenScadRenderer(executable: exe, cacheDir: '${tmp.path}/cache');
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  String write(String name, String body) {
    final path = '${tmp.path}/$name';
    File(path).writeAsStringSync(body);
    return path;
  }

  List<double> size(ScadResult res) {
    final b = parseStl(File((res as ScadOk).stlPath).readAsBytesSync()).bounds;
    return [b.maxX - b.minX, b.maxY - b.minY, b.maxZ - b.minZ];
  }

  test('renders a cube', () async {
    final res = await r.renderDefault(write('a.scad', 'cube([10,20,30]);'));
    expect(res, isA<ScadOk>());
    expect(size(res), [10, 20, 30]);
  }, skip: !present);

  test('empty geometry is ScadEmpty', () async {
    final res = await r.renderDefault(write('e.scad', 'module m(){cube(1);}'));
    expect(res, isA<ScadEmpty>());
  }, skip: !present);

  test('renders with relative include', () async {
    write('part.scad', 'cube(5);');
    final res = await r.renderDefault(write('i.scad', 'include <part.scad>'));
    expect(res, isA<ScadOk>());
  }, skip: !present);

  test('renderValues overrides a parameter', () async {
    final scad = write('p.scad', 'w = 10; // [1:100]\ncube([w,1,1]);');
    final res = await r.renderValues(scad, {'w': '42'});
    expect(size(res)[0], 42);
  }, skip: !present);

  test('renderDefault honours the remembered set', () async {
    final scad = write('d.scad', 'w = 10; // [1:100]\ncube([w,1,1]);');
    ParamSets()
      ..put('A', {'w': '10'})
      ..put('B', {'w': '33'})
      ..write(sidecarPathFor(scad));
    final res = await r.renderDefault(scad, remembered: 'B');
    expect(size(res)[0], 33);
  }, skip: !present);
}
