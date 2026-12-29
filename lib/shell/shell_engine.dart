import 'dart:async';

import 'package:flutter/widgets.dart';

import 'shell_native.dart';

enum LoadFailure {
  offline,
  timeout,

  /// 인증서를 확인하지 못했다. 계속 진행하는 방법은 제공하지 않는다.
  insecure,
  server,

  /// 허용 목록에 없는 주소로 옮겨 가려 했다.
  blocked,

  /// 웹 화면 프로세스가 종료됐다.
  crashed,

  /// 기기의 웹 구성 요소가 오래돼 보안 기능을 쓸 수 없다.
  unsupported,
  unknown,
}

class UnsupportedWebView implements Exception {
  const UnsupportedWebView();
}

/// 웹 화면에서 일어난 일을 받는 쪽.
class ShellEngineEvents {
  const ShellEngineEvents({
    required this.onNavigation,
    required this.onPageStarted,
    required this.onPageFinished,
    required this.onUrlChange,
    required this.onProgress,
    required this.onFailure,
    required this.onMessage,
    required this.onDownload,
    required this.onAlert,
    required this.onConfirm,
    required this.onPrompt,
    required this.onPickFiles,
  });

  /// 주소를 앱 안에서 열어도 되면 true. 앱 밖으로 여는 일은 받는 쪽이 한다.
  final FutureOr<bool> Function(String url, {required bool isMainFrame})
  onNavigation;
  final void Function(String url) onPageStarted;
  final void Function(String url) onPageFinished;
  final void Function(String url) onUrlChange;
  final void Function(int percent) onProgress;
  final void Function(LoadFailure failure, String? url) onFailure;
  final void Function(RawBridgeMessage message) onMessage;
  final void Function(DownloadRequest request) onDownload;
  final Future<void> Function(String message) onAlert;
  final Future<bool> Function(String message) onConfirm;
  final Future<String> Function(String message, String? initial) onPrompt;
  final Future<List<String>> Function(FilePickRequest request) onPickFiles;
}

/// 웹 화면 하나. 실제 구현은 WebViewEngine이고 시험에서는 대역을 쓴다.
abstract class ShellEngine {
  Widget buildView(BuildContext context);
  Future<void> load(Uri url);
  Future<bool> canGoBack();
  Future<void> goBack();

  /// 결과가 참인지 돌려준다.
  Future<bool> evaluateFlag(String script);
  Future<void> evaluate(String script);
  Future<void> clearHttpCache();
  Future<void> printPage();

  /// 화면을 비우고 네이티브 연결을 끊는다.
  Future<void> close();
}

typedef ShellEngineFactory =
    Future<ShellEngine> Function(ShellEngineEvents events);
