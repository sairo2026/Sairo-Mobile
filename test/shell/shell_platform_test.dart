import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sairo_mobile/shell/app_schemes.dart';
import 'package:sairo_mobile/shell/shell_engine.dart';
import 'package:sairo_mobile/shell/shell_native.dart';
import 'package:sairo_mobile/shell/shell_script.dart';
import 'package:sairo_mobile/shell/webview_engine.dart';
import 'package:webview_flutter/webview_flutter.dart';

String read(String path) => File(path).readAsStringSync();

void main() {
  test('앱 실행 목록과 Android 선언이 같다', () {
    final manifest = read('android/app/src/main/AndroidManifest.xml');
    final declared = RegExp(
      r'<package android:name="([^"]+)"',
    ).allMatches(manifest).map((match) => match[1]).toSet();
    expect(declared, appPackages);
    expect(declared, {'com.kakao.talk'});
    expect(paymentSchemes.any(isAllowedAppScheme), isFalse);
  });

  test('릴리스 설정은 평문 연결을 허용하지 않고 앱 링크는 정식 앱에만 있다', () {
    final manifest = read('android/app/src/main/AndroidManifest.xml');
    expect(manifest, contains('android:usesCleartextTraffic="false"'));
    expect(manifest, isNot(contains('android.permission.CAMERA')));
    expect(manifest, isNot(contains('autoVerify')));
    expect(
      read('android/app/src/main/res/xml/network_security_config.xml'),
      isNot(contains('cleartextTrafficPermitted="true"')),
    );
    expect(
      read('android/app/src/production/AndroidManifest.xml'),
      contains('android:host="app.sairo.agency"'),
    );
    final plist = read('ios/Runner/Info.plist');
    expect(plist, isNot(contains('NSAllowsArbitraryLoads')));
    expect(plist, contains('NSCameraUsageDescription'));
  });

  test('인증서 오류를 무시하는 코드가 없다', () {
    final sources = [
      ...Directory('lib').listSync(recursive: true),
      ...Directory('ios/Runner').listSync(recursive: true),
      ...Directory('android/app/src').listSync(recursive: true),
    ].whereType<File>().where((file) {
      return ['.dart', '.kt', '.swift'].any(file.path.endsWith);
    });
    for (final file in sources) {
      final text = file.readAsStringSync();
      for (final bad in [
        '.proceed(',
        'badCertificateCallback',
        'serverTrust',
      ]) {
        expect(text, isNot(contains(bad)), reason: file.path);
      }
    }
  });

  test('인증서 오류는 플러그인의 중단 처리로 그대로 넘긴다', () {
    final client = read(
      'android/app/src/main/kotlin/agency/sairo/sairo_mobile/'
      'ShellWebViewClient.kt',
    );
    expect(
      client,
      contains('plugin.onReceivedSslError(view, handler, error)'),
    );
  });

  test('스크립트는 출처를 확인하고 쿠키를 읽지 않는다', () {
    final script = buildShellScript(
      webOrigin: Uri.parse('https://app.sairo.agency'),
      platform: 'android',
      version: '1.2.3',
    );
    expect(script, contains('window.location.origin !== config.origin'));
    expect(script, contains('window.top !== window'));
    expect(script, contains('"origin":"https://app.sairo.agency"'));
    expect(script, isNot(contains('document.cookie')));
    expect(
      shellUserAgentSuffix(platform: 'ios', version: '1.2.3'),
      'SairoApp/1.2.3 (ios; shell/1)',
    );
  });

  test('웹 엔진 오류를 안내 종류로 바꾼다', () {
    LoadFailure? apple(int code) => WebViewEngine.classifyWebError(
      WebResourceError(errorCode: code, description: ''),
      isApple: true,
    );
    expect(apple(-999), isNull);
    expect(apple(102), isNull);
    expect(apple(-1009), LoadFailure.offline);
    expect(apple(-1001), LoadFailure.timeout);
    expect(apple(-1202), LoadFailure.insecure);
    expect(apple(-1022), LoadFailure.insecure);
    expect(apple(-1), LoadFailure.unknown);
    LoadFailure? android(WebResourceErrorType type) =>
        WebViewEngine.classifyWebError(
          WebResourceError(errorCode: 0, description: '', errorType: type),
          isApple: false,
        );
    expect(android(WebResourceErrorType.hostLookup), LoadFailure.offline);
    expect(android(WebResourceErrorType.timeout), LoadFailure.timeout);
    expect(
      android(WebResourceErrorType.failedSslHandshake),
      LoadFailure.insecure,
    );
    expect(
      android(WebResourceErrorType.webContentProcessTerminated),
      LoadFailure.crashed,
    );
  });

  testWidgets('네이티브 이벤트는 형식이 맞고 붙어 있는 화면일 때만 전달한다', (tester) async {
    const channel = MethodChannel('agency.sairo.shell');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async => true);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final native = MethodChannelShellNative();
    final received = <String>[];
    await native.attach(
      viewId: 7,
      webOrigin: Uri.parse('https://app.sairo.agency'),
      script: '',
      bridgeName: 'x',
      listener: ShellViewListener(
        onMessage: (message) => received.add(message.data),
        onDownload: (request) => received.add(request.url),
        onMainFrameStatus: (status) => received.add('$status'),
        onFrameNavigation: (url) => received.add('frame $url'),
        onProcessGone: () => received.add('gone'),
      ),
    );
    Future<void> send(String method, Object? args) =>
        messenger.handlePlatformMessage(
          channel.name,
          channel.codec.encodeMethodCall(MethodCall(method, args)),
          (_) {},
        );
    const good = {
      'viewId': 7,
      'data': 'm',
      'origin': 'https://app.sairo.agency',
      'isMainFrame': true,
    };
    await send('message', good);
    await send('message', {...good, 'viewId': 8});
    await send('message', {...good, 'isMainFrame': 'yes'});
    await send('message', 'text');
    await send('download', {'viewId': 7, 'url': 'u'});
    await send('mainFrameStatus', {'viewId': 7, 'status': 503});
    await send('frameNavigation', {'viewId': 7, 'url': 'supertoss://a'});
    await send('processGone', {'viewId': 7});
    await native.detach(7);
    await send('message', good);
    expect(received, ['m', 'u', '503', 'frame supertoss://a', 'gone']);
  });
}
