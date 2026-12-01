import 'dart:io';

import 'package:dove_zip/application/usecases/reveal_in_file_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../../support/reveal_recorder.dart';

/// 결과 위치를 여는 OS 명령 — 실제로 실행하지 않고 무엇을 부르는지만 본다.
void main() {
  final recorder = RevealRecorder();
  final reveal = RevealInFileManager(recorder.run);
  late Directory dir;
  late String file;

  setUp(() {
    recorder.reset();
    dir = Directory.systemTemp.createTempSync('reveal_test');
    file = p.join(dir.path, 'a b.zip');
    File(file).writeAsStringSync('x');
  });

  tearDown(() => dir.deleteSync(recursive: true));

  test('폴더를 연다', () async {
    await reveal.openFolder(dir.path);
    final expected = Platform.isWindows
        ? ['explorer.exe', dir.path]
        : Platform.isMacOS
            ? ['open', dir.path]
            : ['xdg-open', dir.path];
    expect(recorder.calls, [expected]);
  });

  test('파일을 골라 연다', () async {
    await reveal.selectItem(file);
    if (Platform.isWindows) {
      expect(recorder.calls, [
        ['explorer.exe', '/select,', file],
      ]);
    } else if (Platform.isMacOS) {
      expect(recorder.calls, [
        ['open', '-R', file],
      ]);
    } else {
      expect(recorder.calls.single.first, 'dbus-send');
      expect(recorder.calls.single, contains('array:string:${Uri.file(file)}'));
    }
  });

  test('없는 파일이면 있는 폴더만 연다', () async {
    await reveal.selectItem(p.join(dir.path, 'missing.zip'));
    expect(recorder.calls.single.last, dir.path);
  });

  test('Linux에서 파일을 고르지 못하면 폴더만 연다', () async {
    recorder.exitCode = 1;
    await reveal.selectItem(file);
    if (!Platform.isLinux) return;
    expect(recorder.calls.last, ['xdg-open', dir.path]);
  }, skip: !Platform.isLinux);
}
