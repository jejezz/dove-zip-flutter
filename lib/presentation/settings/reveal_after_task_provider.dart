import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

const revealAfterTaskKey = 'reveal_after_task';

/// 앱에서 압축하거나 압축을 푼 뒤 결과 위치를 탐색기·Finder로 열지
/// (설정의 "작업이 끝나면" 구역). 기본은 연다.
class RevealAfterTaskController extends StateNotifier<bool> {
  RevealAfterTaskController() : super(true) {
    _load();
  }

  /// 저장된 값. 완료 알림은 provider를 거치지 않고 이것을 직접 부른다.
  static Future<bool> read() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(revealAfterTaskKey) ?? true;
  }

  Future<void> _load() async {
    final value = await read();
    if (mounted) state = value;
  }

  Future<void> set(bool value) async {
    state = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(revealAfterTaskKey, value);
  }
}

final revealAfterTaskProvider = StateNotifierProvider<RevealAfterTaskController, bool>(
  (ref) => RevealAfterTaskController(),
);
