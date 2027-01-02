import 'package:flutter_test/flutter_test.dart';
import 'package:sairo_mobile/shell/intent_uri.dart';
import 'package:sairo_mobile/shell/url_policy.dart';

void main() {
  final policy = UrlPolicy(webOrigin: Uri.parse('https://app.sairo.agency'));
  NavAction main(String url) => policy.decide(url).action;
  NavAction frame(String url) =>
      policy.decide(url, isMainFrame: false).action;

  test('승인된 웹 출처만 앱 안에서 연다', () {
    for (final url in [
      'https://app.sairo.agency/',
      'https://app.sairo.agency:443/customers/1?x=1#y',
      'https://APP.sairo.agency/home',
      'https://app.sairo.agency/billing/card/result?code=x',
    ]) {
      expect(main(url), NavAction.inApp, reason: url);
    }
  });

  test('비슷해 보이는 출처와 다른 포트는 앱 안에서 열지 않는다', () {
    for (final url in [
      'https://app.sairo.agency:8443/',
      'https://app.sairo.agency.evil.example/',
      'https://evil.example/https://app.sairo.agency/',
      'https://app-sairo.agency/',
      'https://api.sairo.agency/',
      'https://sairo.agency/',
      'https://www.example.com/',
    ]) {
      expect(main(url), NavAction.external, reason: url);
    }
    for (final url in [
      'http://app.sairo.agency/',
      'http://example.com/',
      'http://kauth.kakao.com/',
      'https://app.sairo.agency@evil.example/',
      'https://user:pw@app.sairo.agency/',
      'https:///home',
      '',
      'https://app.sairo.agency/${'a' * 20000}',
    ]) {
      expect(main(url), NavAction.block, reason: url);
    }
  });

  test('카카오 로그인은 유지하고 외부 구매창은 차단한다', () {
    for (final url in [
      'https://kauth.kakao.com/oauth/authorize?x=1',
      'https://accounts.kakao.com/login',
    ]) {
      expect(main(url), NavAction.inApp, reason: url);
    }
    for (final url in [
      'https://kauth.kakao.com:444/',
      'https://kauth.kakao.com.evil.example/',
      'https://eviltosspayments.com/',
      'https://tosspayments.com.evil.example/',
      'https://dashboard.tosspayments.com/sales-slip',
      'https://www.kakao.com/',
    ]) {
      expect(main(url), NavAction.external, reason: url);
    }
  });

  test('PG 주소는 결제 상태, 프레임, 포트와 관계없이 거부한다', () {
    for (final url in [
      'https://payment-gateway.tosspayments.com/x',
      'https://payment-gateway-sandbox.tosspayments.com/x',
      'https://payment-widget.tosspayments.com:9443/',
      'https://payment-gateway.tosspayments.com./',
      'https://dashboard.tosspayments.com/checkout',
      'intent://pay#Intent;scheme=supertoss;package=com.kakao.talk;end',
    ]) {
      expect(main(url), NavAction.block);
      expect(frame(url), NavAction.block);
      expect(policy.decide(url, paymentOpen: true).action, NavAction.block);
    }
    for (final path in ['/billing', '/billing/invoices/1', '/support', '/exports']) {
      expect(main('https://app.sairo.agency$path'), NavAction.inApp);
    }
  });

  test('합성 결제 흐름에서도 이름 있는 공인 https 화면까지만 넓힌다', () {
    final simulated = UrlPolicy(
      webOrigin: policy.webOrigin,
      testPaymentHosts: const {'gateway.example'},
    );
    NavAction paying(String url, {bool main = true}) =>
        simulated.decide(url, isMainFrame: main, paymentOpen: true).action;
    expect(paying('https://ansimclick.card.co.kr/x'), NavAction.inApp);
    for (final url in [
      'https://ansimclick.card.co.kr:8443/',
      'https://192.168.0.1/',
      'https://[::1]/',
      'https://localhost/',
      'https://router.local/',
      'https://api.sairo.agency/',
      'https://dashboard.tosspayments.com/sales-slip',
      'https://play.google.com/store/apps/details?id=x',
    ]) {
      expect(paying(url), NavAction.external, reason: url);
    }
    for (final url in [
      'http://ansimclick.card.co.kr/',
      'https://user:pw@card.co.kr/',
      'file:///etc/hosts',
      'content://x/1',
      'javascript:alert(1)',
      'data:text/html,x',
      'unknownapp://x',
    ]) {
      expect(paying(url), NavAction.block, reason: url);
    }
    expect(policy.testPaymentHosts, isEmpty);
  });

  test('파일·스크립트·데이터 주소는 막는다', () {
    for (final url in [
      'file:///data/data/agency.sairo.sairo_mobile/x',
      'FILE:///etc/hosts',
      'content://media/external/1',
      'javascript:alert(1)',
      'JavaScript:alert(1)',
      'data:text/html,<b>x</b>',
      'blob:https://app.sairo.agency/x',
      'ws://example.com',
      'ftp://example.com',
      'chrome://settings',
      'about:config',
      'unknownapp://x',
    ]) {
      expect(main(url), NavAction.block, reason: url);
    }
    expect(main('about:blank'), NavAction.inApp);
  });

  test('하위 프레임은 https만 열고 평문과 파일은 막는다', () {
    expect(frame('https://payment-widget.tosspayments.com/'), NavAction.block);
    expect(frame('about:srcdoc'), NavAction.inApp);
    expect(frame('blob:https://app.sairo.agency/x'), NavAction.inApp);
    expect(frame('http://example.com/'), NavAction.block);
    expect(frame('file:///etc/hosts'), NavAction.block);
    expect(frame('supertoss://pay'), NavAction.block);
  });

  test('전화·문자·메일·스토어와 로그인 앱은 유지하고 결제 앱은 막는다', () {
    for (final url in [
      'tel:0212345678',
      'sms:01000000000',
      'mailto:a@example.com',
      'market://details?id=com.kakao.talk',
      'itms-apps://apps.apple.com/app/id1',
      'kakaotalk://inappbrowser',
    ]) {
      expect(main(url), NavAction.openApp, reason: url);
    }
    for (final url in [
      'supertoss://pay',
      'ispmobile://x',
      'com.wooricard.wcard://x',
      'mpocket.online.ansimclick://x',
      'shinhan-sr-ansimclick://x',
    ]) {
      expect(main(url), NavAction.block, reason: url);
    }
  });

  group('intent 주소', () {
    test('허용한 패키지만 열고 대체 주소를 함께 읽는다', () {
      final verdict = policy.decide(
        'intent://auth?x=1#Intent;scheme=kakaotalk;package=com.kakao.talk;'
        'S.browser_fallback_url=https%3A%2F%2Fexample.com%2Fa;end',
      );
      expect(verdict.action, NavAction.openApp);
      expect(verdict.intent!.package, 'com.kakao.talk');
      expect(verdict.intent!.fallback, 'https://example.com/a');
    });

    test('카카오톡 로그인처럼 동작과 부가 정보만 있는 주소도 읽는다', () {
      final verdict = policy.decide(
        'intent:#Intent;action=com.kakao.talk.intent.action.LOGIN;'
        'launchFlags=0x08880000;package=com.kakao.talk;'
        'S.com.kakao.sdk.talk.appKey=abc;i.version=1;B.flag=true;end',
      );
      expect(verdict.action, NavAction.openApp);
      expect(verdict.intent!.package, 'com.kakao.talk');
    });

    test('패키지가 없으면 스킴으로 판정한다', () {
      expect(
        main('intent://x#Intent;scheme=supertoss;end'),
        NavAction.block,
      );
      expect(main('intent://x#Intent;scheme=https;end'), NavAction.block);
      expect(main('intent://x#Intent;scheme=file;end'), NavAction.block);
    });

    test('모르는 패키지, 특정 화면 지정, 깨진 주소는 막는다', () {
      for (final url in [
        'intent://x#Intent;scheme=supertoss;package=com.evil.app;end',
        'intent://x#Intent;scheme=supertoss;component=com.kakao.talk/.A;end',
        'intent://x#Intent;package=com.kakao.talk;SEL;scheme=x;end',
        'intent://x#Intent;package=com.kakao.talk;package=com.evil.app;end',
        'intent://x#Intent;package=com.kakao.talk',
        'intent://x',
        'intent:#Intent;package=com.kakao.talk;S.a=%ZZ;end',
      ]) {
        expect(main(url), NavAction.block, reason: url);
      }
      expect(IntentUri.tryParse('https://example.com'), isNull);
    });
  });

  test('앱 링크와 푸시 경로는 승인된 화면으로만 이동한다', () {
    for (final path in [
      '/signup/verify-email',
      '/password/reset',
      '/contracts/42/documents',
      '/properties/77',
      '/coordinations/3/requests',
    ]) {
      expect(policy.resolveLink('https://app.sairo.agency$path')?.path, path);
    }
    expect(
      policy.resolveLink('https://app.sairo.agency/customers/1').toString(),
      'https://app.sairo.agency/customers/1',
    );
    for (final url in [
      'https://evil.example/home',
      'http://app.sairo.agency/home',
      'https://app.sairo.agency/api/auth/logout',
      'https://app.sairo.agency/visit/42',
      'https://app.sairo.agency/approver/42',
      'https://app.sairo.agency/customers-other/1',
      'https://app.sairo.agency/contracts/42%2Fdocuments',
      'https://app.sairo.agency/ops',
      'javascript:alert(1)',
      'tel:010',
    ]) {
      expect(policy.resolveLink(url), isNull, reason: url);
    }
    expect(
      policy.resolvePushPath('/tasks?tab=mine').toString(),
      'https://app.sairo.agency/tasks?tab=mine',
    );
    for (final path in [
      '/notifications?tab=visit-request',
      '/members/owner-transfer',
      '/office/review',
      '/support/42',
      '/billing/return-guide',
    ]) {
      expect(policy.resolvePushPath(path), policy.webOrigin.resolve(path));
    }
    for (final path in [
      '//evil.example/x',
      'https://evil.example',
      r'/\evil.example',
      '/api/me',
      '/password/reset',
      '/properties/42/edit',
      '/members/owner-transfer#test',
      '/tasks?tab=mine&extra=value',
      '/billing/card',
      '/a/../api/me',
      'tasks',
      '',
      '/a b',
    ]) {
      expect(policy.resolvePushPath(path), isNull, reason: path);
    }
  });
}
