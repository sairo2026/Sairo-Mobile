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
  UrlPolicy({required this.webOrigin});

  /// 로그인과 카드 등록 때문에 앱 안에서 열어야 하는 외부 화면.
  /// 이 출처에는 앱 기능 통로(브리지)가 연결되지 않는다.
  static const inAppHosts = {'kauth.kakao.com', 'accounts.kakao.com'};
  static const _tossDomain = 'tosspayments.com';

  /// 토스의 안내·관리 사이트는 결제창이 아니므로 기본 브라우저로 연다.
  static const _tossExternalHosts = {
    'tosspayments.com',
    'www.tosspayments.com',
    'docs.tosspayments.com',
    'dashboard.tosspayments.com',
    'developers.tosspayments.com',
  };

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

  static bool _isInAppPartner(Uri uri) {
    if (!uri.isScheme('https') || uri.port != 443) return false;
    final host = uri.host;
    if (inAppHosts.contains(host)) return true;
    return host.endsWith('.$_tossDomain') && !_tossExternalHosts.contains(host);
  }

  NavVerdict decide(String raw, {bool isMainFrame = true}) {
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
      // 하위 프레임의 https 출처는 웹의 콘텐츠 보안 정책이 정한다. 평문은 앱에서도 막는다.
      if (!isMainFrame) {
        return scheme == 'https' ? NavVerdict.inApp : NavVerdict.block;
      }
      if (_isInAppPartner(uri)) return NavVerdict.inApp;
      return NavVerdict.external;
    }

    if (!isMainFrame && (scheme == 'blob' || scheme == 'data')) {
      return NavVerdict.inApp;
    }

    if (scheme == 'intent') {
      final intent = IntentUri.tryParse(raw);
      if (intent == null) return NavVerdict.block;
      final package = intent.package;
      final allowed = package != null
          ? appPackages.contains(package)
          : intent.scheme != null && isAllowedAppScheme(intent.scheme!);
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

  /// 앱 링크로 받은 주소. 승인된 웹 출처의 화면만 열고 서버 API 경로는 열지 않는다.
  Uri? resolveLink(String raw) {
    if (raw.length > _maxLength) return null;
    final uri = Uri.tryParse(raw);
    if (uri == null || !isWebOrigin(uri) || _isApiPath(uri.path)) return null;
    return uri;
  }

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
    return isWebOrigin(uri) && !_isApiPath(uri.path) ? uri : null;
  }

  static bool _isApiPath(String path) =>
      path == '/api' || path.startsWith('/api/');
}
