import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/api_client.dart';
import '../../core/api_error.dart';
import 'auth_repository.dart';
import 'email_entry_api.dart';
import 'session_info.dart';

enum AuthStatus {
  /// 앱을 막 열어 세션을 확인하는 중.
  restoring,
  signedOut,
  signedIn,

  /// 로그인은 됐거나 세션이 있을 수 있지만 계정 정보를 읽지 못한 상태. 다시 시도하거나 로그아웃한다.
  loadFailed,
}

/// 로그인 화면 위에 보이는 한 줄 안내.
enum SignedOutNotice { sessionExpired, loggedOutLocallyOnly, signupUnknown }

/// 로그인 상태를 들고 화면을 바꾸는 중심. 비밀번호와 토큰은 어디에도 저장하지 않는다.
/// 세션 쿠키는 [ApiClient]의 메모리 쿠키 저장소에만 있어 앱을 다시 열면 다시 로그인해야 한다.
class AuthController extends ChangeNotifier {
  AuthController(this._repository, this._client) {
    _expirySubscription = _client.sessionExpired.listen(_onExpired);
  }

  final AuthRepository _repository;
  final ApiClient _client;
  late final StreamSubscription<int> _expirySubscription;

  AuthStatus _status = AuthStatus.restoring;
  SessionInfo? _session;
  SessionInfo? _suspended;
  SignedOutNotice? _notice;
  ApiError? _loadError;
  String _lastEmail = '';
  bool _busy = false;
  bool _loggingOut = false;

  /// 로그아웃·로그인을 시작할 때마다 올린다. 이전 세대에 시작한 세션 조회 결과는 버린다.
  int _generation = 0;
  bool _disposed = false;

  AuthStatus get status => _status;

  /// 로그인한 세션. 로그인 상태가 아니면 null.
  SessionInfo? get session => _session;

  /// 세션이 만료돼 로그인 화면이 위에 떠 있는 동안 아래에 그대로 두는 이전 화면의 세션.
  /// 다시 로그인한 사람이 같으면 그 화면이 입력하던 내용까지 그대로 이어진다.
  SessionInfo? get suspendedSession => _suspended;
  SignedOutNotice? get notice => _notice;
  ApiError? get loadError => _loadError;

  /// 마지막으로 입력한 이메일(메모리에만 둔다). 비밀번호는 두지 않는다.
  String get lastEmail => _lastEmail;
  bool get busy => _busy;

  void _set(AuthStatus status) {
    _status = status;
    if (!_disposed) {
      notifyListeners();
    }
  }

  /// 앱을 열 때 세션을 확인한다. 쿠키가 없으면 곧바로 로그인 화면으로 간다.
  Future<void> restore() async {
    if (_loggingOut) {
      return;
    }
    _set(AuthStatus.restoring);
    await _loadSession(afterLogin: false);
  }

  Future<void> _loadSession({required bool afterLogin}) async {
    final generation = ++_generation;
    try {
      final info = await _repository.fetchSession();
      if (generation != _generation) {
        return;
      }
      _session = info;
      _loadError = null;
      _notice = null;
      // 만료 전 화면은 같은 계정이고 접근 권한(사무소·역할·접근 상태·약관 재동의)이 그대로일 때만 이어 쓴다.
      // 하나라도 달라지면 그 화면의 상세·목록 캐시를 모두 버린다.
      if (_suspended != null && !info.continuesAccessOf(_suspended!)) {
        _suspended = null;
      }
      _set(AuthStatus.signedIn);
    } on RequestCancelledException {
      // 로그인·로그아웃으로 세션이 바뀌어 이전 세션의 조회가 취소됐다.
      return;
    } on ApiError catch (error) {
      if (generation != _generation) {
        return;
      }
      if (error.isSessionExpired && !afterLogin) {
        _session = null;
        _set(AuthStatus.signedOut);
        return;
      }
      _loadError = error;
      _set(AuthStatus.loadFailed);
    }
  }

  Future<void> retryLoad() async {
    if (_loggingOut) {
      return;
    }
    _set(AuthStatus.restoring);
    await _loadSession(afterLogin: false);
  }

  /// 로그인한다. 실패하면 오류를 돌려주고 로그인 화면에 남는다. 진행 중에는 다시 보내지 않는다.
  Future<ApiError?> signIn(String email, String password) async {
    if (_busy) {
      return null;
    }
    _busy = true;
    _lastEmail = email.trim();
    notifyListeners();
    try {
      await _repository.login(email, password);
    } on ApiError catch (error) {
      return error;
    } finally {
      _busy = false;
      if (!_disposed) {
        notifyListeners();
      }
    }
    // 새 세션이 시작됐다. 이전 세션에서 보낸 요청은 취소하고 그 늦은 응답은 무시한다.
    _client.startNewSession();
    _set(AuthStatus.restoring);
    await _loadSession(afterLogin: true);
    return null;
  }

  EmailEntryApi openEmailEntry() {
    if (_disposed || _busy || _status != AuthStatus.signedOut) {
      throw const RequestCancelledException();
    }
    return EmailEntryApi(_client);
  }

  /// 가입 완료 후 서버가 발급한 세션만 다시 읽는다. 응답을 잃어도 가입을 반복하지 않는다.
  Future<void> readSignupSession({required bool uncertain}) async {
    if (_disposed ||
        _busy ||
        _status != AuthStatus.signedOut ||
        _suspended != null) {
      return;
    }
    _lastEmail = '';
    _notice = uncertain ? SignedOutNotice.signupUnknown : null;
    _client.startNewSession();
    _set(AuthStatus.restoring);
    await _loadSession(afterLogin: !uncertain);
  }

  /// 비밀번호 변경은 이전의 모든 기기 세션을 끝낸다. 만료 전 화면도 이어 쓰지 않는다.
  Future<void> resetLocalLogin() async {
    if (_disposed || _busy || _status != AuthStatus.signedOut) {
      return;
    }
    _generation++;
    _client.startNewSession();
    _lastEmail = '';
    _notice = null;
    _suspended = null;
    await _repository.clearLocalSession();
    if (!_disposed) {
      notifyListeners();
    }
  }

  void _onExpired(int requestGeneration) {
    // 이전 세션에서 보낸 요청의 늦은 401은 지금 세션을 만료시키지 않는다.
    if (requestGeneration != _client.sessionGeneration) {
      return;
    }
    if (_status != AuthStatus.signedIn) {
      return;
    }
    _suspended = _session;
    _session = null;
    _notice = SignedOutNotice.sessionExpired;
    _set(AuthStatus.signedOut);
  }

  /// 로그아웃한다. 서버에서 확인하지 못해도 이 기기의 세션 쿠키는 지운다.
  Future<void> signOut() async {
    if (_busy) {
      return;
    }
    _busy = true;
    _loggingOut = true;
    _generation++;
    _client.startNewSession();
    notifyListeners();
    var confirmed = true;
    try {
      await _repository.logout();
    } on ApiError catch (error) {
      confirmed = error.isSessionExpired;
    }
    await _repository.clearLocalSession();
    _client.startNewSession();
    _generation++;
    _loggingOut = false;
    _busy = false;
    _lastEmail = '';
    _session = null;
    _suspended = null;
    _loadError = null;
    _notice = confirmed ? null : SignedOutNotice.loggedOutLocallyOnly;
    _set(AuthStatus.signedOut);
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_expirySubscription.cancel());
    super.dispose();
  }
}
