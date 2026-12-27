import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:sairo_mobile/core/api_client.dart';

const baseUrl = 'https://example.invalid';
const serverMessageSentinel = 'SERVER-MESSAGE-MUST-NOT-RENDER';
const validTraceId = '123e4567-e89b-12d3-a456-426614174000';

ResponseBody jsonBody(
  int status,
  Object? body, {
  List<String> cookies = const [],
}) =>
    ResponseBody.fromString(
      body is String ? body : jsonEncode(body),
      status,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
        if (cookies.isNotEmpty) 'set-cookie': cookies,
      },
    );

Map<String, Object?> errorBody(
  String code, {
  String traceId = validTraceId,
  Map<String, Object?> extra = const {},
}) =>
    {
      'code': code,
      'message': serverMessageSentinel,
      'traceId': traceId,
      ...extra,
    };

/// 서버 규칙을 흉내 내는 시험용 어댑터: XSRF 쿠키는 첫 요청에서 내려오고, 쓰기는 헤더가 없으면 403,
/// 로그인하면 세션 쿠키와 새 XSRF 값이 내려오며, 세션이 없으면 401 UNAUTHENTICATED다.
class FakeSairoServer implements HttpClientAdapter {
  String xsrf = 'xsrf-1';
  bool signedIn = false;
  String password = 'correct-pw';
  int failures = 0;
  int userId = 7;
  String displayName = '김하나';
  Map<String, Object?> context = {
    'reconsentRequired': false, 'accessCondition': 'ACTIVE',
    'officeId': 3,
    'officeName': '가나다 공인중개사사무소',
    'role': 'OWNER',
    'roleGroup': 'OWNER',
  };

  /// `GET /api/home`의 기본 응답(오늘 일정·업무가 없는 사무소).
  Map<String, Object?> home = {
    'todayScheduledVisits': <Object?>[],
    'todayScheduledVisitCount': 0,
    'openTasks': <Object?>[],
  };

  /// 경로별로 응답을 강제한다(`METHOD path`).
  final overrides = <String, FutureOr<ResponseBody> Function(RequestOptions)>{};
  final requests = <RequestOptions>[];

  Iterable<RequestOptions> where(String method, String path) =>
      requests.where(
        (r) => r.method == method && r.path.split('?').first == path,
      );

  void expireSession() => signedIn = false;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    final path = options.path.split('?').first;
    final forced = overrides['${options.method} $path'];
    if (forced != null) {
      return forced(options);
    }
    final cookie = '${options.headers['cookie'] ?? ''}';
    final cookies = <String>[
      if (!cookie.contains('XSRF-TOKEN=')) 'XSRF-TOKEN=$xsrf; Path=/; Secure',
    ];
    if (options.method != 'GET' &&
        options.headers['X-XSRF-TOKEN'] != xsrf) {
      return jsonBody(403, errorBody('FORBIDDEN'), cookies: cookies);
    }
    final hasSession = signedIn && cookie.contains('SESSION=sess-1');
    // 실제 서버(ReconsentInterceptor)처럼: 약관 재동의가 필요한 계정은 예외 경로 말고는 403 RECONSENT_REQUIRED다.
    // 예외: GET /api/auth/context, GET /api/me/session, POST /api/auth/logout 등. XSRF 쿠키를 받으려는
    // 공개 조회(GET /api/terms)는 결과를 쓰지 않으므로 여기서는 열어 둔다.
    if (hasSession &&
        context['reconsentRequired'] == true &&
        !const {
          'GET /api/auth/context',
          'GET /api/me/session',
          'POST /api/auth/logout',
          'GET /api/terms',
        }.contains('${options.method} $path')) {
      return jsonBody(403, errorBody('RECONSENT_REQUIRED'));
    }
    switch ('${options.method} $path') {
      case 'POST /api/auth/login':
        final data = options.data as Map;
        if (failures >= 5) {
          return jsonBody(
            429,
            errorBody('LOGIN_LOCKED', extra: {'retryAfterSeconds': 900}),
          );
        }
        if (data['password'] != password) {
          failures++;
          return jsonBody(
            401,
            errorBody('INVALID_CREDENTIALS', extra: {
              'failedAttempts': failures,
              'remainingAttempts': 5 - failures,
              'maxAttempts': 5,
              'lockMinutes': 15,
            }),
          );
        }
        failures = 0;
        signedIn = true;
        xsrf = 'xsrf-2';
        return jsonBody(
          200,
          {'accessCondition': context['accessCondition']},
          cookies: [
            'SESSION=sess-1; Path=/; Secure; HttpOnly',
            'XSRF-TOKEN=xsrf-2; Path=/; Secure',
          ],
        );
      case 'GET /api/auth/context':
        return hasSession
            ? jsonBody(200, context)
            : jsonBody(401, errorBody('UNAUTHENTICATED'), cookies: cookies);
      case 'GET /api/me':
        return hasSession
            ? jsonBody(200, {'userId': userId, 'displayName': displayName})
            : jsonBody(401, errorBody('UNAUTHENTICATED'), cookies: cookies);
      case 'POST /api/auth/logout':
        if (!hasSession) {
          return jsonBody(401, errorBody('UNAUTHENTICATED'));
        }
        signedIn = false;
        return ResponseBody.fromString('', 204);
      case 'GET /api/home':
        return hasSession
            ? jsonBody(200, home)
            : jsonBody(401, errorBody('UNAUTHENTICATED'), cookies: cookies);
      case 'GET /api/terms':
        return jsonBody(200, <Object?>[], cookies: cookies);
      default:
        return hasSession
            ? jsonBody(200, <String, Object?>{})
            : jsonBody(401, errorBody('UNAUTHENTICATED'), cookies: cookies);
    }
  }

  @override
  void close({bool force = false}) {}
}

ApiClient clientFor(FakeSairoServer server) => ApiClient(
      baseUrl: baseUrl,
      dio: Dio(BaseOptions(baseUrl: baseUrl))..httpClientAdapter = server,
    );
