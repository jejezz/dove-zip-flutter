import 'dart:io';

import 'package:dove_zip/l10n/app_localizations.dart';
import 'package:dove_zip/presentation/settings/reveal_after_task_provider.dart';
import 'package:dove_zip/presentation/settings/reveal_after_task_section.dart';
import 'package:dove_zip/presentation/widgets/task_done_snackbar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/reveal_recorder.dart';

/// 압축·해제 완료 알림 — 결과 위치를 여는 단추, 설정에 따른 자동 열기.
void main() {
  late Directory dir;

  setUp(() {
    revealRecorder.reset();
    dir = Directory.systemTemp.createTempSync('task_done_test');
  });

  tearDown(() => dir.deleteSync(recursive: true));

  Future<void> pumpAndShow(WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(
      locale: const Locale('ko'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showTaskDoneSnackBar(context, '완료', RevealFolder(dir.path)),
            child: const Text('go'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('go'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
  }

  String buttonLabel() => Platform.isWindows
      ? '탐색기에서 보기'
      : Platform.isMacOS
          ? 'Finder에서 보기'
          : '폴더 열기';

  testWidgets('기본으로 결과 위치를 바로 연다', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await pumpAndShow(tester);
    expect(find.text('완료'), findsOneWidget);
    expect(revealRecorder.calls, hasLength(1));
    expect(revealRecorder.calls.single.last, dir.path);
  });

  testWidgets('설정을 끄면 열지 않고, 단추를 누르면 연다', (tester) async {
    SharedPreferences.setMockInitialValues({revealAfterTaskKey: false});
    await pumpAndShow(tester);
    expect(revealRecorder.calls, isEmpty);

    await tester.tap(find.text(buttonLabel()));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    expect(revealRecorder.calls.single.last, dir.path);
  });

  testWidgets('완료 알림은 저절로 사라진다', (tester) async {
    SharedPreferences.setMockInitialValues({revealAfterTaskKey: false});
    await pumpAndShow(tester);
    await tester.pump(const Duration(seconds: 9));
    await tester.pumpAndSettle();
    expect(find.text('완료'), findsNothing);
  });

  testWidgets('설정의 스위치가 값을 저장한다', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(const ProviderScope(
      child: MaterialApp(
        locale: Locale('ko'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: RevealAfterTaskSection()),
      ),
    ));
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value, isTrue);

    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value, isFalse);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(revealAfterTaskKey), isFalse);
  });
}
