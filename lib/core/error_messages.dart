import 'api_error.dart';

/// 화면에 보이는 오류 문구. 서버 `message`는 읽지 않고 오류 코드와 상태로만 문구를 고른다.
class ErrorCopy {
  const ErrorCopy(this.message, {this.reference});

  final String message;

  /// 문의할 때 쓰는 오류 참조번호(서버 traceId). 형식이 맞을 때만 있다.
  final String? reference;
}

const genericErrorCopy = '요청을 처리하지 못했습니다. 잠시 뒤에 다시 시도해 주세요.';
const connectionErrorCopy = '서버에 연결하지 못했습니다. 인터넷 연결을 확인한 뒤 다시 시도해 주세요.';
const timeoutErrorCopy = '서버 응답이 늦어지고 있습니다. 잠시 뒤에 다시 시도해 주세요.';
const contractErrorCopy = '서버에서 받은 내용을 확인하지 못했습니다. 잠시 뒤에 다시 시도해 주세요.';
const serverErrorCopy = '서버에서 요청을 처리하지 못했습니다. 잠시 뒤에 다시 시도해 주세요.';
const serviceUnavailableCopy = '서비스가 일시적으로 응답하지 못하고 있습니다.';
const rateLimitedCopy = '요청이 너무 많습니다.';
const loginLockedCopy = '로그인이 일시적으로 제한되었습니다.';

/// 저장 요청의 결과를 알 수 없을 때(네트워크·계약 오류, 408, 모든 5xx) 쓰는 문구.
const saveOutcomeUnknownCopy =
    '저장 결과를 확인하지 못했습니다. 같은 내용을 다시 저장하기 전에 목록에서 먼저 확인해 주세요.';

const _codeCopy = <String, String>{
  'UNAUTHENTICATED': '로그인이 필요합니다. 다시 로그인해 주세요.',
  'INVALID_CREDENTIALS': '이메일 또는 비밀번호가 맞지 않습니다.',
  'STEP_UP_REQUIRED': '중요한 작업이라 본인 확인이 필요합니다.',
  'INVALID_REQUEST': '입력한 내용을 확인해 주세요.',
  'FORBIDDEN': '이 작업을 할 권한이 없습니다. 사무소 대표에게 권한을 문의해 주세요.',
  'RECONSENT_REQUIRED': '개정된 약관에 다시 동의해야 업무를 이어갈 수 있습니다. 사이로 웹에서 동의해 주세요.',
  'OFFICE_WRITE_RESTRICTED':
      '결제 전이거나 결제 지연·인증 상태 때문에 지금은 저장할 수 없고 읽기만 가능합니다.',
  'FEATURE_NOT_OPEN': '현재 이용할 수 없는 기능입니다.',
  'RESOURCE_NOT_FOUND': '대상을 찾을 수 없습니다. 삭제되었거나 볼 수 없는 항목일 수 있습니다.',
  'SESSION_STORE_UNAVAILABLE': '로그인 상태를 잠시 확인할 수 없습니다. 몇 초 뒤에 다시 시도해 주세요.',
};

final _supportReference = RegExp(
  r'^(?:[\da-f]{8}(?:-[\da-f]{4}){3}-[\da-f]{12}|\d{1,10})$',
  caseSensitive: false,
);

/// 서버 추적 번호(UUID)나 숫자 번호 형식만 화면에 보인다. 진단 문구가 섞여 들어오는 것을 막는다.
String? supportReference(String? traceId) =>
    traceId != null && _supportReference.hasMatch(traceId) ? traceId : null;

String formatWait(int totalSeconds) {
  final seconds = totalSeconds < 0 ? 0 : totalSeconds;
  final minutes = seconds ~/ 60;
  final rest = seconds % 60;
  if (minutes == 0) {
    return '$rest초';
  }
  return rest == 0 ? '$minutes분' : '$minutes분 $rest초';
}

String _wait(String lead, int? seconds) => seconds != null && seconds > 0
    ? '$lead ${formatWait(seconds)} 뒤에 다시 시도해 주세요.'
    : '$lead 잠시 뒤에 다시 시도해 주세요.';

/// 오류를 화면 문구로 바꾼다. [overrides]는 화면 맥락별 문구가 공통 사전보다 앞선다.
ErrorCopy describeError(
  Object error, {
  Map<String, String> overrides = const {},
}) {
  if (error is! ApiError) {
    return const ErrorCopy(genericErrorCopy);
  }
  final reference = supportReference(error.traceId);
  String message;
  if (error.isContractError) {
    message = contractErrorCopy;
  } else if (error.isNetworkError) {
    message = error.networkKind == NetworkKind.timeout
        ? timeoutErrorCopy
        : connectionErrorCopy;
  } else if (error.statusCode >= 500) {
    message = overrides[error.code] ??
        (error.code == 'SESSION_STORE_UNAVAILABLE'
            ? _codeCopy[error.code]!
            : error.statusCode == 503
                ? _wait(serviceUnavailableCopy, error.retryAfterSeconds)
                : serverErrorCopy);
  } else if (error.code == 'LOGIN_LOCKED') {
    message = _wait(loginLockedCopy, error.retryAfterSeconds ?? 15 * 60);
  } else if (error.code == 'RATE_LIMITED' || error.statusCode == 429) {
    message = _wait(rateLimitedCopy, error.retryAfterSeconds);
  } else {
    message = overrides[error.code] ?? _codeCopy[error.code] ?? genericErrorCopy;
  }
  return ErrorCopy(message, reference: reference);
}

/// 저장 요청의 오류 문구. 결과를 알 수 없는 오류는 저장 여부 확인 안내로 바꾼다.
ErrorCopy describeWriteError(
  Object error, {
  Map<String, String> overrides = const {},
}) {
  if (error is ApiError && error.isWriteOutcomeUnknown) {
    return ErrorCopy(
      saveOutcomeUnknownCopy,
      reference: supportReference(error.traceId),
    );
  }
  return describeError(error, overrides: overrides);
}
