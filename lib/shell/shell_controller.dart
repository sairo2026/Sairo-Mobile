import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'bridge_message.dart';
import 'download_assembler.dart';
import 'external_opener.dart';
import 'last_section_store.dart';
import 'push_gateway.dart';
import 'session_cleaner.dart';
import 'shell_engine.dart';
import 'shell_native.dart';
import 'url_policy.dart';

/// 웹 껍데기가 사용자에게 보여야 하는 것. 화면이 구현한다.
abstract class ShellUi {
  Future<void> showFile(DownloadedFile file);
  void showNotice(String message);

  /// 필요한 앱이 없다. [storeUrl]이 있으면 스토어에서 찾을지 묻고 사용자가 원하면 true.
  Future<bool> askInstall({required bool canOpenStore});
  Future<void> showAlert(String message);
  Future<bool> askConfirm(String message);
  Future<String> askText(String message, String? initial);

  /// 승인된 출처의 새 창. 입력 중인 화면을 유지하려고 위에 겹쳐 연다.
  void openWindow(Uri url);
  void closeWindows();

  /// 겹쳐 연 창에서 로그아웃했다. 첫 창에 정리를 맡긴다.
  void signedOutInWindow();
  void expiredInWindow();
}

enum ShellPhase { starting, ready, cleaning, cleanupFailed }

/// 웹 화면 하나의 이동·세션·파일 처리를 맡는다. 화면 그리기는 하지 않는다.
class ShellController extends ChangeNotifier {
  ShellController({
    required this.policy,
    required this.createEngine,
    required this.native,
    required this.opener,
    required this.cleaner,
    required this.lastSection,
    required this.push,
    required this.ui,
    this.initialUrl,
    this.loginWait = const Duration(seconds: 1),
    DateTime Function()? now,
  }) : _downloads = DownloadAssembler(native.temporaryDirectory),
      _now = now ?? DateTime.now;

  /// 카드 앱에서 인증하고 돌아올 시간을 준다. 지나면 처음 허용 목록으로 돌아간다.
  static const paymentLimit = Duration(minutes: 15);

  final UrlPolicy policy;
  final ShellEngineFactory createEngine;
  final ShellNative native;
  final ExternalOpener opener;
  final SessionCleaner cleaner;
  final LastSectionStore lastSection;
  final PushGateway push;
  final ShellUi ui;

  /// 있으면 겹쳐 연 창이다. 이어서 열 화면과 앱 링크는 첫 창만 다룬다.
  final Uri? initialUrl;

  /// 로그아웃 뒤 웹이 로그인 화면으로 옮겨 가기를 기다리는 시간.
  final Duration loginWait;

  final DownloadAssembler _downloads;
  final DateTime Function() _now;
  final _subscriptions = <StreamSubscription<String>>[];

  ShellEngine? _engine;
  ShellEngine? get engine => _engine;

  /// 웹 화면을 새로 만들 때마다 바뀐다. 이전 화면에서 늦게 온 이벤트는 버린다.
  int _epoch = 0;
  int get epoch => _epoch;

  ShellPhase _phase = ShellPhase.starting;
  ShellPhase get phase => _phase;

  LoadFailure? _failure;
  LoadFailure? get failure => _failure;

  int _progress = 0;
  int get progress => _progress;

  bool _disposed = false;
  bool _sessionSeen = false;
  bool _rebuildPending = false;
  Future<void>? _expiryCleanup;
  bool get _expired => _expiryCleanup != null;
  bool get canUseFiles =>
      !_disposed && _phase == ShellPhase.ready && !_expired;
  DateTime? _crashedAt;
  DateTime? _paymentUntil;

  /// 지금 열린 최상위 화면. 카카오·토스·카드사 화면도 담는다. [_current]는 사이로 화면만 담는다.
  Uri? _top;
  Uri? _current;
  Uri? _retryTarget;

  /// 정리부터 시작했거나 정리하는 사이에 누른 링크. 정리한 뒤에 연다.
  Uri? _afterCleanup;
  Completer<Uri>? _loginReached;

  Uri get _home => policy.webOrigin.replace(path: '/home');
  Uri get _login => policy.webOrigin.replace(path: '/login');
  bool get isWindow => initialUrl != null;

  /// 결제창에서 시작해 사이로 화면으로 돌아오기 전이고 제한 시간이 지나지 않았다.
  bool get paymentOpen {
    final until = _paymentUntil;
    return until != null && _now().isBefore(until);
  }

  /// 사이로 밖의 화면을 열고 있으면 그 호스트. 앱에는 주소창이 없어 화면이 이 값을 보여 준다.
  String? get externalHost {
    final top = _top;
    return top == null || policy.isWebOrigin(top) ? null : top.host;
  }

  Future<void> start() async {
    final popup = initialUrl;
    if (popup != null) return _open(popup);
    _subscriptions
      ..add(native.links.listen(_onLink))
      ..add(push.openedPaths.listen(_onPushPath));
    // 지난번 로그아웃 정리를 끝내지 못했으면 이전 계정의 자료로 웹을 열지 않고 정리부터 다시 한다.
    bool unfinished;
    try {
      unfinished = await SessionCleaner.isPending();
    } on Exception {
      unfinished = false;
    }
    if (_disposed) return;
    if (unfinished) {
      // 첫 링크를 꺼내야 네이티브가 이후의 링크도 보낸다. 가입 인증처럼 로그인 전에 여는 링크는 정리한 뒤 이어서 연다.
      Uri? link;
      try {
        final first = await native.takeInitialLink();
        if (first != null) link = policy.resolveLink(first);
      } on Exception {
        link = null;
      }
      if (_disposed) return;
      return _signOut(openAfter: link);
    }
    // 앱이 강제로 끝났을 때 남은 임시 파일부터 지운다.
    try {
      await native.clearTemporaryFiles();
    } on Exception {
      // 다음 시작이나 로그아웃 때 다시 지운다.
    }
    Uri? target;
    try {
      final link = await native.takeInitialLink();
      if (link != null) target = policy.resolveLink(link);
      if (target == null) {
        final path = await lastSection.restorePath().timeout(
          const Duration(seconds: 2),
        );
        if (path != null) target = policy.webOrigin.replace(path: path);
      }
    } on Exception {
      target = null;
    }
    await _open(target ?? _home);
  }

  Future<void> _open(Uri url) async {
    final epoch = ++_epoch;
    _progress = 0;
    _paymentUntil = null;
    _top = null;
    bool alive() => !_disposed && epoch == _epoch;
    final ShellEngine created;
    try {
      created = await createEngine(_events(alive));
    } on Object catch (error) {
      if (!alive()) return;
      // 웹 화면을 만들지 못했다. 다시 시도하면 처음부터 새로 만든다.
      _phase = ShellPhase.ready;
      _retryTarget = _takeAfterCleanup() ?? url;
      _failure = error is UnsupportedWebView
          ? LoadFailure.unsupported
          : LoadFailure.unknown;
      notifyListeners();
      return;
    }
    if (!alive()) {
      await created.close();
      return;
    }
    _engine = created;
    _phase = ShellPhase.ready;
    _failure = null;
    // 웹 화면을 만드는 사이에 누른 링크까지 여기서 꺼낸다. 남겨 두면 다음 로그아웃 뒤에 엉뚱하게 열린다.
    final target = _takeAfterCleanup() ?? url;
    notifyListeners();
    await _load(target);
  }

  ShellEngineEvents _events(bool Function() alive) => ShellEngineEvents(
    onNavigation: (url, {required isMainFrame}) =>
        alive() && _decide(url, isMainFrame: isMainFrame),
    onPageStarted: (url) => alive() ? _onPageStarted(url) : null,
    onPageFinished: (url) => alive() ? _onUrl(url) : null,
    onUrlChange: (url) => alive() ? _onUrl(url) : null,
    onProgress: (value) {
      if (!alive() || value == _progress) return;
      _progress = value;
      notifyListeners();
    },
    onFailure: (failure, url) => alive() ? _onFailure(failure, url) : null,
    onMessage: (message) => alive() ? _onMessage(message) : null,
    onDownload: (request) => alive() ? _onDownload(request) : null,
    onAlert: (message) => alive() ? ui.showAlert(message) : Future.value(),
    onConfirm: (message) async => alive() && await ui.askConfirm(message),
    onPrompt: (message, initial) async =>
        alive() ? await ui.askText(message, initial) : '',
    onPickFiles: (request) async =>
        alive() ? await _pickFiles(request) : const [],
  );

  Future<void> _load(Uri url) async {
    _retryTarget = url;
    await _engine?.load(url);
  }

  // ---- 이동 ----

  /// 겹쳐 연 창 안에서 다시 새 창을 요청하면 같은 창에서 연다.
  Future<void> openInPlace(Uri url) => _load(url);

  bool _decide(String url, {required bool isMainFrame}) {
    final verdict = policy.decide(
      url,
      isMainFrame: isMainFrame,
      paymentOpen: paymentOpen,
    );
    switch (verdict.action) {
      case NavAction.inApp:
        if (isMainFrame) _startPayment(url);
        return true;
      case NavAction.external:
        unawaited(_openExternal(url));
      case NavAction.openApp:
        unawaited(_openApp(url, verdict));
      case NavAction.block:
        if (isMainFrame && Uri.tryParse(url)?.scheme == 'http') {
          ui.showNotice('보안 연결이 아닌 주소는 열 수 없습니다.');
        }
    }
    return false;
  }

  /// 사이로의 구독 화면에서 결제창으로 넘어갈 때만 결제 흐름을 시작한다.
  void _startPayment(String url) {
    final top = _top;
    if (top != null &&
        policy.isWebOrigin(top) &&
        top.pathSegments.firstOrNull == 'billing' &&
        policy.isPaymentWindow(Uri.parse(url))) {
      _paymentUntil = _now().add(paymentLimit);
    }
  }

  /// 사이로 밖의 화면을 그만두고 마지막 사이로 화면으로 돌아간다.
  Future<void> leaveExternal() => _load(_current ?? _home);

  Future<void> _openExternal(String url) async {
    if (!await opener.open(url)) ui.showNotice('기본 브라우저를 열지 못했습니다.');
  }

  Future<void> _openApp(String url, NavVerdict verdict) async {
    final intent = verdict.intent;
    if (intent == null) {
      if (await opener.open(url)) return;
      await ui.askInstall(canOpenStore: false);
      return;
    }
    try {
      if (await native.openIntent(url) == OpenAppResult.opened) return;
    } on Exception {
      // 열지 못한 것으로 보고 대체 주소로 넘어간다.
    }
    final fallback = intent.fallback;
    if (fallback != null) {
      switch (policy.decide(fallback, paymentOpen: paymentOpen).action) {
        case NavAction.inApp:
          await _load(Uri.parse(fallback));
          return;
        case NavAction.external:
          await _openExternal(fallback);
          return;
        case NavAction.openApp || NavAction.block:
          break;
      }
    }
    final package = intent.package;
    if (await ui.askInstall(canOpenStore: package != null) && package != null) {
      if (!await opener.open('market://details?id=$package')) {
        await _openExternal(
          'https://play.google.com/store/apps/details?id=$package',
        );
      }
    }
  }

  void _onPageStarted(String url) {
    // 이전 문서의 FileReader는 더 이상 조각을 보낼 수 없다.
    unawaited(_quietly(_downloads.discardAll));
    // 막은 주소를 비울 때 쓰는 빈 화면이다. 안내를 그대로 둔다.
    if (url == 'about:blank') return;
    _failure = null;
    final uri = Uri.tryParse(url);
    if (policy.decide(url, paymentOpen: paymentOpen).action !=
        NavAction.inApp) {
      // 양식 전송(POST)처럼 이동 전에 물어보지 않는 경로로 허용하지 않은 주소에 도착했다.
      _retryTarget = _home;
      _paymentUntil = null;
      _failure = LoadFailure.blocked;
      unawaited(_engine?.load(Uri.parse('about:blank')));
    } else if (uri != null) {
      _top = uri;
      if (policy.isWebOrigin(uri)) {
        _retryTarget = uri;
        // 성공·실패·취소와 관계없이 사이로 화면으로 돌아오면 끝난다.
        _paymentUntil = null;
      }
    }
    notifyListeners();
  }

  void _onUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || !policy.isWebOrigin(uri)) return;
    _current = uri;
    if (externalHost == null) _top = uri;
    if (_isEntryPath(uri)) {
      final waiting = _loginReached;
      if (waiting != null && !waiting.isCompleted) waiting.complete(uri);
      return;
    }
    if (_rebuildPending) {
      _rebuildPending = false;
      unawaited(_switchAccount(uri));
      return;
    }
    if (!isWindow && !_expired) {
      unawaited(_quietly(() => lastSection.remember(uri)));
    }
  }

  static bool _isEntryPath(Uri uri) {
    final first = uri.pathSegments.firstOrNull;
    return first == 'login' || first == 'signup' || first == 'password';
  }

  void _onFailure(LoadFailure failure, String? url) {
    if (_failure == LoadFailure.blocked) return;
    if (failure == LoadFailure.crashed) {
      unawaited(_recover());
      return;
    }
    final uri = url == null ? null : Uri.tryParse(url);
    if (uri != null && policy.isWebOrigin(uri)) _retryTarget = uri;
    _failure = failure;
    notifyListeners();
  }

  /// 웹 화면 프로세스가 꺼지면 새 화면을 만든다. 1분 안에 되풀이되면 멈추고 안내한다.
  Future<void> _recover() async {
    final target = _current ?? _home;
    final last = _crashedAt;
    final now = _now();
    _crashedAt = now;
    // 앞선 안내가 남아 있으면 그사이 누른 링크를 따로 열어 이 복구와 겹친다. 먼저 지우고 링크는 맡아 둔다.
    _failure = null;
    await _retire(_engine);
    if (_disposed) return;
    if (last != null && now.difference(last) < const Duration(minutes: 1)) {
      _retryTarget = _takeAfterCleanup() ?? target;
      _failure = LoadFailure.crashed;
      notifyListeners();
      return;
    }
    await _open(target);
  }

  Future<void> retry() async {
    if (_phase == ShellPhase.cleanupFailed) return _signOut();
    _failure = null;
    notifyListeners();
    final target = _retryTarget ?? _home;
    await (_engine == null ? _open(target) : _load(target));
  }

  /// Android 뒤로 가기. 처리했으면 true, 첫 화면이라 나가야 하면 false.
  Future<bool> goBack() async {
    final engine = _engine;
    if (engine == null || _phase != ShellPhase.ready) return false;
    if (_expired && externalHost == null) return false;
    if (_failure == null && externalHost == null && _current != null) {
      try {
        if (await engine.evaluateFlag(
          'window.__sairoShell && window.__sairoShell.closeDialog()',
        )) {
          return true;
        }
      } on Exception {
        // 외부 로그인·결제 화면에는 앱 스크립트가 없다. 방문 기록으로 처리한다.
      }
    }
    if (!await engine.canGoBack()) return false;
    _failure = null;
    notifyListeners();
    await engine.goBack();
    return true;
  }

  void _onLink(String url) {
    final target = policy.resolveLink(url);
    if (target == null) return;
    if (_phase == ShellPhase.cleaning || _phase == ShellPhase.cleanupFailed) {
      _afterCleanup = target;
      return;
    }
    _navigateFromOutside(target);
  }

  Uri? _takeAfterCleanup() {
    final target = _afterCleanup;
    _afterCleanup = null;
    return target;
  }

  void _onPushPath(String path) {
    if (_expired) return;
    final target = policy.resolvePushPath(path);
    if (target != null) _navigateFromOutside(target);
  }

  void _navigateFromOutside(Uri target) {
    if (_phase != ShellPhase.ready) return;
    ui.closeWindows();
    final failed = _failure != null;
    if (_engine == null && !failed) {
      // 웹 화면을 새로 만드는 중이다. 다 만들면 이 주소를 연다.
      _afterCleanup = target;
      return;
    }
    _failure = null;
    notifyListeners();
    // 웹 화면을 만들지 못한 안내에서 누른 링크는 다시 시도할 때처럼 처음부터 새로 만든다.
    unawaited(_engine == null ? _open(target) : _load(target));
  }

  Future<void> onPaused() async {
    if (!isWindow && !_expired && _phase == ShellPhase.ready) {
      await _quietly(lastSection.touch);
    }
  }

  // ---- 메시지 ----

  void _onMessage(RawBridgeMessage raw) {
    final message = BridgeMessage.parse(
      raw.data,
      sourceOrigin: raw.origin,
      isMainFrame: raw.isMainFrame,
      webOrigin: policy.webOrigin,
    );
    if (!canUseFiles && (message is DownloadMessage || message is PrintPage)) {
      return;
    }
    switch (message) {
      case null:
        return;
      case PageReady():
        if (message.hasPrincipal) _sessionSeen = true;
      case SessionSignedIn():
        _onSignedIn();
      case SessionConfirmed():
        // 일반 접근 재조회는 로그인 전환이 아니다. 만료를 기억한 주 창만 복구한다.
        if (!isWindow && _expired) _onSignedIn();
      case SessionExpired():
        if (isWindow) {
          ui.expiredInWindow();
        } else {
          _expire();
        }
      case SessionSignedOut():
        // 겹쳐 연 창과 첫 창이 같은 알림을 받을 수 있다. 정리는 첫 창이 한 번만 한다.
        isWindow ? ui.signedOutInWindow() : signOut();
      case OpenWindow():
        _openWindow(message.url);
      case PrintPage():
        unawaited(_print());
      case OpenAppSettings():
        unawaited(_quietly(native.openSettings));
      case DownloadFailed():
        unawaited(_quietly(() async {
          await _downloads.accept(message);
        }));
        ui.showNotice(
          message.tooLarge
              ? '50MB를 넘는 파일은 앱에서 받을 수 없습니다. PC 웹에서 받아 주세요.'
              : '파일을 받지 못했습니다. 잠시 후 다시 시도해 주세요.',
        );
      case DownloadMessage():
        unawaited(_receive(message));
    }
  }

  Future<void> _print() async {
    try {
      await _engine?.printPage();
    } on Exception {
      ui.showNotice('인쇄 창을 열지 못했습니다.');
    }
  }

  void _openWindow(String url) {
    final uri = Uri.tryParse(url);
    if (uri != null && policy.isWebOrigin(uri)) {
      ui.openWindow(uri);
    } else if (_decide(url, isMainFrame: true)) {
      // 로그인·결제 화면을 새 창으로 열면 돌아올 곳이 없어 지금 화면에서 연다.
      unawaited(_load(uri!));
    }
  }

  // ---- 파일 ----

  Future<void> _receive(DownloadMessage message) async {
    final epoch = _epoch;
    bool current() => canUseFiles && epoch == _epoch;
    try {
      final file = await _downloads.accept(message);
      if (file != null && current()) await ui.showFile(file);
    } on Exception {
      if (current()) ui.showNotice('파일을 받지 못했습니다. 잠시 후 다시 시도해 주세요.');
    }
  }

  void _onDownload(DownloadRequest request) {
    if (!canUseFiles) return;
    if (request.url.startsWith('blob:') || policy.isWebOriginText(request.url)) {
      // 쿠키를 앱으로 꺼내지 않고 웹 화면이 직접 받아 넘기게 한다.
      unawaited(
        _quietly(
          () async => _engine?.evaluate(
            'window.__sairoShell && '
            'window.__sairoShell.save(${jsonEncode(request.url)}, "")',
          ),
        ),
      );
      return;
    }
    if (policy.decide(request.url).action == NavAction.external) {
      unawaited(_openExternal(request.url));
    }
  }

  Future<List<String>> _pickFiles(FilePickRequest request) async {
    if (!canUseFiles) return const [];
    final epoch = _epoch;
    try {
      final picked = await native.pickFiles(request);
      if (!canUseFiles || epoch != _epoch) return const [];
      return picked;
    } on Exception {
      if (canUseFiles && epoch == _epoch) ui.showNotice('파일 선택 창을 열지 못했습니다.');
      return const [];
    }
  }

  // ---- 세션 ----

  /// 승인된 회원 문서의 만료 판정만 처리한다. 로그인 주소와 개별 HTTP 오류는 근거가 아니다.
  void _expire() {
    if (_disposed || _expired || _phase != ShellPhase.ready) return;
    _sessionSeen = true;
    _rebuildPending = false;
    _paymentUntil = null;
    _expiryCleanup = _clearExpiredResources();
    ui.closeWindows();
  }

  Future<void> _clearExpiredResources() async {
    await _quietly(_downloads.discardAll);
    // 쿠키와 웹 저장소는 남겨 만료 안내와 재인증 후 복귀 정보를 유지한다.
    final failed = await cleaner.switchAccount();
    if (failed.isNotEmpty && !_disposed && _phase == ShellPhase.ready) {
      ui.showNotice('이전 작업 자료를 모두 정리하지 못했습니다. 로그인할 때 다시 정리합니다.');
    }
  }

  /// 겹친 창에서만 만료를 감지하면 부모의 예전 화면을 노출하지 않는다.
  void expireFromWindow() {
    if (_disposed || _phase != ShellPhase.ready) return;
    if (_expired) {
      ui.closeWindows();
      return;
    }
    _expire();
    _phase = ShellPhase.cleaning;
    notifyListeners();
    unawaited(_reopenAtLogin());
  }

  Future<void> _reopenAtLogin() async {
    await _retire(_engine);
    await _expiryCleanup;
    if (!_disposed) await _open(_login);
  }

  void _onSignedIn() {
    // 같은 재인증의 명시적 로그인과 서버 확인이 함께 와도 한 번만 교체한다.
    if (_phase != ShellPhase.ready || (_expired && _rebuildPending)) return;
    final switched = _sessionSeen;
    _sessionSeen = true;
    if (!switched || isWindow) return;
    final current = _current;
    if (current == null || _isEntryPath(current)) {
      _rebuildPending = true;
    } else {
      unawaited(_switchAccount(current));
    }
  }

  /// 로그아웃 없이 다시 로그인했다. 방문 기록과 메모리에 남은 이전 화면을 버리고 새 화면에서 이어 간다.
  Future<void> _switchAccount(Uri target) async {
    if (_phase != ShellPhase.ready) return;
    _phase = ShellPhase.cleaning;
    notifyListeners();
    unawaited(SessionCleaner.markPending());
    ui.closeWindows();
    final old = _engine;
    await _quietly(() async => old?.clearHttpCache());
    await _retire(old);
    if (_expired) await _expiryCleanup;
    final failed = await cleaner.switchAccount();
    if (_disposed) return;
    if (failed.isNotEmpty) return _cleanupFailed();
    _expiryCleanup = null;
    await _open(target);
  }

  void signOut() {
    if (_phase == ShellPhase.ready) unawaited(_signOut());
  }

  Future<void> _signOut({Uri? openAfter}) async {
    _phase = ShellPhase.cleaning;
    _failure = null;
    _afterCleanup = openAfter ?? _afterCleanup;
    notifyListeners();
    unawaited(SessionCleaner.markPending());
    ui.closeWindows();
    // 웹이 로그인 화면으로 옮기며 붙인 안내(탈퇴 완료 등)를 살린다.
    final current = _current;
    var target = _login;
    if (current != null && _isEntryPath(current)) {
      target = current;
    } else if (_engine != null) {
      final reached = _loginReached = Completer<Uri>();
      target = await reached.future.timeout(loginWait, onTimeout: () => _login);
      _loginReached = null;
    }
    await _retire(_engine);
    if (_expired) await _expiryCleanup;
    final failed = await cleaner.signOut();
    if (_disposed) return;
    if (failed.isNotEmpty) return _cleanupFailed();
    _sessionSeen = false;
    _expiryCleanup = null;
    _rebuildPending = false;
    await _open(target);
  }

  /// 다 지우지 못했으면 웹 화면을 다시 열지 않는다. 다음 사람이 이전 자료를 보게 두지 않는다.
  void _cleanupFailed() {
    _phase = ShellPhase.cleanupFailed;
    notifyListeners();
  }

  Future<void> _retire(ShellEngine? old) async {
    _epoch++;
    _engine = null;
    _current = null;
    notifyListeners();
    await _quietly(() async => old?.close());
    await _quietly(_downloads.discardAll);
  }

  Future<void> _quietly(Future<void> Function() run) async {
    try {
      await run();
    } on Exception {
      // 화면을 막을 필요가 없는 부가 처리다.
    }
  }

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    for (final subscription in _subscriptions) {
      subscription.cancel();
    }
    final old = _engine;
    _engine = null;
    unawaited(_quietly(() async => old?.close()));
    unawaited(_quietly(_downloads.discardAll));
    super.dispose();
  }
}
