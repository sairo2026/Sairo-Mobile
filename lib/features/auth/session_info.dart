import '../../core/api_error.dart';

/// 서버가 판정한 접근 상태(`GET /api/auth/context`의 accessCondition).
enum AccessCondition {
  preVerification('PRE_VERIFICATION'),
  officeUnderReview('OFFICE_UNDER_REVIEW'),
  verifiedUnpaid('VERIFIED_UNPAID'),
  active('ACTIVE'),
  paymentOverdue('PAYMENT_OVERDUE'),
  authRevoked('AUTH_REVOKED'),
  removed('REMOVED'),
  returnExpired('RETURN_EXPIRED');

  const AccessCondition(this.wire);

  final String wire;

  static AccessCondition? parse(String value) {
    for (final condition in values) {
      if (condition.wire == value) {
        return condition;
      }
    }
    return null;
  }
}

final _instantPattern = RegExp(
  r'^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2}):(\d{2})(?:\.\d{1,9})?'
  r'(?:[zZ]|[+-](\d{2})(?::?(\d{2}))?)$',
);

bool _isLeapYear(int year) =>
    (year % 4 == 0 && year % 100 != 0) || year % 400 == 0;

int _daysInMonth(int year, int month) => switch (month) {
      2 => _isLeapYear(year) ? 29 : 28,
      4 || 6 || 9 || 11 => 30,
      _ => 31,
    };

/// 시각 필드를 읽는다. 키가 없거나 null이면 null(그 값이 없다는 뜻)이다.
/// 값이 있는데 문자열이 아니거나, 시간대 표기가 없거나, 존재하지 않는 날짜·시각(2월 30일, 13월,
/// 24시, 60초 등)이면 계약 오류다. `DateTime.parse`는 2월 30일을 3월 2일로 보정하므로
/// 먼저 각 구성 요소를 직접 범위 검사한 뒤에만 해석한다.
DateTime? _parseInstant(Object? raw) {
  if (raw == null) {
    return null;
  }
  final match = raw is String ? _instantPattern.firstMatch(raw) : null;
  if (match == null) {
    throw ApiError.contract();
  }
  int part(int group) => int.parse(match.group(group)!);
  final year = part(1);
  final month = part(2);
  final day = part(3);
  final offsetHour = match.group(7) == null ? 0 : part(7);
  final offsetMinute = match.group(8) == null ? 0 : part(8);
  if (month < 1 ||
      month > 12 ||
      day < 1 ||
      day > _daysInMonth(year, month) ||
      part(4) > 23 ||
      part(5) > 59 ||
      part(6) > 59 ||
      offsetHour > 23 ||
      offsetMinute > 59) {
    throw ApiError.contract();
  }
  final parsed = DateTime.tryParse(raw as String);
  if (parsed == null) {
    throw ApiError.contract();
  }
  return parsed.toUtc();
}

/// 로그인한 사람의 현재 세션 정보. 홈에 보이는 값만 담는다.
class SessionInfo {
  const SessionInfo({
    required this.userId,
    required this.displayName,
    required this.accessCondition,
    this.officeName,
    this.roleGroup,
    this.returnPeriodEndsAt,
    this.restrictionReason,
    this.removalReason,
  });

  final int userId;
  final String displayName;

  /// 서버가 알려 주지만 이 앱이 아직 모르는 값이면 null이다.
  final AccessCondition? accessCondition;
  final String? officeName;
  final String? roleGroup;

  /// 구독이 끝난 뒤 데이터 반환 기간의 종료 시각(UTC). 서버는 이 값이 있을 때만 `PAYMENT_OVERDUE`를
  /// "구독 종료 후 반환 기간"으로 쓴다. 없으면 같은 상태가 미납 제한이다.
  final DateTime? returnPeriodEndsAt;

  /// `AUTH_REVOKED`의 구분(`REVOKED`·`REVERIFICATION_SUSPENDED`).
  final String? restrictionReason;

  /// `REMOVED`의 구분(`RESIGNED`·`REMOVED`·`SUSPENDED`).
  final String? removalReason;

  /// 고객에게 보이는 역할 묶음(대표/직원). 서버 코드를 그대로 보이지 않는다.
  String? get roleLabel => switch (roleGroup) {
        'OWNER' => '대표',
        'STAFF' => '직원',
        _ => null,
      };

  /// `/api/auth/context`와 `/api/me` 응답을 합친다. 형식이 계약과 다르면 [ApiError.contract]를 던진다.
  factory SessionInfo.fromResponses(Object? context, Object? me) {
    if (context is! Map<String, dynamic> || me is! Map<String, dynamic>) {
      throw ApiError.contract();
    }
    final condition = context['accessCondition'];
    final userId = me['userId'];
    final name = me['displayName'];
    if (condition is! String ||
        condition.isEmpty ||
        userId is! num ||
        name is! String ||
        name.trim().isEmpty) {
      throw ApiError.contract();
    }
    final office = context['officeName'];
    final group = context['roleGroup'];
    final returnEndsAt = _parseInstant(context['returnPeriodEndsAt']);
    final restriction = context['restrictionReason'];
    final removal = context['removalReason'];
    return SessionInfo(
      userId: userId.toInt(),
      displayName: name.trim(),
      accessCondition: AccessCondition.parse(condition),
      officeName: office is String && office.trim().isNotEmpty
          ? office.trim()
          : null,
      roleGroup: group is String ? group : null,
      returnPeriodEndsAt: returnEndsAt,
      restrictionReason: restriction is String ? restriction : null,
      removalReason: removal is String ? removal : null,
    );
  }
}
