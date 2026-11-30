import 'package:flutter_test/flutter_test.dart';
import 'package:print_browser/organize/names.dart';

void main() {
  test('numberedName', () {
    expect(numberedName('a.stl', 2), 'a 2.stl');
    expect(numberedName('Proj', 3), 'Proj 3');
    expect(numberedName('a.tar.gz', 2), 'a.tar 2.gz');
    expect(numberedName('.hidden', 2), '.hidden 2');
  });

  test('copyName', () {
    expect(copyName('a.stl', 1), 'a copy.stl');
    expect(copyName('a.stl', 2), 'a copy 2.stl');
    expect(copyName('Proj', 1), 'Proj copy');
  });

  test('validateNewName', () {
    expect(validateNewName('ok.stl'), isNull);
    expect(validateNewName(''), 'Name can’t be empty');
    expect(validateNewName('   '), 'Name can’t be empty');
    expect(validateNewName('a/b'), 'Name can’t contain “/”');
    expect(validateNewName('.x'), 'Name can’t start with “.”');
  });
}
