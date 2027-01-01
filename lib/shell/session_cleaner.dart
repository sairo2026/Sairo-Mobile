import 'package:shared_preferences/shared_preferences.dart';

import 'last_section_store.dart';
import 'push_gateway.dart';
import 'shell_native.dart';

enum CleanupStep { push, webData, files, lastSection }

/// 로그아웃하거나 계정이 바뀔 때 기기에 남은 이전 계정의 자료를 지운다.
class SessionCleaner {
  const SessionCleaner({
    required this.native,
    required this.push,
    required this.lastSection,
  });

  final ShellNative native;
  final PushGateway push;
  final LastSectionStore lastSection;

  /// 로그아웃. 한 단계가 실패해도 나머지를 모두 실행하고, 실패한 단계를 돌려준다.
  Future<Set<CleanupStep>> signOut() => _run({
    CleanupStep.push: push.unregister,
    CleanupStep.webData: native.clearWebData,
    CleanupStep.files: native.clearTemporaryFiles,
    CleanupStep.lastSection: lastSection.clear,
  });

  /// 로그아웃 없이 다른 계정으로 바뀐 경우. 새 계정의 로그인 쿠키는 남긴다.
  Future<Set<CleanupStep>> switchAccount() => _run({
    CleanupStep.push: push.unregister,
    CleanupStep.files: native.clearTemporaryFiles,
    CleanupStep.lastSection: lastSection.clear,
  });

  /// iOS는 웹 데이터 삭제를 끝낸 뒤에야 알리며, 느린 기기에서는 10초를 넘긴다. 끝나는 것을 기다리지 않으면
  /// 다 지운 뒤에도 정리 실패로 잠긴다. 이 시간 안에도 끝나지 않으면 지우지 못한 것으로 본다.
  static const webDataLimit = Duration(seconds: 30);
  static const stepLimit = Duration(seconds: 10);

  static const _pendingKey = 'shell.cleanupPending';
  static const _flagLimit = Duration(seconds: 2);

  /// 지난번 정리가 끝나지 않았는지. 정리 도중 앱이 꺼졌거나 다 지우지 못하면 다음 시작 때 먼저 지운다.
  static Future<bool> isPending() async {
    final preferences = await SharedPreferences.getInstance().timeout(
      _flagLimit,
    );
    return preferences.get(_pendingKey) == true;
  }

  /// 정리를 시작하기로 한 즉시 남긴다. 로그인 화면을 기다리는 사이에 앱이 꺼져도 다음 시작 때 정리한다.
  static Future<void> markPending() {
    _marks++;
    return _setPending(true);
  }

  /// 표시를 새로 남긴 횟수. 먼저 돌던 정리가 끝나면서, 그사이 시작한 로그아웃의 표시를 지우지 않게 한다.
  static int _marks = 0;

  static Future<void> _setPending(bool pending) async {
    try {
      final preferences = await SharedPreferences.getInstance().timeout(
        _flagLimit,
      );
      await (pending
              ? preferences.setBool(_pendingKey, true)
              : preferences.remove(_pendingKey))
          .timeout(_flagLimit);
    } on Exception {
      // 표시를 남기지 못해도 지금 하는 정리는 그대로 진행한다.
    }
  }

  static Future<Set<CleanupStep>> _run(
    Map<CleanupStep, Future<void> Function()> steps,
  ) async {
    final failed = <CleanupStep>{};
    final marks = _marks;
    await _setPending(true);
    for (final MapEntry(key: step, value: run) in steps.entries) {
      try {
        await run().timeout(
          step == CleanupStep.webData ? webDataLimit : stepLimit,
        );
      } on Object {
        failed.add(step);
      }
    }
    if (failed.isEmpty && marks == _marks) await _setPending(false);
    return failed;
  }
}
