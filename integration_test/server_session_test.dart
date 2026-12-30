import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:sairo_mobile/main.dart' as app;
import 'package:sairo_mobile/shell/app_environment.dart';
import 'package:sairo_mobile/shell/shell_controller.dart';
import 'package:sairo_mobile/shell/shell_screen.dart';

// This verification branch runs against a disposable FE, BE, Redis and DB.
// No production URLs, session keys, or real accounts enter the emulator.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('disposable server session survives one renderer restart', (tester) async {
    const origin = 'http://localhost:3000';
    expect(appFlavor, 'internal');
    expect(Platform.isAndroid, isTrue);
    final config = AppConfig.resolve(
      flavor: appFlavor,
      release: false,
      webOrigin: origin,
    ) as ShellConfig;
    expect(config.channel, AppChannel.test);
    expect(config.versionPolicyBase, origin);
    await tester.pumpWidget(app.buildApp(config));
    ShellController shell() => tester
        .state<ShellScreenState>(find.byType(ShellScreen, skipOffstage: false))
        .controller;

    Future<void> wait(String step, Future<bool> Function() condition) async {
      final end = DateTime.now().add(const Duration(seconds: 60));
      while (DateTime.now().isBefore(end)) {
        await tester.pump(const Duration(milliseconds: 250));
        if (await condition()) {
          // Only fixed labels may leave this test.
          print('DEVICE_OK $step'); // ignore: avoid_print
          return;
        }
      }
      print('DEVICE_FAIL $step'); // ignore: avoid_print
      fail('missing disposable session assertion');
    }

    Future<void> check(String label, String expression) => wait(
      label,
      () async => await shell().engine?.evaluateFlag(
        'location.origin === "$origin" && ($expression)',
      ) ?? false,
    );
    Future<void> run(String script) => shell().engine!.evaluate(script);
    await wait('shell', () async => find.byType(ShellScreen).evaluate().isNotEmpty);
    await check('login', 'location.pathname === "/login" && !!window.__SAIRO_APP__');
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    final req = await client.getUrl(Uri.parse('http://localhost:8081/fixture'));
    req.followRedirects = false;
    final response = await req.close();
    expect(response.statusCode, 200);
    final fixture = jsonDecode(await utf8.decodeStream(response)) as Map<String, dynamic>;
    client.close();
    final office = fixture['office'] as int;
    const probe = MethodChannel('agency.sairo.shell.test');
    for (final role in ['OWNER', 'DEPUTY']) {
      await shell().engine!.load(Uri.parse('$origin/login/email'));
      await check('login_fields', 'location.pathname === "/login/email" && '
          '!!document.querySelector("input[autocomplete=current-password]")');
      await tester.pump(const Duration(seconds: 1));
      await run('''
        (function() {
          if (location.origin !== "$origin" || location.pathname !== "/login/email") return;
          function set(selector, value) {
            const field = document.querySelector(selector);
            Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set.call(field, value);
            field.dispatchEvent(new Event('input', {bubbles:true}));
          }
          set("input[autocomplete=username]", ${jsonEncode(fixture[role])});
          set("input[autocomplete=current-password]", ${jsonEncode(fixture['sample'])});
          document.querySelector("form").requestSubmit();
        })()
      ''');
      await check('home_$role', 'location.pathname === "/home" && '
          '!!document.querySelector("nav[aria-label=\'주요 메뉴\']")');
      Future<void> verify(String stage) async {
        await run('''
          window.trialMatched = false;
          fetch('/api/auth/context', {cache:'no-store', redirect:'error'})
            .then(r => r.ok ? r.json() : null).then(data => {
              window.trialMatched = data && data.role === "$role"
                && data.officeId === $office && data.accessCondition === "ACTIVE";
            });
        ''');
        await check(stage, 'window.trialMatched === true');
      }
      await verify('context_$role');
      if (role == 'OWNER') {
        await shell().engine!.load(Uri.parse('$origin/properties'));
        await check('properties', 'location.pathname === "/properties" && '
            'document.readyState === "complete" && document.body.innerText.includes("매물 관리")');
        final previous = shell().engine;
        expect(await probe.invokeMethod<bool>('terminateLocalRenderer'), isTrue);
        await wait('replacement', () async =>
            shell().engine != null && !identical(shell().engine, previous));
        await check('restored', 'location.pathname === "/properties" && '
            'document.readyState === "complete" && document.body.innerText.includes("매물 관리")');
        await verify('restored_context');
      }
      final epoch = shell().epoch;
      const account = 'Array.from(document.querySelectorAll("button[aria-controls]"))'
          '.find(b => b.innerText.includes("내 계정"))';
      await check('account', '!!$account');
      await run('$account.click()');
      const exit = 'Array.from(document.querySelectorAll("button"))'
          '.find(b => b.innerText.trim() === "로그아웃")';
      await check('signout', '!!$exit');
      await run('$exit.click()');
      await wait('reset_$role', () async => shell().epoch > epoch &&
          shell().phase == ShellPhase.ready && shell().engine != null);
      await check('clean_$role', 'location.pathname === "/login" && '
          '!localStorage.getItem("sairo:session-principal:member")');
      await run('''
        window.trialSignedOut = false;
        fetch('/api/auth/context', {cache:'no-store', redirect:'error'})
          .then(r => { window.trialSignedOut = r.status === 401; });
      ''');
      await check('rejected_$role', 'window.trialSignedOut === true');
    }
    print('DEVICE_OK done'); // ignore: avoid_print
  }, timeout: const Timeout(Duration(minutes: 9)));
}
