import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/services.dart' show SystemNavigator;
import 'package:material_ui/material_ui.dart';

import '../app/theme.dart';
import '../core/widgets/status_views.dart';
import 'download_assembler.dart';
import 'external_opener.dart';
import 'last_section_store.dart';
import 'push_gateway.dart';
import 'session_cleaner.dart';
import 'shell_controller.dart';
import 'shell_engine.dart';
import 'shell_native.dart';
import 'shell_status_view.dart';
import 'url_policy.dart';
import 'webview_engine.dart';

/// 웹 껍데기가 쓰는 기기 기능 묶음. 시험에서는 일부를 대역으로 바꾼다.
class ShellServices {
  ShellServices({
    required this.webOrigin,
    required this.native,
    this.opener = const SystemExternalOpener(),
    this.push = const NoPushGateway(),
    LastSectionStore? lastSection,
    ShellEngineFactory? createEngine,
    this.presentFile,
    UrlPolicy? policy,
  }) : policy = policy ?? UrlPolicy(webOrigin: webOrigin),
       lastSection = lastSection ?? LastSectionStore(),
       createEngine =
           createEngine ??
           ((events) => WebViewEngine.create(
             events: events,
             native: native,
             webOrigin: webOrigin,
           ));

  final Uri webOrigin;
  final UrlPolicy policy;
  final ShellNative native;
  final ExternalOpener opener;
  final PushGateway push;
  final LastSectionStore lastSection;
  final _fileSheets = <Route<bool>>{};
  final ShellEngineFactory createEngine;

  /// 통합 시험이 저장 창 대신 받은 파일을 확인할 때 쓴다.
  final Future<void> Function(DownloadedFile file)? presentFile;
}

class ShellScreen extends StatefulWidget {
  const ShellScreen({
    super.key,
    required this.services,
    this.windowUrl,
    this.onSignedOut,
    this.onExpired,
    this.exitApp = SystemNavigator.pop,
  });

  final ShellServices services;

  /// 있으면 첫 창 위에 겹쳐 연 창이다.
  final Uri? windowUrl;
  final VoidCallback? onSignedOut;
  final VoidCallback? onExpired;
  final Future<void> Function() exitApp;

  @override
  State<ShellScreen> createState() => ShellScreenState();
}

class ShellScreenState extends State<ShellScreen> implements ShellUi {
  late final ShellController controller;
  late final AppLifecycleListener _lifecycle;
  final _windows = <Route<void>>[];

  DateTime? _lastBackAt;

  bool get _isWindow => widget.windowUrl != null;

  @override
  void initState() {
    super.initState();
    final services = widget.services;
    controller = ShellController(
      policy: services.policy,
      createEngine: services.createEngine,
      native: services.native,
      opener: services.opener,
      cleaner: SessionCleaner(
        native: services.native,
        push: services.push,
        lastSection: services.lastSection,
      ),
      lastSection: services.lastSection,
      push: services.push,
      ui: this,
      initialUrl: widget.windowUrl,
    );
    _lifecycle = AppLifecycleListener(
      onHide: () => unawaited(controller.onPaused()),
    );
    unawaited(controller.start());
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    controller.dispose();
    super.dispose();
  }

  Future<void> _onBack() async {
    if (await controller.goBack() || !mounted) return;
    if (_isWindow) {
      Navigator.of(context).pop();
      return;
    }
    final now = DateTime.now();
    final last = _lastBackAt;
    if (last != null && now.difference(last) < const Duration(seconds: 2)) {
      await widget.exitApp();
      return;
    }
    _lastBackAt = now;
    showNotice('한 번 더 누르면 앱이 닫힙니다.');
  }

  // ---- ShellUi ----

  @override
  void showNotice(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          duration: const Duration(seconds: 2),
        ),
      );
  }

  @override
  Future<void> showFile(DownloadedFile file) async {
    final present = widget.services.presentFile;
    if (present != null) return present(file);
    if (!mounted) return;
    final native = widget.services.native;
    final isApple = defaultTargetPlatform == TargetPlatform.iOS;
    if (isApple) {
      // iOS 공유 창에는 '파일에 저장'이 함께 있다.
      await native.shareFile(file.path, file.name, file.mime);
      return;
    }
    final epoch = controller.epoch;
    final sheets = widget.services._fileSheets;
    final navigator = Navigator.of(context);
    Route<bool>? currentSheet;
    final share = await showModalBottomSheet<bool>(
      context: context,
      builder: (context) {
        final route = ModalRoute.of<bool>(context);
        if (route != null) {
          currentSheet = route;
          sheets.add(route);
        }
        if (!mounted || !controller.canUseFiles || epoch != controller.epoch) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (route != null && route.isActive && navigator.mounted) {
              navigator.removeRoute(route);
            }
          });
          return const SizedBox.shrink();
        }
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                title: Text(
                  file.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              ListTile(
                leading: const Icon(Icons.download),
                title: const Text('기기에 저장'),
                onTap: () => Navigator.of(context).pop(false),
              ),
              ListTile(
                leading: const Icon(Icons.share),
                title: const Text('다른 앱으로 보내기'),
                onTap: () => Navigator.of(context).pop(true),
              ),
            ],
          ),
        );
      },
    );
    sheets.remove(currentSheet);
    if (share == null ||
        !mounted ||
        !controller.canUseFiles ||
        epoch != controller.epoch) {
      return;
    }
    if (share) return native.shareFile(file.path, file.name, file.mime);
    if (await native.saveFile(file.path, file.name, file.mime)) {
      showNotice('파일을 저장했습니다.');
    }
  }

  @override
  Future<bool> askInstall({required bool canOpenStore}) async {
    if (!mounted) return false;
    final answer = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('앱을 열 수 없습니다'),
        content: Text(
          canOpenStore
              ? '필요한 앱이 설치되어 있지 않습니다. 스토어에서 설치한 뒤 다시 시도해 주세요.'
              : '필요한 앱이 설치되어 있지 않거나 이 기기에서 열 수 없습니다. 앱을 설치한 뒤 다시 시도해 주세요.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('닫기'),
          ),
          if (canOpenStore)
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('스토어 열기'),
            ),
        ],
      ),
    );
    return answer ?? false;
  }

  @override
  Future<void> showAlert(String message) async {
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        content: SingleChildScrollView(child: Text(message)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('확인'),
          ),
        ],
      ),
    );
  }

  @override
  Future<bool> askConfirm(String message) async {
    if (!mounted) return false;
    final answer = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        content: SingleChildScrollView(child: Text(message)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('취소'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('확인'),
          ),
        ],
      ),
    );
    return answer ?? false;
  }

  @override
  Future<String> askText(String message, String? initial) async {
    if (!mounted) return '';
    var value = initial ?? '';
    final accepted = await askTextDialog(context, message, value, (text) {
      value = text;
    });
    return accepted ? value : '';
  }

  @override
  void openWindow(Uri url) {
    if (!mounted) return;
    if (_isWindow) {
      // 창을 계속 겹치지 않고 지금 창에서 이어 연다.
      unawaited(controller.openInPlace(url));
      return;
    }
    if (_windows.isNotEmpty) return;
    final route = MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (context) => ShellScreen(
        services: widget.services,
        windowUrl: url,
        onSignedOut: controller.signOut,
        onExpired: controller.expireFromWindow,
      ),
    );
    _windows.add(route);
    unawaited(
      Navigator.of(context).push(route).whenComplete(() {
        _windows.remove(route);
      }),
    );
  }

  @override
  void closeWindows() {
    if (!mounted) return;
    final sheets = widget.services._fileSheets;
    for (final sheet in [...sheets]) {
      if (sheet.isActive) Navigator.of(context).removeRoute(sheet);
    }
    sheets.clear();
    for (final route in [..._windows]) {
      if (route.isActive) Navigator.of(context).removeRoute(route);
    }
    _windows.clear();
  }

  @override
  void signedOutInWindow() => widget.onSignedOut?.call();

  @override
  void expiredInWindow() {
    closeWindows();
    widget.onExpired?.call();
  }

  // ---- 화면 ----

  @override
  Widget build(BuildContext context) {
    final isApple = defaultTargetPlatform == TargetPlatform.iOS;
    return PopScope<void>(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_onBack());
      },
      child: Scaffold(
        // WKWebView는 키보드에 맞춰 스스로 화면을 옮긴다. Android만 화면을 줄인다.
        resizeToAvoidBottomInset: !isApple,
        appBar: _isWindow
            ? AppBar(
                title: const Text('사이로'),
                leading: IconButton(
                  icon: const Icon(Icons.close),
                  tooltip: '닫기',
                  onPressed: () => Navigator.of(context).pop(),
                ),
              )
            : null,
        body: SafeArea(
          child: ListenableBuilder(
            listenable: controller,
            builder: (context, _) => _body(context),
          ),
        ),
      ),
    );
  }

  Widget _body(BuildContext context) {
    final engine = controller.engine;
    final failure = controller.failure;
    final progress = controller.progress;
    final host = failure == null ? controller.externalHost : null;
    final stack = Stack(
      fit: StackFit.expand,
      children: [
        if (engine != null)
          KeyedSubtree(
            key: ValueKey(controller.epoch),
            child: engine.buildView(context),
          ),
        if (engine != null && failure == null && progress < 100)
          Align(
            alignment: Alignment.topCenter,
            child: LinearProgressIndicator(
              value: progress / 100,
              minHeight: 2,
              semanticsLabel: '화면을 불러오는 중입니다.',
            ),
          ),
        switch (controller.phase) {
          ShellPhase.starting => const _Cover(label: '사이로를 여는 중입니다.'),
          ShellPhase.cleaning => const _Cover(label: '이전 화면을 정리하고 있습니다.'),
          ShellPhase.cleanupFailed => ShellStatusView.cleanupFailed(
            onRetry: controller.retry,
          ),
          ShellPhase.ready =>
            failure == null
                ? const SizedBox.shrink()
                : ShellStatusView.failure(failure, onRetry: controller.retry),
        },
      ],
    );
    return Column(
      children: [
        if (host != null)
          _ExternalBar(
            host: host,
            onLeave: () => unawaited(controller.leaveExternal()),
          ),
        Expanded(child: stack),
      ],
    );
  }
}

/// 카카오·토스·카드사 화면의 실제 주소. 사용자가 비밀번호를 넣기 전에 어디인지 확인할 수 있게 한다.
class _ExternalBar extends StatelessWidget {
  const _ExternalBar({required this.host, required this.onLeave});

  final String host;
  final VoidCallback onLeave;

  @override
  Widget build(BuildContext context) => Material(
    color: SairoColors.surface,
    child: Padding(
      padding: const EdgeInsets.only(left: 16),
      child: Row(
        children: [
          const Icon(Icons.lock_outline, size: 18),
          const SizedBox(width: 8),
          Expanded(
            // 길면 앞이 가려진다. 실제 소유자를 나타내는 뒷부분이 보여야 한다.
            child: Align(
              alignment: Alignment.centerLeft,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                reverse: true,
                child: Text(
                  host,
                  softWrap: false,
                  semanticsLabel: '사이로 밖의 화면 $host',
                ),
              ),
            ),
          ),
          TextButton(onPressed: onLeave, child: const Text('사이로로 돌아가기')),
        ],
      ),
    ),
  );
}

class _Cover extends StatelessWidget {
  const _Cover({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Theme.of(context).scaffoldBackgroundColor,
    child: LoadingView(label: label),
  );
}

Future<bool> askTextDialog(
  BuildContext context,
  String message,
  String initial,
  ValueChanged<String> onChanged,
) async {
  final accepted = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(message),
      content: TextFormField(initialValue: initial, onChanged: onChanged),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('취소'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('확인'),
        ),
      ],
    ),
  );
  return accepted ?? false;
}
