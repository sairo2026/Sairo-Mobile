import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sairo_mobile/app/theme.dart';
import 'package:sairo_mobile/shell/session_cleaner.dart';
import 'package:sairo_mobile/shell/shell_controller.dart';
import 'package:sairo_mobile/shell/shell_engine.dart';
import 'package:sairo_mobile/shell/shell_native.dart';
import 'package:sairo_mobile/shell/shell_screen.dart';
import 'package:sairo_mobile/shell/url_policy.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

class _NoUi extends Fake implements ShellUi {
  @override
  void showNotice(String message) {}
}

void main() {
  late ShellBench bench;
  late int exits;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    bench = ShellBench();
    exits = 0;
  });

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildSairoTheme(),
        home: ShellScreen(
          services: bench.services,
          exitApp: () async => exits++,
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  testWidgets('홈에서 시작하고 허용하지 않은 주소는 밖에서 연다', (tester) async {
    await open(tester);
    expect(bench.engine.loaded, ['$testOrigin/home']);
    final go = bench.engine.events.onNavigation;
    expect(await go('$testOrigin/customers', isMainFrame: true), isTrue);
    expect(await go('https://example.com/a', isMainFrame: true), isFalse);
    expect(await go('tel:0212345678', isMainFrame: true), isFalse);
    expect(await go('javascript:alert(1)', isMainFrame: true), isFalse);
    await tester.pump();
    expect(bench.opener.opened, ['https://example.com/a', 'tel:0212345678']);
  });

  testWidgets('앱 링크로 시작하면 그 화면을, 아니면 최근 메뉴를 연다', (tester) async {
    bench.native.initialLink = '$testOrigin/customers/3';
    await open(tester);
    expect(bench.engine.loaded, ['$testOrigin/customers/3']);
    bench.native.linkEvents
      ..add('https://evil.example/x')
      ..add('$testOrigin/tasks');
    bench.push.paths
      ..add('//evil.example')
      ..add('/notifications');
    await tester.pump();
    expect(bench.engine.loaded.skip(1), [
      '$testOrigin/tasks',
      '$testOrigin/notifications',
    ]);
  });

  testWidgets('다시 시작하면 30분 안에 보던 메뉴로 돌아가고 상세 번호는 남기지 않는다', (
    tester,
  ) async {
    await open(tester);
    bench.engine.arrive('/customers/123?q=name');
    await tester.pump();
    final saved = (await SharedPreferences.getInstance()).getString(
      'shell.lastSection',
    );
    expect(saved, startsWith('customers@'));
    await tester.pumpWidget(const SizedBox());
    await open(tester);
    expect(bench.engine.loaded, ['$testOrigin/customers']);
  });

  testWidgets('연결 실패를 안내하고 같은 화면을 다시 연다', (tester) async {
    await open(tester);
    const titles = {
      LoadFailure.offline: '연결하지 못했습니다',
      LoadFailure.timeout: '응답이 늦어지고 있습니다',
      LoadFailure.insecure: '안전한 연결을 확인하지 못했습니다',
      LoadFailure.server: '서버가 응답하지 못했습니다',
    };
    for (final MapEntry(key: failure, value: title) in titles.entries) {
      bench.engine.events.onFailure(failure, '$testOrigin/tasks');
      await tester.pump();
      expect(find.text(title), findsOneWidget);
      await tester.tap(find.text('다시 시도'));
      await tester.pump();
      expect(find.text(title), findsNothing);
      expect(bench.engine.loaded.last, '$testOrigin/tasks');
    }
  });

  testWidgets('물어보지 않고 도착한 허용되지 않은 주소는 비우고 홈으로 돌아간다', (tester) async {
    await open(tester);
    bench.engine.events.onPageStarted('https://evil.example/login');
    bench.engine.events.onPageStarted('about:blank');
    await tester.pump();
    expect(bench.engine.loaded.last, 'about:blank');
    expect(find.text('허용되지 않은 주소입니다'), findsOneWidget);
    await tester.tap(find.text('처음 화면으로'));
    await tester.pump();
    expect(bench.engine.loaded.last, '$testOrigin/home');
  });

  testWidgets('웹 화면이 꺼지면 한 번은 다시 열고 반복되면 안내한다', (tester) async {
    await open(tester);
    bench.engine.arrive('/tasks');
    final first = bench.engine;
    Future<void> crash() async {
      bench.engine.events.onFailure(LoadFailure.crashed, null);
      await tester.pump();
      await tester.pump();
    }

    await crash();
    expect(first.closed, isTrue);
    expect(bench.engines, hasLength(2));
    expect(bench.engine.loaded, ['$testOrigin/tasks']);
    expect(find.text('화면이 중단됐습니다'), findsNothing);
    await crash();
    expect(bench.engines, hasLength(2));
    expect(find.text('화면이 중단됐습니다'), findsOneWidget);
    await tester.tap(find.text('다시 시도'));
    await tester.pump();
    await tester.pump();
    expect(bench.engines, hasLength(3));
  });

  testWidgets('복구를 멈춘 안내에서는 나중에 누른 링크를 연다', (tester) async {
    await open(tester);
    bench.engine.arrive('/tasks');
    bench.engine.events.onFailure(LoadFailure.crashed, null);
    await tester.pump();
    await tester.pump();
    // 두 번째로 꺼진 화면을 닫는 사이에 첫 링크를 누른다.
    bench.engine.events.onFailure(LoadFailure.crashed, null);
    bench.native.linkEvents.add('$testOrigin/signup/verify-email');
    await tester.pump();
    await tester.pump();
    expect(find.text('화면이 중단됐습니다'), findsOneWidget);
    expect(bench.engines, hasLength(2));
    bench.native.linkEvents
      ..add('$testOrigin/login')
      ..add('$testOrigin/password/reset');
    await tester.pump();
    await tester.pump();
    expect(bench.engines, hasLength(3));
    expect(bench.engine.loaded, ['$testOrigin/password/reset']);
  });

  testWidgets('연결 실패 안내 중에 화면이 꺼져도 그사이 누른 링크를 연다', (tester) async {
    await open(tester);
    bench.engine.arrive('/tasks');
    bench.engine.events.onFailure(LoadFailure.offline, '$testOrigin/tasks');
    await tester.pump();
    bench.engine.events.onFailure(LoadFailure.crashed, null);
    bench.native.linkEvents.add('$testOrigin/signup/verify-email');
    await tester.pump();
    await tester.pump();
    expect(bench.engines, hasLength(2));
    expect(bench.engine.loaded, ['$testOrigin/signup/verify-email']);
  });

  group('결제 흐름', () {
    const toss = 'https://gateway.example/start';
    UrlPolicy simulated() => UrlPolicy(
      webOrigin: Uri.parse(testOrigin),
      testPaymentHosts: const {'gateway.example'},
    );
    setUp(() {
      bench = ShellBench(policy: simulated());
    });
    const issuer = 'https://pay.card.example.com/auth';

    Future<bool> go(String url, {bool main = true}) async =>
        bench.engine.events.onNavigation(url, isMainFrame: main);
    Future<void> startPayment(WidgetTester tester) async {
      await open(tester);
      bench.engine.arrive('/billing/card');
      expect(await go(toss), isTrue);
      bench.engine.events.onPageStarted(toss);
      await tester.pump();
    }

    testWidgets('결제창에서 넘어간 카드사 화면만 앱 안에서 잇고 돌아오면 끝낸다', (tester) async {
      await startPayment(tester);
      expect(await go(issuer), isTrue);
      bench.engine.events.onPageStarted(issuer);
      await tester.pump();
      expect(find.text('pay.card.example.com'), findsOneWidget);
      expect(await go('http://pay.card.example.com/'), isFalse);
      await tester.pump();
      expect(find.text('보안 연결이 아닌 주소는 열 수 없습니다.'), findsOneWidget);
      expect(bench.opener.opened, isEmpty);
      expect(await go('javascript:alert(1)'), isFalse);
      expect(await go('unknownapp://x'), isFalse);
      bench.engine.arrive('/billing/card/result?code=x');
      await tester.pump();
      expect(find.text('pay.card.example.com'), findsNothing);
      expect(await go(issuer), isFalse);
      expect(bench.opener.opened.last, issuer);
    });

    testWidgets('구독 화면에서 시작하지 않으면 결제 흐름으로 보지 않는다', (tester) async {
      await open(tester);
      bench.engine.arrive('/billing/card');
      expect(await go(issuer), isFalse);
      bench.engine.arrive('/customers');
      expect(await go(toss), isTrue);
      bench.engine.events.onPageStarted(toss);
      expect(await go(issuer), isFalse);
      bench.engine.arrive('/billing/card');
      // 하위 프레임이 결제창을 불러도 시작하지 않는다.
      expect(await go(toss, main: false), isTrue);
      expect(await go(issuer), isFalse);
    });

    testWidgets('카드사 화면이 보낸 메시지는 받지 않는다', (tester) async {
      await startPayment(tester);
      bench.engine.events.onPageStarted(issuer);
      final issuerOrigin = Uri.parse(issuer).origin;
      bench.engine
        ..post('session', {'type': 'signed-out'}, issuerOrigin)
        ..post('window.open', {'url': 'https://evil.example/'}, issuerOrigin);
      await tester.pump(const Duration(seconds: 2));
      expect(bench.engines, hasLength(1));
      expect(bench.log, isNot(contains('clearWebData')));
      expect(bench.opener.opened, isEmpty);
    });

    testWidgets('긴 주소는 소유자를 나타내는 끝부분을 보여 준다', (tester) async {
      await startPayment(tester);
      final host = 'tosspayments.com.${'a' * 60}.${'b' * 60}.evil.example';
      bench.engine.events.onPageStarted('https://$host/');
      await tester.pump();
      final text = tester.getRect(find.text(host));
      final leave = tester.getRect(find.text('사이로로 돌아가기'));
      expect(text.left, lessThan(0));
      expect(text.right, lessThanOrEqualTo(leave.left));
      expect(tester.takeException(), isNull);
    });

    testWidgets('사용자가 그만두면 구독 화면으로 돌아간다', (tester) async {
      await startPayment(tester);
      await tester.tap(find.text('사이로로 돌아가기'));
      await tester.pump();
      expect(bench.engine.loaded.last, '$testOrigin/billing/card');
    });

    testWidgets('제한 시간이 지나면 처음 허용 목록으로 돌아간다', (tester) async {
      var now = DateTime(2027);
      final controller = ShellController(
        policy: simulated(),
        createEngine: bench.services.createEngine,
        native: bench.native,
        opener: bench.opener,
        cleaner: SessionCleaner(
          native: bench.native,
          push: bench.push,
          lastSection: bench.services.lastSection,
        ),
        lastSection: bench.services.lastSection,
        push: bench.push,
        ui: _NoUi(),
        now: () => now,
      );
      await controller.start();
      bench.engine.arrive('/billing/card');
      await go(toss);
      bench.engine.events.onPageStarted(toss);
      now = now.add(ShellController.paymentLimit - const Duration(seconds: 1));
      expect(await go(issuer), isTrue);
      now = now.add(const Duration(seconds: 2));
      expect(await go(issuer), isFalse);
      bench.engine.events.onPageStarted(issuer);
      expect(controller.failure, LoadFailure.blocked);
      controller.dispose();
    });
  });

  testWidgets('보안 통로를 붙일 수 없는 기기에서는 웹을 열지 않는다', (tester) async {
    bench.createError = const UnsupportedWebView();
    await open(tester);
    expect(find.text('웹 구성 요소를 업데이트해 주세요'), findsOneWidget);
    bench.createError = null;
    await tester.tap(find.text('다시 시도'));
    await tester.pump();
    await tester.pump();
    expect(bench.engine.loaded, ['$testOrigin/home']);
  });

  testWidgets('웹 화면을 만들지 못한 안내에서 링크를 누르면 새로 만들고 또 실패하면 다시 안내한다', (
    tester,
  ) async {
    const notice = '웹 구성 요소를 업데이트해 주세요';
    Future<void> link() async {
      bench.native.linkEvents.add('$testOrigin/signup/verify-email');
      await tester.pump();
      await tester.pump();
    }

    bench.createError = const UnsupportedWebView();
    await open(tester);
    await link();
    expect(find.text(notice), findsOneWidget);
    expect(find.text('다시 시도'), findsOneWidget);
    bench.createError = null;
    await link();
    expect(find.text(notice), findsNothing);
    expect(bench.engines, hasLength(1));
    expect(bench.engine.loaded, ['$testOrigin/signup/verify-email']);
  });

  testWidgets('웹 화면을 다시 만드는 사이에 누른 링크는 다 만든 뒤에 연다', (tester) async {
    await open(tester);
    bench.engine.arrive('/tasks');
    final hold = bench.holdEngine = Completer<void>();
    bench.engine.events.onFailure(LoadFailure.crashed, null);
    await tester.pump();
    await tester.pump();
    bench.native.linkEvents.add('$testOrigin/signup/verify-email');
    await tester.pump();
    bench.holdEngine = null;
    hold.complete();
    await tester.pump();
    await tester.pump();
    expect(bench.engines, hasLength(2));
    expect(bench.engine.loaded, ['$testOrigin/signup/verify-email']);
  });

  testWidgets('뒤로 가기는 대화상자, 방문 기록, 종료 순서로 처리한다', (tester) async {
    await open(tester);
    final engine = bench.engine..arrive('/tasks');
    await tester.pump();
    engine
      ..dialogOpen = true
      ..hasHistory = true;
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(bench.log, isNot(contains('back')));
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(bench.log, contains('back'));
    engine.hasHistory = false;
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.text('한 번 더 누르면 앱이 닫힙니다.'), findsOneWidget);
    expect(exits, 0);
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(exits, 1);
    await tester.pumpAndSettle();
  });

  testWidgets('확정 만료는 웹 안내를 보존하고 파일과 메뉴를 막은 뒤 로그인하면 새 화면을 연다', (
    tester,
  ) async {
    await open(tester);
    final old = bench.engine
      ..arrive('/customers')
      ..post('ready', {'hasPrincipal': true});
    await tester.pump();
    bench.log.clear();
    old.post('session.confirmed');
    old.post('session.expired', {}, 'https://other.invalid');
    old.post('session.expired', {'extra': true});
    await tester.pump();
    expect(bench.log, isEmpty);
    const request = FilePickRequest(accept: [], multiple: false, capture: false);
    final pendingSelection = old.events.onPickFiles(request);
    old.post('session.expired');
    old.post('session.expired');
    expect(await pendingSelection, isEmpty);
    await tester.pumpAndSettle();
    expect(bench.log, ['push', 'clearFiles']);
    expect(old.closed, isFalse);
    expect((await SharedPreferences.getInstance()).get('shell.lastSection'), isNull);
    final size = old.loaded.length;
    bench.push.paths.add('/customers');
    old.post('print');
    expect(await old.events.onPickFiles(request), isEmpty);
    expect(old.loaded, hasLength(size));
    expect(bench.log, isNot(contains('print')));

    old.arrive('/login');
    old.post('session', {'type': 'signed-in'});
    old.post('session.confirmed');
    old.arrive('/tasks');
    await tester.pumpAndSettle();
    expect(old.closed, isTrue);
    expect(bench.engines, hasLength(2));
    expect(bench.engine.loaded, ['$testOrigin/tasks']);
    expect(bench.log, isNot(contains('clearWebData')));
    expect(await bench.engine.events.onPickFiles(request), isNotEmpty);
  });

  testWidgets('만료를 겹친 창에서만 감지해도 예전 화면을 다시 드러내지 않는다', (tester) async {
    await open(tester);
    final first = bench.engine..arrive('/customers');
    first.post('window.open', {'url': '$testOrigin/terms'});
    await tester.pumpAndSettle();
    expect(find.byTooltip('닫기'), findsOneWidget);
    bench.log.clear();
    bench.engine.post('session.expired');
    await tester.pumpAndSettle();
    expect(find.byTooltip('닫기'), findsNothing);
    expect(first.closed, isTrue);
    expect(bench.engine.loaded, ['$testOrigin/login']);
    expect(bench.log, contains('clearFiles'));
    expect(bench.log, isNot(contains('clearWebData')));

    // 만료됐던 창이 없어져도 새 로그인 문서에서 확인된 같은 회원은 복귀할 수 있다.
    final before = bench.engines.length;
    first.post('session.confirmed');
    bench.engine
      ..arrive('/login')
      ..post('session.confirmed')
      ..post('session.confirmed')
      ..arrive('/home');
    await tester.pumpAndSettle();
    expect(bench.engines, hasLength(before + 1));
    final active = bench.engine..arrive('/home');
    active.post('session.confirmed');
    await tester.pumpAndSettle();
    expect(bench.engine, same(active));
    expect(bench.engine.loaded, ['$testOrigin/home']);
    expect(bench.log, isNot(contains('clearWebData')));
  });

  group('로그아웃', () {
    testWidgets('이전 화면을 닫고 기기 자료를 모두 지운 뒤 로그인 화면을 새로 연다', (tester) async {
      await open(tester);
      final old = bench.engine..arrive('/customers/1');
      await tester.pump();
      bench.log.clear();
      old.post('session', {'type': 'signed-out'});
      await tester.pump();
      expect(find.text('웹 화면 0'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      old.arrive('/login?notice=withdrawn');
      await tester.pump();
      await tester.pump();
      await tester.pump();
      expect(old.closed, isTrue);
      expect(bench.log, ['close', 'push', 'clearWebData', 'clearFiles']);
      expect(bench.engines, hasLength(2));
      expect(bench.engine.loaded, ['$testOrigin/login?notice=withdrawn']);
      expect(
        (await SharedPreferences.getInstance()).get('shell.lastSection'),
        isNull,
      );
    });

    testWidgets('로그인 화면으로 옮겨 가지 않아도 1초 뒤에는 정리한다', (tester) async {
      await open(tester);
      bench.engine
        ..arrive('/tasks')
        ..post('session', {'type': 'signed-out'});
      await tester.pump(const Duration(milliseconds: 1100));
      await tester.pump();
      await tester.pump();
      expect(bench.engine.loaded, ['$testOrigin/login']);
      expect(bench.log, contains('clearWebData'));
    });

    testWidgets('지우지 못하면 웹을 다시 열지 않고 재시도를 요구한다', (tester) async {
      await open(tester);
      bench.native.failClear = true;
      bench.engine
        ..arrive('/tasks')
        ..post('session', {'type': 'signed-out'})
        ..arrive('/login');
      await tester.pump();
      await tester.pump();
      await tester.pump();
      expect(find.text('로그아웃을 마치지 못했습니다'), findsOneWidget);
      expect(find.textContaining('웹 화면'), findsNothing);
      expect(bench.engines, hasLength(1));
      bench.native.failClear = false;
      await tester.tap(find.text('다시 정리하기'));
      await tester.pump();
      await tester.pump();
      await tester.pump();
      expect(bench.engines, hasLength(2));
      expect(bench.engine.loaded, ['$testOrigin/login']);
    });

    testWidgets('정리를 끝내지 못하고 앱이 꺼지면 다음에 켤 때 정리한 뒤 로그인 화면을 연다', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({
        'shell.cleanupPending': true,
        'shell.lastSection':
            'customers@${DateTime.now().millisecondsSinceEpoch}',
      });
      bench.native.failClear = true;
      await open(tester);
      await tester.pump();
      expect(bench.engines, isEmpty);
      expect(find.text('로그아웃을 마치지 못했습니다'), findsOneWidget);

      bench.native.failClear = false;
      await tester.tap(find.text('다시 정리하기'));
      await tester.pump();
      await tester.pump();
      await tester.pump();
      expect(bench.engine.loaded, ['$testOrigin/login']);
      expect(await SessionCleaner.isPending(), isFalse);
    });

    testWidgets('정리부터 시작해도 처음 누른 링크를 정리한 뒤에 연다', (tester) async {
      SharedPreferences.setMockInitialValues({'shell.cleanupPending': true});
      bench.native
        ..initialLink = '$testOrigin/signup/verify-email'
        ..failClear = true;
      await open(tester);
      await tester.pump();
      expect(bench.engines, isEmpty);
      bench.native.failClear = false;
      await tester.tap(find.text('다시 정리하기'));
      await tester.pump();
      await tester.pump();
      await tester.pump();
      expect(bench.engine.loaded, ['$testOrigin/signup/verify-email']);
      bench.native.linkEvents.add('$testOrigin/tasks');
      await tester.pump();
      expect(bench.engine.loaded.last, '$testOrigin/tasks');
    });

    testWidgets('정리하는 사이에 누른 링크는 정리한 뒤에 연다', (tester) async {
      await open(tester);
      bench.engine
        ..arrive('/tasks')
        ..post('session', {'type': 'signed-out'});
      await tester.pump();
      bench.native.linkEvents.add('$testOrigin/signup/verify-email');
      await tester.pump();
      expect(bench.engines, hasLength(1));
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      expect(bench.log, contains('clearWebData'));
      expect(bench.engines, hasLength(2));
      expect(bench.engine.loaded, ['$testOrigin/signup/verify-email']);
    });

    testWidgets('새 웹 화면을 만드는 사이에 누른 링크도 바로 열고 다음 로그아웃까지 남기지 않는다', (
      tester,
    ) async {
      Future<void> leave() async {
        bench.engine
          ..arrive('/tasks')
          ..post('session', {'type': 'signed-out'})
          ..arrive('/login');
        for (var i = 0; i < 4; i++) {
          await tester.pump();
        }
      }

      await open(tester);
      final hold = bench.holdEngine = Completer<void>();
      await leave();
      expect(bench.log, contains('clearWebData'));
      expect(bench.engines, hasLength(1));
      bench.native.linkEvents.add('$testOrigin/signup/verify-email');
      await tester.pump();
      bench.holdEngine = null;
      hold.complete();
      await tester.pump();
      await tester.pump();
      expect(bench.engines, hasLength(2));
      expect(bench.engine.loaded, ['$testOrigin/signup/verify-email']);

      await leave();
      expect(bench.engines, hasLength(3));
      expect(bench.engine.loaded, ['$testOrigin/login']);
    });

    testWidgets('정리하지 못한 화면에서 누른 링크는 다시 정리한 뒤에 연다', (tester) async {
      await open(tester);
      bench.native.failClear = true;
      bench.engine
        ..arrive('/tasks')
        ..post('session', {'type': 'signed-out'})
        ..arrive('/login');
      await tester.pump();
      await tester.pump();
      await tester.pump();
      bench.native.linkEvents.add('$testOrigin/signup/verify-email');
      await tester.pump();
      expect(bench.engines, hasLength(1));
      bench.native.failClear = false;
      await tester.tap(find.text('다시 정리하기'));
      await tester.pump();
      await tester.pump();
      await tester.pump();
      expect(bench.engine.loaded, ['$testOrigin/signup/verify-email']);
    });

    testWidgets('로그인 화면을 기다리는 동안에도 미완료 표시가 남아 있다', (tester) async {
      await open(tester);
      bench.engine
        ..arrive('/tasks')
        ..post('session', {'type': 'signed-out'});
      await tester.pump();
      expect(bench.log, isNot(contains('clearWebData')));
      expect(await SessionCleaner.isPending(), isTrue);
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      expect(bench.engine.loaded, ['$testOrigin/login']);
      expect(await SessionCleaner.isPending(), isFalse);
    });

    testWidgets('다른 출처가 보낸 로그아웃 신호는 무시한다', (tester) async {
      await open(tester);
      bench.engine.post('session', {'type': 'signed-out'}, 'https://evil.example');
      await tester.pump(const Duration(seconds: 2));
      expect(bench.engines, hasLength(1));
      expect(bench.log, isNot(contains('clearWebData')));
    });
  });

  testWidgets('로그아웃 없이 계정이 바뀌면 이전 화면과 기록을 버리고 쿠키는 남긴다', (tester) async {
    await open(tester);
    final old = bench.engine
      ..arrive('/customers')
      ..post('ready', {'hasPrincipal': true})
      ..arrive('/login');
    await tester.pump();
    bench.log.clear();
    old.post('session', {'type': 'signed-in'});
    await tester.pump();
    expect(bench.engines, hasLength(1));
    old.arrive('/home');
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(old.closed, isTrue);
    expect(bench.engines, hasLength(2));
    expect(bench.engine.loaded, ['$testOrigin/home']);
    expect(bench.log, containsAllInOrder(['cache', 'close', 'push', 'clearFiles']));
    expect(bench.log, isNot(contains('clearWebData')));
  });

  testWidgets('처음 로그인할 때는 화면을 다시 만들지 않는다', (tester) async {
    await open(tester);
    bench.engine
      ..arrive('/login')
      ..post('ready', {'hasPrincipal': false})
      ..post('session', {'type': 'signed-in'})
      ..arrive('/home');
    await tester.pump(const Duration(seconds: 2));
    expect(bench.engines, hasLength(1));
  });

  testWidgets('새 창은 겹쳐 열고 로그아웃하면 함께 닫는다', (tester) async {
    await open(tester);
    final first = bench.engine..arrive('/signup');
    first.post('window.open', {'url': '$testOrigin/terms'});
    await tester.pumpAndSettle();
    expect(bench.engines, hasLength(2));
    expect(bench.engine.loaded, ['$testOrigin/terms']);
    expect(find.byTooltip('닫기'), findsOneWidget);
    first.post('window.open', {'url': 'https://example.com/guide'});
    await tester.pump();
    expect(bench.opener.opened, ['https://example.com/guide']);
    bench.engine.post('session', {'type': 'signed-out'});
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byTooltip('닫기'), findsNothing);
    expect(bench.engine.loaded.single, startsWith('$testOrigin/'));
    expect(bench.log, contains('clearWebData'));
  });

  testWidgets('구독 조회 중에도 새 창과 프레임으로 결제창이나 카드 앱을 열지 않는다', (
    tester,
  ) async {
    await open(tester);
    bench.engine.arrive('/billing');
    final engine = bench.engine;
    for (final target in [
      'https://payment-gateway.tosspayments.com/start',
      'supertoss://pay',
      'intent://pay#Intent;scheme=supertoss;package=viva.republica.toss;end',
    ]) {
      expect(await engine.events.onNavigation(target, isMainFrame: true), isFalse);
      expect(await engine.events.onNavigation(target, isMainFrame: false), isFalse);
      engine.post('window.open', {'url': target});
    }
    await tester.pump();
    expect(bench.native.intents, isEmpty);
    expect(bench.opener.opened, isEmpty);
    expect(bench.engines, hasLength(1));
    expect(engine.loaded, ['$testOrigin/home']);
  });

  group('설치되지 않은 앱', () {
    const login =
        'intent://login#Intent;scheme=kakaotalk;package=com.kakao.talk;end';

    testWidgets('스토어로 안내한다', (tester) async {
      await open(tester);
      bench.native.intentResult = OpenAppResult.notInstalled;
      await bench.engine.events.onNavigation(login, isMainFrame: true);
      await tester.pumpAndSettle();
      expect(find.text('앱을 열 수 없습니다'), findsOneWidget);
      await tester.tap(find.text('스토어 열기'));
      await tester.pumpAndSettle();
      expect(bench.opener.opened, ['market://details?id=com.kakao.talk']);
    });

    testWidgets('대체 주소도 같은 규칙으로 판정한다', (tester) async {
      await open(tester);
      bench.native.intentResult = OpenAppResult.notInstalled;
      Future<void> go(String fallback) async {
        await bench.engine.events.onNavigation(
          'intent://x#Intent;scheme=kakaotalk;package=com.kakao.talk;'
          'S.browser_fallback_url=${Uri.encodeComponent(fallback)};end',
          isMainFrame: true,
        );
        await tester.pumpAndSettle();
      }

      await go('https://accounts.kakao.com/login');
      expect(bench.engine.loaded.last, 'https://accounts.kakao.com/login');
      await go('https://example.com/install');
      expect(bench.opener.opened, ['https://example.com/install']);
      final before = bench.engine.loaded.length;
      await go('javascript:alert(1)');
      expect(bench.engine.loaded, hasLength(before));
      expect(find.text('앱을 열 수 없습니다'), findsOneWidget);
    });

    testWidgets('설치되어 있으면 바로 연다', (tester) async {
      await open(tester);
      await bench.engine.events.onNavigation(login, isMainFrame: true);
      await tester.pump();
      expect(bench.native.intents, [login]);
      expect(find.text('앱을 열 수 없습니다'), findsNothing);
    });
  });

  testWidgets('같은 출처 파일은 웹에서 받고 다른 출처 파일은 브라우저로 보낸다', (tester) async {
    await open(tester);
    bench.engine.events
      ..onDownload(const DownloadRequest('$testOrigin/api/x/download'))
      ..onDownload(const DownloadRequest('https://files.example.com/a.pdf'))
      ..onDownload(const DownloadRequest('file:///etc/hosts'));
    await tester.pump();
    expect(bench.engine.scripts.single, contains('/api/x/download'));
    expect(bench.opener.opened, ['https://files.example.com/a.pdf']);
  });

  testWidgets('웹의 확인 창 답을 그대로 돌려준다', (tester) async {
    await open(tester);
    final yes = bench.engine.events.onConfirm('저장하지 않고 나갈까요?');
    await tester.pumpAndSettle();
    await tester.tap(find.text('확인'));
    await tester.pumpAndSettle();
    expect(await yes, isTrue);
    final no = bench.engine.events.onConfirm('저장하지 않고 나갈까요?');
    await tester.pumpAndSettle();
    await tester.tap(find.text('취소'));
    await tester.pumpAndSettle();
    expect(await no, isFalse);
  });

  testWidgets('작은 화면과 큰 글자에서도 안내가 잘리지 않는다', (tester) async {
    tester.view
      ..physicalSize = const Size(320, 480)
      ..devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await open(tester);
    bench.engine.events.onFailure(LoadFailure.insecure, null);
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text('다시 시도'), findsOneWidget);
  });
}
