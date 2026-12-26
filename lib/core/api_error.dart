class FieldError {
  const FieldError({required this.field, required this.code, this.message});

  final String field;
  final String code;
  final String? message;

  factory FieldError.fromJson(Map<String, dynamic> json) => FieldError(
        field: json['field'] as String? ?? '',
        code: json['code'] as String? ?? '',
        message: json['message'] as String?,
      );
}

enum SaveOutcome { notSaved, unknown }

class ApiError implements Exception {
  const ApiError({
    required this.statusCode,
    required this.code,
    required this.message,
    this.traceId,
    this.retryable,
    this.fieldErrors = const [],
    this.retryAfterSeconds,
  });

  final int statusCode;
  final String code;
  final String message;
  final String? traceId;
  final bool? retryable;
  final List<FieldError> fieldErrors;
  final int? retryAfterSeconds;

  factory ApiError.fromResponse(int statusCode, Object? body) {
    if (body is Map<String, dynamic>) {
      final fields = body['fieldErrors'];
      return ApiError(
        statusCode: statusCode,
        code: body['code'] as String? ?? 'UNKNOWN',
        message: body['message'] as String? ?? '',
        traceId: body['traceId'] as String?,
        retryable: body['retryable'] as bool?,
        retryAfterSeconds: (body['retryAfterSeconds'] as num?)?.toInt(),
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

  factory ApiError.network() => const ApiError(
        statusCode: 0,
        code: 'NETWORK_ERROR',
        message: '',
        retryable: true,
      );

  bool get isNetworkError => statusCode == 0;

  bool get isLegalNoticeStale => code == 'LEGAL_NOTICE_STALE';

  bool get isRateLimited => statusCode == 429 || code == 'RATE_LIMITED';

  bool get isUnauthenticated => statusCode == 401;

  SaveOutcome? writeOutcome() {
    if (statusCode >= 400 && statusCode < 500 && statusCode != 408) {
      return SaveOutcome.notSaved;
    }
    return SaveOutcome.unknown;
  }

  @override
  String toString() => 'ApiError($statusCode $code traceId=$traceId)';
}
