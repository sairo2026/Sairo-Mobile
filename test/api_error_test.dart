import 'package:flutter_test/flutter_test.dart';
import 'package:sairo_mobile/core/api_error.dart';

void main() {
  test('서버 오류 본문을 코드·추적 번호·필드 오류로 읽는다', () {
    final error = ApiError.fromResponse(400, {
      'code': 'INVALID_REQUEST',
      'message': '요청 형식이 올바르지 않습니다.',
      'traceId': 'abc',
      'retryable': false,
      'fieldErrors': [
        {'field': 'legalNoticeConfirmation', 'code': 'REQUIRED', 'message': 'x'},
      ],
    });
    expect(error.code, 'INVALID_REQUEST');
    expect(error.traceId, 'abc');
    expect(error.retryable, false);
    expect(error.fieldErrors.single.field, 'legalNoticeConfirmation');
    expect(error.fieldErrors.single.code, 'REQUIRED');
  });

  test('본문이 없거나 형식이 달라도 코드 UNKNOWN으로 안전하게 읽는다', () {
    final error = ApiError.fromResponse(502, '<html>');
    expect(error.code, 'UNKNOWN');
    expect(error.statusCode, 502);
  });

  test('고지 문구 변경 409와 요청 제한 429를 구분한다', () {
    expect(ApiError.fromResponse(409, {'code': 'LEGAL_NOTICE_STALE'}).isLegalNoticeStale, true);
    expect(ApiError.fromResponse(429, {'code': 'RATE_LIMITED', 'retryAfterSeconds': 5}).isRateLimited, true);
    expect(ApiError.fromResponse(429, {'code': 'RATE_LIMITED', 'retryAfterSeconds': 5}).retryAfterSeconds, 5);
  });

  test('쓰기 오류는 4xx면 저장 안 됨, 5xx나 시간 초과면 결과 미확정이다', () {
    expect(ApiError.fromResponse(400, {'code': 'INVALID_REQUEST'}).writeOutcome(), SaveOutcome.notSaved);
    expect(ApiError.fromResponse(409, {'code': 'X'}).writeOutcome(), SaveOutcome.notSaved);
    expect(ApiError.fromResponse(503, {'code': 'SERVICE_UNAVAILABLE'}).writeOutcome(), SaveOutcome.unknown);
    expect(ApiError.fromResponse(408, null).writeOutcome(), SaveOutcome.unknown);
  });

  test('네트워크 끊김·시간 초과는 쓰기에서 결과 미확정으로 분류한다', () {
    final error = ApiError.network();
    expect(error.isNetworkError, true);
    expect(error.code, 'NETWORK_ERROR');
    expect(error.writeOutcome(), SaveOutcome.unknown);
  });

  test('오류 본문의 값 모양이 예상과 달라도 상태만으로 분류한다', () {
    final error = ApiError.fromResponse(503, {
      'code': 503,
      'message': ['x'],
      'traceId': 7,
      'retryable': 'yes',
      'retryAfterSeconds': 'soon',
      'fieldErrors': 'oops',
    });
    expect(error.code, 'UNKNOWN');
    expect(error.message, '');
    expect(error.traceId, isNull);
    expect(error.retryable, isNull);
    expect(error.retryAfterSeconds, isNull);
    expect(error.fieldErrors, isEmpty);
    expect(error.writeOutcome(), SaveOutcome.unknown);

    final mixed = ApiError.fromResponse(400, {
      'code': 'INVALID_REQUEST',
      'fieldErrors': [
        {'field': 1, 'code': 2, 'message': 3},
        'bad',
      ],
    });
    expect(mixed.fieldErrors.length, 1);
    expect(mixed.fieldErrors.single.field, '');
    expect(mixed.writeOutcome(), SaveOutcome.notSaved);
  });
}
