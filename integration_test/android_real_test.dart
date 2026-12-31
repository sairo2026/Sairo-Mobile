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
import 'package:webview_flutter/webview_flutter.dart';

import 'billing_checks.dart';

const _origin = 'https://localhost:9445';

// The disposable owner comes only from the pinned trial on this hosted emulator.
// No browser cookies, session exports or credentials are built into the APK.
Future<Map<String, dynamic>> _trialOwner() async {
  final channel = await Socket.connect(
    InternetAddress.loopbackIPv4,
    9321,
    timeout: const Duration(seconds: 10),
  );
  try {
    channel.write('android-internal\n');
    await channel.flush();
    final data = await utf8.decoder.bind(channel).join().timeout(
      const Duration(seconds: 15),
    );
    return jsonDecode(data) as Map<String, dynamic>;
  } finally {
    channel.destroy();
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Android loads the disposable office through the real web and API', (
    tester,
  ) async {
    expect(Platform.isAndroid, isTrue);
    expect(appFlavor, 'internal');
    // Use the same WebView engine for a local control before any login. Only
    // two inert marker cookies exist here. The form itself always uses TLS.
    final control = WebViewController();
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: WebViewWidget(controller: control),
      ),
    );
    for (final local in ['http://localhost:9446', _origin]) {
      await control.loadRequest(Uri.parse('$local/_internal_scope'));
      final limit = DateTime.now().add(const Duration(seconds: 20));
      while (DateTime.now().isBefore(limit)) {
        await tester.pump(const Duration(milliseconds: 250));
        if (await control.currentUrl() == '$local/_internal_scope/result') break;
      }
      expect(await control.currentUrl(), '$local/_internal_scope/result');
    }
    await tester.pumpWidget(const SizedBox.shrink());
    final config = AppConfig.resolve(
      flavor: appFlavor,
      release: false,
      webOrigin: _origin,
      // Version policy is a separate unauthenticated loopback API call.
      apiBaseUrl: 'http://127.0.0.1:3000',
    );
    expect(config, isA<ShellConfig>());
    expect((config as ShellConfig).webOrigin.origin, _origin);
    await tester.pumpWidget(app.buildApp(config));

    ShellController shell() => tester
        .state<ShellScreenState>(find.byType(ShellScreen, skipOffstage: false))
        .controller;
    Future<void> evaluate(String script) => shell().engine!.evaluate(script);
    Future<bool> flag(String script) async =>
        await shell().engine?.evaluateFlag(script) ?? false;
    Future<void> until(String name, FutureOr<bool> Function() ready) async {
      final end = DateTime.now().add(const Duration(seconds: 60));
      while (DateTime.now().isBefore(end)) {
        await tester.pump(const Duration(milliseconds: 250));
        try {
          if (await ready()) return;
        } on Exception {
          // A navigation can discard the old JS context.
        }
      }
      fail('Missing trial milestone: $name');
    }

    Future<void> path(String expected) => until(
      'document $expected',
      () => flag(
        'location.origin === "$_origin" && location.pathname === "$expected"'
        ' && document.readyState === "complete" && window.__SAIRO_APP__?.shell === 1',
      ),
    );

    await until(
      'WebView',
      () => find.byType(ShellScreen).evaluate().isNotEmpty,
    );
    await path('/login');
    await until(
      'email link',
      () => flag('!!document.querySelector(\'a[href^="/login/email"]\')'),
    );
    await evaluate('document.querySelector(\'a[href^="/login/email"]\').click()');
    await path('/login/email');
    await until(
      'sign-in inputs',
      () => flag(
        '!!document.querySelector("input[autocomplete=username]")'
        ' && !!document.querySelector("input[autocomplete=current-password]")',
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    final owner = await _trialOwner();
    final office = owner['officeId'] as int;
    expect(office, greaterThan(0));
    await evaluate(
      '(function(){if(location.origin!=="$_origin"||location.pathname!=="/login/email")return;'
      'function put(s,v){const e=document.querySelector(s);'
      'Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,"value").set.call(e,v);'
      'e.dispatchEvent(new Event("input",{bubbles:true}))}'
      'put("input[autocomplete=username]",${jsonEncode(owner['email'])});'
      'put("input[autocomplete=current-password]",${jsonEncode(owner['password'])});'
      '})()',
    );
    owner.clear();
    await until(
      'form ready',
      () => flag(
        'location.origin==="$_origin" && location.pathname==="/login/email"'
        ' && !!document.querySelector("input[autocomplete=username]")?.value'
        ' && !!document.querySelector("input[autocomplete=current-password]")?.value'
        ' && !!document.querySelector("form button[type=submit]:enabled")',
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    await evaluate(
      'if(location.origin==="$_origin" && location.pathname==="/login/email")'
      'document.querySelector("form button[type=submit]:enabled").click()',
    );
    await until(
      'signed in',
      () => flag(
        'location.origin==="$_origin" && ["/home","/billing"].includes(location.pathname)',
      ),
    );

    // Compare the authenticated API to the freshly created office. Only a boolean
    // crosses back to the test, never the session or the response contents.
    Future<void> verifyOffice() async {
      await evaluate(
        'window.__verifiedTrial=false;'
        'void (async()=>{const get=async(path)=>{'
        'const r=await fetch(path,{cache:"no-store"});'
        'if(r.status!==200||r.redirected)throw Error();return await r.json()};'
        'const current=await get("/api/offices/current");'
        'const active=await get("/api/subscriptions/launch-promotion");'
        'window.__verifiedTrial=current.officeId===$office && '
        'active.application?.issuedTrial?.memberLimit===3 && '
        'active.application?.canApply===false})()',
      );
      await until('active office', () => flag('window.__verifiedTrial===true'));
    }

    await verifyOffice();

    await until(
      'mobile menu',
      () => flag('!!document.querySelector("nav[data-mobile-tab-bar=shown]")'),
    );
    for (final target in ['/customers', '/properties']) {
      final link = 'document.querySelector(\'nav[data-mobile-tab-bar=shown] a[href="$target"]\')';
      await until('tab $target', () => flag('!!$link?.offsetWidth'));
      await evaluate('$link.click()');
      await path(target);
    }

    // Recreate the app view while authenticated. The new WebView must recover
    // its section and confirm the same trial with the server without signing in.
    await until(
      'last menu',
      () async => await shell().lastSection.restorePath() == '/properties',
    );
    final previousEngine = shell().engine;
    await evaluate('window.previousView = true');
    await shell().onPaused();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpWidget(app.buildApp(config));
    await until('reopened', () => find.byType(ShellScreen).evaluate().isNotEmpty);
    await path('/properties');
    expect(identical(previousEngine, shell().engine), isFalse);
    expect(await flag('window.previousView !== true'), isTrue);
    await verifyOffice();

    for (final route in const ['/billing', ...savedBillingRoutes]) {
      await shell().engine!.load(Uri.parse('$_origin$route'));
      await path(route);
      final visible = route == '/billing/card'
          ? cardDetailsVisible
          : subscriptionRightsVisible;
      await until('member rights', () => flag(visible));
      expect(await flag(purchaseActionsAbsent), isTrue);
    }

    // This office has a free trial only. The real invoice list must report the
    // empty state while preserving access to refund history.
    await shell().engine!.load(Uri.parse('$_origin/billing/invoices'));
    await path('/billing/invoices');
    await until(
      'invoice history',
      () => flag(
        'document.body.innerText.includes("아직 결제 내역이 없습니다.") && '
        'Array.from(document.links).some((a)=>a.origin===location.origin && '
        'a.pathname==="/billing/refunds" && a.offsetWidth>0 && a.offsetHeight>0)',
      ),
    );
    expect(await flag(purchaseActionsAbsent), isTrue);

    await shell().engine!.load(Uri.parse('$_origin/home'));
    await path('/home');

    // Trigger logout in the page and require both WebView disposal and server rejection.
    final before = shell().epoch;
    const account = 'Array.from(document.querySelectorAll("button[aria-controls]"))'
        '.find((b)=>b.innerText.includes("내 계정"))';
    const logout = 'Array.from(document.querySelectorAll("button"))'
        '.find((b)=>b.innerText.trim()==="로그아웃")';
    await until('account menu', () => flag('!!($account)'));
    await evaluate('$account.click()');
    await until('logout', () => flag('!!($logout)'));
    await evaluate('$logout.click()');
    await until('new engine', () => shell().epoch > before);
    await path('/login');
    await evaluate(
      'void fetch("/api/offices/current",{cache:"no-store"})'
      '.then((r)=>{window.__signedOut=r.status===401})',
    );
    await until('access withdrawn', () => flag('window.__signedOut===true'));
    expect(await shell().engine!.canGoBack(), isFalse);
  }, timeout: const Timeout(Duration(minutes: 8)));
}
