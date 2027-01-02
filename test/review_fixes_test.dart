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
import 'support/shell_helpers.dart';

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
        expect(
          isAllowedBaseUrl(url, release: false, debug: false),
          isFalse,
          reason: 'profile $url',
        );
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
        () => ApiClient(
          baseUrl: 'https://api.example.com',
          dio: dioFor('http://127.0.0.1:8080'),
          release: false,
          debug: false,
        ),
        throwsArgumentError,
      );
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
      await tapLogout(tester);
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

    test('어느 상태·역할에서도 앱 제공 약속이나 사실과 다른 안내가 없다', () {
      for (final condition in [...AccessCondition.values, null]) {
        for (final group in ['OWNER', 'STAFF', null]) {
          final notice = AccessNotice.of(session(condition, group));
          final text = '${notice.title} ${notice.description}';
          expect(text, isNot(contains('업무 화면을 사용할 수 있')), reason: text);
          expect(text, isNot(contains('곧')), reason: text);
          expect(text, isNot(contains('예정')), reason: text);
        }
      }
    });

    // 상태 × 역할별 기대 문구. 웹 이용 안내(webNote)는 웹에서 실제로 할 일이 있는 상태에만 붙는다.
    // 접근이 끝난 상태(REMOVED, RETURN_EXPIRED)와 웹에서도 기다리는 것 외에 할 일이 없는 직원 대기
    // 상태에는 붙지 않는다.
    final rows = <({
      AccessCondition? condition,
      String? group,
      String title,
      String? web,
      String? extra,
      String? reason,
      String? removal,
    })>[
      // ACTIVE는 역할을 알 수 있으면 홈이 이 안내 대신 업무 요약을 보인다(아래 '홈' 시험). 이 안내는 역할을
      // 확인하지 못한 경우에만 쓰이며, 웹에서 할 수 있는 일을 약속하지 않는다.
      for (final g in ['OWNER', 'STAFF', null])
        (
          condition: AccessCondition.active,
          group: g,
          title: '계정의 역할을 확인하지 못했습니다',
          web: null,
          extra: null,
          reason: null,
          removal: null,
        ),
      for (final g in ['OWNER', 'STAFF', null])
        (
          condition: AccessCondition.preVerification,
          group: g,
          title: '사무소 설정이 필요합니다',
          web: '대표의 사무소 등록은 사이로 웹(PC·모바일 브라우저)에서 신청해 주세요.',
          extra: null,
          reason: null,
          removal: null,
        ),
      // 서버는 소속 전 상태에서 roleGroup을 null로 내린다(실제 신청자). 다른 값이 와도 같은 안내다.
      for (final g in [null, 'OWNER', 'STAFF'])
        (
          condition: AccessCondition.officeUnderReview,
          group: g,
          title: '사무소 인증을 심사하고 있습니다',
          web: '사무소 심사 상태 확인과 보완 서류 제출은 사이로 웹(PC·모바일 브라우저)에서 할 수 있습니다.',
          extra: '심사 중에는 업무 데이터를 사용할 수 없습니다.',
          reason: null,
          removal: null,
        ),
      (
        condition: AccessCondition.verifiedUnpaid,
        group: 'OWNER',
        title: '사무소 이용 시작이 필요합니다',
        web: '이용 시작은 사이로 웹(PC·모바일 브라우저)의 구독·결제에서 할 수 있습니다.',
        extra: null,
        reason: null,
        removal: null,
      ),
      for (final g in ['STAFF', null])
        (
          condition: AccessCondition.verifiedUnpaid,
          group: g,
          title: '대표의 이용 시작을 기다리고 있습니다',
          web: null,
          extra: null,
          reason: null,
          removal: null,
        ),
      (
        condition: AccessCondition.paymentOverdue,
        group: 'OWNER',
        title: '결제가 지연되어 읽기만 가능합니다',
        web: '기존 내용 조회와 결제는 사이로 웹(PC·모바일 브라우저)에서 할 수 있습니다.',
        extra: null,
        reason: null,
        removal: null,
      ),
      for (final g in ['STAFF', null])
        (
          condition: AccessCondition.paymentOverdue,
          group: g,
          title: '결제가 지연되어 읽기만 가능합니다',
          web: '기존 내용 조회는 사이로 웹(PC·모바일 브라우저)에서 할 수 있습니다.',
          extra: null,
          reason: null,
          removal: null,
        ),
      (
        condition: AccessCondition.authRevoked,
        group: 'OWNER',
        title: '사무소 인증이 회수되어 접근이 제한되었습니다',
        web: '인증 소명과 구독·결제는 사이로 웹(PC·모바일 브라우저)에서 할 수 있습니다.',
        extra: null,
        reason: 'REVOKED',
        removal: null,
      ),
      (
        condition: AccessCondition.authRevoked,
        group: 'OWNER',
        title: '재인증이 중단되어 접근이 제한되었습니다',
        web: '인증 소명과 구독·결제는 사이로 웹(PC·모바일 브라우저)에서 할 수 있습니다.',
        extra: null,
        reason: 'REVERIFICATION_SUSPENDED',
        removal: null,
      ),
      for (final g in ['STAFF', null])
        (
          condition: AccessCondition.authRevoked,
          group: g,
          title: '사무소 인증이 회수되어 접근이 제한되었습니다',
          web: null,
          extra: '대표가 인증을 정리할 때까지 사무소 데이터를 볼 수 없습니다.',
          reason: 'REVOKED',
          removal: null,
        ),
      for (final g in ['OWNER', 'STAFF', null])
        for (final r in {
          'RESIGNED': '사무소에서 나가셨습니다',
          'REMOVED': '사무소에서 내보내졌습니다',
          'SUSPENDED': '사무소 접근이 정지되었습니다',
        }.entries)
          (
            condition: AccessCondition.removed,
            group: g,
            title: r.value,
            web: null,
            extra: '이전 사무소 데이터는 더 이상 볼 수 없습니다.',
            reason: null,
            removal: r.key,
          ),
      for (final g in ['OWNER', 'STAFF', null])
        (
          condition: AccessCondition.returnExpired,
          group: g,
          title: '데이터 반환 기간이 끝났습니다',
          web: null,
          extra: '사무소 업무 데이터에는 더 이상 접근할 수 없습니다.',
          reason: null,
          removal: null,
        ),
      (
        condition: null,
        group: null,
        title: '계정 상태를 확인했습니다',
        web: null,
        extra: '이 앱에서 아직 표시하지 못하는 상태입니다.',
        reason: null,
        removal: null,
      ),
    ];

    for (final row in rows) {
      test('${row.condition?.wire ?? '알 수 없는 상태'} / ${row.group ?? '역할 없음'}'
          '${row.reason != null ? ' / ${row.reason}' : ''}'
          '${row.removal != null ? ' / ${row.removal}' : ''}', () {
        final notice = AccessNotice.of(
          SessionInfo(
            userId: 1,
            displayName: '김하나',
            accessCondition: row.condition,
            roleGroup: row.group,
            restrictionReason: row.reason,
            removalReason: row.removal,
          ),
        );
        expect(notice.title, row.title);
        expect(notice.webNote, row.web);
        if (row.web == null) {
          expect(notice.description, isNot(contains('사이로 웹')));
        } else {
          expect(notice.description, endsWith(row.web!));
        }
        if (row.extra != null) {
          expect(notice.description, contains(row.extra!));
        }
        // 구독이 끝난 반환 기간 안내와 섞이지 않는다.
        expect(notice.title, isNot(contains('반환 기간입니다')));
      });
    }

    test('PAYMENT_OVERDUE는 returnPeriodEndsAt이 있어야 반환 기간 안내가 된다(KST 날짜)', () {
      // 2027-01-25 15:30 UTC = 2027-01-26 00:30 KST
      final ends = DateTime.utc(2027, 1, 25, 15, 30);
      for (final g in ['OWNER', 'STAFF', null]) {
        final notice = AccessNotice.of(
          SessionInfo(
            userId: 1,
            displayName: '김하나',
            accessCondition: AccessCondition.paymentOverdue,
            roleGroup: g,
            returnPeriodEndsAt: ends,
          ),
        );
        expect(notice.title, '구독이 종료되어 데이터 반환 기간입니다');
        expect(notice.description, contains('2027년 1월 26일 00:30까지'));
        expect(notice.description, isNot(contains('1월 26일까지')));
        expect(notice.description, isNot(contains('결제가 지연')));
        expect(notice.description, isNot(contains('결제는')));
        expect(
          notice.description,
          endsWith('조회와 허용된 내보내기는 사이로 웹(PC·모바일 브라우저)에서 할 수 있습니다.'),
        );
      }
    });

    test('날짜와 시각을 UTC가 아니라 KST 기준으로 쓴다', () {
      expect(formatKstDateTime(DateTime.utc(2027, 1, 25, 14, 59, 59)), '2027년 1월 25일 23:59');
      expect(formatKstDateTime(DateTime.utc(2027, 1, 25, 15)), '2027년 1월 26일 00:00');
      expect(formatKstDateTime(DateTime.utc(2027, 1, 25, 15, 30)), '2027년 1월 26일 00:30');
      expect(formatKstDateTime(DateTime.utc(2026, 12, 31, 15, 5)), '2027년 1월 1일 00:05');
      expect(formatKstDateTime(DateTime.utc(2027, 1, 26, 3, 7)), '2027년 1월 26일 12:07');
    });

    test('returnPeriodEndsAt이 비어 있지 않은 이상한 값이면 미납으로 떨어뜨리지 않고 계약 오류다', () {
      const me = {'userId': 1, 'displayName': '김하나'};
      final bad = <String, Object?>{
        '빈 문자열': '',
        '공백': ' ',
        '숫자': 1798245000,
        '불린 true': true,
        '불린 false': false,
        '객체': {'at': '2027-01-26T09:30:00+09:00'},
        '목록': ['2027-01-26T09:30:00+09:00'],
        '해석 불가 문자열': 'not-a-date',
        '날짜만': '2027-01-26',
        '시간대 없는 시각': '2027-01-26T09:30:00',
        '2월 30일': '2027-02-30T00:30:00+09:00',
        '2월 29일(평년)': '2027-02-29T00:30:00+09:00',
        '2월 29일(100의 배수 평년)': '2100-02-29T00:30:00Z',
        '4월 31일': '2027-04-31T00:30:00+09:00',
        '13월': '2027-13-01T00:30:00+09:00',
        '0월': '2027-00-10T00:30:00+09:00',
        '0일': '2027-01-00T00:30:00+09:00',
        '32일': '2027-01-32T00:30:00+09:00',
        '24시': '2027-01-26T24:00:00+09:00',
        '25시': '2027-01-26T25:00:00+09:00',
        '60분': '2027-01-26T00:60:00+09:00',
        '60초(윤초)': '2027-01-26T00:30:60+09:00',
        '오프셋 시 범위 밖': '2027-01-26T00:30:00+24:00',
        '오프셋 분 범위 밖': '2027-01-26T00:30:00+09:60',
        '소수 초 뒤 무효 날짜': '2027-02-30T00:30:00.123+09:00',
        '자릿수 부족': '2027-1-26T00:30:00+09:00',
      };
      for (final entry in bad.entries) {
        expect(
          () => SessionInfo.fromResponses({
            'reconsentRequired': false, 'accessCondition': 'PAYMENT_OVERDUE',
            'returnPeriodEndsAt': entry.value,
          }, me),
          throwsA(isA<ApiError>().having((e) => e.isContractError, 'contract', true)),
          reason: entry.key,
        );
      }
    });

    test('존재하는 날짜·시각은(윤년 2월 29일 포함) 그대로 통과하고 보정되지 않는다', () {
      const me = {'userId': 1, 'displayName': '김하나'};
      final good = <String, DateTime>{
        '2028-02-29T00:30:00+09:00': DateTime.utc(2028, 2, 28, 15, 30),
        '2000-02-29T00:30:00Z': DateTime.utc(2000, 2, 29, 0, 30),
        '2027-02-28T23:59:59+09:00': DateTime.utc(2027, 2, 28, 14, 59, 59),
        '2027-12-31T23:59:59Z': DateTime.utc(2027, 12, 31, 23, 59, 59),
        '2027-04-30T00:30:00.123456+09:00': DateTime.utc(2027, 4, 29, 15, 30, 0, 123, 456),
        '2027-01-26T09:30:00+0900': DateTime.utc(2027, 1, 26, 0, 30),
        '2027-01-26T09:30:00+09': DateTime.utc(2027, 1, 26, 0, 30),
        '2027-01-25T15:30:00z': DateTime.utc(2027, 1, 25, 15, 30),
      };
      for (final entry in good.entries) {
        final info = SessionInfo.fromResponses({
          'reconsentRequired': false, 'accessCondition': 'PAYMENT_OVERDUE',
          'returnPeriodEndsAt': entry.key,
        }, me);
        expect(info.returnPeriodEndsAt, entry.value, reason: entry.key);
      }
      final leap = SessionInfo.fromResponses({
        'reconsentRequired': false, 'accessCondition': 'PAYMENT_OVERDUE',
        'returnPeriodEndsAt': '2028-02-29T00:30:00+09:00',
      }, me);
      expect(formatKstDateTime(leap.returnPeriodEndsAt!), '2028년 2월 29일 00:30');
    });

    test('returnPeriodEndsAt 키가 없거나 null일 때만 반환 기간이 아니다', () {
      const me = {'userId': 1, 'displayName': '김하나'};
      for (final context in [
        {'reconsentRequired': false, 'accessCondition': 'PAYMENT_OVERDUE'},
        {'reconsentRequired': false, 'accessCondition': 'PAYMENT_OVERDUE', 'returnPeriodEndsAt': null},
      ]) {
        final info = SessionInfo.fromResponses(context, me);
        expect(info.returnPeriodEndsAt, isNull);
        expect(AccessNotice.of(info).title, '결제가 지연되어 읽기만 가능합니다');
      }
      expect(
        SessionInfo.fromResponses({
          'reconsentRequired': false, 'accessCondition': 'PAYMENT_OVERDUE',
          'returnPeriodEndsAt': '2027-01-25T15:30:00Z',
        }, me).returnPeriodEndsAt,
        DateTime.utc(2027, 1, 25, 15, 30),
      );
    });

    // BE 판정(AccessContextService)이 실제로 내려주는 상태 × roleGroup 조합.
    // 소속이 없는 상태(PRE_VERIFICATION, OFFICE_UNDER_REVIEW, REMOVED)는 role이 없어 roleGroup이 null이고,
    // 승인된 소속이 있는 상태는 OWNER 또는 STAFF다(null이 오지 않는다).
    test('서버가 실제로 내리는 상태·roleGroup 조합을 서버 응답 모양 그대로 읽어 안내한다', () {
      const me = {'userId': 1, 'displayName': '김하나'};
      Map<String, Object?> ctx(String condition, String? group, {Map<String, Object?> more = const {}}) => {
            'reconsentRequired': false, 'accessCondition': condition,
            'officeId': group == null ? null : 3,
            'officeName': group == null ? null : '가나다 공인중개사사무소',
            'role': group == null ? null : (group == 'OWNER' ? 'OWNER' : 'AGENT'),
            'roleGroup': group,
            ...more,
          };
      final cases = <(Map<String, Object?>, String, bool)>[
        (ctx('PRE_VERIFICATION', null), '사무소 설정이 필요합니다', true),
        (ctx('OFFICE_UNDER_REVIEW', null), '사무소 인증을 심사하고 있습니다', true),
        (ctx('REMOVED', null, more: {'removalReason': 'RESIGNED'}), '사무소에서 나가셨습니다', false),
        for (final g in ['OWNER', 'STAFF']) ...[
          (ctx('PAYMENT_OVERDUE', g), '결제가 지연되어 읽기만 가능합니다', true),
          (
            ctx('PAYMENT_OVERDUE', g, more: {'returnPeriodEndsAt': '2027-01-26T00:30:00+09:00'}),
            '구독이 종료되어 데이터 반환 기간입니다',
            true,
          ),
          (ctx('RETURN_EXPIRED', g), '데이터 반환 기간이 끝났습니다', false),
          (
            ctx('AUTH_REVOKED', g, more: {'restrictionReason': 'REVOKED'}),
            '사무소 인증이 회수되어 접근이 제한되었습니다',
            g == 'OWNER',
          ),
        ],
        (ctx('VERIFIED_UNPAID', 'OWNER'), '사무소 이용 시작이 필요합니다', true),
        (ctx('VERIFIED_UNPAID', 'STAFF'), '대표의 이용 시작을 기다리고 있습니다', false),
      ];
      for (final (context, title, hasWebNote) in cases) {
        final notice = AccessNotice.of(SessionInfo.fromResponses(context, me));
        expect(notice.title, title, reason: '$context');
        expect(notice.webNote != null, hasWebNote, reason: '$context');
      }
    });

    test('세션 응답의 returnPeriodEndsAt·사유 필드를 읽는다', () {
      const me = {'userId': 1, 'displayName': '김하나'};
      final withEnd = SessionInfo.fromResponses({
        'reconsentRequired': false, 'accessCondition': 'PAYMENT_OVERDUE',
        'roleGroup': 'OWNER',
        'returnPeriodEndsAt': '2027-01-26T09:30:00+09:00',
      }, me);
      expect(withEnd.returnPeriodEndsAt, DateTime.utc(2027, 1, 26, 0, 30));
      expect(formatKstDateTime(withEnd.returnPeriodEndsAt!), '2027년 1월 26일 09:30');

      final without = SessionInfo.fromResponses({
        'reconsentRequired': false, 'accessCondition': 'PAYMENT_OVERDUE',
        'returnPeriodEndsAt': null,
        'restrictionReason': 'REVOKED',
        'removalReason': 'RESIGNED',
      }, me);
      expect(without.returnPeriodEndsAt, isNull);
      expect(without.restrictionReason, 'REVOKED');
      expect(without.removalReason, 'RESIGNED');

    });

    testWidgets('로그인 뒤 홈: 구독 종료 후 반환 기간 계정은 미납이 아니라 반환 기간으로 안내한다', (tester) async {
      server.context = {
        'reconsentRequired': false, 'accessCondition': 'PAYMENT_OVERDUE',
        'officeName': '가나다 공인중개사사무소',
        'roleGroup': 'OWNER',
        'returnPeriodEndsAt': '2027-01-26T09:30:00+09:00',
      };
      await tester.pumpWidget(SairoApp(client: client));
      await settle(tester);
      await submit(tester);

      expect(find.text('구독이 종료되어 데이터 반환 기간입니다'), findsOneWidget);
      expect(find.textContaining('2027년 1월 26일 09:30까지'), findsOneWidget);
      expect(find.text('결제가 지연되어 읽기만 가능합니다'), findsNothing);
    });

    testWidgets('로그인 뒤 홈: 반환 기간이 아닌 PAYMENT_OVERDUE는 미납 안내다', (tester) async {
      server.context = {
        'reconsentRequired': false, 'accessCondition': 'PAYMENT_OVERDUE',
        'officeName': '가나다 공인중개사사무소',
        'roleGroup': 'STAFF',
      };
      await tester.pumpWidget(SairoApp(client: client));
      await settle(tester);
      await submit(tester);

      expect(find.text('결제가 지연되어 읽기만 가능합니다'), findsOneWidget);
      expect(find.textContaining('데이터 반환 기간'), findsNothing);
    });

    testWidgets('업무 가능(ACTIVE) 계정의 홈은 웹 전용 안내 대신 오늘 요약을 보인다', (tester) async {
      await tester.pumpWidget(SairoApp(client: client));
      await settle(tester);
      await submit(tester);

      expect(find.text('업무는 사이로 웹에서 이용해 주세요'), findsNothing);
      expect(find.textContaining('아직 업무 화면이 없습니다'), findsNothing);
      expect(find.text('오늘 방문 일정 0건'), findsOneWidget);
      expect(find.text('오늘까지 마감인 미완료 업무 0건'), findsOneWidget);
    });

    testWidgets('ACTIVE여도 역할을 알 수 없으면 업무 화면을 열지 않고 사실대로 안내한다', (tester) async {
      server.context = {
        'reconsentRequired': false, 'accessCondition': 'ACTIVE',
        'officeId': 3,
        'officeName': '가나다 공인중개사사무소',
        'role': 'SOMETHING_NEW',
        'roleGroup': 'STAFF',
      };
      await tester.pumpWidget(SairoApp(client: client));
      await settle(tester);
      await submit(tester);

      expect(find.text('계정의 역할을 확인하지 못했습니다'), findsOneWidget);
      expect(find.text('매물'), findsNothing);
      expect(server.where('GET', '/api/home'), isEmpty);
    });
  });
}
