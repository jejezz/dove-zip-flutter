import 'dart:io';

import 'package:path/path.dart' as p;

/// 프로그램을 실행하고 종료 코드를 돌려준다. 테스트가 바꾼다.
typedef ProcessRunner = Future<int> Function(String executable, List<String> arguments);

Future<int> _runProcess(String executable, List<String> arguments) async =>
    (await Process.run(executable, arguments)).exitCode;

/// 압축·해제 결과를 OS 파일 관리자(탐색기·Finder 등)로 보여 준다.
///
/// [OpenWithDefaultApp]과 같은 방식으로 플랫폼별 명령을 직접 실행한다.
class RevealInFileManager {
  const RevealInFileManager([this._run = _runProcess]);

  final ProcessRunner _run;

  /// [folder]를 연다 — 그 안의 파일이 보인다 (압축을 푼 폴더).
  Future<void> openFolder(String folder) async {
    if (Platform.isWindows) {
      await _run('explorer.exe', [folder]);
    } else if (Platform.isMacOS) {
      await _run('open', [folder]);
    } else if (Platform.isLinux) {
      await _run('xdg-open', [folder]);
    }
  }

  /// [path]가 있는 폴더를 열고 그 항목을 골라 둔다 (만든 압축파일).
  /// [path]가 없으면 있는 폴더만 연다.
  Future<void> selectItem(String path) async {
    if (FileSystemEntity.typeSync(path) == FileSystemEntityType.notFound) {
      return openFolder(p.dirname(path));
    }
    if (Platform.isWindows) {
      // explorer.exe는 성공해도 1을 돌려줘서 종료 코드를 볼 수 없다.
      // "/select,경로"를 한 인자로 넘기면 경로에 빈칸이 있을 때 Dart가
      // 통째로 따옴표로 감싸 explorer가 알아듣지 못한다 — 둘로 나눈다.
      await _run('explorer.exe', ['/select,', path]);
    } else if (Platform.isMacOS) {
      await _run('open', ['-R', path]);
    } else if (Platform.isLinux) {
      // 항목을 골라 여는 표준 방법(Nautilus·Dolphin·Nemo 등이 지원).
      // 지원하는 파일 관리자가 없으면 폴더만 연다.
      final code = await _run('dbus-send', [
        '--session',
        '--print-reply',
        '--dest=org.freedesktop.FileManager1',
        '--type=method_call',
        '/org/freedesktop/FileManager1',
        'org.freedesktop.FileManager1.ShowItems',
        'array:string:${Uri.file(path)}',
        'string:',
      ]);
      if (code != 0) await openFolder(p.dirname(path));
    }
  }
}
