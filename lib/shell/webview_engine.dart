import 'package:flutter/widgets.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';
import 'package:webview_flutter_wkwebview/webview_flutter_wkwebview.dart';

import 'shell_engine.dart';
import 'shell_native.dart';
import 'shell_script.dart';

/// 지금 화면의 최상위 문서를 다 불러왔는지.
class _PageState {
  bool finished = false;

  /// 웹 화면 프로세스가 종료돼 더 다룰 수 없다.
  bool dead = false;
}

/// Android WebView와 iOS WKWebView를 여는 구현.
class WebViewEngine implements ShellEngine {
  WebViewEngine._(this._controller, this._native, this._viewId, this._page);

  final WebViewController _controller;
  final ShellNative _native;
  final int _viewId;
  final _PageState _page;

  static Future<WebViewEngine> create({
    required ShellEngineEvents events,
    required ShellNative native,
    required Uri webOrigin,
  }) async {
    final isApple = WebViewPlatform.instance is WebKitWebViewPlatform;
    final controller = WebViewController.fromPlatformCreationParams(
      isApple
          ? WebKitWebViewControllerCreationParams(
              allowsInlineMediaPlayback: true,
            )
          : const PlatformWebViewControllerCreationParams(),
      // 웹은 카메라·마이크 직접 접근을 쓰지 않는다(Permissions-Policy). 사진은 파일 선택으로만 받는다.
      onPermissionRequest: (request) => request.deny(),
    );
    final version = (await PackageInfo.fromPlatform()).version;
    final platformName = isApple ? 'ios' : 'android';
    final agent = await controller.getUserAgent();
    await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
    await controller.setUserAgent(
      [
        ?agent,
        shellUserAgentSuffix(platform: platformName, version: version),
      ].join(' '),
    );

    var pageUrl = '';
    final page = _PageState();
    // Android는 서버 오류 응답을 화면 이동이 확정되기 전에 알린다. 주소로 짝을 맞춘다.
    final failedUrls = <Uri>{};
    Uri address(String url) => Uri.parse(url).removeFragment();
    await controller.setNavigationDelegate(
      NavigationDelegate(
        onNavigationRequest: (request) async {
          if (request.isMainFrame) failedUrls.clear();
          final allowed = await events.onNavigation(
            request.url,
            isMainFrame: request.isMainFrame,
          );
          // 이동 중에 난 인증서 오류를 이전 화면의 이미지 오류와 구분한다.
          if (allowed && request.isMainFrame) page.finished = false;
          return allowed
              ? NavigationDecision.navigate
              : NavigationDecision.prevent;
        },
        onPageStarted: (url) {
          pageUrl = url;
          page.finished = false;
          events.onPageStarted(url);
        },
        onPageFinished: (url) {
          page.finished = true;
          events.onPageFinished(url);
          if (failedUrls.contains(address(url))) {
            events.onFailure(LoadFailure.server, url);
          }
          failedUrls.clear();
        },
        onUrlChange: (change) {
          if (change.url case final url?) events.onUrlChange(url);
        },
        onProgress: events.onProgress,
        onWebResourceError: (error) {
          if (error.isForMainFrame == false) return;
          final failure = classifyWebError(error, isApple: isApple);
          if (failure != null) events.onFailure(failure, error.url);
        },
        onHttpError: (error) {
          // iOS는 어느 프레임의 응답인지 알려 주지 않아 네이티브(mainFrameStatus)로 받는다.
          final url = error.request?.uri;
          final status = error.response?.statusCode ?? 0;
          if (!isApple && url != null && status >= 500) {
            failedUrls.add(url.removeFragment());
          }
        },
        // 인증서 오류는 항상 중단한다. 계속 진행(proceed)하는 코드는 두지 않는다.
        onSslAuthError: (error) {
          error.cancel();
          if (!page.finished) events.onFailure(LoadFailure.insecure, null);
        },
      ),
    );
    await controller.setOnJavaScriptAlertDialog(
      (request) => events.onAlert(request.message),
    );
    await controller.setOnJavaScriptConfirmDialog(
      (request) => events.onConfirm(request.message),
    );
    await controller.setOnJavaScriptTextInputDialog(
      (request) => events.onPrompt(request.message, request.defaultText),
    );

    final int viewId;
    final platform = controller.platform;
    if (platform is AndroidWebViewController) {
      viewId = platform.webViewIdentifier;
      await platform.setAllowFileAccess(false);
      await platform.setAllowContentAccess(false);
      await platform.setGeolocationEnabled(false);
      await platform.setMixedContentMode(MixedContentMode.neverAllow);
      await platform.setOverScrollMode(WebViewOverScrollMode.never);
      // 키보드와 안전 영역은 Flutter 화면이 한 번만 반영한다.
      await platform.setInsetsForWebContentToIgnore(const [
        AndroidWebViewInsets.systemBars,
        AndroidWebViewInsets.displayCutout,
        AndroidWebViewInsets.ime,
      ]);
      await platform.setOnShowFileSelector(
        (params) => events.onPickFiles(
          FilePickRequest(
            accept: params.acceptTypes,
            multiple: params.mode == FileSelectorMode.openMultiple,
            capture: params.isCaptureEnabled,
          ),
        ),
      );
    } else if (platform is WebKitWebViewController) {
      viewId = platform.webViewIdentifier;
      await platform.setAllowsBackForwardNavigationGestures(true);
    } else {
      throw UnsupportedError('Android와 iOS만 지원합니다.');
    }

    final script = buildShellScript(
      webOrigin: webOrigin,
      platform: platformName,
      version: version,
    );
    final attached = await native.attach(
      viewId: viewId,
      webOrigin: webOrigin,
      script: script,
      bridgeName: bridgeObjectName,
      listener: ShellViewListener(
        onMessage: events.onMessage,
        onDownload: events.onDownload,
        onMainFrameStatus: (status) {
          if (status >= 500) events.onFailure(LoadFailure.server, pageUrl);
        },
        onFrameNavigation: (url) => events.onNavigation(url, isMainFrame: false),
        onProcessGone: () {
          page.dead = true;
          events.onFailure(LoadFailure.crashed, null);
        },
      ),
    );
    // 브리지가 없으면 로그아웃을 알 수 없어 이전 자료를 지우지 못한다. 그런 기기에서는 열지 않는다.
    if (!attached) throw const UnsupportedWebView();
    return WebViewEngine._(controller, native, viewId, page);
  }

  /// 화면을 가릴 필요가 없는 중단(내려받기로 전환, 다른 이동으로 대체)이면 null이다.
  static LoadFailure? classifyWebError(
    WebResourceError error, {
    required bool isApple,
  }) {
    if (error.errorType == WebResourceErrorType.webContentProcessTerminated) {
      return LoadFailure.crashed;
    }
    if (isApple) {
      return switch (error.errorCode) {
        // 취소됨, 정책에 따라 중단됨, 플러그인이 처리함
        -999 || 102 || 204 => null,
        -1009 || -1003 || -1004 || -1005 || -1006 || -1020 =>
          LoadFailure.offline,
        -1001 => LoadFailure.timeout,
        -1022 || (<= -1200 && >= -1206) => LoadFailure.insecure,
        _ => LoadFailure.unknown,
      };
    }
    return switch (error.errorType) {
      WebResourceErrorType.hostLookup ||
      WebResourceErrorType.connect ||
      WebResourceErrorType.io => LoadFailure.offline,
      WebResourceErrorType.timeout => LoadFailure.timeout,
      WebResourceErrorType.failedSslHandshake => LoadFailure.insecure,
      _ => LoadFailure.unknown,
    };
  }

  @override
  Widget buildView(BuildContext context) =>
      WebViewWidget(controller: _controller);

  @override
  Future<void> load(Uri url) {
    _page.finished = false;
    return _controller.loadRequest(url);
  }

  @override
  Future<bool> canGoBack() => _controller.canGoBack();

  @override
  Future<void> goBack() => _controller.goBack();

  @override
  Future<bool> evaluateFlag(String script) async {
    final result = await _controller.runJavaScriptReturningResult(
      '($script) ? 1 : 0',
    );
    return result == 1 || result == 1.0 || result == true || result == '1';
  }

  @override
  Future<void> evaluate(String script) => _controller.runJavaScript(script);

  @override
  Future<void> clearHttpCache() => _controller.clearCache();

  @override
  Future<void> printPage() => _native.printPage(_viewId);

  @override
  Future<void> close() async {
    await _native.detach(_viewId);
    // WKWebView는 네이티브에서 탐색을 중지한다. 분리한 화면에 다시
    // 탐색 요청을 보내면 로그아웃과 웹 저장소 정리가 겹칠 수 있다.
    if (!_page.dead && _controller.platform is AndroidWebViewController) {
      await _controller.loadRequest(Uri.parse('about:blank'));
    }
  }
}
