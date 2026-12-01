import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../../application/usecases/reveal_in_file_manager.dart';
import '../../l10n/app_localizations.dart';
import '../settings/reveal_after_task_provider.dart';

/// 결과를 보여 줄 때 쓰는 것. 테스트가 실제 탐색기를 띄우지 않게 바꾼다
/// (`test/flutter_test_config.dart`).
RevealInFileManager revealInFileManager = const RevealInFileManager();

/// 압축·해제 결과가 있는 곳 — 연 폴더 자체를 보일지, 그 안의 항목을 골라
/// 보일지.
sealed class RevealTarget {
  const RevealTarget(this.path);

  final String path;
}

/// 압축을 푼 폴더 — 폴더를 열어 풀린 파일이 바로 보이게 한다.
class RevealFolder extends RevealTarget {
  const RevealFolder(super.path);
}

/// 만든 압축파일 — 그 폴더를 열고 파일을 골라 둔다.
class RevealItem extends RevealTarget {
  const RevealItem(super.path);
}

/// [target]을 탐색기·Finder로 보여 준다. 실패해도 알리지 않는다 — 결과
/// 자체는 이미 만들어졌고, 완료 알림에 경로가 적혀 있다.
Future<void> revealTarget(RevealTarget target) async {
  try {
    switch (target) {
      case RevealFolder(:final path):
        await revealInFileManager.openFolder(path);
      case RevealItem(:final path):
        await revealInFileManager.selectItem(path);
    }
  } catch (_) {
    // 파일 관리자를 실행하지 못했다 — 무시한다.
  }
}

/// 설정("작업이 끝나면")이 켜져 있으면 [target]을 연다.
Future<void> revealIfEnabled(RevealTarget target) async {
  bool enabled;
  try {
    enabled = await RevealAfterTaskController.read();
  } catch (_) {
    enabled = false;
  }
  if (enabled) await revealTarget(target);
}

/// "탐색기에서 보기" 같은, 이 OS의 파일 관리자 이름을 담은 단추 문구.
String revealButtonLabel(AppLocalizations l10n) {
  if (Platform.isWindows) return l10n.revealInExplorerButton;
  if (Platform.isMacOS) return l10n.revealInFinderButton;
  return l10n.revealInFileManagerButton;
}

/// 압축·해제 완료 알림. 결과 위치를 여는 단추를 달고, 설정이 켜져 있으면
/// 곧바로 연다.
void showTaskDoneSnackBar(BuildContext context, String message, RevealTarget target) {
  final l10n = AppLocalizations.of(context);
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(message),
      // 단추가 있는 스낵바는 기본으로 닫힐 때까지 남는다 — 완료 알림은
      // 평소처럼 저절로 사라지게 하고, 단추를 누를 시간만 조금 더 준다.
      persist: false,
      duration: const Duration(seconds: 8),
      action: SnackBarAction(
        label: revealButtonLabel(l10n),
        onPressed: () => unawaited(revealTarget(target)),
      ),
    ),
  );
  unawaited(revealIfEnabled(target));
}
