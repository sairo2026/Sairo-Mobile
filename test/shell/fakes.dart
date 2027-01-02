import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:sairo_mobile/shell/external_opener.dart';
import 'package:sairo_mobile/shell/push_gateway.dart';
import 'package:sairo_mobile/shell/shell_engine.dart';
import 'package:sairo_mobile/shell/shell_native.dart';
import 'package:sairo_mobile/shell/shell_screen.dart';
import 'package:sairo_mobile/shell/url_policy.dart';

const testOrigin = 'https://app.sairo.agency';

class FakeEngine implements ShellEngine {
  FakeEngine(this.events, this.log, this.index);

  final ShellEngineEvents events;
  final List<String> log;
  final int index;
  final loaded = <String>[];
  final scripts = <String>[];
  bool hasHistory = false;
  bool dialogOpen = false;
  bool closed = false;

  @override
  Widget buildView(BuildContext context) => Text('웹 화면 $index');

  @override
  Future<void> load(Uri url) async => loaded.add('$url');

  @override
  Future<bool> canGoBack() async => hasHistory;

  @override
  Future<void> goBack() async => log.add('back');

  @override
  Future<bool> evaluateFlag(String script) async {
    final open = dialogOpen;
    dialogOpen = false;
    return open;
  }

  @override
  Future<void> evaluate(String script) async => scripts.add(script);

  @override
  Future<void> clearHttpCache() async => log.add('cache');

  @override
  Future<void> printPage() async => log.add('print');

  @override
  Future<void> close() async {
    closed = true;
    log.add('close');
  }

  void arrive(String path) {
    events.onPageStarted('$testOrigin$path');
    events.onPageFinished('$testOrigin$path');
    events.onProgress(100);
  }

  void post(
    String name, [
    Map<String, Object?> args = const {},
    String origin = testOrigin,
  ]) => events.onMessage(
    RawBridgeMessage(
      data: jsonEncode({'v': 1, 'name': name, 'args': args}),
      origin: origin,
      isMainFrame: true,
    ),
  );
}

class FakeNative implements ShellNative {
  FakeNative(this.log);

  final List<String> log;
  final linkEvents = StreamController<String>.broadcast(sync: true);
  String? initialLink;
  bool failClear = false;
  OpenAppResult intentResult = OpenAppResult.opened;
  final intents = <String>[];

  @override
  Future<bool> attach({
    required int viewId,
    required Uri webOrigin,
    required String script,
    required String bridgeName,
    required ShellViewListener listener,
  }) async => true;

  @override
  Future<void> detach(int viewId) async {}

  @override
  Future<void> clearWebData() async {
    log.add('clearWebData');
    if (failClear) throw const FileSystemException('fail');
  }

  @override
  Future<Directory> temporaryDirectory() async => Directory.systemTemp;

  @override
  Future<void> clearTemporaryFiles() async => log.add('clearFiles');

  @override
  Future<bool> saveFile(String path, String name, String mime) async => true;

  @override
  Future<void> shareFile(String path, String name, String mime) async {}

  @override
  Future<List<String>> pickFiles(FilePickRequest request) async => [
    'content://picked/1',
  ];

  @override
  Future<OpenAppResult> openIntent(String url) async {
    intents.add(url);
    return intentResult;
  }

  @override
  Future<void> openSettings() async => log.add('settings');

  @override
  Future<void> printPage(int viewId) async {}

  @override
  Future<String?> takeInitialLink() async => initialLink;

  @override
  Stream<String> get links => linkEvents.stream;
}

class FakeOpener implements ExternalOpener {
  final opened = <String>[];
  bool succeed = true;

  @override
  Future<bool> open(String url) async {
    opened.add(url);
    return succeed;
  }
}

class FakePush implements PushGateway {
  FakePush(this.log);

  final List<String> log;
  final paths = StreamController<String>.broadcast(sync: true);

  @override
  Future<void> unregister() async => log.add('push');

  @override
  Stream<String> get openedPaths => paths.stream;
}

/// 한 시험에서 쓰는 대역 묶음.
class ShellBench {
  ShellBench({this.policy});

  final UrlPolicy? policy;
  final log = <String>[];
  final engines = <FakeEngine>[];
  late final native = FakeNative(log);
  late final push = FakePush(log);
  final opener = FakeOpener();
  Object? createError;

  /// 웹 화면을 만드는 데 걸리는 시간을 흉내 낸다.
  Completer<void>? holdEngine;

  FakeEngine get engine => engines.last;

  late final services = ShellServices(
    webOrigin: Uri.parse(testOrigin),
    policy: policy,
    native: native,
    opener: opener,
    push: push,
    createEngine: (events) async {
      await holdEngine?.future;
      if (createError case final error?) throw error;
      final engine = FakeEngine(events, log, engines.length);
      engines.add(engine);
      return engine;
    },
  );
}
