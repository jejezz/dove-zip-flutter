import 'dart:async';

import 'package:dove_zip/application/usecases/reveal_in_file_manager.dart';
import 'package:dove_zip/presentation/widgets/task_done_snackbar.dart';

import 'support/reveal_recorder.dart';

/// 모든 테스트의 앞에서 돈다 — 완료 알림이 실제 탐색기·Finder를 띄우지
/// 않도록, 결과를 여는 명령을 기록만 하는 것으로 바꿔 둔다.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  revealInFileManager = RevealInFileManager(revealRecorder.run);
  await testMain();
}
