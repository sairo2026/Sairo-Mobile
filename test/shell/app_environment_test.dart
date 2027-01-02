import 'package:flutter_test/flutter_test.dart';
import 'package:sairo_mobile/shell/app_environment.dart';

void main() {
  ConfigProblemKind? problem(AppConfig config) =>
      config is ConfigProblem ? config.kind : null;

  test('정식 릴리스 빌드는 코드에 고정한 운영 주소만 쓴다', () {
    final config = AppConfig.resolve(flavor: 'production', release: true);
    expect(config, isA<ShellConfig>());
    config as ShellConfig;
    expect(config.channel, AppChannel.production);
    expect(config.webOrigin.origin, productionWebOrigin);
    expect(config.versionPolicyBase, productionWebOrigin);
    expect(
      problem(
        AppConfig.resolve(
          flavor: 'production',
          release: true,
          webOrigin: 'https://trial.sairo.agency',
        ),
      ),
      ConfigProblemKind.productionOverridden,
    );
  });

  test('시험 빌드는 운영 웹과 서버를 가리키면 시작하지 않는다', () {
    for (final (flavor, release) in [
      ('internal', true),
      ('internal', false),
      ('production', false),
      (null, true),
      ('unknown', true),
    ]) {
      for (final host in productionHosts) {
        for (final origin in ['https://$host', 'https://${host.toUpperCase()}']) {
          expect(
            problem(
              AppConfig.resolve(
                flavor: flavor,
                release: release,
                webOrigin: origin,
              ),
            ),
            ConfigProblemKind.testUsesProduction,
            reason: '$flavor $release $origin',
          );
        }
      }
      expect(
        problem(AppConfig.resolve(flavor: flavor, release: release)),
        ConfigProblemKind.webOriginMissing,
      );
      expect(
        problem(
          AppConfig.resolve(
            flavor: flavor,
            release: release,
            webOrigin: 'https://trial.sairo.agency',
            apiBaseUrl: 'https://api.sairo.agency',
          ),
        ),
        ConfigProblemKind.testUsesProduction,
      );
    }
  });

  test('시험 주소는 경로나 계정이 없는 https 출처여야 한다', () {
    for (final bad in [
      'http://trial.sairo.agency',
      'https://app.sairo.agency.',
      'https://trial.sairo.agency:8443',
      'https://unknown.sairo.agency',
      'https://example.com',
      'https://user@trial.sairo.agency',
      'https://trial.sairo.agency/login',
      'https://trial.sairo.agency?x=1',
      'https://trial.sairo.agency#x',
      'file:///sdcard/index.html',
      'trial.sairo.agency',
    ]) {
      expect(
        problem(
          AppConfig.resolve(flavor: 'internal', release: true, webOrigin: bad),
        ),
        ConfigProblemKind.webOriginInvalid,
        reason: bad,
      );
    }
    final ok = AppConfig.resolve(
      flavor: 'internal',
      release: true,
      webOrigin: 'https://trial.sairo.agency/',
    );
    expect((ok as ShellConfig).webOrigin.toString(), 'https://trial.sairo.agency');
  });

  test('internal profile은 기기 내부 API와 웹 시험 주소를 거부한다', () {
    for (final url in [
      'http://localhost:3000',
      'http://127.0.0.1:3000',
      'https://localhost:9445',
    ]) {
      final web = AppConfig.resolve(
        flavor: 'internal',
        release: false,
        debug: false,
        webOrigin: url,
      );
      expect(problem(web), ConfigProblemKind.webOriginInvalid);
      final api = AppConfig.resolve(
        flavor: 'internal',
        release: false,
        debug: false,
        entry: 'native',
        apiBaseUrl: url,
      );
      expect(problem(api), ConfigProblemKind.apiInvalid);
    }
    final valid = AppConfig.resolve(
      flavor: 'internal',
      release: false,
      debug: false,
      webOrigin: trialOrigin,
    );
    expect((valid as ShellConfig).channel, AppChannel.test);
  });

  test('같은 기기의 평문 시험 서버는 internal 디버그 빌드에서만 연다', () {
    for (final local in ['http://localhost:3000', 'http://127.0.0.1:3000']) {
      final config = AppConfig.resolve(
        flavor: 'internal',
        release: false,
        webOrigin: local,
      );
      expect((config as ShellConfig).channel, AppChannel.test);
      for (final (flavor, release) in [
        ('internal', true),
        ('production', false),
        (null, false),
        (null, true),
      ]) {
        expect(
          problem(
            AppConfig.resolve(
              flavor: flavor,
              release: release,
              webOrigin: local,
            ),
          ),
          ConfigProblemKind.webOriginInvalid,
          reason: '$flavor $release',
        );
      }
    }
  });

  test('격리 TLS 서버도 정해진 내부 디버그 웹 포트에서만 연다', () {
    AppConfig trial(String url, {String? flavor = 'internal', bool release = false}) =>
        AppConfig.resolve(flavor: flavor, release: release, webOrigin: url);
    const local = 'https://localhost:9445';
    expect((trial(local) as ShellConfig).webOrigin.origin, local);
    for (final candidate in [
      trial('https://localhost'),
      trial('https://localhost:9446'),
      trial('https://127.0.0.1:9445'),
      trial('https://localhost:9445/other'),
      trial(local, release: true),
      trial(local, flavor: 'production'),
      trial(local, flavor: null),
    ]) {
      expect(problem(candidate), ConfigProblemKind.webOriginInvalid);
    }
    expect(
      problem(trial(local, flavor: 'production', release: true)),
      ConfigProblemKind.productionOverridden,
    );
  });

  test('정식 릴리스는 어떤 값을 넣어도 https 운영 원점 말고는 열지 않는다', () {
    for (final other in [
      'http://localhost:3000',
      'https://localhost',
      'http://app.sairo.agency',
      'https://app.sairo.agency/',
      'https://app.sairo.agency:8443',
      'https://trial.sairo.agency',
    ]) {
      expect(
        problem(
          AppConfig.resolve(
            flavor: 'production',
            release: true,
            webOrigin: other,
          ),
        ),
        ConfigProblemKind.productionOverridden,
        reason: other,
      );
    }
    final config = AppConfig.resolve(
      flavor: 'production',
      release: true,
      webOrigin: productionWebOrigin,
    );
    expect(
      (config as ShellConfig).webOrigin,
      Uri.parse('https://app.sairo.agency'),
    );
  });

  test('기존 네이티브 시험 앱에서 운영 서버 설정을 거부한다', () {
    AppConfig native({String api = productionApiOrigin}) =>
        AppConfig.resolve(
          flavor: 'production',
          release: false,
          entry: 'native',
          apiBaseUrl: api,
        );
    expect(problem(native()), ConfigProblemKind.testUsesProduction);
    expect(native(api: trialOrigin), isA<NativeConfig>());
    for (final bad in [
      'https://api.sairo.agency.',
      'https://trial.sairo.agency:8443',
      'https://trial.sairo.agency/api',
      'https://user@trial.sairo.agency',
      'https://trial.sairo.agency?test=1',
      'https://trial.sairo.agency#fragment',
      'http://localhost:8080',
      'https://other.example',
    ]) {
      expect(problem(native(api: bad)), ConfigProblemKind.apiInvalid, reason: bad);
    }
    expect(problem(native(api: '')), ConfigProblemKind.apiMissing);
    expect(
      problem(native(api: 'http://api.example.com')),
      ConfigProblemKind.apiInvalid,
    );
    expect(
      problem(
        AppConfig.resolve(flavor: 'internal', release: true, entry: 'other'),
      ),
      ConfigProblemKind.entryInvalid,
    );
  });

  test('웹 앱의 버전 조회 API도 빌드와 같은 환경에 둔다', () {
    AppConfig store(String api) => AppConfig.resolve(
      flavor: 'production',
      release: true,
      apiBaseUrl: api,
    );
    expect(problem(store(trialOrigin)), ConfigProblemKind.productionOverridden);
    expect(
      (store(productionApiOrigin) as ShellConfig).versionPolicyBase,
      productionApiOrigin,
    );
    final local = AppConfig.resolve(
      flavor: 'internal',
      release: false,
      webOrigin: 'http://localhost:3000',
      apiBaseUrl: 'http://127.0.0.1:8080',
    );
    expect((local as ShellConfig).versionPolicyBase, 'http://127.0.0.1:8080');
  });
}
