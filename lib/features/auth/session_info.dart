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

/// 로그인한 사람의 현재 세션 정보. 홈에 보이는 값만 담는다.
class SessionInfo {
  const SessionInfo({
    required this.userId,
    required this.displayName,
    required this.accessCondition,
    this.officeName,
    this.roleGroup,
  });

  final int userId;
  final String displayName;

  /// 서버가 알려 주지만 이 앱이 아직 모르는 값이면 null이다.
  final AccessCondition? accessCondition;
  final String? officeName;
  final String? roleGroup;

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
    return SessionInfo(
      userId: userId.toInt(),
      displayName: name.trim(),
      accessCondition: AccessCondition.parse(condition),
      officeName: office is String && office.trim().isNotEmpty
          ? office.trim()
          : null,
      roleGroup: group is String ? group : null,
    );
  }
}
