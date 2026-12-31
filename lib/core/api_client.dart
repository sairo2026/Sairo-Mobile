import 'dart:async';
import 'dart:convert';

import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:dio_cookie_manager/dio_cookie_manager.dart';
import 'package:flutter/foundation.dart' show kDebugMode, kReleaseMode;

import 'api_error.dart';
import 'write_policy.dart';

/// 서버 주소가 자격 증명을 보내도 되는 주소인지 판정한다. https만 허용하고,
/// 디버그 빌드에서만 같은 기기·에뮬레이터를 가리키는 호스트의 http를 허용한다.
bool isAllowedBaseUrl(
  String baseUrl, {
  bool release = kReleaseMode,
  bool debug = kDebugMode,
}) {
  final uri = Uri.tryParse(baseUrl);
  if (uri == null || !uri.hasAuthority || uri.host.isEmpty) {
    return false;
  }
  if (uri.scheme == 'https') {
    return true;
  }
  const devHosts = {'localhost', '127.0.0.1', '10.0.2.2'};
  return uri.scheme == 'http' &&
      kDebugMode &&
      debug &&
      !release &&
      devHosts.contains(uri.host);
}

class ApiClient {
  /// 허용되지 않는 주소면 요청을 만들기 전에 [ArgumentError]를 던진다(비밀번호가 평문으로 나가지 않게).
  ApiClient({
    required String baseUrl,
    CookieJar? cookieJar,
    IdempotencyKeys? keys,
    Dio? dio,
    bool release = kReleaseMode,
    bool debug = kDebugMode,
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
    if (!isAllowedBaseUrl(
      this.dio.options.baseUrl,
      release: release,
      debug: debug,
    )) {
      throw ArgumentError.value(
        this.dio.options.baseUrl,
        'baseUrl',
        'https 주소만 쓸 수 있습니다.',
      );
    }
    this.dio.interceptors.add(CookieManager(this.cookieJar));
  }

  final Dio dio;
  final CookieJar cookieJar;
  final IdempotencyKeys _keys;
  final _sessionExpired = StreamController<int>.broadcast();
  final _inFlight = <CancelToken>[];
  int _sessionGeneration = 0;

  /// 지금 세션의 세대 번호. 로그인·로그아웃으로 세션이 바뀔 때마다 [startNewSession]이 올린다.
  int get sessionGeneration => _sessionGeneration;

  /// 세션이 바뀌었다(로그인 성공, 로그아웃). 세대 번호를 올리고 진행 중인 요청을 모두 취소해, 이전 세션에서
  /// 보낸 요청의 늦은 응답(특히 401)이 새 세션에 영향을 주지 못하게 한다.
  int startNewSession() {
    _sessionGeneration++;
    for (final token in [..._inFlight]) {
      if (!token.isCancelled) {
        token.cancel('session changed');
      }
    }
    return _sessionGeneration;
  }

  /// 로그인이 필요한 요청이 세션 없음·만료(401 UNAUTHENTICATED)로 거절될 때마다, 그 요청을 보낸 시점의
  /// 세션 세대 번호와 함께 알린다. 받는 쪽은 현재 세대와 다르면 무시해야 한다.
  Stream<int> get sessionExpired => _sessionExpired.stream;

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

  /// [requireXsrf]가 true인 쓰기 요청은 XSRF 쿠키를 얻지 못하면 보내지 않고 연결 오류로 처리한다.
  /// [reportSessionExpiry]가 true면 401 UNAUTHENTICATED를 [sessionExpired]로 알린다.
  /// [cancelToken]으로 취소하면 [RequestCancelledException]을 던진다(오류·세션 만료로 알리지 않는다).
  /// 로그인 여부를 직접 묻는 호출(시작 시 세션 확인, 로그인, 로그아웃)은 false로 보내 호출자가 해석한다.
  Future<Response<dynamic>> send(
    String method,
    String path, {
    Object? data,
    Map<String, dynamic>? query,
    String? idempotencyKey,
    String? ifMatch,
    bool reportSessionExpiry = true,
    bool requireXsrf = false,
    CancelToken? cancelToken,
  }) async {
    final generation = _sessionGeneration;
    final token = cancelToken ?? CancelToken();
    _inFlight.add(token);
    try {
      return await _send(
        method,
        path,
        data: data,
        query: query,
        idempotencyKey: idempotencyKey,
        ifMatch: ifMatch,
        requireXsrf: requireXsrf,
        cancelToken: token,
      );
    } on ApiError catch (error) {
      if (reportSessionExpiry &&
          error.isSessionExpired &&
          generation == _sessionGeneration &&
          !_sessionExpired.isClosed) {
        _sessionExpired.add(generation);
      }
      rethrow;
    } finally {
      _inFlight.remove(token);
    }
  }

  Future<Response<dynamic>> _send(
    String method,
    String path, {
    Object? data,
    Map<String, dynamic>? query,
    String? idempotencyKey,
    String? ifMatch,
    bool requireXsrf = false,
    CancelToken? cancelToken,
  }) async {
    if (!_isRelativePath(path)) {
      throw ArgumentError.value(path, 'path', '서버 상대 경로만 보낼 수 있습니다.');
    }
    final headers = <String, dynamic>{idempotencyHeaderName: null};
    final isWrite = method.toUpperCase() != 'GET';
    if (isWrite) {
      final xsrf = await _ensureXsrfToken();
      if (xsrf == null && requireXsrf) {
        // 비밀번호처럼 민감한 값이 담긴 요청은 XSRF 쿠키를 못 받았으면 보내지 않는다.
        throw ApiError.network();
      }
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
        cancelToken: cancelToken,
        options: Options(
          method: method.toUpperCase(),
          headers: headers,
          validateStatus: (_) => true,
          followRedirects: false,
          responseType: ResponseType.plain,
        ),
      );
    } on DioException catch (error) {
      if (CancelToken.isCancel(error)) {
        throw const RequestCancelledException();
      }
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
