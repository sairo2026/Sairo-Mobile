class FieldError {
  const FieldError({required this.field, required this.code, this.message});

  final String field;
  final String code;
  final String? message;

  factory FieldError.fromJson(Map<String, dynamic> json) => FieldError(
        field: _string(json['field']) ?? '',
        code: _string(json['code']) ?? '',
        message: _string(json['message']),
      );
}

String? _string(Object? value) => value is String ? value : null;

bool? _bool(Object? value) => value is bool ? value : null;

int? _int(Object? value) => value is num ? value.toInt() : null;

enum SaveOutcome { notSaved, unknown }

/// 호출한 쪽이 요청을 직접 취소했다. 오류가 아니므로 화면에 보이지 않고 세션 만료로도 알리지 않는다.
class RequestCancelledException implements Exception {
  const RequestCancelledException();

  @override
  String toString() => 'RequestCancelledException';
}

/// 서버 응답을 받지 못한 이유. 화면 문구를 고르는 데만 쓴다.
enum NetworkKind { timeout, connection, other }

class ApiError implements Exception {
  const ApiError({
    required this.statusCode,
    required this.code,
    required this.message,
    this.traceId,
    this.retryable,
    this.fieldErrors = const [],
    this.retryAfterSeconds,
    this.details = const {},
    this.networkKind = NetworkKind.other,
  });

  final int statusCode;
  final String code;

  /// 서버가 준 발생 조건 설명. 개발자용이며 화면에 보이지 않는다.
  final String message;
  final String? traceId;
  final bool? retryable;
  final List<FieldError> fieldErrors;
  final int? retryAfterSeconds;

  /// 오류 본문 전체. 로그인 실패 횟수처럼 코드별로 더해지는 선택 필드를 읽을 때만 쓴다.
  final Map<String, dynamic> details;
  final NetworkKind networkKind;

  static const contractErrorCode = 'CONTRACT_ERROR';

  factory ApiError.fromResponse(int statusCode, Object? body) {
    if (body is Map<String, dynamic>) {
      final fields = body['fieldErrors'];
      return ApiError(
        statusCode: statusCode,
        code: _string(body['code']) ?? 'UNKNOWN',
        message: _string(body['message']) ?? '',
        traceId: _string(body['traceId']),
        retryable: _bool(body['retryable']),
        retryAfterSeconds: _int(body['retryAfterSeconds']),
        details: body,
        fieldErrors: fields is List
            ? fields
                .whereType<Map<String, dynamic>>()
                .map(FieldError.fromJson)
                .toList()
            : const [],
      );
    }
    return ApiError(statusCode: statusCode, code: 'UNKNOWN', message: '');
  }

  factory ApiError.network({NetworkKind kind = NetworkKind.other}) => ApiError(
        statusCode: 0,
        code: 'NETWORK_ERROR',
        message: '',
        retryable: true,
        networkKind: kind,
      );

  /// 2xx 응답인데 본문이 계약과 다를 때. 서버 처리 결과를 알 수 없으므로 연결 오류와 같은 상태 0으로 둔다.
  factory ApiError.contract() => const ApiError(
        statusCode: 0,
        code: contractErrorCode,
        message: '',
      );

  bool get isNetworkError => statusCode == 0;

  bool get isContractError => code == contractErrorCode;

  bool get isLegalNoticeStale => code == 'LEGAL_NOTICE_STALE';

  bool get isRateLimited => statusCode == 429 || code == 'RATE_LIMITED';

  bool get isUnauthenticated => statusCode == 401;

  /// 세션이 없거나 만료된 경우만 해당한다. 같은 401이어도 비밀번호 불일치(INVALID_CREDENTIALS)나
  /// 재인증 요구(STEP_UP_REQUIRED)는 세션 만료가 아니다.
  bool get isSessionExpired => statusCode == 401 && code == 'UNAUTHENTICATED';

  /// 저장 요청이 서버에서 처리됐는지 알 수 없는 경우다. 네트워크·계약 오류, 408, 모든 5xx가 해당한다.
  bool get isWriteOutcomeUnknown => writeOutcome() == SaveOutcome.unknown;

  SaveOutcome? writeOutcome() {
    if (statusCode >= 400 && statusCode < 500 && statusCode != 408) {
      return SaveOutcome.notSaved;
    }
    return SaveOutcome.unknown;
  }

  @override
  String toString() => 'ApiError($statusCode $code traceId=$traceId)';
}
