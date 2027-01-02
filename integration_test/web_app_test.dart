import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:sairo_mobile/main.dart' as app;
import 'package:sairo_mobile/shell/app_environment.dart';
import 'package:sairo_mobile/shell/shell_controller.dart';
import 'package:sairo_mobile/shell/shell_screen.dart';

import 'billing_checks.dart';

/// 실제 사이로 웹(Sairo-FE의 고정 커밋)을 앱으로 열어 주요 화면을 확인한다.
/// 웹과 모의 서버는 CI 러너 안에서만 돈다(tool/web_mock_server.mjs). 합성 계정과 자료만 쓴다.
const _webOrigin = String.fromEnvironment('WEB_ORIGIN');
final _device = Uri.parse('http://localhost:8080');

void main() {
  // 통합 시험은 기본으로 기기의 실제 터치를 버린다. 사용자처럼 누르려면 화면까지 전달해야 한다.
  IntegrationTestWidgetsFlutterBinding.ensureInitialized()
          .shouldPropagateDevicePointerEvents =
      true;

  late WidgetTester tester;
  ShellController controller() => tester
      .state<ShellScreenState>(find.byType(ShellScreen, skipOffstage: false))
      .controller;

  Future<bool> js(String script) async =>
      await controller().engine?.evaluateFlag(script).timeout(
        const Duration(seconds: 8),
      ) ??
      false;
  Future<void> run(String script) => controller()
      .engine!
      .evaluate(script)
      .timeout(const Duration(seconds: 15));

  Future<String> device(String action, [Map<String, String>? query]) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final request = await client
          .getUrl(_device.replace(path: '/device/$action', queryParameters: query))
          .timeout(const Duration(seconds: 15));
      final response = await request.close().timeout(const Duration(seconds: 40));
      final body = await utf8.decodeStream(response).timeout(
        const Duration(seconds: 15),
      );
      if (response.statusCode != 200) fail('device/$action failed');
      return body;
    } finally {
      client.close(force: true);
    }
  }

  /// 맨 앞 창의 종류. 앱 자신의 응답 없음 창에도 앱 이름이 들어 있으므로 먼저 가른다.
  Future<String> frontWindow() async {
    final focus = await device('focus');
    if (RegExp('Application (Not Responding|Error)').hasMatch(focus)) {
      if (focus.contains('agency.sairo.sairo_mobile')) return 'app-stopped';
      return focus.contains('com.android.systemui')
          ? 'system-ui-stopped'
          : 'other-stopped';
    }
    if (focus.contains('agency.sairo.sairo_mobile')) return 'app';
    if (!focus.contains('mCurrentFocus=Window')) return 'none';
    if (RegExp('[Ll]auncher').hasMatch(focus)) return 'launcher';
    if (focus.contains('permissioncontroller')) return 'permission';
    return RegExp('NotificationShade|StatusBar|Keyguard').hasMatch(focus)
        ? 'shade'
        : 'other';
  }

  Future<void> pause([int milliseconds = 500]) =>
      tester.pump(Duration(milliseconds: milliseconds));
  Future<void> shot(String name) async {
    await pause();
    await device('shot', {'name': name});
  }

  Future<void> report(String label, String expression) => run(
    'fetch("/api/__report",{method:"POST",body:JSON.stringify('
    '{label:${jsonEncode(label)},value:$expression})})',
  );

  // 실패 기록용: 마지막으로 누른 자리와 그 자리의 요소, 화면 크기와 배율
  var lastPress = '없음';

  Future<void> until(
    String what,
    FutureOr<bool> Function() check, {
    int seconds = 45,
  }) async {
    final deadline = DateTime.now().add(Duration(seconds: seconds));
    while (DateTime.now().isBefore(deadline)) {
      await pause(200);
      try {
        if (await check()) return;
      } on Exception {
        // 화면이 바뀌는 중에는 스크립트를 실행할 수 없다. 다시 확인한다.
      }
    }
    var page = '받지 못함';
    try {
      await report(
        'timeout: $what',
        '{href:location.href,page:[innerWidth,innerHeight,devicePixelRatio],'
            'focus:document.activeElement&&document.activeElement.tagName,'
            'text:document.body.innerText.slice(0,600)}',
      );
      await shot('failure');
      page = await device('reported');
    } on Object {
      // 원래 실패를 알리는 것이 먼저다.
    }
    final view = tester.view;
    fail(
      '시간 안에 확인하지 못했습니다: $what (failure=${controller().failure})\n'
      '웹 화면: $page\n'
      '화면: ${view.physicalSize}, 배율 ${view.devicePixelRatio}, '
      '여백 ${view.padding}, 키보드 ${view.viewInsets}\n'
      '마지막 터치: $lastPress',
    );
  }

  /// 해당 주소에서 자료까지 다 불러왔는지.
  Future<void> settled(String path) async {
    await until(
      path,
      () => js(
        '(function(){var m=document.querySelector("main")||document.body;'
        'return new RegExp(${jsonEncode('^$path\$')}).test(location.pathname)'
        '&&document.readyState==="complete"'
        '&&!document.querySelector("[aria-busy=true]")'
        '&&m.innerText.trim().length>20})()',
      ),
    );
    await pause(700);
  }

  /// 요소를 누른다. Android는 기기에서 실제로 터치한다. 스크립트로만 누른 이동은
  /// 사용자가 한 것으로 인정되지 않아 뒤로 가기에서 건너뛸 수 있기 때문이다.
  Future<void> press(String element) async {
    if (!Platform.isAndroid) return run('$element.click()');
    await run(
      '$element.scrollIntoView('
      '{block:"center",inline:"center",behavior:"instant"})',
    );
    await pause(600);
    // 목록의 행은 행 전체를 덮는 링크 위에 전화 단추 등이 따로 놓인다. 가운데부터 가까운 순서로
    // 대상이 맨 위에 있는 자리를 찾는다. 손가락이 조금 어긋나도 같은 대상이도록 둘레도 확인한다.
    await run(
      '(function(){var e=$element,r=e.getBoundingClientRect(),'
      'l=Math.max(r.left,0),t=Math.max(r.top,0),'
      'w=Math.min(r.right,innerWidth),b=Math.min(r.bottom,innerHeight),'
      'x=(l+w)/2,y=(t+b)/2,h=document.elementFromPoint(x,y);'
      'function top(px,py){return [[0,0],[-4,0],[4,0],[0,-4],[0,4]].every('
      'function(d){var n=document.elementFromPoint(px+d[0],py+d[1]);'
      'return !!n&&e.contains(n)&&!n.closest("a[href^=tel],a[href^=mailto]")})}'
      'var spots=[[x,y]];'
      'for(var i=l+4;i<=w-4;i+=8)for(var j=t+4;j<=b-4;j+=8)spots.push([i,j]);'
      'spots.sort(function(p,q){return Math.hypot(p[0]-x,p[1]-y)'
      '-Math.hypot(q[0]-x,q[1]-y)});'
      'var spot=spots.find(function(p){return top(p[0],p[1])});'
      'function name(n){return n?n.tagName+" "+(n.getAttribute("href")||"")'
      '+" "+(n.textContent||"").trim().slice(0,30):"none"}'
      'function send(path,value){fetch(path,{method:"POST",keepalive:true,'
      'body:JSON.stringify(value)})}'
      'window.tapWait=true;'
      'addEventListener("pointerdown",function(t){send("/api/__touch",'
      '{x:Math.round(t.clientX),y:Math.round(t.clientY),on:name(t.target),'
      'trusted:t.isTrusted,matched:e.contains(t.target)})},{capture:true,once:true});'
      'send("/api/__point",{x:spot?spot[0]:x,y:spot?spot[1]:y,hit:!!spot,'
      'want:name(e),atCenter:name(h),rect:[r.left,r.top,r.right,r.bottom],'
      'href:location.href,page:[innerWidth,innerHeight,devicePixelRatio]})})()',
    );
    // 시스템 창이 앞에 있으면 터치가 웹에 닿지 않는다. 터치가 사라진 경우와 구분해 알린다.
    // 앱 창을 가린 것이 무엇인지에 따라 앱의 문제인지 기기의 문제인지가 갈린다. 창 이름은 그대로 남기지 않는다.
    var front = await frontWindow();
    for (var i = 0; front != 'app' && i < 40; i++) {
      await pause();
      front = await frontWindow();
    }
    if (front != 'app') {
      await until(
        switch (front) {
          'app-stopped' => '누르기 전 맨 앞 창: 이 앱의 응답 없음 또는 중단 창',
          'system-ui-stopped' => '누르기 전 맨 앞 창: 시스템 화면의 응답 없음 또는 중단 창',
          'other-stopped' => '누르기 전 맨 앞 창: 다른 앱의 응답 없음 또는 중단 창',
          'launcher' => '누르기 전 맨 앞 창: 기기 홈 화면',
          'permission' => '누르기 전 맨 앞 창: 권한 요청 창',
          'shade' => '누르기 전 맨 앞 창: 알림 창 또는 잠금 화면',
          'none' => '누르기 전 맨 앞 창: 없음',
          _ => '누르기 전 맨 앞 창: 그 밖의 창',
        },
        () => false,
        seconds: 1,
      );
    }
    await until(
      '누르기 직전에도 같은 웹 화면',
      () => js('window.tapWait === true'),
      seconds: 3,
    );
    final view = tester.view;
    lastPress = await device('tap-point', {
      'top': '${view.padding.top.round()}',
      'ratio': '${view.devicePixelRatio}',
    });
    // 화면이 넘어가지 않을 때 터치가 닿지 않은 것인지 웹이 반응하지 않은 것인지 가른다.
    var touch = '';
    var samePage = true;
    final limit = DateTime.now().add(const Duration(seconds: 10));
    while (touch.isEmpty && samePage && DateTime.now().isBefore(limit)) {
      await pause(200);
      touch = await device('touched');
      if (touch.isEmpty) {
        try {
          samePage = await js('window.tapWait === true');
        } on Exception {
          // 화면이 바뀌는 중에는 스크립트를 실행할 수 없다. 다시 확인한다.
        }
      }
    }
    if (touch.isEmpty && !samePage) {
      // 눌러서 바로 화면이 넘어간 경우에는 터치 기록이 조금 늦게 도착할 수 있다.
      await until('누른 뒤 웹 화면이 바뀌었지만 터치 기록이 없음', () async {
        touch = await device('touched');
        return touch.isNotEmpty;
      }, seconds: 5);
    }
    if (touch.isEmpty && tester.view.viewInsets.bottom > 0) {
      await until('키보드가 열려 있어 터치가 닿지 않음', () => false, seconds: 1);
    }
    await until('터치가 웹 화면에 전달됨', () => touch.isNotEmpty, seconds: 1);
    lastPress = '$lastPress, 웹이 받은 터치 $touch';
    final actual = jsonDecode(touch) as Map<String, dynamic>;
    expect(actual['trusted'], isTrue, reason: lastPress);
    expect(actual['matched'], isTrue, reason: lastPress);
  }

  /// Android는 기기의 뒤로 가기 단추를, iOS는 가장자리 밀기가 부르는 처리를 쓴다.
  Future<void> back() async {
    if (Platform.isAndroid) {
      await device('back');
    } else {
      expect(await controller().goBack(), isTrue);
    }
  }

  /// 모바일에는 같은 주소의 숨겨진 데스크톱 링크도 있다. 하단 메뉴만 누르고
  /// 구독 화면으로 갈 때는 사용자가 보는 더보기와 관리 메뉴를 차례로 연다.
  Future<void> goTo(String path) async {
    String visible(String selector) =>
        'Array.from(document.querySelectorAll(${jsonEncode(selector)}))'
        '.find((e)=>e.getClientRects().length&&e.offsetWidth&&e.offsetHeight'
        '&&getComputedStyle(e).visibility==="visible")';

    const tabs = 'nav[data-mobile-tab-bar="shown"]';
    const sheet = '[role="dialog"][aria-modal="true"]';
    const details = '$sheet details';
    final inMenu = path == '/billing';
    if (inMenu) {
      final more = visible('$tabs button[aria-haspopup="dialog"]');
      await until('하단 더보기', () => js('!!($more)'));
      await press(more);
      final summary = visible('$details > summary');
      await until('관리 메뉴', () => js('!!($summary)'));
      if (!await js('($summary).parentElement.open')) {
        await press(summary);
      }
      await until('관리 메뉴 펼침', () => js('($summary).parentElement.open'));
    }
    final menu = inMenu ? '$details nav' : tabs;
    final link = visible('$menu a[href="$path"]');
    await until('보이는 업무 메뉴', () => js('!!($link)'));
    await press(link);
    await settled(path);
  }

  Future<void> openFirst(String prefix) async {
    final links =
        'Array.from(document.querySelectorAll("a[href]")).filter('
        '(a)=>new RegExp("^$prefix/[0-9]+\$").test(a.getAttribute("href")))';
    await until('$prefix 목록의 링크', () => js('$links.length > 0'));
    await press('$links[0]');
    await settled('$prefix/[0-9]+');
  }

  /// 가로로 넘친 요소가 없는지. 표처럼 스스로 가로로 넘기는 영역 안은 뺀다.
  Future<void> fitsWidth(String label) async {
    const overflow =
        '(function(){var w=document.documentElement.clientWidth;'
        'var bad=Array.from(document.body.querySelectorAll("*")).filter(function(e){'
        'var r=e.getBoundingClientRect();'
        'if(r.width===0||r.height===0||(r.right<=w+1&&r.left>=-1))return false;'
        'for(var p=e;p&&p!==document.body;p=p.parentElement){'
        'var s=getComputedStyle(p);'
        'if(p!==e&&s.overflowX!=="visible")return false;'
        'if(s.position==="fixed"||s.clipPath!=="none"||s.clip!=="auto")return false}'
        'return true});'
        'return{width:w,scroll:document.documentElement.scrollWidth,'
        'bad:bad.slice(0,5).map((e)=>e.tagName+"."+String(e.className).slice(0,80)'
        '+" "+Math.round(e.getBoundingClientRect().right)+" "'
        '+(e.textContent||"").trim().slice(0,30))}})()';
    await report(label, overflow);
    final fits = await js(
      '(function(){var r=$overflow;'
      'return r.scroll<=r.width+1&&r.bad.length===0})()',
    );
    if (!fits) {
      await shot('overflow');
      await pause(1000);
    }
    expect(fits, isTrue, reason: '$label 화면이 가로로 넘칩니다(REPORT 기록 참고).');
  }

  Future<void> start() async {
    final config = AppConfig.resolve(
      flavor: appFlavor,
      release: false,
      webOrigin: _webOrigin,
    );
    expect(appFlavor, 'internal');
    expect(config, isA<ShellConfig>());
    expect((config as ShellConfig).channel, AppChannel.test);
    expect(config.webOrigin.host, 'localhost');
    await tester.pumpWidget(app.buildApp(config));
    await until(
      '첫 화면',
      () => find.byType(ShellScreen).evaluate().isNotEmpty,
    );
  }

  /// [keepSession]이면 앞 시험이 중간에 실패해 로그인이 남아 있어도 그대로 이어 간다.
  Future<void> signIn({bool keepSession = false}) async {
    if (keepSession) {
      await until(
        '첫 웹 화면',
        () => js(
          'document.readyState==="complete"&&(location.pathname==="/login"'
          '||!!document.querySelector("nav[aria-label=\'주요 메뉴\']"))',
        ),
      );
      if (!await js('location.pathname === "/login"')) {
        // 세션이 남아 있으면 마지막 메뉴가 바로 열린다. 사용자가 누를 수 있게 다 열린 뒤에 이어 간다.
        await settled('/[a-z/-]+');
        return;
      }
    }
    await until('로그인 화면', () => js('location.pathname === "/login"'));
    await settled('/login');
    await run(
      '(function(){var a=document.querySelector(\'a[href^="/login/email"]\');'
      'if(a)a.click();else window.next.router.push("/login/email")})()',
    );
    await settled('/login/email');
    await run(
      '(function(){function put(s,v){var e=document.querySelector(s);'
      'Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,"value")'
      '.set.call(e,v);e.dispatchEvent(new Event("input",{bubbles:true}))}'
      'put("input[autocomplete=username]","agent@example.com");'
      'put("input[autocomplete=current-password]","mock-password-1");'
      'document.querySelector("form").requestSubmit()})()',
    );
    // 마지막에 보던 메뉴에서 로그인했으면 웹이 그 메뉴로 돌려보낸다.
    await until('로그인', () => js('!location.pathname.startsWith("/login")'));
  }

  Future<void> verifyBillingAccess(String route) async {
    final visible = route == '/billing/card'
        ? cardDetailsVisible
        : subscriptionRightsVisible;
    await until('앱 이용 내역과 지원 경로', () => js(visible));
    expect(await js(purchaseActionsAbsent), isTrue);
  }

  testWidgets('합성 계정으로 로그인해 주요 업무 화면을 쓰고 로그아웃한다', (t) async {
    tester = t;
    await device('font', {'scale': '1'});
    await start();

    await until('로그인 화면', () => js('location.pathname === "/login"'));
    await settled('/login');
    final platform = Platform.isIOS ? 'ios' : 'android';
    expect(
      await js(
        '(function(){var a=window.__SAIRO_APP__;'
        'return !!a && Object.isFrozen(a) && a.shell===1 && a.version.length>0'
        '&& a.platform==="$platform" && navigator.userAgent.endsWith('
        '"SairoApp/"+a.version+" ("+a.platform+"; shell/1)")})()',
      ),
      isTrue,
    );
    await fitsWidth('login');
    await shot('01-login');
    await signIn();
    await settled('/home');
    await fitsWidth('home');
    await shot('02-home');

    await goTo('/customers');
    await fitsWidth('customers');
    await shot('03-customers');
    await openFirst('/customers');
    await fitsWidth('customer-detail');
    await shot('04-customer-detail');
    await back();
    await settled('/customers');

    await goTo('/properties');
    await fitsWidth('properties');
    await shot('05-properties');
    await openFirst('/properties');
    await fitsWidth('property-detail');
    await shot('06-property-detail');

    await goTo('/coordinations');
    await fitsWidth('coordinations');
    await shot('07-coordinations');
    await openFirst('/coordinations');
    await fitsWidth('coordination-detail');
    await shot('08-coordination-detail');
    await back();
    await settled('/coordinations');

    await goTo('/billing');
    await until('구독 상태', () => js('/구독/.test(document.body.innerText)'));
    await verifyBillingAccess('/billing');
    await fitsWidth('billing');
    await shot('09-billing');

    // 화면 회전: 같은 화면이 남고 가로로 넘치지 않는다.
    await run('window.rotationMarker = 1');
    await SystemChrome.setPreferredOrientations([
      DeviceOrientation.landscapeLeft,
    ]);
    await until('가로 화면', () => js('innerWidth > innerHeight'));
    await pause(1000);
    expect(
      await js('rotationMarker === 1 && location.pathname === "/billing"'),
      isTrue,
    );
    await fitsWidth('billing-landscape');
    await shot('10-billing-landscape');
    await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    await until('세로 화면', () => js('innerWidth < innerHeight'));
    await pause(1000);

    // 저장해 둔 구매 링크를 열어도 내역과 지원만 제공해야 한다.
    for (final route in savedBillingRoutes) {
      await controller().engine!.load(Uri.parse('$_webOrigin$route'));
      await settled(route);
      await verifyBillingAccess(route);
    }

    // 웹에서 첫 결제와 미납 재결제를 할 수 있는 대표도 앱에서는 구매 단추를 볼 수 없어야 한다.
    for (final (state, label) in const [
      ('unpaid', '결제 전'),
      ('overdue', '미납 제한'),
    ]) {
      await device('billing', {'state': state});
      for (final route in const ['/billing', ...savedBillingRoutes]) {
        await controller().engine!.load(Uri.parse('$_webOrigin$route'));
        await settled(route);
        await verifyBillingAccess(route);
        if (route != '/billing') continue;
        await until('구독 상태 $label', () => js('document.body.innerText.includes("$label")'));
        expect(await js(purchaseOpenOnServer), isTrue);
        expect(await js(purchaseActionsAbsent), isTrue);
        await fitsWidth('billing-$state');
        await shot('billing-$state');
      }
    }
    await device('billing', {'state': 'active'});
    // 매물 사진 파일 선택 창
    await run('window.next.router.push("/properties/new")');
    await settled('/properties/new');
    const input = 'document.querySelector(\'input[type=file][accept*="image"]\')';
    await until('사진 선택 칸', () => js('!!$input && !$input.disabled'));
    if (Platform.isAndroid) {
      expect(
        await device('focus'),
        contains('agency.sairo.sairo_mobile.internal'),
      );
      await press('$input.closest("label")');
      await until('Android 파일 선택 창', () async {
        final focus = await device('focus');
        return focus.contains('mCurrentFocus=Window') &&
            !focus.contains('agency.sairo.sairo_mobile');
      });
      await shot('11-photo-picker');
      await device('back');
      await until(
        '앱으로 복귀',
        () async => await frontWindow() == 'app',
      );
    } else {
      await run('$input.closest("label").scrollIntoView({block:"center"})');
      await press(input);
      await pause(2500);
      await shot('11-photo-picker');
    }
    expect(await js('location.pathname === "/properties/new"'), isTrue);

    // 로그아웃하면 이전 화면으로 돌아갈 수 없다.
    await controller().engine!.load(Uri.parse('$_webOrigin/home'));
    await settled('/home');
    final epoch = controller().epoch;
    await run(
      'Array.from(document.querySelectorAll("button[aria-controls]"))'
      '.find((b)=>b.innerText.includes("내 계정")).click()',
    );
    const logout =
        'Array.from(document.querySelectorAll("button"))'
        '.find((b)=>b.innerText.trim()==="로그아웃")';
    await until('로그아웃 단추', () => js('!!$logout'));
    await run('$logout.click()');
    await until(
      '기기 자료 정리',
      () =>
          controller().epoch > epoch &&
          controller().phase == ShellPhase.ready &&
          controller().engine != null,
    );
    await until('로그인 화면', () => js('location.pathname === "/login"'));
    expect(await controller().engine!.canGoBack(), isFalse);
    expect(
      await js('!localStorage.getItem("sairo:session-principal:member")'),
      isTrue,
    );
    await controller().engine!.load(Uri.parse('$_webOrigin/customers'));
    await until('다시 로그인 화면', () => js('location.pathname === "/login"'));
    await settled('/login');
    await shot('12-after-logout');
  }, timeout: const Timeout(Duration(minutes: 12)));

  testWidgets(
    Platform.isAndroid
        ? 'Android 웹 화면 프로세스가 꺼져도 앱은 살아 있고 보던 화면을 다시 연다'
        : 'iOS에서 앱 화면을 다시 만들면 로그인과 마지막 메뉴를 복원한다',
    (t) async {
      tester = t;
      await start();
      await signIn(keepSession: true);
      await goTo('/properties');
      final epoch = controller().epoch;
      final previous = controller().engine;
      if (Platform.isIOS) {
        // WKWebView를 새로 만든다. 실제 기기의 프로세스 강제 종료와는 구분한다.
        await run('window.previousView = true');
        await controller().onPaused();
        await tester.pumpWidget(const SizedBox.shrink());
        await pause();
        await start();
        await settled('/properties');
        expect(identical(controller().engine, previous), isFalse);
        expect(await js('window.previousView !== true'), isTrue);
        expect(controller().failure, isNull);
        await shot('13-after-view-reopen');
        return;
      }
      expect(Platform.isAndroid, isTrue);
      const probe = MethodChannel('agency.sairo.shell.test');
      expect(await probe.invokeMethod<bool>('terminateLocalRenderer'), isTrue);
      await until(
        '새 화면',
        () =>
            controller().epoch > epoch &&
            controller().engine != null &&
            !identical(controller().engine, previous),
      );
      await settled('/properties');
      expect(controller().failure, isNull);
      await shot('13-after-process-kill');
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );

  testWidgets('큰 글꼴에서 주요 화면이 가로로 넘치지 않는다', (t) async {
    tester = t;
    // Android는 기기 글꼴 크기를 웹에 반영한다. iOS는 반영하지 않아 웹의 글자 크기 설정도 함께 켠다.
    await device('font', {'scale': '2'});
    addTearDown(() => device('font', {'scale': '1'}));
    await start();
    await signIn(keepSession: true);
    await goTo('/home');
    if (Platform.isIOS) {
      await run('localStorage.setItem("sairo-text-size", "xlarge")');
      // 같은 주소를 다시 열므로 이전 문서가 잠시 그대로 보인다. 새 문서가 열린 뒤에 확인한다.
      await run('window.previousPage = true');
      await controller().engine!.load(Uri.parse('$_webOrigin/home'));
      await until('다시 연 화면', () => js('window.previousPage !== true'));
      await settled('/home');
      await until(
        '큰 글자 설정',
        () => js('document.documentElement.dataset.textSize === "xlarge"'),
      );
    }
    await fitsWidth('large-home');
    await shot('20-large-home');
    await goTo('/customers');
    await fitsWidth('large-customers');
    await shot('21-large-customers');
    await goTo('/properties');
    await fitsWidth('large-properties');
    await shot('22-large-properties');
    await goTo('/coordinations');
    await fitsWidth('large-coordinations');
    await shot('23-large-coordinations');
    await goTo('/billing');
    await fitsWidth('large-billing');
    await shot('24-large-billing');
  }, timeout: const Timeout(Duration(minutes: 8)));
}
