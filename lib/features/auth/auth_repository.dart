import 'package:dio/dio.dart' show Response;

import '../../core/api_client.dart';
import '../../core/api_error.dart';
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
  ///
  /// 약관 재동의가 필요한 계정은 서버가 `/api/me`를 403 `RECONSENT_REQUIRED`로 막고 `/api/auth/context`만
  /// 열어 둔다(`ReconsentInterceptor`의 예외 경로). 이때 context가 재동의 필요(`reconsentRequired: true`)를
  /// 확인해 줄 때만 context 정보로 세션을 만들고(업무 화면은 열지 않는다), 그 밖의 오류는 그대로 알린다.
  Future<SessionInfo> fetchSession() async {
    final contextRequest = _client.send(
      'GET',
      '/api/auth/context',
      reportSessionExpiry: false,
    );
    // context가 먼저 실패해도 me의 오류가 처리되지 않은 채 남지 않도록 결과를 값으로 받는다.
    final meResult = _client
        .send('GET', '/api/me', reportSessionExpiry: false)
        .then<Object>((response) => response, onError: (Object error) => error);
    final context = await contextRequest;
    final me = await meResult;
    if (me is Response<dynamic>) {
      return SessionInfo.fromResponses(context.data, me.data);
    }
    if (me is ApiError &&
        me.statusCode == 403 &&
        me.code == 'RECONSENT_REQUIRED') {
      return SessionInfo.fromContextOnly(context.data);
    }
    throw me;
  }

  Future<void> logout() async {
    await _client.send('POST', '/api/auth/logout', reportSessionExpiry: false);
  }

  Future<void> clearLocalSession() => _client.clearSession();
}
