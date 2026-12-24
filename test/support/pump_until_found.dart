import 'package:flutter_test/flutter_test.dart';

/// [finder]가 화면에 나올 때까지(길어야 약 5초) 실제 시간과 프레임을 번갈아
/// 흘려보낸다. 화면이 실제 dart:io 결과를 기다릴 때 쓴다 — 정해진 시간만
/// 기다리면 PC가 바쁠 때 실패한다. `tester.runAsync` 밖에서 부른다.
Future<void> pumpUntilFound(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 250 && finder.evaluate().isEmpty; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump();
  }
  // 화면 전환 애니메이션이 끝날 시간.
  await tester.pump(const Duration(milliseconds: 300));
}
