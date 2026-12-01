/// 결과 위치를 여는 명령을 실행하지 않고 기록한다 (`flutter_test_config.dart`).
class RevealRecorder {
  final calls = <List<String>>[];

  /// 다음 명령의 종료 코드.
  int exitCode = 0;

  Future<int> run(String executable, List<String> arguments) async {
    calls.add([executable, ...arguments]);
    return exitCode;
  }

  void reset() {
    calls.clear();
    exitCode = 0;
  }
}

final revealRecorder = RevealRecorder();
