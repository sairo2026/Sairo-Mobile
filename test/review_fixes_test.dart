import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sairo_mobile/app/app.dart';
import 'package:sairo_mobile/core/api_client.dart';
import 'package:sairo_mobile/core/api_error.dart';
import 'package:sairo_mobile/core/error_messages.dart';
import 'package:sairo_mobile/features/auth/auth_controller.dart';
import 'package:sairo_mobile/features/auth/auth_repository.dart';
import 'package:sairo_mobile/features/auth/session_info.dart';
import 'package:sairo_mobile/features/shell/home_screen.dart';

import 'support/fake_server.dart';

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
}

Future<void> submit(WidgetTester tester) async {
  await tester.enterText(find.byKey(const Key('login-email')), 'hana@example.com');
  await tester.enterText(find.byKey(const Key('login-password')), 'correct-pw');
  await tester.tap(find.byKey(const Key('login-submit')));
  await settle(tester);
}

void main() {
  late FakeSairoServer server;
  late ApiClient client;

  setUp(() {
    server = FakeSairoServer();
    client = clientFor(server);
  });

  group('네이티브 설정', () {
    test('Android 릴리스 빌드가 쓰는 main 매니페스트에 INTERNET 권한이 있다', () {
      final manifest =
          File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
      expect(
        manifest,
        contains('<uses-permission android:name="android.permission.INTERNET"/>'),
      );
    });

    test('iOS는 ATS 기본값(https만)을 유지한다', () {
      final plist = File('ios/Runner/Info.plist').readAsStringSync();
      expect(plist, isNot(contains('NSAppTransportSecurity')));
      expect(plist, isNot(contains('NSAllowsArbitraryLoads')));
    });
  });

  group('서버 주소는 https만(개발 중 같은 기기 호스트의 http만 예외)', () {
    test('판정 표', () {
      const releaseOk = ['https://api.example.com', 'https://localhost:8443'];
      for (final url in releaseOk) {
        expect(isAllowedBaseUrl(url, release: true), isTrue, reason: url);
        expect(isAllowedBaseUrl(url, release: false), isTrue, reason: url);
      }
      const devOnly = [
        'http://localhost:8080',
        'http://127.0.0.1:8080',
        'http://10.0.2.2:8080',
      ];
      for (final url in devOnly) {
        expect(isAllowedBaseUrl(url, release: false), isTrue, reason: url);
        expect(isAllowedBaseUrl(url, release: true), isFalse, reason: url);
      }
      const never = [
        '',
        'api.example.com',
        '//api.example.com',
        'http://api.example.com',
        'http://192.168.0.5:8080',
        'http://localhost.evil.example',
        'ftp://localhost',
        'https://',
      ];
      for (final url in never) {
        expect(isAllowedBaseUrl(url, release: false), isFalse, reason: url);
        expect(isAllowedBaseUrl(url, release: true), isFalse, reason: url);
      }
    });

    test('허용되지 않는 주소면 클라이언트를 만들 때 거절한다(요청이 나가지 않는다)', () {
      final adapter = FakeSairoServer();
      Dio dioFor(String url) =>
          Dio(BaseOptions(baseUrl: url))..httpClientAdapter = adapter;
      expect(
        () => ApiClient(baseUrl: 'http://api.example.com', release: false),
        throwsArgumentError,
      );
      expect(
        () => ApiClient(
          baseUrl: 'http://localhost:8080',
          dio: dioFor('http://localhost:8080'),
          release: true,
        ),
        throwsArgumentError,
      );
      expect(
        () => ApiClient(
          baseUrl: 'http://x',
          dio: dioFor('http://evil.example'),
          release: false,
        ),
        throwsArgumentError,
      );
      expect(adapter.requests, isEmpty);
      expect(
        ApiClient(
          baseUrl: 'http://10.0.2.2:8080',
          dio: dioFor('http://10.0.2.2:8080'),
          release: false,
        ),
        isA<ApiClient>(),
      );
    });

    testWidgets('주소가 없거나 https가 아닌 빌드는 로그인 화면 없이 안내만 보인다', (tester) async {
      await tester.pumpWidget(const SairoApp());
      expect(find.byKey(const Key('login-submit')), findsNothing);
      expect(find.textContaining('안전하지 않은 주소'), findsOneWidget);
    });
  });

  group('XSRF 쿠키를 못 받으면 비밀번호를 보내지 않는다', () {
    void noCookies(FakeSairoServer server) {
      for (final path in ['/api/terms', '/api/auth/context', '/api/me']) {
        server.overrides['GET $path'] =
            (_) => jsonBody(401, errorBody('UNAUTHENTICATED'));
      }
    }

    test('저장소 계층: 로그인 POST가 나가지 않는다', () async {
      noCookies(server);
      await expectLater(
        AuthRepository(client).login('a@b.co', 'secret-pw'),
        throwsA(isA<ApiError>().having((e) => e.isNetworkError, 'network', true)),
      );
      expect(server.where('POST', '/api/auth/login'), isEmpty);
    });

    testWidgets('화면: 연결 오류 문구를 보이고 POST는 0건', (tester) async {
      noCookies(server);
      await tester.pumpWidget(SairoApp(client: client));
      await settle(tester);
      await submit(tester);

      expect(find.text(connectionErrorCopy), findsOneWidget);
      expect(server.where('POST', '/api/auth/login'), isEmpty);
    });
  });

  group('비밀번호 자동완성', () {
    testWidgets('입력 칸이 사라져도 운영체제에 저장을 요청하지 않는다(cancel)', (tester) async {
      await tester.pumpWidget(SairoApp(client: client));
      await settle(tester);

      final group = tester.widget<AutofillGroup>(find.byType(AutofillGroup));
      expect(group.onDisposeAction, AutofillContextAction.cancel);
      final password =
          tester.widget<TextField>(find.byKey(const Key('login-password')));
      expect(password.autofillHints, [AutofillHints.password]);
      expect(password.obscureText, isTrue);
    });
  });

  group('로그아웃 경합', () {
    Future<AuthController> startControlled(Completer<void> gate) async {
      for (final path in ['/api/auth/context', '/api/me']) {
        server.overrides['GET $path'] = (_) async {
          await gate.future;
          return path == '/api/me'
              ? jsonBody(200, {'userId': 7, 'displayName': '김하나'})
              : jsonBody(200, server.context);
        };
      }
      return AuthController(AuthRepository(client), client);
    }

    test('로그아웃 중 늦게 온 세션 성공 응답은 로그인 상태로 되돌리지 못한다', () async {
      final gate = Completer<void>();
      final controller = await startControlled(gate);
      final restoring = controller.restore();
      await Future<void>.delayed(Duration.zero);

      await controller.signOut();
      expect(controller.status, AuthStatus.signedOut);
      gate.complete();
      await restoring;

      expect(controller.status, AuthStatus.signedOut);
      expect(controller.session, isNull);
      controller.dispose();
    });

    test('로그아웃 중 늦게 온 세션 실패 응답도 상태를 바꾸지 못한다', () async {
      final gate = Completer<void>();
      final controller = await startControlled(gate);
      server.overrides['GET /api/me'] = (_) async {
        await gate.future;
        return jsonBody(500, errorBody('INTERNAL_ERROR'));
      };
      final restoring = controller.restore();
      await Future<void>.delayed(Duration.zero);

      await controller.signOut();
      gate.complete();
      await restoring;

      expect(controller.status, AuthStatus.signedOut);
      expect(controller.loadError, isNull);
      controller.dispose();
    });

    test('로그아웃이 진행되는 동안 다시 시도·세션 재조회는 요청을 만들지 않는다', () async {
      server.overrides['GET /api/auth/context'] = (o) => throw DioException(
            requestOptions: o,
            type: DioExceptionType.connectionError,
          );
      final controller = AuthController(AuthRepository(client), client);
      await controller.restore();
      expect(controller.status, AuthStatus.loadFailed);

      final logoutGate = Completer<ResponseBody>();
      server.overrides['POST /api/auth/logout'] = (_) => logoutGate.future;
      final before = server.where('GET', '/api/auth/context').length;
      final loggingOut = controller.signOut();
      await Future<void>.delayed(Duration.zero);
      await controller.retryLoad();
      await controller.restore();
      expect(server.where('GET', '/api/auth/context').length, before);
      expect(controller.status, AuthStatus.loadFailed);

      logoutGate.complete(ResponseBody.fromString('', 204));
      await loggingOut;
      expect(controller.status, AuthStatus.signedOut);
      controller.dispose();
    });

    testWidgets('로그아웃 중에는 다시 시도 버튼이 보이지 않는다', (tester) async {
      server.overrides['GET /api/auth/context'] = (o) => throw DioException(
            requestOptions: o,
            type: DioExceptionType.connectionError,
          );
      await tester.pumpWidget(SairoApp(client: client));
      await settle(tester);
      expect(find.text('다시 시도'), findsOneWidget);

      final logoutGate = Completer<ResponseBody>();
      server.overrides['POST /api/auth/logout'] = (_) => logoutGate.future;
      await tester.tap(find.text('로그아웃'));
      await settle(tester);
      expect(find.text('다시 시도'), findsNothing);

      logoutGate.complete(ResponseBody.fromString('', 204));
      await settle(tester);
      expect(find.byKey(const Key('login-submit')), findsOneWidget);
    });

    testWidgets('직접 로그아웃하면 로그인 폼의 이메일·비밀번호가 비어 있다', (tester) async {
      await tester.pumpWidget(SairoApp(client: client));
      await settle(tester);
      await submit(tester);
      await tester.tap(find.byKey(const Key('logout')));
      await settle(tester);

      TextEditingController field(String key) =>
          tester.widget<TextField>(find.byKey(Key(key))).controller!;
      expect(field('login-email').text, isEmpty);
      expect(field('login-password').text, isEmpty);
    });
  });

  group('접근 상태 안내는 업무 기능이 웹에만 있다고 사실대로 말한다', () {
    SessionInfo session(AccessCondition? condition, String? group) => SessionInfo(
          userId: 1,
          displayName: '김하나',
          accessCondition: condition,
          roleGroup: group,
        );

    test('모든 상태·역할에서 웹 이용 안내가 붙고 앱 제공 약속은 없다', () {
      for (final condition in [...AccessCondition.values, null]) {
        for (final group in ['OWNER', 'STAFF', null]) {
          final notice = AccessNotice.of(session(condition, group));
          final text = '${notice.title} ${notice.description}';
          expect(
            notice.description,
            endsWith('업무 기능은 사이로 웹(PC·모바일 브라우저)에서 이용할 수 있습니다.'),
            reason: '$condition $group',
          );
          expect(text, isNot(contains('업무 화면을 사용할 수 있')), reason: text);
          expect(text, isNot(contains('곧')), reason: text);
          expect(text, isNot(contains('예정')), reason: text);
        }
      }
    });

    testWidgets('업무 가능(ACTIVE) 계정의 홈에도 웹 이용 안내가 보인다', (tester) async {
      await tester.pumpWidget(SairoApp(client: client));
      await settle(tester);
      await submit(tester);

      expect(find.text('업무는 사이로 웹에서 이용해 주세요'), findsOneWidget);
      expect(find.textContaining(webOnlyNote), findsOneWidget);
    });
  });
}
