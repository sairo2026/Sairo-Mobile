import 'package:flutter/foundation.dart' show kDebugMode;

/// 운영 웹 주소. 정식 빌드는 이 값만 쓰며 빌드 인자로 바꿀 수 없다.
const productionWebOrigin = 'https://app.sairo.agency';
const productionApiOrigin = 'https://api.sairo.agency';
const trialOrigin = 'https://trial.sairo.agency';

/// 시험 빌드가 실수로 가리키면 안 되는 운영 호스트.
const productionHosts = {
  'sairo.agency',
  'www.sairo.agency',
  'app.sairo.agency',
  'api.sairo.agency',
  'ops.sairo.agency',
};

/// 앱이 여는 화면. 기본은 웹 껍데기(shell)이고, 기존 네이티브 화면은 빌드 인자로만 연다.
enum AppEntry { shell, native }

/// 정식(production) 판정은 정식 flavor의 릴리스 빌드일 때만 참이다. 나머지는 모두 시험 빌드다.
enum AppChannel { production, test }

sealed class AppConfig {
  const AppConfig();

  static const _loopback = {'localhost', '127.0.0.1'};

  /// 경로·자격 증명이 없는 순수 출처인지 확인하고 정규형으로 돌려준다.
  static Uri? parseOrigin(String raw, {required bool allowLoopbackHttp}) {
    final uri = Uri.tryParse(raw);
    if (uri == null || uri.host.isEmpty || uri.userInfo.isNotEmpty) return null;
    if (uri.hasQuery || uri.hasFragment) return null;
    if (uri.path.isNotEmpty && uri.path != '/') return null;
    final secure = uri.scheme == 'https';
    final loopback =
        allowLoopbackHttp &&
        uri.scheme == 'http' &&
        _loopback.contains(uri.host);
    if (!secure && !loopback) return null;
    return Uri.parse(uri.origin);
  }

  factory AppConfig.resolve({
    required String? flavor,
    required bool release,
    bool debug = kDebugMode,
    String entry = '',
    String webOrigin = '',
    String apiBaseUrl = '',
  }) {
    final channel = flavor == 'production' && release
        ? AppChannel.production
        : AppChannel.test;
    final isTest = channel == AppChannel.test;
    // Profile 빌드도 release가 아니므로 디버그 빌드 여부를 별도로 확인한다.
    final allowLocal = flavor == 'internal' && kDebugMode && debug && !release;

    Uri? api;
    if (apiBaseUrl.isNotEmpty) {
      api = parseOrigin(apiBaseUrl, allowLoopbackHttp: allowLocal);
      if (api == null) {
        return const ConfigProblem(ConfigProblemKind.apiInvalid);
      }
      if (isTest && productionHosts.contains(api.host)) {
        return const ConfigProblem(ConfigProblemKind.testUsesProduction);
      }
      if (isTest && api.isScheme('https') && api.origin != trialOrigin) {
        return const ConfigProblem(ConfigProblemKind.apiInvalid);
      }
      if (!isTest && api.origin != productionApiOrigin) {
        return const ConfigProblem(ConfigProblemKind.productionOverridden);
      }
    }

    switch (entry) {
      case 'native':
        if (api == null) {
          return const ConfigProblem(ConfigProblemKind.apiMissing);
        }
        return NativeConfig(channel: channel, apiBaseUrl: api.origin);
      case '' || 'shell':
        break;
      default:
        return const ConfigProblem(ConfigProblemKind.entryInvalid);
    }

    if (!isTest) {
      // 운영 주소는 코드에 고정한다. 다른 값을 넣은 정식 빌드는 시작하지 않는다.
      if (webOrigin.isNotEmpty && webOrigin != productionWebOrigin) {
        return const ConfigProblem(ConfigProblemKind.productionOverridden);
      }
      return ShellConfig(
        channel: channel,
        webOrigin: Uri.parse(productionWebOrigin),
        apiBaseUrl: api,
      );
    }

    if (webOrigin.isEmpty) {
      return const ConfigProblem(ConfigProblemKind.webOriginMissing);
    }
    // 같은 기기의 평문 시험 서버는 시험(internal) flavor의 디버그 빌드에서만 연다.
    final origin = parseOrigin(webOrigin, allowLoopbackHttp: allowLocal);
    if (origin == null) {
      return const ConfigProblem(ConfigProblemKind.webOriginInvalid);
    }
    if (productionHosts.contains(origin.host)) {
      return const ConfigProblem(ConfigProblemKind.testUsesProduction);
    }
    // 실서버 시험은 internal 디버그에서만 전용 로컬 TLS 포트를 쓴다.
    final localTrial = allowLocal && origin.origin == 'https://localhost:9445';
    if (origin.isScheme('https') &&
        origin.origin != trialOrigin &&
        !localTrial) {
      return const ConfigProblem(ConfigProblemKind.webOriginInvalid);
    }
    return ShellConfig(channel: channel, webOrigin: origin, apiBaseUrl: api);
  }
}

class ShellConfig extends AppConfig {
  const ShellConfig({
    required this.channel,
    required this.webOrigin,
    this.apiBaseUrl,
  });

  final AppChannel channel;
  final Uri webOrigin;

  /// 앱 버전 정책 조회에만 쓴다. 없으면 웹 출처의 `/api`를 쓴다(웹이 서버로 전달).
  final Uri? apiBaseUrl;

  String get versionPolicyBase => (apiBaseUrl ?? webOrigin).origin;
}

class NativeConfig extends AppConfig {
  const NativeConfig({required this.channel, required this.apiBaseUrl});

  final AppChannel channel;
  final String apiBaseUrl;
}

enum ConfigProblemKind {
  webOriginMissing('시험용 웹 주소(WEB_ORIGIN)가 없습니다.'),
  webOriginInvalid('시험용 웹 주소가 올바른 https 출처가 아닙니다.'),
  testUsesProduction('시험 빌드가 운영 서버를 가리켜 시작하지 않았습니다.'),
  productionOverridden('정식 빌드의 웹 주소를 다른 값으로 바꿀 수 없습니다.'),
  apiMissing('서버 주소가 설정되지 않았습니다.'),
  apiInvalid('서버 주소가 안전하지 않은 주소(https가 아님)입니다.'),
  entryInvalid('앱 시작 화면 설정(APP_ENTRY)을 알 수 없습니다.');

  const ConfigProblemKind(this.message);

  final String message;
}

class ConfigProblem extends AppConfig {
  const ConfigProblem(this.kind);

  final ConfigProblemKind kind;
}
