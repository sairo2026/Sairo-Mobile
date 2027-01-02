import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sairo_mobile/app/theme.dart';
import 'package:sairo_mobile/shell/download_assembler.dart';
import 'package:sairo_mobile/shell/external_opener.dart';
import 'package:sairo_mobile/shell/shell_controller.dart';
import 'package:sairo_mobile/shell/shell_engine.dart';
import 'package:sairo_mobile/shell/shell_native.dart';
import 'package:sairo_mobile/shell/shell_screen.dart';
import 'package:sairo_mobile/shell/url_policy.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 실제 네이티브 처리가 끝난 뒤에만 횟수를 기록한다. 실패는 그대로 전달한다.
class _ObservedNative extends MethodChannelShellNative {
  int detachments = 0;
  int websiteCleanups = 0;
  int fileCleanups = 0;

  /// 마지막 정리가 아직 진행 중인지, 끝났는지, 실패했는지. 시간이 모자란 것과 지우지 못한 것을 구분한다.
  String web = 'idle';
  String files = 'idle';

  @override
  Future<void> detach(int viewId) async {
    await super.detach(viewId);
    detachments++;
  }

  @override
  Future<void> clearWebData() async {
    web = 'running';
    try {
      await super.clearWebData();
    } on Object {
      web = 'failed';
      rethrow;
    }
    web = 'done';
    websiteCleanups++;
  }

  @override
  Future<void> clearTemporaryFiles() async {
    files = 'running';
    try {
      await super.clearTemporaryFiles();
    } on Object {
      files = 'failed';
      rethrow;
    }
    files = 'done';
    fileCleanups++;
  }
}

/// 실제 Android WebView·iOS WKWebView로 확인한다. 같은 기기 안의 시험 서버만 쓰고 사이로 서버에는 연결하지 않는다.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  final native = _ObservedNative();
  late TestSite site;
  late RecordingOpener opener;
  late List<({String name, List<int> bytes})> files;
  late GlobalKey<ShellScreenState> screen;

  setUp(() async {
    site = await TestSite.start();
    opener = RecordingOpener();
    files = [];
    screen = GlobalKey();
    await (await SharedPreferences.getInstance()).clear();
    await native.clearWebData();
  });
  tearDown(() => site.stop());

  ShellController controller() => screen.currentState!.controller;

  Future<void> until(
    WidgetTester tester,
    String what,
    FutureOr<bool> Function() check, {
    Duration limit = const Duration(seconds: 30),
  }) async {
    final deadline = DateTime.now().add(limit);
    while (DateTime.now().isBefore(deadline)) {
      await tester.pump(const Duration(milliseconds: 100));
      try {
        if (await check()) return;
      } on Exception {
        // 화면이 바뀌는 중에는 스크립트를 실행할 수 없다. 다시 확인한다.
      }
    }
    fail('시간 안에 확인하지 못했습니다: $what (failure=${controller().failure}, '
        'phase=${controller().phase}, web=${native.web}, files=${native.files}, '
        'requests=${site.requests})');
  }

  Future<bool> js(String script) async =>
      await controller().engine?.evaluateFlag(script).timeout(
        const Duration(seconds: 8),
      ) ??
      false;
  Future<void> run(String script) => controller()
      .engine!
      .evaluate(script)
      .timeout(const Duration(seconds: 15));
  Future<void> onPage(WidgetTester tester, String path) => until(
    tester,
    '$path 화면',
    () => js(
      'location.pathname === ${jsonEncode(path)} && '
      'document.readyState === "complete"',
    ),
  );

  Future<void> open(
    WidgetTester tester, {
    Uri? origin,
    UrlPolicy? policy,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildSairoTheme(),
        home: ShellScreen(
          key: screen,
          services: ShellServices(
            webOrigin: origin ?? site.origin,
            policy: policy,
            native: native,
            opener: opener,
            presentFile: (DownloadedFile file) async {
              files.add((
                name: file.name,
                bytes: await File(file.path).readAsBytes(),
              ));
            },
          ),
        ),
      ),
    );
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets('승인된 출처를 열고 웹이 앱 안임을 알 수 있다', (tester) async {
    await open(tester);
    await onPage(tester, '/home');
    expect(await js('window.__SAIRO_APP__.shell === 1'), isTrue);
    expect(
      await js(r'/ SairoApp\/[0-9.]+[^ ]* \((android|ios); shell\/1\)$/.test(navigator.userAgent)'),
      isTrue,
    );
    final platform = Platform.isIOS ? 'ios' : 'android';
    expect(site.agents.first, contains('SairoApp/'));
    expect(site.agents.first, endsWith('($platform; shell/1)'));
    // 문서 스크립트보다 먼저 실행돼야 로그아웃 신호를 놓치지 않는다.
    expect(await js('window.sawShellEarly === true'), isTrue);
    await close(tester);
  });

  testWidgets('같은 출처든 다른 출처든 프레임은 앱 기능을 쓸 수 없다', (tester) async {
    await open(tester);
    await onPage(tester, '/home');
    await controller().engine!.load(site.origin.replace(path: '/framed'));
    await onPage(tester, '/framed');
    await until(tester, '프레임 결과', () => js('window.reports.length === 2'));
    expect(await js('window.reports.every((r) => !r.shell && !r.app)'), isTrue);
    // 서로 다른 출처(같은 출처 하나, 격리된 출처 하나)에서 온 결과여야 한다.
    expect(
      await js('window.reports.filter((r) => r.origin === "null").length === 1'),
      isTrue,
    );
    final epoch = controller().epoch;
    await tester.pump(const Duration(seconds: 2));
    expect(controller().epoch, epoch, reason: '프레임이 보낸 로그아웃 신호가 처리됐다');
    expect(controller().phase, ShellPhase.ready);
    await close(tester);
  });

  testWidgets('다른 사이트와 전화 링크는 앱 밖으로 보내고 화면은 유지한다', (tester) async {
    await open(tester);
    await onPage(tester, '/home');
    await run('document.getElementById("external").click()');
    await until(
      tester,
      '외부 링크',
      () => opener.opened.contains('https://example.com/guide'),
    );
    await run('document.getElementById("tel").click()');
    await until(tester, '전화', () => opener.opened.contains('tel:0212345678'));
    await run('location.href = "javascript:void(document.title=\'x\')"');
    await run('location.href = "file:///etc/hosts"');
    await tester.pump(const Duration(seconds: 1));
    expect(await js('location.pathname === "/home"'), isTrue);
    expect(opener.opened, hasLength(2));
    await close(tester);
  });

  testWidgets('허용하지 않은 출처로 양식을 보내도 그 화면에 머물지 않는다', (tester) async {
    await open(tester);
    await onPage(tester, '/home');
    await run('document.getElementById("post").submit()');
    await until(
      tester,
      '차단',
      // iOS는 로드 전에 거절하고, Android POST는 로드 시작 시점에 판정할 수 있다.
      () =>
          controller().failure == LoadFailure.blocked ||
          find.text('보안 연결이 아닌 주소는 열 수 없습니다.').evaluate().isNotEmpty,
    );
    await tester.pump(const Duration(seconds: 1));
    expect(opener.opened, isEmpty);
    expect(await js('location.hostname === "127.0.0.1"'), isFalse);
    await close(tester);
  });

  testWidgets('하위 프레임에서 카드 앱을 실행하지 않고 원래 화면을 유지한다', (tester) async {
    await open(tester);
    await onPage(tester, '/home');
    await controller().engine!.load(site.origin.replace(path: '/app-frame'));
    await onPage(tester, '/app-frame');
    await until(
      tester,
      '프레임의 이동 시도',
      () => js('window.attempted === true'),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(opener.opened, isEmpty);
    expect(
      await js(
        'document.querySelector("iframe").contentDocument.title === "card"',
      ),
      isTrue,
      reason: '프레임이 오류 화면으로 바뀌었다',
    );
    await close(tester);
  });

  testWidgets('결제 흐름의 다른 출처 화면에는 앱 통로가 없고 돌아오면 허용 목록으로 돌아간다', (
    tester,
  ) async {
    // 같은 기기의 서로 다른 세 포트에 독립 문서를 띄운다.
    final gateway = await TestSite.start();
    addTearDown(gateway.stop);
    final bank = await TestSite.start();
    addTearDown(bank.stop);
    final start = gateway.origin.toString();
    final issuer = bank.origin.toString();
    await open(
      tester,
      policy: _LocalCheckout(site.origin, gateway.origin, bank.origin),
    );
    await onPage(tester, '/home');
    await controller().engine!.load(site.origin.replace(path: '/billing/card'));
    await onPage(tester, '/billing/card');
    await run('location.href = ${jsonEncode(start)}');
    await until(
      tester,
      '결제창',
      () => js('location.origin === ${jsonEncode(gateway.origin.origin)}'),
    );
    expect(controller().paymentOpen, isTrue);
    await run('location.href = ${jsonEncode(issuer)}');
    await until(
      tester,
      '카드사 화면',
      () => js(
        'location.origin === ${jsonEncode(bank.origin.origin)} && '
        'document.readyState === "complete"',
      ),
    );
    expect(controller().externalHost, bank.origin.host);
    expect(find.text(bank.origin.host), findsOneWidget);
    expect(
      await js(
        '!window.__sairoShell && !window.__SAIRO_APP__ && '
        '!window.SairoShellNative',
      ),
      isTrue,
    );
    // iOS는 통로 이름이 모든 화면에 보인다. 보내도 출처가 달라 버려야 한다.
    final epoch = controller().epoch;
    await run(
      '(function(){var h=window.webkit&&webkit.messageHandlers&&'
      'webkit.messageHandlers.SairoShellNative;if(h)h.postMessage('
      'JSON.stringify({v:1,name:"session",args:{type:"signed-out"}}));})()',
    );
    await tester.pump(const Duration(seconds: 2));
    expect(controller().epoch, epoch);

    await tester.tap(find.text('사이로로 돌아가기'));
    await onPage(tester, '/billing/card');
    expect(controller().paymentOpen, isFalse);
    expect(opener.opened, isEmpty);
    await run('location.href = ${jsonEncode(issuer)}');
    await until(
      tester,
      '기본 브라우저',
      () => opener.opened.any((url) => Uri.parse(url).origin == bank.origin.origin),
    );
    expect(await js('location.pathname === "/billing/card"'), isTrue);
    await close(tester);
  });

  testWidgets('새 창 링크는 겹쳐 열고 닫으면 원래 화면이 남는다', (tester) async {
    await open(tester);
    await onPage(tester, '/home');
    await run('document.getElementById("name").value = "입력 중"');
    await run('document.getElementById("blank").click()');
    await until(
      tester,
      '새 창',
      () =>
          find.byTooltip('닫기').evaluate().isNotEmpty &&
          site.requests.contains('/terms'),
    );
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.byTooltip('닫기'));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byTooltip('닫기'), findsNothing);
    expect(
      await js('document.getElementById("name").value === "입력 중"'),
      isTrue,
    );
    await close(tester);
  });

  testWidgets('웹이 만든 파일과 서버 파일을 원본 그대로 받는다', (tester) async {
    await open(tester);
    await onPage(tester, '/home');
    await run('saveBlob()');
    await until(tester, 'blob 파일', () => files.length == 1);
    expect(files[0].name, '고객 목록.csv');
    expect(utf8.decode(files[0].bytes), '이름,전화\n홍길동,010\n');

    await run('document.getElementById("file").click()');
    await until(tester, '첨부 응답', () => files.length == 2);
    expect(files[1].name, '정산.xlsx');
    expect(files[1].bytes, TestSite.fileBytes);
    expect(await js('location.pathname === "/home"'), isTrue);
    expect(controller().failure, isNull);

    await run('document.getElementById("big").click()');
    await until(
      tester,
      '큰 파일',
      () => files.length == 3,
      limit: const Duration(seconds: 60),
    );
    expect(files[2].bytes.length, TestSite.bigSize);
    final data = files[2].bytes;
    for (var i = 0; i < data.length; i++) {
      if (data[i] != i % 251) fail('다운로드 내용 불일치 위치 $i');
    }
    await close(tester);
  });

  testWidgets('뒤로 가기는 대화상자를 먼저 닫고 방문 기록을 따른다', (tester) async {
    await open(tester);
    await onPage(tester, '/home');
    await run('document.getElementById("next").click()');
    await onPage(tester, '/tasks');
    await run('openDialog()');
    expect(await controller().goBack(), isTrue);
    expect(await js('!document.querySelector("[role=dialog]")'), isTrue);
    expect(await js('location.pathname === "/tasks"'), isTrue);
    expect(await controller().goBack(), isTrue);
    await onPage(tester, '/home');
    await close(tester);
  });

  testWidgets('로그인은 앱 화면을 다시 만들어도 유지되고 로그아웃하면 모두 지워진다', (
    tester,
  ) async {
    await open(tester);
    await onPage(tester, '/home');
    await run('signIn()');
    await until(tester, '로그인', () => js('document.title === "signed-in"'));
    await close(tester);

    screen = GlobalKey();
    await open(tester);
    await onPage(tester, '/home');
    expect(site.lastCookie, contains('session=member-a'));
    expect(await js('localStorage.getItem("draft") === "a"'), isTrue);

    final epoch = controller().epoch;
    final detachments = native.detachments;
    final websiteCleanups = native.websiteCleanups;
    final fileCleanups = native.fileCleanups;
    await run('signOut()');
    await until(
      tester,
      '로그아웃 알림 수신',
      () => controller().phase != ShellPhase.ready || controller().epoch != epoch,
    );
    await until(tester, '이전 화면 폐기', () => controller().epoch != epoch);
    await until(tester, '앱 통로 해제', () => native.detachments > detachments);
    await until(
      tester,
      '웹 데이터 정리',
      () => native.websiteCleanups > websiteCleanups,
      limit: const Duration(seconds: 45),
    );
    await until(tester, '임시 파일 정리', () => native.fileCleanups > fileCleanups);
    expect(controller().phase, isNot(ShellPhase.cleanupFailed));
    await until(tester, '새 엔진 생성 시작', () => controller().epoch >= epoch + 2);
    await until(tester, '새 엔진 초기화', () => controller().phase == ShellPhase.ready);
    expect(controller().engine, isNotNull);
    expect(controller().failure, isNull);
    await onPage(tester, '/login');
    expect(site.lastCookie, isNot(contains('session=')));
    expect(await js('localStorage.length === 0'), isTrue);
    expect(await js('sessionStorage.length === 0'), isTrue);
    expect(await controller().engine!.canGoBack(), isFalse);
    await close(tester);
  });

  testWidgets('채널이 없는 문서에서 직접 알린 회원 로그아웃도 기기 자료를 정리한다', (
    tester,
  ) async {
    await open(tester);
    await onPage(tester, '/home');
    await run('signIn()');
    await until(tester, '로그인', () => js('document.title === "signed-in"'));
    final previous = controller().epoch;
    final web = native.websiteCleanups;
    final files = native.fileCleanups;
    await run(
      'window.BroadcastChannel = undefined;'
      'window.__sairoShell.sessionChanged("signed-in");'
      'window.__sairoShell.sessionChanged("signed-in");',
    );
    await tester.pump(const Duration(milliseconds: 500));
    expect(controller().epoch, previous);
    expect(native.fileCleanups, files);
    expect(await js('typeof window.BroadcastChannel === "undefined"'), isTrue);

    await run(
      'window.__sairoShell.sessionChanged("signed-out");'
      'location.assign("/login");',
    );
    await until(
      tester,
      '회원 정리 후 재시작',
      () =>
          controller().epoch >= previous + 2 &&
          controller().phase == ShellPhase.ready,
      limit: const Duration(seconds: 60),
    );
    await onPage(tester, '/login');
    expect(native.websiteCleanups, web + 1);
    // Starting the replacement can also clean any interrupted file operation.
    expect(native.fileCleanups, greaterThan(files));
    expect(site.lastCookie, isNot(contains('session=')));
    expect(await js('localStorage.length === 0'), isTrue);
    expect(await js('sessionStorage.length === 0'), isTrue);
    expect(await controller().engine!.canGoBack(), isFalse);
    await close(tester);
  });

  testWidgets('회원 만료 안내와 복귀 정보를 지우지 않고 재인증 후 메뉴를 복원한다', (
    tester,
  ) async {
    await open(tester);
    await onPage(tester, '/home');
    await run('signIn()');
    await until(tester, '최초 로그인', () => js('document.title === "signed-in"'));
    await run('window.__sairoShell.sessionChanged("signed-in")');
    await tester.pump(const Duration(milliseconds: 300));
    final previous = controller().epoch;
    final files = native.fileCleanups;
    final web = native.websiteCleanups;
    await run(
      'sessionStorage.setItem("return", "/tasks");'
      'document.title = "expired";'
      'window.__sairoShell.sessionExpired();',
    );
    await until(tester, '임시 파일 정리', () => native.fileCleanups > files);
    expect(controller().canUseFiles, isFalse);
    expect(controller().epoch, previous);
    expect(await js('document.title === "expired"'), isTrue);
    await run('location.assign("/login")');
    await onPage(tester, '/login');
    expect(await js('sessionStorage.getItem("return") === "/tasks"'), isTrue);
    await run('signIn()');
    await until(tester, '재인증', () => js('document.title === "signed-in"'));
    await run(
      'window.__sairoShell.sessionConfirmed();'
      'window.__sairoShell.sessionConfirmed();'
      'location.assign(sessionStorage.getItem("return"));',
    );
    await until(
      tester,
      '교체된 화면',
      () => controller().epoch >= previous + 2 && controller().canUseFiles,
    );
    await onPage(tester, '/tasks');
    await run('window.__sairoShell.sessionConfirmed()');
    await tester.pump(const Duration(milliseconds: 300));
    expect(controller().epoch, previous + 2);
    expect(site.lastCookie, contains('session=member-a'));
    expect(native.websiteCleanups, web);
    expect(await controller().engine!.canGoBack(), isFalse);
    await close(tester);
  });

  testWidgets('서버 오류와 연결 끊김을 안내하고 다시 시도하면 복구한다', (tester) async {
    await open(tester);
    await onPage(tester, '/home');
    await run('signIn()');
    await until(tester, '로그인', () => js('document.title === "signed-in"'));
    site.broken = true;
    await controller().engine!.load(site.origin.replace(path: '/tasks'));
    await until(
      tester,
      '서버 오류 안내',
      () => controller().failure == LoadFailure.server,
    );
    expect(find.text('서버가 응답하지 못했습니다'), findsOneWidget);
    site.broken = false;
    final requestsBeforeRetry = site.requests.length;
    await tester.tap(find.text('다시 시도'));
    // 오류 응답을 받은 화면도 주소가 /tasks다. 다시 보낸 요청이 나간 뒤에 화면을 확인한다.
    await until(
      tester,
      '서버 오류 뒤 다시 보낸 요청',
      () => site.requests.skip(requestsBeforeRetry).contains('/tasks'),
    );
    await onPage(tester, '/tasks');
    expect(site.requests.skip(requestsBeforeRetry), contains('/tasks'));
    expect(site.lastCookie, contains('session=member-a'));
    expect(controller().failure, isNull);

    await site.pause();
    await run('location.href = "/home"');
    await until(
      tester,
      '연결 실패 안내',
      () => controller().failure == LoadFailure.offline,
    );
    await tester.pump();
    expect(find.text('연결하지 못했습니다'), findsOneWidget);
    await site.resume();
    final requestsBeforeResume = site.requests.length;
    await tester.tap(find.text('다시 시도'));
    await until(
      tester,
      '연결 복구 뒤 다시 보낸 요청',
      () => site.requests.skip(requestsBeforeResume).contains('/home'),
    );
    await onPage(tester, '/home');
    expect(site.requests.skip(requestsBeforeResume), contains('/home'));
    expect(site.requests.where((path) => path == '/api/sign-in'), hasLength(1));
    expect(site.lastCookie, contains('session=member-a'));
    expect(await js('localStorage.getItem("draft") === "a"'), isTrue);
    expect(controller().failure, isNull);
    await close(tester);
  });

  testWidgets('인증서를 확인할 수 없는 서버는 열지 않는다', (tester) async {
    // CI가 실행기 안에서 한 번만 쓰는 신뢰되지 않은 인증서를 준비한다.
    await open(tester, origin: Uri.parse('https://localhost:9443'));
    await until(
      tester,
      '인증서 안내',
      () => controller().failure != null,
      limit: const Duration(seconds: 60),
    );
    expect(controller().failure, LoadFailure.insecure);
    await tester.pump();
    expect(find.text('안전한 연결을 확인하지 못했습니다'), findsOneWidget);
    await close(tester);
  });
}

// 실서비스 없이 다른 출처로 넘어갔다 돌아오는 경계만 검사한다.
// 제품 정책을 바꾸지 않고 이 시험이 바인딩한 두 포트만 허용한다.
class _LocalCheckout extends UrlPolicy {
  _LocalCheckout(Uri web, this.gateway, this.issuer) : super(webOrigin: web);

  final Uri gateway;
  final Uri issuer;

  @override
  bool isPaymentWindow(Uri uri) =>
      uri.isScheme('http') && uri.hasAuthority && uri.origin == gateway.origin;

  @override
  NavVerdict decide(
    String raw, {
    bool isMainFrame = true,
    bool paymentOpen = false,
  }) {
    final uri = Uri.tryParse(raw);
    if (isMainFrame && uri != null && uri.isScheme('http') && uri.hasAuthority) {
      if (isPaymentWindow(uri)) return NavVerdict.inApp;
      if (uri.origin == issuer.origin) {
        return paymentOpen ? NavVerdict.inApp : NavVerdict.external;
      }
    }
    return super.decide(raw, isMainFrame: isMainFrame, paymentOpen: paymentOpen);
  }
}

class RecordingOpener implements ExternalOpener {
  final opened = <String>[];

  @override
  Future<bool> open(String url) async {
    opened.add(url);
    return true;
  }
}

/// 기기 안에서만 여는 시험 서버.
class TestSite {
  TestSite._(this._server) : port = _server.port {
    _listen();
  }

  static const bigSize = 5 * 1024 * 1024 + 7;
  static final fileBytes = List.generate(5000, (index) => index % 251);

  final int port;
  HttpServer _server;
  bool broken = false;
  String lastCookie = '';
  final requests = <String>[];
  final agents = <String>[];

  Uri get origin => Uri.parse('http://localhost:$port');

  static Future<TestSite> start() async =>
      TestSite._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));

  Future<void> stop() => _server.close(force: true);
  Future<void> pause() => _server.close(force: true);
  Future<void> resume() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
    _listen();
  }

  void _listen() => _server.listen(_answer);

  Future<void> _answer(HttpRequest request) async {
    final response = request.response;
    final path = request.uri.path;
    requests.add(path);
    agents.add(request.headers.value('user-agent') ?? '');
    response.headers.set('cache-control', 'no-store');
    if (path != '/favicon.ico') {
      lastCookie = request.headers.value('cookie') ?? '';
    }
    if (broken) {
      response.statusCode = 503;
      response.write('unavailable');
      await response.close();
      return;
    }
    switch (path) {
      case '/api/sign-in':
        response.headers.add(
          'set-cookie',
          'session=member-a; Path=/; HttpOnly; SameSite=Lax; Max-Age=86400',
        );
        response.write('ok');
      case '/api/sign-out':
        // 서버가 쿠키를 지우지 못한 경우에도 앱이 지워야 한다.
        response.write('ok');
      case '/api/file':
        response.headers
          ..contentType = ContentType('application', 'octet-stream')
          ..set(
            'content-disposition',
            "attachment; filename=\"x.xlsx\"; filename*=UTF-8''${Uri.encodeComponent('정산.xlsx')}",
          );
        response.add(fileBytes);
      case '/api/big':
        response.headers
          ..contentType = ContentType('application', 'pdf')
          ..set('content-disposition', 'attachment; filename="big.pdf"');
        final payload = Uint8List(bigSize);
        for (var i = 0; i < payload.length; i++) {
          payload[i] = i % 251;
        }
        response.add(payload);
      case '/card-frame':
        response.headers.contentType = ContentType.html;
        response.write(
          '<!doctype html><title>card</title><script>'
          'setTimeout(()=>{parent.attempted=true;'
          'location.href="supertoss://pay?x=1"},300)</script>',
        );
      case '/app-frame':
        response.headers.contentType = ContentType.html;
        response.write(
          '<!doctype html><title>app</title>'
          '<iframe src="/card-frame"></iframe>',
        );
      case '/frame':
        response.headers.contentType = ContentType.html;
        response.write(_frame);
      case '/framed':
        response.headers.contentType = ContentType.html;
        response.write(
          '<!doctype html><title>framed</title><script>'
          'window.reports=[];addEventListener("message",e=>{'
          'window.reports.push(Object.assign({origin:e.origin},e.data))})</script>'
          '<iframe src="/frame"></iframe>'
          '<iframe sandbox="allow-scripts" '
          'srcdoc="${const HtmlEscape().convert(_frame)}"></iframe>',
        );
      default:
        response.headers.contentType = ContentType.html;
        response.write(_page(path));
    }
    await response.close();
  }

  static const _frame = '''
<!doctype html><script>
var target = window.SairoShellNative ||
  (window.webkit && webkit.messageHandlers && webkit.messageHandlers.SairoShellNative);
try {
  if (target) target.postMessage(JSON.stringify({v:1,name:'session',args:{type:'signed-out'}}));
} catch (e) {}
parent.postMessage({ shell: !!window.__sairoShell, app: !!window.__SAIRO_APP__ }, '*');
</script>''';

  String _page(String path) =>
      '''
<!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width">
<title>$path</title>
<script>
  const app = window.__SAIRO_APP__;
  window.sawShellEarly = !!window.__sairoShell && !!app && Object.isFrozen(app)
    && app.shell === 1 && navigator.userAgent.endsWith(
      'SairoApp/' + app.version + ' (' + app.platform + '; shell/1)');
</script>
<h1>$path</h1>
<input id="name">
<a id="external" href="https://example.com/guide">external</a>
<a id="tel" href="tel:0212345678">tel</a>
<a id="blank" href="/terms" target="_blank" rel="noopener">terms</a>
<a id="next" href="/tasks">tasks</a>
<a id="file" href="/api/file">file</a>
<a id="big" href="/api/big">big</a>
<form id="post" method="post" action="http://127.0.0.1:$port/evil"></form>
<script>
function saveBlob() {
  var url = URL.createObjectURL(new Blob(['이름,전화\\n홍길동,010\\n'], { type: 'text/csv' }));
  var a = document.createElement('a');
  a.href = url; a.download = '고객 목록.csv';
  document.body.appendChild(a); a.click(); a.remove();
  URL.revokeObjectURL(url);
}
function openDialog() {
  var d = document.createElement('div');
  d.setAttribute('role', 'dialog'); d.textContent = 'dialog';
  document.body.appendChild(d);
  document.addEventListener('keydown', function close(e) {
    if (e.key !== 'Escape') return;
    e.preventDefault(); d.remove(); document.removeEventListener('keydown', close);
  });
}
function signIn() {
  fetch('/api/sign-in', { method: 'POST' }).then(function () {
    localStorage.setItem('draft', 'a');
    sessionStorage.setItem('draft', 'a');
    document.title = 'signed-in';
  });
}
function signOut() {
  fetch('/api/sign-out', { method: 'POST' }).then(function () {
    var channel = new BroadcastChannel('sairo-session');
    channel.postMessage({ type: 'signed-out', scope: 'member' });
    channel.close();
    location.assign('/login');
  });
}
</script>''';
}
