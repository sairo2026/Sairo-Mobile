import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sairo_mobile/core/api_error.dart';
import 'package:sairo_mobile/features/version/version_gate.dart';

import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_server.dart';

void main() {
  const android = (platform: 'ANDROID', number: 7);
  const url =
      'https://play.google.com/store/apps/details?id=agency.sairo.sairo_mobile';
  const required = {
    'status': 'UPDATE_REQUIRED',
    'minSupportedBuild': 8,
    'recommendedBuild': 9,
    'storeUrl': url,
    'message': serverMessageSentinel,
  };
  const endpoint = 'GET /api/public/app-version-policy';

  test('최소 빌드와 권장 빌드의 경계, 상태 불일치를 구분한다', () {
    expect(VersionPolicy.read(android, required).support, Support.required);
    expect(
      VersionPolicy.read(android, {
        ...required,
        'minSupportedBuild': 7,
        'status': 'UPDATE_RECOMMENDED',
      }).support,
      Support.recommended,
    );
    expect(
      VersionPolicy.read(android, {
        ...required,
        'minSupportedBuild': 0,
        'recommendedBuild': 7,
        'status': 'SUPPORTED',
      }).support,
      Support.current,
    );
    for (final bad in [
      {'status': 'SUPPORTED'},
      {'minSupportedBuild': -1},
      {'recommendedBuild': 1000000000},
      {'recommendedBuild': 1},
      {'minSupportedBuild': '8'},
    ]) {
      expect(
        () => VersionPolicy.read(android, {...required, ...bad}),
        throwsA(isA<ApiError>()),
      );
    }
  });

  test('다른 앱과 외부 사이트로 이동하지 않는다', () {
    expect(VersionPolicy.read(android, required).store.toString(), url);
    for (final raw in [
      null,
      '$url.debug',
      '$url&next=invalid',
      'https://example.invalid',
      'javascript:alert(1)',
    ]) {
      expect(
        VersionPolicy.read(android, {...required, 'storeUrl': raw}).store,
        isNull,
      );
    }
    expect(
      VersionPolicy.read((platform: 'IOS', number: 7), required).store,
      isNull,
    );
  });

  late FakeSairoServer server;
  Future<void> start(WidgetTester tester) async {
    final client = clientFor(server);
    addTearDown(client.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: VersionGate(
          client: client,
          readBuild: () async => android,
          openStore: (uri) async => false,
          child: const Text('로그인 시작'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(server.requests.single.queryParameters, {
      'platform': 'ANDROID',
      'build': 7,
    });
    expect(find.text(serverMessageSentinel), findsNothing);
  }

  setUp(() {
    server = FakeSairoServer();
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('재실행 중 조회 실패 시 같은 서버와 플랫폼에서 확인한 최소 빌드를 유지한다', (tester) async {
    SharedPreferences.setMockInitialValues({
      'minSupportedBuild.$baseUrl.ANDROID': 8,
    });
    server.overrides[endpoint] = (_) =>
        jsonBody(503, errorBody('SERVICE_UNAVAILABLE'));
    await start(tester);
    expect(find.text('로그인 시작'), findsNothing);
    expect(find.text('버전 다시 확인'), findsOneWidget);
  });

  testWidgets('다른 서버나 플랫폼에서 저장한 최솟값은 적용하지 않는다', (tester) async {
    SharedPreferences.setMockInitialValues({
      'minSupportedBuild.$baseUrl.IOS': 8,
      'minSupportedBuild.https://other.invalid.ANDROID': 9,
    });
    server.overrides[endpoint] = (_) => jsonBody(404, errorBody('NOT_FOUND'));
    await start(tester);
    expect(find.text('로그인 시작'), findsOneWidget);
  });

  testWidgets('필수 업데이트 뒤 스토어 또는 재조회 실패로 잠금이 풀리지 않는다', (tester) async {
    server.overrides[endpoint] = (_) => jsonBody(200, required);
    await start(tester);
    expect(find.text('로그인 시작'), findsNothing);
    expect(find.text('나중에 하기'), findsNothing);
    await tester.tap(find.text('스토어 열기'));
    await tester.pumpAndSettle();
    expect(find.textContaining('스토어를 열 수 없습니다'), findsOneWidget);
    server.overrides[endpoint] = (_) =>
        jsonBody(503, errorBody('SERVICE_UNAVAILABLE'));
    await tester.tap(find.text('버전 다시 확인'));
    await tester.pumpAndSettle();
    expect(find.textContaining('버전을 다시 확인하지 못했습니다'), findsOneWidget);
    expect(find.text('로그인 시작'), findsNothing);
    server.overrides[endpoint] = (_) => jsonBody(200, {
      'status': 'SUPPORTED',
      'minSupportedBuild': 0,
      'recommendedBuild': 0,
    });
    await tester.tap(find.text('버전 다시 확인'));
    await tester.pumpAndSettle();
    expect(find.text('로그인 시작'), findsOneWidget);
  });

  testWidgets('권장 업데이트는 미룰 수 있다', (tester) async {
    server.overrides[endpoint] = (_) => jsonBody(200, {
      ...required,
      'minSupportedBuild': 7,
      'status': 'UPDATE_RECOMMENDED',
    });
    await start(tester);
    await tester.tap(find.text('나중에 하기'));
    await tester.pumpAndSettle();
    expect(find.text('로그인 시작'), findsOneWidget);
  });

  testWidgets('정책이 제공되지 않은 기존 서버에서는 로그인으로 진행한다', (tester) async {
    server.overrides[endpoint] = (_) => jsonBody(404, errorBody('NOT_FOUND'));
    await start(tester);
    expect(find.text('로그인 시작'), findsOneWidget);
  });
}
