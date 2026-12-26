import 'dart:async';
import 'dart:convert';

import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:dio_cookie_manager/dio_cookie_manager.dart';

import 'api_error.dart';
import 'write_policy.dart';

class ApiClient {
  ApiClient({
    required String baseUrl,
    CookieJar? cookieJar,
    IdempotencyKeys? keys,
    Dio? dio,
  })  : cookieJar = cookieJar ?? CookieJar(),
        _keys = keys ?? IdempotencyKeys(),
        dio = dio ??
            Dio(
              BaseOptions(
                baseUrl: baseUrl,
                connectTimeout: const Duration(seconds: 10),
                receiveTimeout: const Duration(seconds: 30),
                validateStatus: (_) => true,
                headers: const {'Accept': 'application/json'},
              ),
            ) {
    this.dio.interceptors.add(CookieManager(this.cookieJar));
  }

  final Dio dio;
  final CookieJar cookieJar;
  final IdempotencyKeys _keys;
  final _sessionExpired = StreamController<void>.broadcast();

  /// 로그인이 필요한 요청이 세션 없음·만료(401 UNAUTHENTICATED)로 거절될 때마다 알린다.
  Stream<void> get sessionExpired => _sessionExpired.stream;

  /// 쓰기 요청의 XSRF 쿠키를 받으려고 먼저 보내는 공개 조회 경로(웹과 같다).
  static const xsrfPrimingPath = '/api/terms?context=SIGNUP';

  static const xsrfCookieName = 'XSRF-TOKEN';
  static const xsrfHeaderName = 'X-XSRF-TOKEN';
  static const idempotencyHeaderName = 'Idempotency-Key';

  static bool _isRelativePath(String path) {
    if (!path.startsWith('/') || path.startsWith('//')) {
      return false;
    }
    final uri = Uri.tryParse(path);
    return uri != null && !uri.hasScheme && !uri.hasAuthority;
  }

  static Object? _decode(Object? raw) {
    if (raw is! String) {
      return raw;
    }
    if (raw.isEmpty) {
      return null;
    }
    try {
      return jsonDecode(raw);
    } on FormatException {
      return null;
    }
  }

  Future<String?> _xsrfToken() async {
    final cookies = await cookieJar.loadForRequest(
      Uri.parse(dio.options.baseUrl),
    );
    for (final cookie in cookies) {
      if (cookie.name == xsrfCookieName) {
        return cookie.value;
      }
    }
    return null;
  }

  /// 서버는 `/api` 요청을 한 번 받아야 XSRF 쿠키를 내려 준다. 쿠키가 없으면 공개 조회로 먼저 받는다.
  /// 실패해도 쓰기 요청 자체의 결과로 오류를 알리므로 여기서는 삼킨다.
  Future<String?> _ensureXsrfToken() async {
    final existing = await _xsrfToken();
    if (existing != null) {
      return existing;
    }
    try {
      await dio.request<dynamic>(
        xsrfPrimingPath,
        options: Options(
          method: 'GET',
          validateStatus: (_) => true,
          followRedirects: false,
          responseType: ResponseType.plain,
        ),
      );
    } on DioException {
      return null;
    }
    return _xsrfToken();
  }

  /// 이 기기의 세션 쿠키를 모두 지운다(로그아웃·계정 전환용).
  Future<void> clearSession() => cookieJar.deleteAll();

  void dispose() {
    _sessionExpired.close();
  }

  static NetworkKind _networkKind(DioExceptionType type) => switch (type) {
        DioExceptionType.connectionTimeout ||
        DioExceptionType.sendTimeout ||
        DioExceptionType.receiveTimeout =>
          NetworkKind.timeout,
        DioExceptionType.connectionError => NetworkKind.connection,
        _ => NetworkKind.other,
      };

  /// [reportSessionExpiry]가 true면 401 UNAUTHENTICATED를 [sessionExpired]로 알린다.
  /// 로그인 여부를 직접 묻는 호출(시작 시 세션 확인, 로그인, 로그아웃)은 false로 보내 호출자가 해석한다.
  Future<Response<dynamic>> send(
    String method,
    String path, {
    Object? data,
    Map<String, dynamic>? query,
    String? idempotencyKey,
    String? ifMatch,
    bool reportSessionExpiry = true,
  }) async {
    try {
      return await _send(
        method,
        path,
        data: data,
        query: query,
        idempotencyKey: idempotencyKey,
        ifMatch: ifMatch,
      );
    } on ApiError catch (error) {
      if (reportSessionExpiry &&
          error.isSessionExpired &&
          !_sessionExpired.isClosed) {
        _sessionExpired.add(null);
      }
      rethrow;
    }
  }

  Future<Response<dynamic>> _send(
    String method,
    String path, {
    Object? data,
    Map<String, dynamic>? query,
    String? idempotencyKey,
    String? ifMatch,
  }) async {
    if (!_isRelativePath(path)) {
      throw ArgumentError.value(path, 'path', '서버 상대 경로만 보낼 수 있습니다.');
    }
    final headers = <String, dynamic>{idempotencyHeaderName: null};
    final isWrite = method.toUpperCase() != 'GET';
    if (isWrite) {
      final xsrf = await _ensureXsrfToken();
      if (xsrf != null) {
        headers[xsrfHeaderName] = xsrf;
      }
      final kind = WritePolicy.classify(method, path);
      if (kind == WriteKind.idempotentCreate) {
        headers[idempotencyHeaderName] = idempotencyKey ?? _keys.newKey();
      }
      if (ifMatch != null) {
        headers['If-Match'] = ifMatch;
      }
    }
    final Response<dynamic> response;
    try {
      response = await dio.request<dynamic>(
        path,
        data: data,
        queryParameters: query,
        options: Options(
          method: method.toUpperCase(),
          headers: headers,
          validateStatus: (_) => true,
          followRedirects: false,
          responseType: ResponseType.plain,
        ),
      );
    } on DioException catch (error) {
      final failed = error.response;
      if (failed != null && failed.statusCode != null) {
        throw ApiError.fromResponse(failed.statusCode!, _decode(failed.data));
      }
      throw ApiError.network(kind: _networkKind(error.type));
    }
    final status = response.statusCode ?? 0;
    final decoded = _decode(response.data);
    if (status >= 200 && status < 300) {
      response.data = decoded;
      return response;
    }
    throw ApiError.fromResponse(status, decoded);
  }
}
