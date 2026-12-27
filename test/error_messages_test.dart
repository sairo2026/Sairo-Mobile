import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sairo_mobile/core/api_client.dart';
import 'package:sairo_mobile/core/api_error.dart';
import 'package:sairo_mobile/core/error_messages.dart';
import 'package:sairo_mobile/core/widgets/status_views.dart';

import 'support/fake_server.dart';

ApiError _error(int status, String code, {String? traceId}) => ApiError(
      statusCode: status,
      code: code,
      message: serverMessageSentinel,
      traceId: traceId,
    );

void main() {
  group('세션 만료 판정', () {
    test('401 UNAUTHENTICATED만 세션 만료다', () {
      expect(_error(401, 'UNAUTHENTICATED').isSessionExpired, isTrue);
      expect(_error(401, 'INVALID_CREDENTIALS').isSessionExpired, isFalse);
      expect(_error(401, 'STEP_UP_REQUIRED').isSessionExpired, isFalse);
      expect(_error(403, 'FORBIDDEN').isSessionExpired, isFalse);
      expect(ApiError.network().isSessionExpired, isFalse);
    });

    test('API 클라이언트는 세션 만료만 알리고, 확인 호출은 알리지 않는다', () async {
      final server = FakeSairoServer();
      final client = clientFor(server);
      var events = 0;
      client.sessionExpired.listen((_) => events++);

      await expectLater(client.send('GET', '/api/customers'), throwsA(isA<ApiError>()));
      await expectLater(
        client.send('GET', '/api/me', reportSessionExpiry: false),
        throwsA(isA<ApiError>()),
      );
      server.overrides['GET /api/other'] =
          (_) => jsonBody(401, errorBody('INVALID_CREDENTIALS'));
      await expectLater(client.send('GET', '/api/other'), throwsA(isA<ApiError>()));
      await Future<void>.delayed(Duration.zero);

      expect(events, 1);
    });
  });

  group('쓰기 요청의 XSRF 쿠키', () {
    test('쿠키가 없으면 공개 조회로 먼저 받고, 있으면 다시 받지 않는다', () async {
      final server = FakeSairoServer();
      final client = clientFor(server);
      server.signedIn = true;

      await client.send('PUT', '/api/me/settings', data: {}).catchError(
        (_) => Response<dynamic>(requestOptions: RequestOptions()),
      );
      expect(server.requests.first.path, ApiClient.xsrfPrimingPath);
      expect(server.requests.last.headers['X-XSRF-TOKEN'], 'xsrf-1');

      final before = server.requests.length;
      await client.send('PUT', '/api/me/settings', data: {}).catchError(
        (_) => Response<dynamic>(requestOptions: RequestOptions()),
      );
      expect(server.requests.length, before + 1);
    });
  });

  group('오류 문구', () {
    test('서버 message는 어떤 경우에도 문구에 들어가지 않는다', () {
      final errors = <ApiError>[
        _error(400, 'INVALID_REQUEST'),
        _error(401, 'UNAUTHENTICATED'),
        _error(403, 'FORBIDDEN'),
        _error(403, 'OFFICE_WRITE_RESTRICTED'),
        _error(404, 'RESOURCE_NOT_FOUND'),
        _error(409, 'SOMETHING_UNKNOWN'),
        _error(429, 'RATE_LIMITED'),
        _error(500, 'INTERNAL_ERROR'),
        _error(503, 'SERVICE_UNAVAILABLE'),
        ApiError.network(),
        ApiError.contract(),
      ];
      for (final error in errors) {
        expect(describeError(error).message, isNot(contains(serverMessageSentinel)));
        expect(describeWriteError(error).message, isNot(contains(serverMessageSentinel)));
      }
    });

    test('연결 실패와 시간 초과를 구분한다', () {
      expect(
        describeError(ApiError.network(kind: NetworkKind.timeout)).message,
        timeoutErrorCopy,
      );
      expect(
        describeError(ApiError.network(kind: NetworkKind.connection)).message,
        connectionErrorCopy,
      );
      expect(describeError(ApiError.contract()).message, contractErrorCopy);
    });

    test('오류 참조번호는 UUID나 숫자 형식일 때만 보인다', () {
      expect(supportReference(validTraceId), validTraceId);
      expect(supportReference('12345'), '12345');
      expect(supportReference('java.lang.NullPointerException'), isNull);
      expect(supportReference('abc def'), isNull);
      expect(supportReference(null), isNull);
      expect(describeError(_error(500, 'INTERNAL_ERROR', traceId: 'oops')).reference, isNull);
      expect(
        describeError(_error(500, 'INTERNAL_ERROR', traceId: validTraceId)).reference,
        validTraceId,
      );
    });

    test('대기 시간은 분과 초로 읽기 쉽게 쓴다', () {
      expect(formatWait(30), '30초');
      expect(formatWait(60), '1분');
      expect(formatWait(90), '1분 30초');
      expect(formatWait(-5), '0초');
    });
  });

  group('저장 결과 미확정 규칙', () {
    test('네트워크·계약 오류, 408, 모든 5xx는 저장 여부를 알 수 없다', () {
      final unknown = <ApiError>[
        ApiError.network(),
        ApiError.network(kind: NetworkKind.timeout),
        ApiError.contract(),
        _error(408, 'REQUEST_TIMEOUT'),
        _error(500, 'INTERNAL_ERROR'),
        _error(502, 'UNKNOWN'),
        _error(503, 'SERVICE_UNAVAILABLE'),
        _error(504, 'UNKNOWN'),
      ];
      for (final error in unknown) {
        expect(error.isWriteOutcomeUnknown, isTrue, reason: '$error');
        expect(describeWriteError(error).message, saveOutcomeUnknownCopy);
      }
    });

    test('408을 뺀 4xx는 저장되지 않은 것이라 확인 안내를 쓰지 않는다', () {
      for (final status in [400, 401, 403, 404, 409, 422, 429]) {
        final error = _error(status, 'SOMETHING');
        expect(error.isWriteOutcomeUnknown, isFalse, reason: '$status');
        expect(describeWriteError(error).message, isNot(saveOutcomeUnknownCopy));
      }
    });

    test('미확정 안내는 같은 내용을 바로 다시 저장하지 말고 목록에서 먼저 확인하라고 쓴다', () {
      expect(saveOutcomeUnknownCopy, contains('저장 결과를 확인하지 못했습니다'));
      expect(saveOutcomeUnknownCopy, contains('다시 저장하기 전에 목록에서 먼저 확인'));
    });
  });

  group('공용 상태 화면', () {
    Future<void> show(WidgetTester tester, Widget child) => tester.pumpWidget(
          MaterialApp(home: Scaffold(body: child)),
        );

    testWidgets('불러오는 중 화면은 안내 문구를 스크린 리더에 알린다', (tester) async {
      final handle = tester.ensureSemantics();
      await show(tester, const LoadingView(label: '목록을 불러오는 중입니다.'));
      expect(find.bySemanticsLabel('목록을 불러오는 중입니다.'), findsOneWidget);
      handle.dispose();
    });

    final views = <String, ({Object error, bool write, String title, String copy})>{
      '연결 실패': (
        error: ApiError.network(),
        write: false,
        title: '연결하지 못했습니다',
        copy: connectionErrorCopy,
      ),
      '서버 오류': (
        error: ApiError(
          statusCode: 500,
          code: 'INTERNAL_ERROR',
          message: serverMessageSentinel,
          traceId: validTraceId,
        ),
        write: false,
        title: '서버가 응답하지 못했습니다',
        copy: serverErrorCopy,
      ),
      '권한 부족': (
        error: const ApiError(
          statusCode: 403,
          code: 'FORBIDDEN',
          message: serverMessageSentinel,
        ),
        write: false,
        title: '권한이 없습니다',
        copy: '이 작업을 할 권한이 없습니다. 사무소 대표에게 권한을 문의해 주세요.',
      ),
      '저장 결과 미확정(연결 끊김)': (
        error: ApiError.network(),
        write: true,
        title: '저장 결과를 확인하지 못했습니다',
        copy: saveOutcomeUnknownCopy,
      ),
      '저장 결과 미확정(503)': (
        error: const ApiError(
          statusCode: 503,
          code: 'SERVICE_UNAVAILABLE',
          message: serverMessageSentinel,
        ),
        write: true,
        title: '저장 결과를 확인하지 못했습니다',
        copy: saveOutcomeUnknownCopy,
      ),
      '저장 거절(409)은 미확정이 아니다': (
        error: const ApiError(
          statusCode: 409,
          code: 'SOMETHING_NEW',
          message: serverMessageSentinel,
        ),
        write: true,
        title: '처리하지 못했습니다',
        copy: genericErrorCopy,
      ),
    };

    for (final entry in views.entries) {
      testWidgets('오류 화면: ${entry.key}', (tester) async {
        var retried = 0;
        await show(
          tester,
          ErrorView(
            error: entry.value.error,
            isWrite: entry.value.write,
            onRetry: () => retried++,
          ),
        );
        expect(find.text(entry.value.title), findsOneWidget);
        expect(find.text(entry.value.copy), findsOneWidget);
        expect(find.textContaining(serverMessageSentinel), findsNothing);
        await tester.tap(find.text('다시 시도'));
        expect(retried, 1);
      });
    }

    testWidgets('오류 참조번호는 별도 줄로 보인다', (tester) async {
      await show(
        tester,
        ErrorView(
          error: const ApiError(
            statusCode: 500,
            code: 'INTERNAL_ERROR',
            message: '',
            traceId: validTraceId,
          ),
        ),
      );
      expect(find.text('오류 참조번호: $validTraceId'), findsOneWidget);
    });
  });
}
