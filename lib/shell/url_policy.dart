import 'package:flutter/foundation.dart' show visibleForTesting;

import 'app_schemes.dart';
import 'intent_uri.dart';

enum NavAction {
  /// 앱 안의 웹 화면에서 연다.
  inApp,

  /// 기기의 기본 브라우저로 연다.
  external,

  /// 허용 목록에 있는 다른 앱을 연다.
  openApp,

  /// 열지 않는다.
  block,
}

class NavVerdict {
  const NavVerdict(this.action, {this.intent});

  static const block = NavVerdict(NavAction.block);
  static const inApp = NavVerdict(NavAction.inApp);
  static const external = NavVerdict(NavAction.external);

  final NavAction action;

  /// Android `intent:` 주소일 때만 있다.
  final IntentUri? intent;
}

/// 웹 화면이 옮겨 가려는 주소를 판정한다. 주소를 기록하거나 외부로 보내지 않는다.
class UrlPolicy {
  UrlPolicy({required this.webOrigin, this.testPaymentHosts = const {}});

  /// 통합 시험이 토스 대신 쓰는 결제 시작 주소. 앱 코드에서는 넣지 않는다.
  @visibleForTesting
  final Set<String> testPaymentHosts;

  /// 계정 로그인 때문에 앱 안에서 열어야 하는 외부 화면.
  /// 이 출처에는 앱 기능 통로(브리지)가 연결되지 않는다.
  static const inAppHosts = {'kauth.kakao.com', 'accounts.kakao.com'};
  static const _tossDomain = 'tosspayments.com';

  // 결제창을 브라우저로 넘기지도 않는다. 영수증 조회는 기존 외부 경로로 연다.
  static NavVerdict? _processor(Uri uri, bool isMainFrame) {
    final host = uri.host.replaceFirst(RegExp(r'\.+$'), '');
    if (host != _tossDomain && !host.endsWith('.$_tossDomain')) return null;
    if (isMainFrame &&
        _isPlainHttps(uri) &&
        host == 'dashboard.tosspayments.com' &&
        (uri.path == '/sales-slip' || uri.path.startsWith('/sales-slip/'))) {
      return NavVerdict.external;
    }
    return NavVerdict.block;
  }

  static const _maxLength = 16384;

  final Uri webOrigin;

  bool isWebOrigin(Uri uri) =>
      (uri.isScheme('https') || uri.isScheme('http')) &&
      uri.host.isNotEmpty &&
      uri.userInfo.isEmpty &&
      uri.origin == webOrigin.origin;

  bool isWebOriginText(String? url) {
    final uri = url == null ? null : Uri.tryParse(url);
    return uri != null && isWebOrigin(uri);
  }

  static bool _isPlainHttps(Uri uri) =>
      uri.isScheme('https') && uri.port == 443 && uri.userInfo.isEmpty;

  /// 실제 결제창은 열지 않는다. 테스트에서만 예약된 예시 주소를 쓰도록 제한한다.
  bool isPaymentWindow(Uri uri) =>
      _isPlainHttps(uri) &&
      uri.host.endsWith('.example') &&
      testPaymentHosts.contains(uri.host);

  bool _isInAppPartner(Uri uri) =>
      (_isPlainHttps(uri) && inAppHosts.contains(uri.host)) ||
      isPaymentWindow(uri);

  /// 결제창이 넘긴 카드사·본인확인 화면으로 볼 수 있는 주소.
  /// 카드사 주소 목록은 공개되어 있지 않아 이름이 있는 공인 https 주소까지만 좁힌다.
  static bool _canContinuePayment(Uri uri) {
    if (!_isPlainHttps(uri)) return false;
    final host = uri.host;
    final isName =
        host.contains('.') &&
        !host.contains(':') &&
        RegExp(r'\.[a-z][a-z0-9-]*$').hasMatch(host);
    return isName &&
        !host.endsWith('.local') &&
        !host.endsWith('.localhost') &&
        host != 'sairo.agency' &&
        !host.endsWith('.sairo.agency') &&
        host != _tossDomain &&
        !host.endsWith('.$_tossDomain') &&
        !_storeHosts.contains(host);
  }

  static const _storeHosts = {'play.google.com', 'apps.apple.com'};

  /// [paymentOpen]은 결제 흐름이 진행 중인지다. 최상위 화면의 https 이동만 넓히고 나머지 판정은 같다.
  NavVerdict decide(
    String raw, {
    bool isMainFrame = true,
    bool paymentOpen = false,
  }) {
    if (raw.isEmpty || raw.length > _maxLength) return NavVerdict.block;
    final uri = Uri.tryParse(raw);
    if (uri == null) return NavVerdict.block;
    final scheme = uri.scheme;

    if (scheme == 'about') {
      return raw == 'about:blank' || (!isMainFrame && raw == 'about:srcdoc')
          ? NavVerdict.inApp
          : NavVerdict.block;
    }

    if (scheme == 'https' || scheme == 'http') {
      if (uri.host.isEmpty || uri.userInfo.isNotEmpty) return NavVerdict.block;
      if (isWebOrigin(uri)) return NavVerdict.inApp;
      // 내부 디버그의 동일 원점을 제외한 평문 링크는 시스템 브라우저로도 넘기지 않는다.
      if (scheme == 'http') return NavVerdict.block;
      final processor = _processor(uri, isMainFrame);
      if (processor != null) return processor;
      if (!isMainFrame) return NavVerdict.inApp;
      if (_isInAppPartner(uri)) return NavVerdict.inApp;
      if (testPaymentHosts.isNotEmpty && paymentOpen && _canContinuePayment(uri)) {
        return NavVerdict.inApp;
      }
      return NavVerdict.external;
    }

    if (!isMainFrame && (scheme == 'blob' || scheme == 'data')) {
      return NavVerdict.inApp;
    }

    if (scheme == 'intent') {
      final intent = IntentUri.tryParse(raw);
      if (intent == null) return NavVerdict.block;
      final package = intent.package;
      final targetScheme = intent.scheme;
      final allowed =
          (package == null || appPackages.contains(package)) &&
          (targetScheme == null
              ? package != null
              : isAllowedAppScheme(targetScheme));
      return allowed
          ? NavVerdict(NavAction.openApp, intent: intent)
          : NavVerdict.block;
    }

    if (contactSchemes.contains(scheme) ||
        storeSchemes.contains(scheme) ||
        isAllowedAppScheme(scheme)) {
      return const NavVerdict(NavAction.openApp);
    }
    // file, content, javascript, data, blob 등 나머지는 모두 막는다.
    return NavVerdict.block;
  }

  // 스토어 앱 링크에 등록한 회원용 화면만 허용한다.
  static final _memberPath = RegExp(
    r'^/(customers|properties|coordinations|contracts|tasks|notifications)'
    r'(?:/[a-zA-Z0-9_-]+)*/?$',
  );
  static const _entryPaths = {
    '/home',
    '/login',
    '/signup/verify-email',
    '/password/reset',
  };

  /// 앱 링크로 받은 주소. 방문자용 링크와 서버 API는 열지 않는다.
  Uri? resolveLink(String raw) {
    if (raw.length > _maxLength || raw.contains('\\')) return null;
    final uri = Uri.tryParse(raw);
    if (uri == null || !isWebOrigin(uri)) return null;
    return _entryPaths.contains(uri.path) || _memberPath.hasMatch(uri.path)
        ? uri
        : null;
  }

  // 웹의 notificationLink와 동기화한다. 알림은 가입·비밀번호 재설정 링크를 전달하지 않는다.
  static final _pushPath = RegExp(
    r'^/(customers|properties|coordinations|contracts|support)(/[1-9][0-9]*)?$',
  );
  static const _pushMenus = {
    '/home',
    '/tasks',
    '/notifications',
    '/office/review',
    '/members/requests',
    '/members/owner-transfer',
    '/billing',
    '/billing/return-guide',
  };

  /// 푸시 알림이 전달한 화면 경로. 출처를 바꿀 수 없도록 경로만 받는다.
  Uri? resolvePushPath(String raw) {
    if (raw.length > 1024 || !raw.startsWith('/') || raw.startsWith('//')) {
      return null;
    }
    if (raw.contains('\\') || raw.contains(RegExp(r'[\x00-\x20]'))) return null;
    final Uri uri;
    try {
      uri = webOrigin.resolve(raw);
    } on FormatException {
      return null;
    }
    if (!isWebOrigin(uri) || uri.hasFragment) return null;
    if (uri.hasQuery &&
        !((uri.path == '/tasks' && uri.query == 'tab=mine') ||
            (uri.path == '/notifications' && uri.query == 'tab=visit-request'))) {
      return null;
    }
    return _pushMenus.contains(uri.path) || _pushPath.hasMatch(uri.path)
        ? uri
        : null;
  }
}
