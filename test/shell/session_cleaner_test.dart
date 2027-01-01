import 'package:flutter_test/flutter_test.dart';
import 'package:sairo_mobile/shell/last_section_store.dart';
import 'package:sairo_mobile/shell/session_cleaner.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

class _SlowNative extends FakeNative {
  _SlowNative({this.web = Duration.zero, this.files = Duration.zero})
    : super([]);

  final Duration web;
  final Duration files;

  @override
  Future<void> clearWebData() => Future<void>.delayed(web);

  @override
  Future<void> clearTemporaryFiles() => Future<void>.delayed(files);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<Set<CleanupStep>?> signOutWithin(
    WidgetTester tester,
    FakeNative native,
    Duration wait,
  ) async {
    Set<CleanupStep>? failed;
    SessionCleaner(
      native: native,
      push: FakePush([]),
      lastSection: LastSectionStore(),
    ).signOut().then((value) => failed = value);
    await tester.pump(wait);
    await tester.pump(const Duration(seconds: 1));
    return failed;
  }

  testWidgets('웹 데이터 삭제가 늦게 끝나면 끝날 때까지 기다리고 실패로 보지 않는다', (
    tester,
  ) async {
    final native = _SlowNative(web: const Duration(seconds: 20));
    expect(
      await signOutWithin(tester, native, const Duration(seconds: 20)),
      isEmpty,
    );
  });

  testWidgets('웹 데이터 삭제가 제한 시간 안에 끝나지 않으면 실패로 알린다', (tester) async {
    final native = _SlowNative(web: const Duration(minutes: 5));
    expect(await signOutWithin(tester, native, SessionCleaner.webDataLimit), {
      CleanupStep.webData,
    });
    await tester.pump(const Duration(minutes: 5));
  });

  testWidgets('정리가 끝나야 미완료 표시를 지운다', (tester) async {
    expect(await SessionCleaner.isPending(), isFalse);
    final slow = _SlowNative(web: const Duration(seconds: 20));
    Set<CleanupStep>? failed;
    SessionCleaner(
      native: slow,
      push: FakePush([]),
      lastSection: LastSectionStore(),
    ).signOut().then((value) => failed = value);
    await tester.pump(const Duration(seconds: 5));
    expect(failed, isNull);
    expect(await SessionCleaner.isPending(), isTrue);
    await tester.pump(const Duration(seconds: 20));
    await tester.pump(const Duration(seconds: 1));
    expect(failed, isEmpty);
    expect(await SessionCleaner.isPending(), isFalse);

    final broken = FakeNative([])..failClear = true;
    expect(await signOutWithin(tester, broken, Duration.zero), {
      CleanupStep.webData,
    });
    expect(await SessionCleaner.isPending(), isTrue);
  });

  testWidgets('먼저 돌던 정리가 끝나도 그사이 새로 남긴 표시는 지우지 않는다', (tester) async {
    final slow = _SlowNative(files: const Duration(seconds: 5));
    final cleaner = SessionCleaner(
      native: slow,
      push: FakePush([]),
      lastSection: LastSectionStore(),
    );
    Set<CleanupStep>? failed;
    cleaner.switchAccount().then((value) => failed = value);
    await tester.pump(const Duration(seconds: 1));
    await SessionCleaner.markPending();
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(seconds: 1));
    expect(failed, isEmpty);
    expect(await SessionCleaner.isPending(), isTrue);
    final again = await signOutWithin(tester, FakeNative([]), Duration.zero);
    expect(again, isEmpty);
    expect(await SessionCleaner.isPending(), isFalse);
  });

  testWidgets('다른 단계의 제한 시간은 늘리지 않는다', (tester) async {
    final native = _SlowNative(files: const Duration(minutes: 5));
    expect(await signOutWithin(tester, native, SessionCleaner.stepLimit), {
      CleanupStep.files,
    });
    await tester.pump(const Duration(minutes: 5));
  });
}
