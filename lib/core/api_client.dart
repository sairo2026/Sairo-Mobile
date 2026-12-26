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

  Future<Response<dynamic>> send(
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
    final headers = <String, dynamic>{};
    final isWrite = method.toUpperCase() != 'GET';
    if (isWrite) {
      final xsrf = await _xsrfToken();
      if (xsrf != null) {
        headers[xsrfHeaderName] = xsrf;
      }
      final kind = WritePolicy.classify(method, path);
      if (kind == WriteKind.idempotentCreate) {
        headers[idempotencyHeaderName] = idempotencyKey ?? _keys.newKey();
      } else {
        headers[idempotencyHeaderName] = null;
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
        ),
      );
    } on DioException catch (error) {
      final failed = error.response;
      if (failed != null && failed.statusCode != null) {
        throw ApiError.fromResponse(failed.statusCode!, failed.data);
      }
      throw ApiError.network();
    }
    final status = response.statusCode ?? 0;
    if (status >= 200 && status < 300) {
      return response;
    }
    throw ApiError.fromResponse(status, response.data);
  }
}
