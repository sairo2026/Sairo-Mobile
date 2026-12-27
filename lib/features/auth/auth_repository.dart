import '../../core/api_client.dart';
import 'session_info.dart';

/// 로그인·로그아웃·세션 확인 API. 세션 만료 알림은 호출자가 직접 해석하므로 보내지 않는다.
class AuthRepository {
  const AuthRepository(this._client);

  final ApiClient _client;

  /// 이메일·비밀번호로 로그인한다. 성공하면 세션 쿠키가 쿠키 저장소에 남는다.
  /// 이메일은 앞뒤 공백만 지우고, 비밀번호는 입력값 그대로 보낸다. 실패해도 자동으로 다시 보내지 않는다.
  Future<void> login(String email, String password) async {
    await _client.send(
      'POST',
      '/api/auth/login',
      data: {'email': email.trim(), 'password': password},
      reportSessionExpiry: false,
      requireXsrf: true,
    );
  }

  /// 현재 세션의 접근 상태와 내 이름을 함께 읽는다.
  Future<SessionInfo> fetchSession() async {
    final responses = await Future.wait([
      _client.send('GET', '/api/auth/context', reportSessionExpiry: false),
      _client.send('GET', '/api/me', reportSessionExpiry: false),
    ]);
    return SessionInfo.fromResponses(responses[0].data, responses[1].data);
  }

  Future<void> logout() async {
    await _client.send('POST', '/api/auth/logout', reportSessionExpiry: false);
  }

  Future<void> clearLocalSession() => _client.clearSession();
}
