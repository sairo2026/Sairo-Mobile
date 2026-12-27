import 'dart:async';
import 'dart:io' show Cookie;

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sairo_mobile/app/app.dart';
import 'package:sairo_mobile/app/theme.dart';
import 'package:sairo_mobile/core/api_client.dart';
import 'package:sairo_mobile/core/error_messages.dart';
import 'package:sairo_mobile/features/auth/login_screen.dart';

import 'support/fake_server.dart';
import 'support/shell_helpers.dart';

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
}

Future<void> pumpApp(WidgetTester tester, ApiClient client) async {
  await tester.pumpWidget(SairoApp(client: client));
  await settle(tester);
}

Future<void> submit(
  WidgetTester tester, {
  String email = '  hana@example.com ',
  String password = 'correct-pw',
}) async {
  await tester.enterText(find.byKey(const Key('login-email')), email);
  await tester.enterText(find.byKey(const Key('login-password')), password);
  await tester.tap(find.byKey(const Key('login-submit')));
  await settle(tester);
}

String screenText(WidgetTester tester) => [
      for (final w in tester.widgetList<Text>(find.byType(Text)))
        w.data ?? w.textSpan?.toPlainText() ?? '',
      for (final w in tester.widgetList<SelectableText>(
        find.byType(SelectableText),
      ))
        w.data ?? '',
    ].join('\n');

void expectNoTechnicalText(WidgetTester tester) {
  final text = screenText(tester);
  expect(text, isNot(contains(serverMessageSentinel)));
  expect(
    text,
    isNot(matches(RegExp(r'Failed|Network|Exception|ERROR|Dio|\b[45]\d\d\b'))),
  );
}

void main() {
  late FakeSairoServer server;
  late ApiClient client;

  setUp(() {
    server = FakeSairoServer();
    client = clientFor(server);
  });

  testWidgets('세션이 없으면 로그인 화면을 보이고 비밀번호는 기본으로 가려진다', (tester) async {
    await pumpApp(tester, client);
    expect(find.text('사이로'), findsOneWidget);
    expect(find.text('이메일 주소'), findsOneWidget);
    expect(find.text('로그인하기'), findsOneWidget);
    TextField password() =>
        tester.widget<TextField>(find.byKey(const Key('login-password')));
    expect(password().obscureText, isTrue);
    await tester.tap(find.byKey(const Key('login-password-toggle')));
    await tester.pump();
    expect(password().obscureText, isFalse);
    expect(find.byTooltip('비밀번호 숨기기'), findsOneWidget);
  });

  testWidgets('로그인 성공: 시작 때 받은 XSRF 쿠키를 쓰고 이메일은 공백만 지워 보내며 홈에 세션 정보를 보인다',
      (tester) async {
    await pumpApp(tester, client);
    await submit(tester);

    final login = server.where('POST', '/api/auth/login').single;
    expect(login.headers['X-XSRF-TOKEN'], 'xsrf-1');
    expect(login.data, {'email': 'hana@example.com', 'password': 'correct-pw'});
    expect(find.text('김하나님, 안녕하세요.'), findsOneWidget);
    expect(find.text('가나다 공인중개사사무소'), findsOneWidget);
    expect(find.text('대표'), findsOneWidget);
    expect(find.text('로그인하기'), findsNothing);
  });

  testWidgets('시작 응답에 XSRF 쿠키가 없으면 로그인 전에 공개 조회로 먼저 받는다', (tester) async {
    for (final path in ['/api/auth/context', '/api/me']) {
      server.overrides['GET $path'] =
          (_) => jsonBody(401, errorBody('UNAUTHENTICATED'));
    }
    await pumpApp(tester, client);
    server.overrides.clear();
    await submit(tester);

    expect(server.where('GET', '/api/terms'), hasLength(1));
    expect(
      server.where('POST', '/api/auth/login').single.headers['X-XSRF-TOKEN'],
      'xsrf-1',
    );
    expect(find.text('김하나님, 안녕하세요.'), findsOneWidget);
  });

  testWidgets('로그아웃은 로그인 뒤 새 XSRF 값을 쓰고 이 기기의 쿠키를 지운다', (tester) async {
    await pumpApp(tester, client);
    await submit(tester);
    await tapLogout(tester);
    await settle(tester);

    final logout = server.where('POST', '/api/auth/logout').single;
    expect(logout.headers['X-XSRF-TOKEN'], 'xsrf-2');
    expect(find.text('로그인하기'), findsOneWidget);
    expect(find.text('김하나님, 안녕하세요.'), findsNothing);
    expect(
      await client.cookieJar.loadForRequest(Uri.parse(baseUrl)),
      isEmpty,
    );
    expect(find.byKey(const Key('login-notice')), findsNothing);
  });

  testWidgets('서버에 연결하지 못해도 로그아웃은 이 기기에서 처리하고 그 사실을 알린다', (tester) async {
    await pumpApp(tester, client);
    await submit(tester);
    server.overrides['POST /api/auth/logout'] = (o) => throw DioException(
          requestOptions: o,
          type: DioExceptionType.connectionError,
        );
    await tapLogout(tester);
    await settle(tester);

    expect(find.text(loggedOutLocallyOnlyCopy), findsOneWidget);
    expect(find.text('로그인하기'), findsOneWidget);
    expect(
      await client.cookieJar.loadForRequest(Uri.parse(baseUrl)),
      isEmpty,
    );
  });

  testWidgets('쿠키 저장소에 세션이 남아 있으면 로그인 없이 홈으로 복원한다', (tester) async {
    server.signedIn = true;
    await client.cookieJar.saveFromResponse(Uri.parse(baseUrl), [
      Cookie('SESSION', 'sess-1')
        ..path = '/'
        ..secure = true,
    ]);
    await pumpApp(tester, client);

    expect(find.text('김하나님, 안녕하세요.'), findsOneWidget);
    expect(server.where('POST', '/api/auth/login'), isEmpty);
  });

  testWidgets('세션 확인 중 연결에 실패하면 다시 시도 화면을 보이고 재시도하면 복원한다', (tester) async {
    server.signedIn = true;
    await client.cookieJar.saveFromResponse(Uri.parse(baseUrl), [
      Cookie('SESSION', 'sess-1')
        ..path = '/'
        ..secure = true,
    ]);
    server.overrides['GET /api/auth/context'] = (o) => throw DioException(
          requestOptions: o,
          type: DioExceptionType.connectionError,
        );
    await pumpApp(tester, client);

    expect(find.text('연결하지 못했습니다'), findsOneWidget);
    expect(find.text(connectionErrorCopy), findsOneWidget);
    expectNoTechnicalText(tester);
    server.overrides.clear();
    await tester.tap(find.text('다시 시도'));
    await settle(tester);
    expect(find.text('김하나님, 안녕하세요.'), findsOneWidget);
  });

  testWidgets('로그인 뒤 계정 정보 응답이 계약과 다르면 로그인된 척하지 않고 오류를 보인다', (tester) async {
    await pumpApp(tester, client);
    server.overrides['GET /api/me'] =
        (_) => jsonBody(200, '<html>not json</html>');
    await submit(tester);

    expect(find.text('서버가 응답하지 못했습니다'), findsOneWidget);
    expect(find.text(contractErrorCopy), findsOneWidget);
    expect(find.textContaining('님, 안녕하세요'), findsNothing);
  });

  testWidgets('이메일·비밀번호가 비어 있으면 서버에 보내지 않고 입력 안내를 보인다', (tester) async {
    await pumpApp(tester, client);
    await tester.tap(find.byKey(const Key('login-submit')));
    await settle(tester);

    expect(find.text('이메일을 입력해 주세요.'), findsOneWidget);
    expect(find.text('비밀번호를 입력해 주세요.'), findsOneWidget);
    expect(server.where('POST', '/api/auth/login'), isEmpty);
  });

  testWidgets('로그인 요청 중에는 다시 보내지 않는다', (tester) async {
    await pumpApp(tester, client);
    final gate = Completer<ResponseBody>();
    server.overrides['POST /api/auth/login'] = (_) => gate.future;
    await tester.enterText(find.byKey(const Key('login-email')), 'a@b.co');
    await tester.enterText(find.byKey(const Key('login-password')), 'pw');
    await tester.tap(find.byKey(const Key('login-submit')));
    await settle(tester);
    await tester.tap(find.byKey(const Key('login-submit')), warnIfMissed: false);
    await settle(tester);
    expect(server.where('POST', '/api/auth/login'), hasLength(1));
    gate.complete(jsonBody(401, errorBody('INVALID_CREDENTIALS')));
    await settle(tester);
    expect(find.text('로그인하기'), findsOneWidget);
  });

  testWidgets('틀린 비밀번호는 남은 횟수를 보이고 세션 만료로 오해하지 않는다', (tester) async {
    await pumpApp(tester, client);
    await submit(tester, password: 'wrong');

    expect(find.text(loginMismatchLead), findsOneWidget);
    expect(find.textContaining('남은 시도 4회'), findsOneWidget);
    expect(find.text('오류 참조번호: $validTraceId'), findsOneWidget);
    expect(find.byKey(const Key('login-notice')), findsNothing);
    expectNoTechnicalText(tester);
  });

  group('실패 응답은 코드별 한국어 문구만 보인다', () {
    final cases = <String, ({
      FutureOr<ResponseBody> Function(RequestOptions) respond,
      String expected,
      bool reference,
    })>{
      '잠금(LOGIN_LOCKED)': (
        respond: (_) => jsonBody(
              429,
              errorBody('LOGIN_LOCKED', extra: {'retryAfterSeconds': 600}),
            ),
        expected: '로그인이 일시적으로 제한되었습니다. 10분 뒤에 다시 시도해 주세요.',
        reference: true,
      ),
      '잠금(대기 시간 없음)': (
        respond: (_) => jsonBody(429, errorBody('LOGIN_LOCKED')),
        expected: '로그인이 일시적으로 제한되었습니다. 15분 뒤에 다시 시도해 주세요.',
        reference: true,
      ),
      '요청 제한(RATE_LIMITED)': (
        respond: (_) => jsonBody(
              429,
              errorBody('RATE_LIMITED', extra: {'retryAfterSeconds': 30}),
            ),
        expected: '요청이 너무 많습니다. 30초 뒤에 다시 시도해 주세요.',
        reference: true,
      ),
      '403 FORBIDDEN(요청 확인 실패)': (
        respond: (_) => jsonBody(403, errorBody('FORBIDDEN')),
        expected: '로그인 요청을 확인하지 못했습니다. 잠시 뒤에 다시 시도해 주세요.',
        reference: true,
      ),
      '500': (
        respond: (_) => jsonBody(500, errorBody('INTERNAL_ERROR')),
        expected: serverErrorCopy,
        reference: true,
      ),
      '503': (
        respond: (_) => jsonBody(
              503,
              errorBody('SERVICE_UNAVAILABLE', extra: {'retryAfterSeconds': 10}),
            ),
        expected: '서비스가 일시적으로 응답하지 못하고 있습니다. 10초 뒤에 다시 시도해 주세요.',
        reference: true,
      ),
      '알 수 없는 코드': (
        respond: (_) => jsonBody(418, errorBody('SOMETHING_NEW')),
        expected: genericErrorCopy,
        reference: true,
      ),
      '형식이 다른 추적 번호는 숨긴다': (
        respond: (_) => jsonBody(
              500,
              errorBody('INTERNAL_ERROR', traceId: 'java.lang.NullPointerException'),
            ),
        expected: serverErrorCopy,
        reference: false,
      ),
      '깨진 오류 본문': (
        respond: (_) => jsonBody(502, '<html>Bad Gateway</html>'),
        expected: serverErrorCopy,
        reference: false,
      ),
      '연결 실패': (
        respond: (o) => throw DioException(
              requestOptions: o,
              type: DioExceptionType.connectionError,
            ),
        expected: connectionErrorCopy,
        reference: false,
      ),
      '시간 초과': (
        respond: (o) => throw DioException(
              requestOptions: o,
              type: DioExceptionType.receiveTimeout,
            ),
        expected: timeoutErrorCopy,
        reference: false,
      ),
    };

    for (final entry in cases.entries) {
      testWidgets(entry.key, (tester) async {
        await pumpApp(tester, client);
        server.overrides['POST /api/auth/login'] = entry.value.respond;
        await submit(tester);

        expect(find.text(entry.value.expected), findsOneWidget);
        expect(
          find.text('오류 참조번호: $validTraceId'),
          entry.value.reference ? findsOneWidget : findsNothing,
        );
        expect(find.textContaining('오류 참조번호'),
            entry.value.reference ? findsOneWidget : findsNothing);
        expect(find.text('로그인하기'), findsOneWidget);
        expectNoTechnicalText(tester);
      });
    }
  });

  testWidgets('세션 만료 시 로그인 화면으로 돌아가고 같은 사람이 다시 로그인하면 입력하던 내용이 이어진다',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildSairoTheme(),
        home: AuthGate(
          client: client,
          signedInBuilder: (context, session, controller) =>
              _DraftShell(name: session.displayName),
        ),
      ),
    );
    await settle(tester);
    await submit(tester);
    await tester.enterText(find.byKey(const Key('draft')), '작성 중인 메모');

    server.expireSession();
    unawaited(client.send('GET', '/api/customers').catchError((_) => Future.value(Response<dynamic>(requestOptions: RequestOptions()))));
    await settle(tester);

    expect(find.text(sessionExpiredNoticeCopy), findsOneWidget);
    expect(find.byKey(const Key('draft')), findsNothing);
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('login-email')))
          .controller!
          .text,
      'hana@example.com',
    );
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('login-password')))
          .controller!
          .text,
      isEmpty,
    );

    await tester.enterText(find.byKey(const Key('login-password')), 'correct-pw');
    await tester.tap(find.byKey(const Key('login-submit')));
    await settle(tester);

    expect(find.byKey(const Key('draft')), findsOneWidget);
    expect(find.text('작성 중인 메모'), findsOneWidget);
  });

  testWidgets('다른 사람이 다시 로그인하면 이전 사람의 화면 상태는 버린다', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildSairoTheme(),
        home: AuthGate(
          client: client,
          signedInBuilder: (context, session, controller) =>
              _DraftShell(name: session.displayName),
        ),
      ),
    );
    await settle(tester);
    await submit(tester);
    await tester.enterText(find.byKey(const Key('draft')), '작성 중인 메모');

    server.expireSession();
    unawaited(client.send('GET', '/api/customers').catchError((_) => Future.value(Response<dynamic>(requestOptions: RequestOptions()))));
    await settle(tester);
    server
      ..userId = 8
      ..displayName = '이두리';
    await tester.enterText(find.byKey(const Key('login-password')), 'correct-pw');
    await tester.tap(find.byKey(const Key('login-submit')));
    await settle(tester);

    expect(find.text('이두리'), findsOneWidget);
    expect(find.text('작성 중인 메모'), findsNothing);
  });

  testWidgets('접근 상태가 업무 가능이 아니면 상태 안내를 함께 보인다', (tester) async {
    server.context = {
      'reconsentRequired': false, 'accessCondition': 'OFFICE_UNDER_REVIEW',
      'officeName': null,
      'roleGroup': null,
    };
    await pumpApp(tester, client);
    await submit(tester);

    expect(find.text('사무소 인증을 심사하고 있습니다'), findsOneWidget);
    expect(find.text('소속 사무소가 없습니다'), findsOneWidget);
    expect(find.text('역할'), findsNothing);
  });

  testWidgets('큰 글씨와 키보드가 올라와도 로그인 버튼에 닿을 수 있고 넘치지 않는다', (tester) async {
    tester.view.physicalSize = const Size(360 * 3, 640 * 3);
    tester.view.devicePixelRatio = 3;
    tester.view.viewInsets = const FakeViewPadding(bottom: 300 * 3);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(() {
      tester.view.reset();
      tester.platformDispatcher.clearAllTestValues();
    });
    await pumpApp(tester, client);
    await tester.ensureVisible(find.byKey(const Key('login-submit')));
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(
      tester.getRect(find.byKey(const Key('login-submit'))).bottom,
      lessThanOrEqualTo(640 - 300),
    );
  });

  testWidgets('로그인 화면의 입력 칸과 버튼은 스크린 리더 이름을 가진다', (tester) async {
    final handle = tester.ensureSemantics();
    await pumpApp(tester, client);

    expect(find.bySemanticsLabel('이메일 주소'), findsOneWidget);
    expect(find.bySemanticsLabel('비밀번호'), findsOneWidget);
    expect(find.byTooltip('비밀번호 표시'), findsOneWidget);
    expect(find.bySemanticsLabel('로그인하기'), findsOneWidget);
    handle.dispose();
  });
}

class _DraftShell extends StatefulWidget {
  const _DraftShell({required this.name});

  final String name;

  @override
  State<_DraftShell> createState() => _DraftShellState();
}

class _DraftShellState extends State<_DraftShell> {
  final _draft = TextEditingController();

  @override
  void dispose() {
    _draft.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Column(
          children: [
            Text(widget.name),
            TextField(key: const Key('draft'), controller: _draft),
          ],
        ),
      );
}
