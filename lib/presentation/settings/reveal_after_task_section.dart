import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/app_localizations.dart';
import 'reveal_after_task_provider.dart';

/// 설정의 "작업이 끝나면" 구역 — 결과 위치를 자동으로 열지 고른다.
class RevealAfterTaskSection extends ConsumerWidget {
  const RevealAfterTaskSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final enabled = ref.watch(revealAfterTaskProvider);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(l10n.settingsSectionAfterTask, style: theme.textTheme.titleSmall),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(l10n.revealAfterTaskLabel),
          subtitle: Text(l10n.revealAfterTaskDescription, style: theme.textTheme.bodySmall),
          value: enabled,
          onChanged: (value) => ref.read(revealAfterTaskProvider.notifier).set(value),
        ),
      ],
    );
  }
}
