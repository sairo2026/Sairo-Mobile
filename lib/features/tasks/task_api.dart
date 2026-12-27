import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/foundation.dart' show visibleForTesting;

import '../../core/api_client.dart';
import '../../core/api_error.dart';
import '../../core/paged_list.dart';
import '../../core/wire.dart';
import '../auth/session_info.dart';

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

class TaskRepository {
  const TaskRepository(this._client);

  final ApiClient _client;

  static const pageSize = 25;

  /// 상태만 바꾼다. 버전 충돌이나 응답 불일치 시 같은 요청을 다시 보내지 않는다.
  Future<TaskCompletion> setCompletion({
    required int taskId,
    required int officeId,
    required int version,
    required bool complete,
    required CancelToken cancel,
  }) async {
    final status = complete ? 'DONE' : 'TODO';
    final response = await _client.send(
      'PATCH',
      '/api/tasks/$taskId',
      data: {'status': status},
      ifMatch: '$version',
      requireXsrf: true,
      cancelToken: cancel,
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
    required CancelToken cancel,
  }) async {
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
    return parsePage(response.data, requestedPage: page);
  }

  @visibleForTesting
  static PageResult<TaskItem> parsePage(Object? body, {required int requestedPage}) {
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
  Future<MyMembership> myMembership(SessionInfo session, CancelToken cancel) async {
    final response = await _client.send(
      'GET',
      '/api/memberships/me',
      cancelToken: cancel,
    );
    return MyMembership.fromJson(response.data, session);
  }
}
