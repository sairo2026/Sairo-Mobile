import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

/// 네이티브가 전달한 브리지 원문. 보낸 문서의 출처는 네이티브가 웹 엔진에서 읽은 값이다.
class RawBridgeMessage {
  const RawBridgeMessage({
    required this.data,
    required this.origin,
    required this.isMainFrame,
  });

  final String data;
  final String origin;
  final bool isMainFrame;
}

/// 웹 엔진이 화면 대신 파일로 받으려는 응답.
class DownloadRequest {
  const DownloadRequest(this.url);
  final String url;
}

/// 한 웹 화면에서 오는 네이티브 이벤트를 받는 쪽.
class ShellViewListener {
  const ShellViewListener({
    required this.onMessage,
    required this.onDownload,
    required this.onMainFrameStatus,
    required this.onFrameNavigation,
    required this.onProcessGone,
  });

  final void Function(RawBridgeMessage message) onMessage;
  final void Function(DownloadRequest request) onDownload;
  final void Function(int status) onMainFrameStatus;

  /// Android에서 하위 프레임이 다른 앱을 열려고 했다. 프레임의 이동은 네이티브가 이미 막았다.
  final void Function(String url) onFrameNavigation;

  /// Android의 웹 화면 프로세스가 종료됐다. 이 화면은 다시 쓸 수 없다.
  final void Function() onProcessGone;
}

enum OpenAppResult { opened, notInstalled }

class FilePickRequest {
  const FilePickRequest({
    required this.accept,
    required this.multiple,
    required this.capture,
  });

  final List<String> accept;
  final bool multiple;
  final bool capture;
}

/// 웹 껍데기에 필요한 기기 기능. 시험에서는 대역으로 바꾼다.
abstract class ShellNative {
  /// [viewId] 웹 화면에 보안 설정과 브리지를 붙인다. 문서 시작 스크립트까지 붙었으면 true.
  Future<bool> attach({
    required int viewId,
    required Uri webOrigin,
    required String script,
    required String bridgeName,
    required ShellViewListener listener,
  });

  Future<void> detach(int viewId);

  /// 쿠키·저장소·캐시·서비스 워커 등 웹이 기기에 남긴 자료를 모두 지운다.
  Future<void> clearWebData();

  /// 앱 전용 임시 폴더(내려받은 파일·촬영 사진).
  Future<Directory> temporaryDirectory();
  Future<void> clearTemporaryFiles();

  Future<bool> saveFile(String path, String name, String mime);
  Future<void> shareFile(String path, String name, String mime);

  /// Android 파일 선택 창. 고른 파일의 content 주소를 돌려준다.
  Future<List<String>> pickFiles(FilePickRequest request);

  /// Android `intent:` 주소를 연다.
  Future<OpenAppResult> openIntent(String url);

  Future<void> openSettings();
  Future<void> printPage(int viewId);

  /// 앱을 열게 한 링크. 한 번만 돌려준다.
  Future<String?> takeInitialLink();
  Stream<String> get links;
}

class MethodChannelShellNative implements ShellNative {
  MethodChannelShellNative() {
    _channel.setMethodCallHandler(_onCall);
  }

  static const _channel = MethodChannel('agency.sairo.shell');

  final _listeners = <int, ShellViewListener>{};
  final _links = StreamController<String>.broadcast();

  Future<void> _onCall(MethodCall call) async {
    final args = call.arguments;
    if (args is! Map) return;
    if (call.method == 'link') {
      if (args['url'] case final String url) _links.add(url);
      return;
    }
    final listener = _listeners[args['viewId']];
    if (listener == null) return;
    switch (call.method) {
      case 'message':
        if (args case {
          'data': final String data,
          'origin': final String origin,
          'isMainFrame': final bool isMainFrame,
        }) {
          listener.onMessage(
            RawBridgeMessage(
              data: data,
              origin: origin,
              isMainFrame: isMainFrame,
            ),
          );
        }
      case 'download':
        if (args['url'] case final String url) {
          listener.onDownload(DownloadRequest(url));
        }
      case 'mainFrameStatus':
        if (args['status'] case final int status) {
          listener.onMainFrameStatus(status);
        }
      case 'frameNavigation':
        if (args['url'] case final String url) listener.onFrameNavigation(url);
      case 'processGone':
        listener.onProcessGone();
    }
  }

  @override
  Future<bool> attach({
    required int viewId,
    required Uri webOrigin,
    required String script,
    required String bridgeName,
    required ShellViewListener listener,
  }) async {
    _listeners[viewId] = listener;
    final attached = await _channel.invokeMethod<bool>('attach', {
      'viewId': viewId,
      'origin': webOrigin.origin,
      'script': script,
      'bridgeName': bridgeName,
    });
    return attached ?? false;
  }

  @override
  Future<void> detach(int viewId) {
    _listeners.remove(viewId);
    return _channel.invokeMethod<void>('detach', {'viewId': viewId});
  }

  @override
  Future<void> clearWebData() => _channel.invokeMethod<void>('clearWebData');

  @override
  Future<Directory> temporaryDirectory() async {
    final path = await _channel.invokeMethod<String>('temporaryDirectory');
    return Directory(path!);
  }

  @override
  Future<void> clearTemporaryFiles() =>
      _channel.invokeMethod<void>('clearTemporaryFiles');

  @override
  Future<bool> saveFile(String path, String name, String mime) async {
    final saved = await _channel.invokeMethod<bool>('saveFile', {
      'path': path,
      'name': name,
      'mime': mime,
    });
    return saved ?? false;
  }

  @override
  Future<void> shareFile(String path, String name, String mime) =>
      _channel.invokeMethod<void>('shareFile', {
        'path': path,
        'name': name,
        'mime': mime,
      });

  @override
  Future<List<String>> pickFiles(FilePickRequest request) async {
    final files = await _channel.invokeListMethod<String>('pickFiles', {
      'accept': request.accept,
      'multiple': request.multiple,
      'capture': request.capture,
    });
    return files ?? const [];
  }

  @override
  Future<OpenAppResult> openIntent(String url) async {
    final opened = await _channel.invokeMethod<bool>('openIntent', {'url': url});
    return opened == true ? OpenAppResult.opened : OpenAppResult.notInstalled;
  }

  @override
  Future<void> openSettings() => _channel.invokeMethod<void>('openSettings');

  @override
  Future<void> printPage(int viewId) =>
      _channel.invokeMethod<void>('printPage', {'viewId': viewId});

  @override
  Future<String?> takeInitialLink() =>
      _channel.invokeMethod<String>('takeInitialLink');

  @override
  Stream<String> get links => _links.stream;
}
