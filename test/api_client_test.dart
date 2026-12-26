import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sairo_mobile/core/api_client.dart';
import 'package:sairo_mobile/core/api_error.dart';

class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this._respond);

  final Future<ResponseBody> Function(RequestOptions options) _respond;
  RequestOptions? last;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) {
    last = options;
    return _respond(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _json(int status, String body) => ResponseBody.fromString(
      body,
      status,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );

void main() {
  test('주입된 기본 Dio에서도 4xx 응답 본문을 ApiError로 읽는다', () async {
    final adapter = _FakeAdapter(
      (_) async => _json(409, '{"code":"LEGAL_NOTICE_STALE","traceId":"t1"}'),
    );
    final dio = Dio(BaseOptions(baseUrl: 'https://example.invalid'))
      ..httpClientAdapter = adapter;
    final client = ApiClient(baseUrl: 'https://example.invalid', dio: dio);

    await expectLater(
      client.send('POST', '/api/customers', data: {}),
      throwsA(
        isA<ApiError>()
            .having((e) => e.statusCode, 'statusCode', 409)
            .having((e) => e.isLegalNoticeStale, 'stale', true)
            .having((e) => e.writeOutcome(), 'outcome', SaveOutcome.notSaved),
      ),
    );
  });

  test('연결 실패는 상태 0 결과 미확정으로 분류한다', () async {
    final adapter = _FakeAdapter(
      (options) async => throw DioException(
        requestOptions: options,
        type: DioExceptionType.connectionTimeout,
      ),
    );
    final dio = Dio(BaseOptions(baseUrl: 'https://example.invalid'))
      ..httpClientAdapter = adapter;
    final client = ApiClient(baseUrl: 'https://example.invalid', dio: dio);

    await expectLater(
      client.send('POST', '/api/customers', data: {}),
      throwsA(
        isA<ApiError>()
            .having((e) => e.isNetworkError, 'network', true)
            .having((e) => e.writeOutcome(), 'outcome', SaveOutcome.unknown),
      ),
    );
  });

  test('멱등 키 대상 쓰기는 호출자가 넘긴 키를 그대로 헤더에 붙인다', () async {
    final adapter = _FakeAdapter((_) async => _json(200, '{}'));
    final dio = Dio(BaseOptions(baseUrl: 'https://example.invalid'))
      ..httpClientAdapter = adapter;
    final client = ApiClient(baseUrl: 'https://example.invalid', dio: dio);

    await client.send(
      'POST',
      '/api/subscriptions/purchase-consent',
      data: {},
      idempotencyKey: 'fixed-key-1',
    );

    expect(adapter.last?.headers['Idempotency-Key'], 'fixed-key-1');
  });

  test('멱등 키 대상이 아닌 쓰기에는 키 헤더를 붙이지 않는다', () async {
    final adapter = _FakeAdapter((_) async => _json(200, '{}'));
    final dio = Dio(BaseOptions(baseUrl: 'https://example.invalid'))
      ..httpClientAdapter = adapter;
    final client = ApiClient(baseUrl: 'https://example.invalid', dio: dio);

    await client.send(
      'POST',
      '/api/subscriptions/first-payment',
      data: {},
      idempotencyKey: 'ignored',
    );

    expect(adapter.last?.headers['Idempotency-Key'], isNull);
  });

  test('절대 주소나 다른 호스트를 가리키는 경로는 보내지 않고 거절한다', () async {
    final adapter = _FakeAdapter((_) async => _json(200, '{}'));
    final dio = Dio(BaseOptions(baseUrl: 'https://example.invalid'))
      ..httpClientAdapter = adapter;
    final client = ApiClient(baseUrl: 'https://example.invalid', dio: dio);

    for (final path in [
      'https://other.invalid/api/customers',
      '//other.invalid/api/customers',
      'api/customers',
      '',
    ]) {
      expect(
        () => client.send('POST', path, data: {}),
        throwsArgumentError,
        reason: path,
      );
    }
    expect(adapter.last, isNull);
  });

  test('주입된 Dio에 기본 Idempotency-Key 헤더가 있어도 비대상 경로에는 나가지 않는다', () async {
    final adapter = _FakeAdapter((_) async => _json(200, '{}'));
    final dio = Dio(
      BaseOptions(
        baseUrl: 'https://example.invalid',
        headers: {'Idempotency-Key': 'inherited'},
      ),
    )..httpClientAdapter = adapter;
    final client = ApiClient(baseUrl: 'https://example.invalid', dio: dio);

    await client.send('POST', '/api/subscriptions/retry-payment', data: {});

    expect(adapter.last?.headers['Idempotency-Key'], isNull);
  });

  test('쓰기 요청은 리다이렉트를 따라가지 않고 3xx를 오류로 돌려준다', () async {
    final adapter = _FakeAdapter(
      (_) async => ResponseBody.fromString(
        '',
        307,
        headers: {
          'location': ['https://other.invalid/steal'],
        },
      ),
    );
    final dio = Dio(BaseOptions(baseUrl: 'https://example.invalid'))
      ..httpClientAdapter = adapter;
    final client = ApiClient(baseUrl: 'https://example.invalid', dio: dio);

    await expectLater(
      client.send('POST', '/api/customers', data: {}),
      throwsA(isA<ApiError>().having((e) => e.statusCode, 'statusCode', 307)),
    );
    expect(adapter.last?.followRedirects, false);
  });

  test('오류 본문이 깨진 JSON이어도 HTTP 상태로 분류한다', () async {
    for (final entry in {
      400: SaveOutcome.notSaved,
      409: SaveOutcome.notSaved,
      503: SaveOutcome.unknown,
    }.entries) {
      final adapter = _FakeAdapter((_) async => _json(entry.key, '<html>broken'));
      final dio = Dio(BaseOptions(baseUrl: 'https://example.invalid'))
        ..httpClientAdapter = adapter;
      final client = ApiClient(baseUrl: 'https://example.invalid', dio: dio);

      await expectLater(
        client.send('POST', '/api/customers', data: {}),
        throwsA(
          isA<ApiError>()
              .having((e) => e.statusCode, 'statusCode', entry.key)
              .having((e) => e.code, 'code', 'UNKNOWN')
              .having((e) => e.writeOutcome(), 'outcome', entry.value),
        ),
        reason: '${entry.key}',
      );
    }
  });

  test('깨진 JSON 본문의 3xx도 상태를 유지한다', () async {
    final adapter = _FakeAdapter(
      (_) async => ResponseBody.fromString(
        '{broken',
        307,
        headers: {
          Headers.contentTypeHeader: ['application/json'],
          'location': ['https://other.invalid/x'],
        },
      ),
    );
    final dio = Dio(BaseOptions(baseUrl: 'https://example.invalid'))
      ..httpClientAdapter = adapter;
    final client = ApiClient(baseUrl: 'https://example.invalid', dio: dio);

    await expectLater(
      client.send('POST', '/api/customers', data: {}),
      throwsA(isA<ApiError>().having((e) => e.statusCode, 'statusCode', 307)),
    );
  });

  test('성공 응답의 본문은 JSON으로 해석해 돌려준다', () async {
    final adapter = _FakeAdapter((_) async => _json(200, '{"id":5}'));
    final dio = Dio(BaseOptions(baseUrl: 'https://example.invalid'))
      ..httpClientAdapter = adapter;
    final client = ApiClient(baseUrl: 'https://example.invalid', dio: dio);

    final response = await client.send('GET', '/api/customers/5');

    expect(response.data, {'id': 5});
  });

  test('조회 요청에도 주입된 Dio의 기본 Idempotency-Key 헤더를 보내지 않는다', () async {
    final adapter = _FakeAdapter((_) async => _json(200, '{}'));
    final dio = Dio(
      BaseOptions(
        baseUrl: 'https://example.invalid',
        headers: {'Idempotency-Key': 'inherited'},
      ),
    )..httpClientAdapter = adapter;
    final client = ApiClient(baseUrl: 'https://example.invalid', dio: dio);

    await client.send('GET', '/api/customers');

    expect(adapter.last?.headers['Idempotency-Key'], isNull);
  });
}
