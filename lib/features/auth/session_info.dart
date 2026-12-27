import '../../core/api_error.dart';
import '../../core/wire.dart';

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

/// 사무소 안의 역할(`GET /api/auth/context`의 role). 서버 권한 규칙이 이 값으로 갈린다.
/// 대표·소속공인중개사는 고객·매물을 다루고, 중개보조원은 본인 업무와 담당 방문만 본다.
enum OfficeRole {
  owner('OWNER'),
  agent('AGENT'),
  deputy('DEPUTY');

  const OfficeRole(this.wire);

  final String wire;

  /// 이 앱이 모르는 값이면 null이다(권한을 넓게 가정하지 않는다).
  static OfficeRole? parse(String value) {
    for (final role in values) {
      if (role.wire == value) {
        return role;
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
    this.returnPeriodEndsAt,
    this.restrictionReason,
    this.removalReason,
    this.role,
    this.officeId,
    this.reconsentRequired = false,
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

  /// 승인된 소속의 역할. 소속이 없거나 이 앱이 모르는 값이면 null이다.
  final OfficeRole? role;

  /// 승인된 소속의 사무소 번호. 소속이 없으면 null이다.
  final int? officeId;

  /// 개정된 약관에 다시 동의해야 업무 API를 쓸 수 있는 상태. 키가 없거나 null이면 false다.
  final bool reconsentRequired;

  /// 업무 데이터(홈 요약·업무)를 읽을 수 있는 상태. 웹의 접근 판정과 같이 `ACTIVE`와 `PAYMENT_OVERDUE`(읽기만)만
  /// 해당하고, 약관 재동의가 필요하거나 역할을 알 수 없으면 열지 않는다.
  bool get canViewBusinessData =>
      !reconsentRequired &&
      role != null &&
      (accessCondition == AccessCondition.active ||
          accessCondition == AccessCondition.paymentOverdue);

  /// 매물·고객은 대표와 소속공인중개사만 볼 수 있다(서버 `AGENT_OR_OWNER`).
  bool get canViewPropertiesAndCustomers =>
      canViewBusinessData && role != OfficeRole.deputy;

  /// 미납·구독 종료로 읽기만 가능한 사무소.
  bool get isReadOnlyOffice => accessCondition == AccessCondition.paymentOverdue;

  /// 고객에게 보이는 역할 묶음(대표/직원). 서버 코드를 그대로 보이지 않는다.
  String? get roleLabel => switch (roleGroup) {
        'OWNER' => '대표',
        'STAFF' => '직원',
        _ => null,
      };

  /// 계정 번호를 알 수 없는 세션(약관 재동의 필요 계정은 `/api/me`가 막혀 번호·이름을 받을 수 없다).
  static const unknownUserId = 0;

  bool get identityKnown => userId != unknownUserId;

  /// 화면 상태·불러온 데이터를 이어 써도 되는 같은 접근 권한인지 가리는 값. 계정·사무소·역할·접근 상태·약관 재동의
  /// 필요 여부 가운데 하나라도 바뀌면 달라진다. 계정을 알 수 없는 세션은 항상 서로 다르다(이어 쓰지 않는다).
  String get accessKey => [
        identityKnown ? userId : 'unknown-${identityHashCode(this)}',
        officeId,
        role?.wire,
        roleGroup,
        accessCondition?.wire,
        reconsentRequired,
      ].join('|');

  /// 앞선 세션과 같은 계정·같은 접근 권한이라 그 세션의 화면을 이어 써도 되는지.
  bool continuesAccessOf(SessionInfo other) =>
      identityKnown && other.identityKnown && accessKey == other.accessKey;

  /// `/api/auth/context`와 `/api/me` 응답을 합친다. 형식이 계약과 다르면 [ApiError.contract]를 던진다.
  factory SessionInfo.fromResponses(Object? context, Object? me) {
    if (context is! Map<String, dynamic> || me is! Map<String, dynamic>) {
      throw ApiError.contract();
    }
    final userId = me['userId'];
    final name = me['displayName'];
    if (userId is! num || name is! String || name.trim().isEmpty) {
      throw ApiError.contract();
    }
    return _fromContext(context, userId.toInt(), name.trim());
  }

  /// 약관 재동의가 필요한 계정: 서버는 `/api/me`를 막고(403 `RECONSENT_REQUIRED`) `/api/auth/context`만 열어 둔다.
  /// 이때는 context만으로 세션을 만들며 `reconsentRequired`가 true가 아니면 계약 오류다.
  factory SessionInfo.fromContextOnly(Object? context) {
    if (context is! Map<String, dynamic>) {
      throw ApiError.contract();
    }
    final session = _fromContext(context, unknownUserId, '');
    if (!session.reconsentRequired) {
      throw ApiError.contract();
    }
    return session;
  }

  static SessionInfo _fromContext(
    Map<String, dynamic> context,
    int userId,
    String displayName,
  ) {
    final condition = context['accessCondition'];
    if (condition is! String || condition.isEmpty) {
      throw ApiError.contract();
    }
    final office = context['officeName'];
    final group = context['roleGroup'];
    final returnEndsAt = parseInstantOrNull(context['returnPeriodEndsAt']);
    final restriction = context['restrictionReason'];
    final removal = context['removalReason'];
    final roleCode = optString(context, 'role');
    final officeId = optId(context, 'officeId');
    final reconsent = optBool(context, 'reconsentRequired') ?? false;
    return SessionInfo(
      userId: userId,
      displayName: displayName,
      accessCondition: AccessCondition.parse(condition),
      officeName: office is String && office.trim().isNotEmpty
          ? office.trim()
          : null,
      roleGroup: group is String ? group : null,
      returnPeriodEndsAt: returnEndsAt,
      restrictionReason: restriction is String ? restriction : null,
      removalReason: removal is String ? removal : null,
      role: roleCode == null ? null : OfficeRole.parse(roleCode),
      officeId: officeId,
      reconsentRequired: reconsent,
    );
  }
}
