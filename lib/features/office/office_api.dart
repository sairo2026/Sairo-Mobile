import 'package:dio/dio.dart' show CancelToken;

import '../../core/api_client.dart';
import '../../core/api_error.dart';
import '../../core/wire.dart';
import '../auth/session_info.dart';

enum OfficeAction {
  apply('참여 요청', 'STAFF_REQUEST'),
  reapply('재신청', 'STAFF_REQUEST'),
  accept('초대 수락', 'INVITE_ACCEPT'),
  cancel('요청 철회', null),
  approve('승인', 'STAFF_APPROVE'),
  reject('거절', null);

  const OfficeAction(this.label, this.route);
  final String label;
  final String? route;
  bool get owner => this == approve || this == reject;
  bool get creates => this == apply || this == reapply;
}

/// 화면에 표시한 문구, 확인 방식, 버전이 카탈로그와 모두 같을 때만 기록한다.
class OfficeNotice {
  const OfficeNotice(this.route);
  final String route;
  bool get _owner => route == 'STAFF_APPROVE';
  String get title => _owner ? '직원 승인 안내' : '직원 계정 안내';
  String get body => _owner
      ? '승인하면 이 직원은 사무소의 고객·매물 정보를 이용할 수 있고 사무소 등록 정보도 볼 수 있습니다. 직원의 자격, 고용 신고, 업무 범위를 관리할 책임은 사무소에 있으며 사이로는 이를 확인하지 않습니다.'
      : '직원 계정은 사이로 서비스를 이용하는 권한입니다. 공인중개사 자격이나 중개행위 권한을 주지 않습니다. 실제 업무 범위는 관계 법령과 사무소 대표의 지시를 따릅니다.';
  static const confirm = '위 내용을 확인했습니다.';
  Json get confirmation => {
    'itemCode': _owner ? 'LN_APPROVE_RESPONSIBILITY' : 'LN_STAFF_ACCOUNT_SCOPE',
    'version': '2026-12-24.v1',
    'contentHash': _owner
        ? '6ad52511d19086edba6593788b9c7050052d9d02e4ce10c6cb2339351713fbe4'
        : '9954b40a8cbadd0dcf0f9a099d25eb87a1e7aba081372a9fef86ef377cb39db7',
  };

  bool matches(Object? data) {
    final entries = reqList(
      asObject(data),
      'items',
      asObject,
    ).where((e) => e['routeCode'] == route).toList();
    return entries.length == 1 &&
        entries.single['title'] == title &&
        entries.single['body'] == body &&
        entries.single['confirmText'] == confirm &&
        entries.single['confirmationMethod'] == 'CHECKBOX' &&
        confirmation.entries.every((e) => entries.single[e.key] == e.value);
  }
}

class OfficeCandidate {
  OfficeCandidate(Json data)
    : id = reqId(data, 'officeId'),
      name = reqText(data, 'name'),
      description = [
        optString(data, 'regionLabel'),
        optString(data, 'registrationAuthority'),
        optString(data, 'licenseNumberMasked'),
      ].whereType<String>().join(' · ');
  final int id;
  final String name;
  final String description;
}

class Membership {
  Membership(Json data, {int? ownerOffice})
    : id = reqId(data, 'membershipId'),
      office = reqId(data, 'officeId'),
      name = reqText(data, ownerOffice == null ? 'officeName' : 'displayName'),
      source = reqText(data, 'requestSource'),
      role = reqText(data, 'role'),
      status = reqText(data, 'status'),
      version = reqCount(data, 'version'),
      accepted = optInstant(data, 'invitationAcceptedAt') != null,
      expiry = optInstant(data, 'expiresAt'),
      reason = optString(data, 'rejectionReason'),
      unresolved = data['resolved'] == false {
    if (!labels.containsKey(status) ||
        !const {
          'REQUEST',
          'INVITE',
          'REGISTRATION',
          'TRANSFER',
        }.contains(source) ||
        (ownerOffice != null &&
            (office != ownerOffice || status != 'PENDING')) ||
        (pending &&
            (expiry == null ||
                !const {'REQUEST', 'INVITE'}.contains(source) ||
                !const {'DEPUTY', 'AGENT'}.contains(role) ||
                data['roleGroup'] != 'STAFF'))) {
      throw ApiError.contract();
    }
  }

  final int id, office, version;
  final String name, status, source, role;
  final String? reason;
  final DateTime? expiry;
  final bool accepted, unresolved;
  bool get pending => status == 'PENDING';
  bool get expired => expiry != null && !expiry!.isAfter(DateTime.now());
  bool get awaitingInvite => source == 'INVITE' && !accepted;
  bool get canReapply => status == 'REJECTED' && unresolved;
  bool get canSearch =>
      const {'CANCELLED', 'EXPIRED', 'REVOKED'}.contains(status) ||
      (status == 'REJECTED' && !unresolved);
  static const labels = {
    'PENDING': '승인 대기',
    'APPROVED': '승인 완료',
    'REJECTED': '거절',
    'CANCELLED': '철회됨',
    'EXPIRED': '기간 만료',
    'REVOKED': '소속 회수',
    'SUSPENDED': '접근 정지',
  };
  String get label => expired
      ? '기간 만료'
      : pending && awaitingInvite
      ? '초대 수락 대기'
      : labels[status]!;
}

class OfficePage<T> {
  OfficePage(Json data, this.page, T Function(Json) parse)
    : total = reqCount(data, 'totalElements'),
      items = reqList(data, 'items', (e) => parse(asObject(e))) {
    if (reqCount(data, 'page') != page ||
        reqId(data, 'size') != size ||
        items.length > size ||
        total < items.length) {
      throw ApiError.contract();
    }
  }

  static const size = 25;
  final int page, total;
  final List<T> items;
  bool get more => (page + 1) * size < total;
}

/// 참여 관련 POST는 서버 멱등 키 대상이 아니다. 화면을 나갔다 돌아와도
/// 전송 중이거나 결과를 확인할 수 없는 동일 요청을 다시 보내지 않는다.
/// 세션 메모리에 대상 번호만 두며 이름, 검색어, 거절 사유는 보관하지 않는다.
class OfficeChange {
  OfficeChange(this.action, this.office, this.id);
  final OfficeAction action;
  final int office;
  final int? id;
  bool sending = true;

  bool observed(Membership? mine) {
    if (mine == null || mine.office != office) return false;
    if (action.creates) return mine.id != id;
    if (mine.id != id) return false;
    return !mine.pending || (action == OfficeAction.accept && mine.accepted);
  }
}

class OfficeApi {
  OfficeApi(this.client, this.session) : generation = client.sessionGeneration;
  final ApiClient client;
  final SessionInfo session;
  final int generation;
  static final _changes = Expando<Map<String, Map<int?, OfficeChange>>>();
  Map<int?, OfficeChange> get _tickets =>
      (_changes[client] ??= {})['$generation:${session.accessKey}'] ??= {};
  // 직원은 동시 신청이 불가하지만 대표의 승인·거절은 신청별로 보류한다.
  int? _slot(int? id) => session.role == OfficeRole.owner ? id : null;
  OfficeChange? changeFor(int? id) => _tickets[_slot(id)];
  bool get hasUnconfirmed => _tickets.isNotEmpty;
  void _finish(OfficeChange ticket) {
    if (identical(changeFor(ticket.id), ticket)) {
      _tickets.remove(_slot(ticket.id));
    }
  }

  Future<Object?> _get(String path, CancelToken token, {Json? query}) async {
    if (generation != client.sessionGeneration || token.isCancelled) {
      throw const RequestCancelledException();
    }
    final response = await client.send(
      'GET',
      path,
      query: query,
      cancelToken: token,
    );
    return response.data;
  }

  Future<int?> checkAccess(CancelToken token) async {
    final context = asObject(await _get('/api/auth/context', token));
    if (context['accessCondition'] != session.accessCondition?.wire ||
        context['role'] != session.role?.wire ||
        context['officeId'] != session.officeId ||
        context['roleGroup'] != session.roleGroup ||
        context['reconsentRequired'] != false ||
        context['legalNoticePending'] == true ||
        context['removalReason'] != session.removalReason) {
      throw const ApiError(
        statusCode: 403,
        code: 'OFFICE_ACCESS_CHANGED',
        message: '',
      );
    }
    if (optId(context, 'pendingRegistrationId') != null) {
      throw const ApiError(
        statusCode: 409,
        code: 'PENDING_REGISTRATION_EXISTS',
        message: '',
      );
    }
    return optId(context, 'pendingMembershipId');
  }

  Future<Membership?> mine(CancelToken token) async {
    try {
      return Membership(asObject(await _get('/api/memberships/me', token)));
    } on ApiError catch (error) {
      if (error.statusCode == 404 && error.code == 'RESOURCE_NOT_FOUND') {
        return null;
      }
      rethrow;
    }
  }

  Future<OfficePage<Membership>> pending(int page, CancelToken token) async {
    final body = await _get(
      '/api/offices/current/memberships',
      token,
      query: {'status': 'PENDING', 'page': page, 'size': OfficePage.size},
    );
    return OfficePage(
      asObject(body),
      page,
      (row) => Membership(row, ownerOffice: session.officeId!),
    );
  }

  Future<OfficePage<OfficeCandidate>> search(
    Json fields,
    int page,
    CancelToken token,
  ) async {
    final body = await _get(
      '/api/offices/search',
      token,
      query: {...fields, 'page': page, 'size': OfficePage.size},
    );
    return OfficePage(asObject(body), page, OfficeCandidate.new);
  }

  Future<bool> admissions(CancelToken token) async => reqBool(
    asObject(await _get('/api/public/launch-availability', token)),
    'officeAdmission',
  );

  Future<OfficeNotice> notice(OfficeAction action, CancelToken token) async {
    if (action == OfficeAction.approve) {
      final capacity = asObject(
        await _get('/api/subscriptions/seat-capacity', token),
      );
      final status = reqText(capacity, 'contractStatus');
      if (status != 'LEGACY' &&
          (status != 'ACTIVE' || reqCount(capacity, 'remainingSeats') == 0)) {
        throw const ApiError(
          statusCode: 409,
          code: 'OFFICE_NO_SEATS',
          message: '',
        );
      }
    }
    final notice = OfficeNotice(action.route!);
    if (!notice.matches(await _get('/api/legal-notices/catalog', token))) {
      throw const ApiError(
        statusCode: 409,
        code: 'LEGAL_NOTICE_STALE',
        message: '',
      );
    }
    return notice;
  }

  Future<String?> reconcile(
    Membership? current,
    CancelToken token,
    OfficePage<Membership>? rows,
  ) async {
    final results = <String>[];
    for (final ticket in _tickets.values.toList()) {
      if (ticket.sending) continue;
      if (ticket.action.owner) {
        if (rows == null || rows.items.any((e) => e.id == ticket.id)) continue;
        try {
          final detail = asObject(
            await _get('/api/memberships/${ticket.id}', token),
          );
          if (reqId(detail, 'officeId') != ticket.office ||
              reqId(detail, 'membershipId') != ticket.id) {
            throw ApiError.contract();
          }
          final status = reqText(detail, 'status');
          if (status == 'PENDING' || !Membership.labels.containsKey(status)) {
            continue;
          }
          _finish(ticket);
          results.add('신청 상태를 확인했습니다. 현재 상태는 ${Membership.labels[status]}입니다.');
        } on ApiError catch (error) {
          if (error.statusCode == 403 || error.statusCode == 401) rethrow;
          // 상세 한 건의 조회가 실패해도 그 신청은 잠근 채 다른 명단을 보여 준다.
        }
      } else if (ticket.observed(current)) {
        _finish(ticket);
        results.add('참여 상태를 확인했습니다.');
      }
    }
    return results.isEmpty ? null : results.join('\n');
  }

  Future<void> submit(
    OfficeAction action,
    CancelToken token, {
    required Membership? member,
    required int office,
    required OfficeNotice? confirmed,
    required String reason,
    required int page,
  }) async {
    const changed = ApiError(
      statusCode: 409,
      code: 'INVALID_TRANSITION',
      message: '',
    );
    final owner = session.role == OfficeRole.owner;
    if (changeFor(member?.id) != null ||
        owner != action.owner ||
        (owner && office != session.officeId) ||
        action.route != confirmed?.route ||
        (member != null &&
            office != member.office &&
            action != OfficeAction.apply) ||
        (action == OfficeAction.reject &&
            (reason.trim().isEmpty || reason.length > 1000))) {
      throw changed;
    }
    final pendingId = await checkAccess(token);
    if (action.route != null && !await admissions(token)) {
      throw const ApiError(
        statusCode: 403,
        code: 'FEATURE_NOT_OPEN',
        message: '',
      );
    }
    if (owner) {
      final current = await pending(page, token);
      if (member == null ||
          !current.items.any(
            (e) =>
                e.id == member.id &&
                e.version == member.version &&
                e.role == member.role &&
                e.name == member.name &&
                !e.expired &&
                !e.awaitingInvite,
          )) {
        throw changed;
      }
    } else {
      final latest = await mine(token);
      if (latest?.id != member?.id ||
          latest?.version != member?.version ||
          (action.creates ? pendingId != null : pendingId != member?.id)) {
        throw changed;
      }
      final valid = switch (action) {
        OfficeAction.apply => latest == null || latest.canSearch,
        OfficeAction.reapply => latest?.canReapply == true,
        OfficeAction.cancel =>
          latest != null && latest.pending && !latest.expired,
        OfficeAction.accept =>
          latest != null &&
              latest.pending &&
              !latest.expired &&
              latest.awaitingInvite,
        _ => false,
      };
      if (!valid) throw changed;
    }
    if (token.isCancelled ||
        generation != client.sessionGeneration ||
        changeFor(member?.id) != null) {
      throw changed;
    }
    final id = member?.id;
    final path = switch (action) {
      OfficeAction.apply => '/api/offices/$office/memberships',
      OfficeAction.reapply => '/api/memberships/$id/reapplication-start',
      OfficeAction.accept => '/api/memberships/$id/accept-invitation',
      OfficeAction.cancel => '/api/memberships/$id/cancel',
      OfficeAction.approve => '/api/memberships/$id/approve',
      OfficeAction.reject => '/api/memberships/$id/reject',
    };
    final ticket = OfficeChange(action, office, id);
    _tickets[_slot(id)] = ticket;
    try {
      final response = await client.send(
        'POST',
        path,
        requireXsrf: true,
        cancelToken: token,
        data: action == OfficeAction.cancel
            ? null
            : {
                if (confirmed != null)
                  'legalNoticeConfirmation': confirmed.confirmation,
                if (action == OfficeAction.reject) 'reason': reason.trim(),
              },
      );
      if (response.statusCode != (action == OfficeAction.apply ? 201 : 200)) {
        throw ApiError.contract();
      }
      final result = asObject(response.data);
      final resultId = reqId(result, 'membershipId');
      if (reqId(result, 'officeId') != office ||
          (action.creates ? resultId == id : resultId != id)) {
        throw ApiError.contract();
      }
      if (action == OfficeAction.accept) {
        reqInstant(result, 'invitationAcceptedAt');
      } else {
        final expected = switch (action) {
          OfficeAction.reject => 'REJECTED',
          OfficeAction.approve => 'APPROVED',
          OfficeAction.cancel => 'CANCELLED',
          _ => 'PENDING',
        };
        if (result['status'] != expected ||
            result['roleGroup'] != 'STAFF' ||
            !const {'AGENT', 'DEPUTY'}.contains(result['role'])) {
          throw ApiError.contract();
        }
      }
      _finish(ticket);
    } on ApiError catch (error) {
      if (!error.isWriteOutcomeUnknown) _finish(ticket);
      rethrow;
    } finally {
      ticket.sending = false;
    }
  }
}
