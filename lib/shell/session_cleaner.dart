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

  static Future<Set<CleanupStep>> _run(
    Map<CleanupStep, Future<void> Function()> steps,
  ) async {
    final failed = <CleanupStep>{};
    for (final MapEntry(key: step, value: run) in steps.entries) {
      try {
        await run().timeout(const Duration(seconds: 10));
      } on Object {
        failed.add(step);
      }
    }
    return failed;
  }
}
