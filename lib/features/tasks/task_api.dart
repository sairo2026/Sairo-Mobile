import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/foundation.dart' show visibleForTesting;

import '../../core/api_client.dart';
import '../../core/api_error.dart';
import '../../core/paged_list.dart';
import '../../core/wire.dart';
import '../auth/session_info.dart';

part 'task_assignment.dart';

/// 업무 한 건(`GET /api/tasks`의 항목). 단건 조회 경로가 없어 상세 화면도 이 값으로 그린다.
class TaskItem {
  const TaskItem({
    required this.taskId,
    required this.title,
    required this.assigneeName,
    required this.dueDate,
    required this.status,
    required this.sourceType,
    this.dueTime,
    this.relatedCustomerName,
    this.relatedPropertyName,
    this.memo,
    this.completedAt,
    this.officeId,
    this.version,
    this.assigneeId,
    this.scope,
    this.shared,
    this.claimed,
    this.hasWorkFields = false,
  });

  final int taskId;
  final String title;
  final String assigneeName;
  final DateTime dueDate;

  /// `HH:mm`. 없으면 null.
  final String? dueTime;
  final String? relatedCustomerName;
  final String? relatedPropertyName;
  final String? memo;
  final DateTime? completedAt;
  final int? officeId;
  final int? version;
  final int? assigneeId;
  final String? scope;
  final bool? shared, claimed;
  final bool hasWorkFields;

  bool canAssign(SessionInfo session) =>
      canCreateTask(session) &&
      (session.role == OfficeRole.owner || session.role == OfficeRole.agent) &&
      officeId == session.officeId &&
      status == 'TODO' &&
      sourceType == 'MANUAL' &&
      version != null &&
      assigneeId != null &&
      (!hasWorkFields ||
          (const {'PERSONAL', 'ASSIGNED', 'SHARED'}.contains(scope) &&
              shared == (scope == 'SHARED') &&
              claimed != null &&
              (claimed == false || shared == true)));

  /// `TODO`·`DONE`·`CANCELLED`. 이 앱이 모르는 값이면 [statusLabel]이 null이다.
  final String status;

  /// `MANUAL`·`VISIT`·`CONTRACT_BALANCE`·`CONTRACT_MATURITY`.
  final String sourceType;

  String? get statusLabel => taskStatusLabel(status);

  String? get sourceLabel => switch (sourceType) {
    'MANUAL' => '직접 만든 업무',
    'VISIT' => '방문 일정',
    'CONTRACT_BALANCE' => '잔금 예정',
    'CONTRACT_MATURITY' => '임대 만기',
    _ => null,
  };

  factory TaskItem.fromJson(Object? raw) {
    final json = asObject(raw);
    return TaskItem(
      taskId: reqId(json, 'taskId'),
      title: reqText(json, 'title'),
      assigneeName: reqString(json, 'assigneeName').trim(),
      dueDate: reqDate(json, 'dueDate'),
      dueTime: optTime(json, 'dueTime'),
      relatedCustomerName: optString(json, 'relatedCustomerName'),
      relatedPropertyName: optString(json, 'relatedPropertyName'),
      memo: optString(json, 'memo'),
      completedAt: optInstant(json, 'completedAt'),
      status: reqString(json, 'status'),
      sourceType: reqString(json, 'sourceType'),
      officeId: optId(json, 'officeId'),
      version: optId(json, 'version'),
      assigneeId: optId(json, 'assigneeMembershipId'),
      scope: optString(json, 'scope'),
      shared: optBool(json, 'shared'),
      claimed: optBool(json, 'claimed'),
      hasWorkFields: const [
        'scope',
        'shared',
        'claimed',
        'assignedByMembershipId',
        'assignedByName',
        'assignedAt',
        'originMembershipId',
        'originName',
      ].any(json.containsKey),
    );
  }
}

String? taskStatusLabel(String status) => switch (status) {
  'TODO' => '미완료',
  'DONE' => '완료',
  'CANCELLED' => '취소',
  _ => null,
};

typedef TaskCompletion = ({String status, int version, DateTime? completedAt});

/// 업무 목록의 상태 거름. [wire]가 null이면 상태 조건을 보내지 않는다(서버 기본은 모든 상태).
enum TaskStatusFilter {
  todo('TODO', '미완료'),
  done('DONE', '완료'),
  all(null, '전체');

  const TaskStatusFilter(this.wire, this.label);

  final String? wire;
  final String label;
}

/// 내 사무소 소속 번호(`GET /api/memberships/me`). 서버는 이 번호로만 "내 업무"를 거른다.
class MyMembership {
  const MyMembership(this.membershipId);

  final int membershipId;

  /// 이 응답은 사용자의 "최신 참여 요청·초대"라서 지금 로그인한 사무소의 승인된 소속과 같은 것인지 확인한다.
  /// 다른 사무소·다른 역할·승인 전 상태면 계약과 다른 응답이므로 번호를 쓰지 않는다.
  factory MyMembership.fromJson(Object? raw, SessionInfo session) {
    final json = asObject(raw);
    final id = reqId(json, 'membershipId');
    final officeId = reqId(json, 'officeId');
    final role = reqString(json, 'role');
    final status = reqString(json, 'status');
    if (status != 'APPROVED' ||
        session.officeId == null ||
        officeId != session.officeId ||
        session.role == null ||
        role != session.role!.wire) {
      throw ApiError.contract();
    }
    return MyMembership(id);
  }
}

bool canCreateTask(SessionInfo session) =>
    session.identityKnown &&
    session.canViewBusinessData &&
    session.accessCondition == AccessCondition.active &&
    !session.legalNoticePending &&
    session.officeId != null;

typedef TaskMember = ({int id, String name, OfficeRole role});

class TaskDraft {
  const TaskDraft({
    required this.title,
    required this.assigneeId,
    required this.dueDate,
    this.dueTime = '',
    this.memo = '',
    this.customerId,
    this.propertyId,
  });

  final String title, dueDate, dueTime, memo;
  final int assigneeId;
  final int? customerId, propertyId;

  String? get invalid {
    if (title.trim().isEmpty || title.trim().runes.length > 200) {
      return '할 일 제목을 1자에서 200자 사이로 입력해 주세요.';
    }
    try {
      parseCalendarDate(dueDate.trim());
    } on ApiError {
      return '예정일을 연도-월-일 형식으로 확인해 주세요.';
    }
    if (dueTime.trim().isNotEmpty &&
        !RegExp(r'^([01][0-9]|2[0-3]):[0-5][0-9]$').hasMatch(dueTime.trim())) {
      return '예정 시간을 09:30 형식으로 입력해 주세요.';
    }
    if (memo.trim().runes.length > 2000) return '메모는 2,000자까지 입력할 수 있습니다.';
    return null;
  }

  Json get data => {
    'title': title.trim(),
    'assigneeMembershipId': assigneeId,
    'dueDate': dueDate.trim(),
    if (dueTime.trim().isNotEmpty) 'dueTime': dueTime.trim(),
    if (memo.trim().isNotEmpty) 'memo': memo.trim(),
    'relatedCustomerId': ?customerId,
    'relatedPropertyId': ?propertyId,
  };
}

/// 업무 생성은 멱등 키가 없다. 누락된 페이지나 겹친 행이 있으면 확인을 다시 받지 않는다.
class _CreateReview {
  _CreateReview(this.officeId, this.fields);
  final int officeId;
  final Json fields;
  final _seen = <int>{};
  int? _total;
  int _generation = 0;
  int matches = 0;

  bool get complete => _total != null && _seen.length == _total;

  int start(int page) {
    if (page == 0) {
      _generation++;
      _seen.clear();
      _total = null;
      matches = 0;
    }
    return _generation;
  }

  void record(
    int generation,
    int page,
    PageResult<TaskItem> result,
    Object? raw,
  ) {
    if (generation != _generation) return;
    final size = TaskRepository.pageSize;
    final total = result.total!;
    final offset = page * size;
    final ids = result.items.map((row) => row.taskId).toSet();
    if ((_total != null && _total != total) ||
        _seen.length != offset ||
        (page > 0 && offset >= total) ||
        result.items.length != (total - offset).clamp(0, size) ||
        ids.length != result.items.length ||
        ids.any(_seen.contains)) {
      throw ApiError.contract();
    }
    final rows = reqList(asObject(raw), 'items', asObject);
    matches += rows
        .where(
          (row) =>
              row['sourceType'] == 'MANUAL' && _sameTaskFields(row, fields),
        )
        .length;
    _seen.addAll(ids);
    _total = total;
  }
}

bool _sameTaskFields(Json row, Json body) => const [
  'title',
  'assigneeMembershipId',
  'dueDate',
  'dueTime',
  'relatedCustomerId',
  'relatedPropertyId',
  'memo',
].every((key) => row[key] == body[key]);

class TaskRepository {
  TaskRepository(this._client);

  final ApiClient _client;

  static const pageSize = 25;
  final _assignmentReviews = <int, _AssignmentReview>{};
  final _updating = <int>{};
  bool _creating = false;
  _CreateReview? _unconfirmed;
  int get matchingTasks => _unconfirmed?.matches ?? 0;
  bool get _unknownCreate => _unconfirmed != null;
  bool get canConfirmCreateReview => _unconfirmed?.complete ?? false;
  bool get needsCreateReview => _unknownCreate;
  bool get creating => _creating;

  // 세션 범위의 저장소에 잠금을 남겨 목록을 닫고 다시 열어도 중복 전송을 막는다.
  void confirmCreateReview() {
    if (!_creating && canConfirmCreateReview) {
      _unconfirmed = null;
    }
  }

  Future<List<TaskMember>> assignees(
    SessionInfo session,
    CancelToken cancel,
  ) async {
    if (!canCreateTask(session) || session.role == OfficeRole.deputy) {
      throw const ApiError(statusCode: 403, code: 'FORBIDDEN', message: '');
    }
    const size = 50;
    int? total;
    final members = <int, TaskMember>{};
    for (int page = 0; ; page++) {
      final response = await _client.send(
        'GET',
        '/api/offices/current/memberships',
        query: {'status': 'APPROVED', 'page': page, 'size': size},
        cancelToken: cancel,
      );
      final data = asObject(response.data);
      final reported = reqCount(data, 'totalElements');
      total ??= reported;
      final rows = reqList(data, 'items', asObject);
      if (reqCount(data, 'page') != page ||
          reqCount(data, 'size') != size ||
          total != reported ||
          rows.length > size ||
          members.length + rows.length > reported ||
          (members.length + rows.length < reported && rows.length != size)) {
        throw ApiError.contract();
      }
      for (final row in rows) {
        final role = OfficeRole.parse(reqString(row, 'role'));
        final id = reqId(row, 'membershipId');
        final office = optId(row, 'officeId');
        // 직원 응답은 식별자·이름·역할·상태만 제공한다.
        if (role == null ||
            members.containsKey(id) ||
            reqString(row, 'status') != 'APPROVED' ||
            ((office != null || session.role == OfficeRole.owner) &&
                office != session.officeId)) {
          throw ApiError.contract();
        }
        members[id] = (id: id, name: reqText(row, 'displayName'), role: role);
      }
      if (members.length == reported) {
        return members.values.toList(growable: false);
      }
    }
  }

  Future<int> createTask({
    required TaskDraft draft,
    required SessionInfo session,
    required MyMembership self,
    required CancelToken cancel,
  }) async {
    if (!canCreateTask(session) ||
        (session.role == OfficeRole.deputy &&
            (draft.assigneeId != self.membershipId ||
                draft.customerId != null ||
                draft.propertyId != null))) {
      throw const ApiError(statusCode: 403, code: 'FORBIDDEN', message: '');
    }
    if (_creating || _unknownCreate || draft.invalid != null) {
      throw StateError('Task is not ready for submission');
    }
    final body = draft.data;
    _creating = true;
    try {
      final response = await _client.send(
        'POST',
        '/api/tasks',
        data: body,
        requireXsrf: true,
        cancelToken: cancel,
      );
      final row = asObject(response.data);
      if (response.statusCode != 201 ||
          reqId(row, 'officeId') != session.officeId ||
          row['status'] != 'TODO' ||
          row['sourceType'] != 'MANUAL' ||
          row['sourceId'] != null ||
          row['completedAt'] != null ||
          reqId(row, 'version') < 1 ||
          !_sameTaskFields(row, body)) {
        throw ApiError.contract();
      }
      return reqId(row, 'taskId');
    } catch (error) {
      if (error is! ApiError || error.isWriteOutcomeUnknown) {
        _unconfirmed = _CreateReview(session.officeId!, body);
      }
      rethrow;
    } finally {
      _creating = false;
    }
  }

  /// 상태만 바꾼다. 버전 충돌이나 응답 불일치 시 같은 요청을 다시 보내지 않는다.
  Future<TaskCompletion> setCompletion({
    required int taskId,
    required int officeId,
    required int version,
    required bool complete,
  }) async {
    final status = complete ? 'DONE' : 'TODO';
    final response = await _client.send(
      'PATCH',
      '/api/tasks/$taskId',
      data: {'status': status},
      ifMatch: '$version',
      requireXsrf: true,
    );
    final json = asObject(response.data);
    final newVersion = reqId(json, 'version');
    final completedAt = optInstant(json, 'completedAt');
    if (reqId(json, 'taskId') != taskId ||
        reqId(json, 'officeId') != officeId ||
        reqString(json, 'status') != status ||
        newVersion != version + 1 ||
        (completedAt != null) != complete) {
      throw ApiError.contract();
    }
    return (status: status, version: newVersion, completedAt: completedAt);
  }

  /// [page]는 0부터. 응답의 쪽 번호·크기가 요청과 다르면 계약 오류다.
  Future<PageResult<TaskItem>> list({
    required int page,
    required TaskStatusFilter status,
    int? assigneeMembershipId,
    int? officeId,
    required CancelToken cancel,
  }) async {
    final review =
        status == TaskStatusFilter.all &&
            assigneeMembershipId == null &&
            _unconfirmed?.officeId == officeId
        ? _unconfirmed
        : null;
    final generation = review?.start(page);
    final pending = Map.of(_assignmentReviews);
    final response = await _client.send(
      'GET',
      '/api/tasks',
      query: {
        if (status.wire != null) 'status': status.wire,
        'assigneeMembershipId': ?assigneeMembershipId,
        'page': page,
        'size': pageSize,
      },
      cancelToken: cancel,
    );
    verifySliceOffice(response.data, officeId);
    final result = parsePage(response.data, requestedPage: page);
    if (review != null && review == _unconfirmed && !cancel.isCancelled) {
      review.record(generation!, page, result, response.data);
    }
    if (!cancel.isCancelled) {
      for (final task in result.items) {
        final check = pending[task.taskId];
        if (check != null &&
            task.officeId == officeId &&
            officeId == check.officeId) {
          check.fresh = task;
        }
      }
    }
    return result;
  }

  @visibleForTesting
  static PageResult<TaskItem> parsePage(
    Object? body, {
    required int requestedPage,
  }) {
    final json = asObject(body);
    final items = reqList(json, 'items', TaskItem.fromJson);
    final page = reqCount(json, 'page');
    final size = reqCount(json, 'size');
    final total = reqCount(json, 'totalElements');
    if (page != requestedPage || size != pageSize || items.length > size) {
      throw ApiError.contract();
    }
    final loaded = page * size + items.length;
    // 다른 사람이 지워서 요청한 쪽이 없어지면 서버는 빈 목록과 줄어든 전체 건수를 준다(정상 응답).
    if (items.isNotEmpty && total < loaded) {
      throw ApiError.contract();
    }
    final hasNext = items.isNotEmpty && loaded < total;
    return PageResult(
      items: items,
      hasNext: hasNext,
      nextToken: hasNext ? '${page + 1}' : null,
      total: total,
    );
  }

  /// 내 소속 번호. 로그인한 사무소·역할과 맞지 않으면 [ApiError.contract]다.
  Future<MyMembership> myMembership(
    SessionInfo session,
    CancelToken cancel,
  ) async {
    final response = await _client.send(
      'GET',
      '/api/memberships/me',
      cancelToken: cancel,
    );
    return MyMembership.fromJson(response.data, session);
  }
}
