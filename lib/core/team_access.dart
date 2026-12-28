import 'dart:io' show Cookie, SameSite;

import 'package:cookie_jar/cookie_jar.dart' show CookieJar;
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show kDebugMode;

import 'api_client.dart';

/// Internal build only. A new gate session invalidates this seat on other devices.
const trialOrigin = 'https://trial.sairo.agency';
const _name = '__Host-sairoTeam';

class TeamAccess {
  TeamAccess({Dio? transport})
    : _gate =
          transport ??
          Dio(BaseOptions(connectTimeout: const Duration(seconds: 12)));

  final Dio _gate;
  String? _cookie;
  CookieJar? _initialCookies;

  static const _refused = '접속 코드를 확인하세요. 운영자 계정은 웹에서 이용해 주세요.';

  Future<String?> enter(String code) async {
    _cookie = null;
    _initialCookies = null;
    if (!kDebugMode || !RegExp(r'^[a-zA-Z0-9_-]{8,120}$').hasMatch(code)) {
      return _refused;
    }
    try {
      final reply = await _gate.post<String>(
        '$trialOrigin/_team/login',
        data: {'key': code},
        options: Options(
          headers: {'Origin': trialOrigin},
          contentType: Headers.formUrlEncodedContentType,
          responseType: ResponseType.plain,
          followRedirects: false,
          validateStatus: (_) => true,
          sendTimeout: const Duration(seconds: 15),
          receiveTimeout: const Duration(seconds: 15),
        ),
      );
      if (reply.statusCode == 429) return '접속 시도가 많습니다. 잠시 후 다시 시도하세요.';
      if (reply.statusCode == 410) return '시험 기간이 끝났습니다. 팀에 확인하세요.';
      if (reply.statusCode == 403) return _refused;
      if (reply.statusCode != 303) return '접속 상태를 확인하지 못했습니다. 팀에 개방 상태를 확인하세요.';
      // The gateway also clears a previous product XSRF cookie at entry.
      // Admit exactly one host-scoped team cookie. Never forward other values.
      final cookies = (reply.headers['set-cookie'] ?? const <String>[])
          .where((line) => line.startsWith('$_name='))
          .toList();
      if (reply.headers.value('location') != '/_team/seat' ||
          cookies.length != 1) {
        return _refused;
      }
      final cookie = Cookie.fromSetCookieValue(cookies.single);
      if (cookie.name != _name ||
          cookie.domain != null ||
          cookie.path != '/' ||
          !cookie.secure ||
          !cookie.httpOnly ||
          cookie.sameSite != SameSite.strict ||
          (cookie.maxAge ?? 0) <= 0 ||
          (cookie.maxAge ?? 0) > 28800 ||
          !RegExp(r'^[a-zA-Z0-9_-]{32,100}$').hasMatch(cookie.value)) {
        return _refused;
      }
      // The seat page also serves operators and contains private credentials.
      // Probe only the product's read-only member endpoint, never the seat HTML.
      final member = await _gate.get<String>(
        '$trialOrigin/api/me',
        options: Options(
          headers: {
            'Origin': trialOrigin,
            'cookie': '$_name=${cookie.value}',
            'Accept': 'application/json',
          },
          responseType: ResponseType.plain,
          followRedirects: false,
          validateStatus: (_) => true,
          receiveTimeout: const Duration(seconds: 15),
        ),
      );
      if (member.statusCode != 401 ||
          !(member.headers.value('content-type') ?? '').toLowerCase().contains(
            'json',
          )) {
        return _refused;
      }
      // The gateway keeps the upstream cookie and only forwards Set-Cookie once.
      // Pass the initial member anti-forgery cookie to the same in-memory jar
      // used by ApiClient. Never import a product session from the probe.
      final jar = CookieJar();
      for (final value in member.headers['set-cookie'] ?? const <String>[]) {
        final token = Cookie.fromSetCookieValue(value);
        if (token.name == ApiClient.xsrfCookieName &&
            token.secure &&
            !token.httpOnly &&
            token.domain == null &&
            token.path == '/' &&
            token.value.isNotEmpty) {
          await jar.saveFromResponse(Uri.parse('$trialOrigin/api/me'), [token]);
        }
      }
      _initialCookies = jar;
      _cookie = cookie.value;
      return null;
    } catch (_) {
      return '팀 접속을 확인하지 못했습니다. 연결과 시험 기간을 확인해 주세요.';
    }
  }

  ApiClient createClient(void Function() expired, {Dio? transport}) {
    if (!kDebugMode || _cookie == null) throw StateError('팀 인증이 필요합니다.');
    final jar = _initialCookies;
    if (jar == null) throw StateError('팀 접속을 다시 확인해 주세요.');
    _initialCookies = null;
    final session = _cookie;
    final client = _TeamClient(
      onClear: () {
        if (_cookie == session) {
          final done = exit();
          expired();
          return done;
        }
        return Future<void>.value();
      },
      cookieJar: jar,
      dio: transport,
    );
    client.dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) {
          final uri = request.uri;
          if (_cookie != session ||
              uri.origin != trialOrigin ||
              uri.userInfo.isNotEmpty ||
              !uri.path.startsWith('/api/') ||
              uri.path.startsWith('/api/ops/') ||
              uri.path == '/api/ops') {
            handler.reject(
              DioException(
                requestOptions: request,
                type: DioExceptionType.cancel,
              ),
            );
            return;
          }
          request.followRedirects = false;
          request.headers['Origin'] = trialOrigin;
          final previous = request.headers['cookie']?.toString() ?? '';
          request.headers['cookie'] = [
            if (previous.isNotEmpty) previous,
            '$_name=$session',
          ].join('; ');
          handler.next(request);
        },
        onResponse: (response, handler) {
          final status = response.statusCode;
          final type = response.headers.value('content-type') ?? '';
          if (_cookie == session &&
              (status == 401 || status == 410) &&
              !type.toLowerCase().contains('json') &&
              (response.data == null || response.data == '')) {
            _cookie = null;
            _initialCookies = null;
            expired();
          }
          handler.next(response);
        },
      ),
    );
    return client;
  }

  Future<void> exit() async {
    final current = _cookie;
    _cookie = null;
    _initialCookies = null;
    if (current == null) return;
    try {
      await _gate.post<String>(
        '$trialOrigin/_team/signout',
        options: Options(
          headers: {'Origin': trialOrigin, 'cookie': '$_name=$current'},
          responseType: ResponseType.plain,
          followRedirects: false,
          validateStatus: (_) => true,
          receiveTimeout: const Duration(seconds: 8),
        ),
      );
    } catch (_) {
      // Local access is already closed. Never retry a sign-out automatically.
    }
  }

  void dispose() {
    _cookie = null;
    _initialCookies = null;
    _gate.close(force: true);
  }
}

// The team gateway retains the upstream session. Dropping only local cookies
// could recover the old member or strand the next login without an XSRF cookie.
class _TeamClient extends ApiClient {
  _TeamClient({required this.onClear, super.dio, super.cookieJar})
    : super(baseUrl: trialOrigin);

  final Future<void> Function() onClear;

  @override
  Future<void> clearSession() async {
    final closing = onClear();
    await super.clearSession();
    await closing;
  }
}
