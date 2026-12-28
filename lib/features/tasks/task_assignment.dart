part of 'task_api.dart';

enum AssignmentAction { reassign, recall, share, claim }

class _AssignmentReview {
  _AssignmentReview(this.officeId, this.requiresLookup, this.version);
  final bool requiresLookup;
  final int version;
  final int officeId;
  TaskItem? fresh;
}

const _denied = ApiError(statusCode: 403, code: 'FORBIDDEN', message: '');
const _stale = ApiError(statusCode: 409, code: 'VERSION_CONFLICT', message: '');

void _target(Json row, int id) {
  if (row['targetType'] != 'TASK' || reqId(row, 'targetId') != id) {
    throw ApiError.contract();
  }
}

Set<int> _ids(Json row, String key, {bool objects = false}) {
  final ids = reqList(
    row,
    key,
    (value) => reqId(
      objects ? asObject(value) : {'membershipId': value},
      'membershipId',
    ),
  );
  if (ids.length > 21 || ids.toSet().length != ids.length) {
    throw ApiError.contract();
  }
  return ids.toSet();
}

bool _same(Set<int> a, Set<int> b) => a.length == b.length && a.containsAll(b);

extension AssignmentRepository on TaskRepository {
  bool needsAssignmentReview(int id) => _assignmentReviews.containsKey(id);

  Future<TaskAssignment> assignment(
    TaskItem task,
    SessionInfo session,
    CancelToken token,
  ) async {
    if (!task.canAssign(session)) {
      throw _denied;
    }
    final review = _assignmentReviews[task.taskId];
    if (_updating.contains(task.taskId) ||
        (review != null &&
            (review.fresh != task ||
                task.version! < review.version ||
                (review.requiresLookup && !task.hasWorkFields)))) {
      throw _stale;
    }
    final me = await myMembership(session, token);
    final members = await assignees(session, token);
    final byId = {for (final member in members) member.id: member};
    if (byId[me.membershipId]?.role != session.role) {
      throw _denied;
    }
    var shares = <int>{};
    var recall = false;
    var claim = false;
    // 구버전의 업무 목록에는 배정 이력 필드가 없다. 조회 오류를 구버전으로 오판하지 않는다.
    if (task.hasWorkFields) {
      final response = await _client.send(
        'GET',
        '/api/work/lookup',
        query: {'targetType': 'TASK', 'ids': task.taskId.toString()},
        cancelToken: token,
      );
      final rows = reqList(asObject(response.data), 'items', asObject);
      if (rows.length != 1) {
        throw _stale;
      }
      final row = rows.single;
      _target(row, task.taskId);
      shares = _ids(row, 'sharedMembers', objects: true);
      final actor = optId(row, 'assignedByMembershipId');
      final action = optString(row, 'action');
      if (reqId(row, 'assigneeMembershipId') != task.assigneeId ||
          reqBool(row, 'shared') != shares.isNotEmpty ||
          task.shared != shares.isNotEmpty ||
          task.claimed != (shares.isNotEmpty && action == 'CLAIM') ||
          !const {
            null,
            'ASSIGN',
            'HANDOVER',
            'RECALL',
            'CLAIM',
          }.contains(action) ||
          (action == null) != (actor == null)) {
        throw _stale;
      }
      recall =
          action != null &&
          action != 'RECALL' &&
          (session.role == OfficeRole.owner || actor == me.membershipId);
      claim = shares.contains(me.membershipId) && action != 'CLAIM';
    }
    return TaskAssignment._(
      this,
      task,
      session,
      me.membershipId,
      Map.unmodifiable(byId),
      Set.unmodifiable(shares),
      recall,
      claim,
      review,
    );
  }
}

/// 한 번 조회한 담당·공동 담당 관계로는 저장 요청을 한 번만 보낼 수 있다.
class TaskAssignment {
  TaskAssignment._(
    this._repo,
    this.task,
    this._session,
    this.self,
    this.members,
    this.shared,
    this.canRecall,
    this.canClaim,
    this._review,
  );
  final TaskRepository _repo;
  final SessionInfo _session;
  final TaskItem task;
  final int self;
  final Map<int, TaskMember> members;
  final Set<int> shared;
  final bool canRecall, canClaim;
  final _AssignmentReview? _review;
  bool _sent = false;
  bool get needsReview =>
      _review != null && _repo._assignmentReviews[task.taskId] == _review;

  // 승인 명단에서 사라진 공동 담당도 서버의 원래 명단에는 포함된다.
  // 자동으로 제외하지 않고 사용자가 해제를 선택해야만 변경할 수 있다.
  bool canShareWith(int id) =>
      members.containsKey(id) && members[id]!.role != OfficeRole.deputy;

  void confirmReview() {
    if (needsReview && _review?.fresh == task) {
      _repo._assignmentReviews.remove(task.taskId);
    }
  }

  bool allows(AssignmentAction action, Set<int> selected) {
    if (_sent ||
        _repo._assignmentReviews.containsKey(task.taskId) ||
        _repo._updating.contains(task.taskId) ||
        !selected.every(members.containsKey)) {
      return false;
    }
    return switch (action) {
      AssignmentAction.reassign =>
        selected.length == 1 && selected.single != task.assigneeId,
      AssignmentAction.recall => canRecall && selected.isEmpty,
      AssignmentAction.claim => canClaim && selected.isEmpty,
      AssignmentAction.share =>
        task.hasWorkFields &&
            selected.length <= 20 &&
            !_same(selected, shared) &&
            selected.every(canShareWith),
    };
  }

  Future<void> save(
    SessionInfo active,
    AssignmentAction action,
    Set<int> selected,
    CancelToken cancel,
  ) async {
    if (!active.continuesAccessOf(_session) ||
        !task.canAssign(active) ||
        !allows(action, selected)) {
      throw _denied;
    }
    final ids = Set<int>.of(selected);
    final id = task.taskId;
    final version = task.version!;
    _sent = true;
    _repo._updating.add(id);
    try {
      final legacy = !task.hasWorkFields;
      final share = action == AssignmentAction.share;
      final claim = action == AssignmentAction.claim;
      final path = legacy
          ? '/api/tasks/$id'
          : switch (action) {
              AssignmentAction.share => '/api/work/shares/TASK/$id',
              AssignmentAction.claim => '/api/tasks/$id/claim',
              AssignmentAction.reassign => '/api/work/reassign',
              AssignmentAction.recall => '/api/work/recall',
            };
      final Json? data = legacy
          ? {'assigneeMembershipId': ids.single}
          : share
          ? {
              'membershipIds': ids.toList(),
              'expectedMembershipIds': shared.toList(),
            }
          : claim
          ? null
          : {
              if (action == AssignmentAction.reassign)
                'toMembershipId': ids.single,
              'items': [
                {'targetType': 'TASK', 'targetId': id, 'version': version},
              ],
            };
      final response = await _repo._client.send(
        legacy
            ? 'PATCH'
            : share
            ? 'PUT'
            : 'POST',
        path,
        data: data,
        ifMatch: legacy || claim ? '$version' : null,
        requireXsrf: true,
        cancelToken: cancel,
      );
      if (response.statusCode != 200) {
        throw ApiError.contract();
      }
      final body = asObject(response.data);
      if (legacy) {
        if (reqId(body, 'taskId') != id ||
            reqId(body, 'officeId') != task.officeId ||
            reqId(body, 'assigneeMembershipId') != ids.single ||
            reqId(body, 'version') != version + 1 ||
            body['status'] != 'TODO' ||
            body['sourceType'] != 'MANUAL') {
          throw ApiError.contract();
        }
      } else if (share) {
        _target(body, id);
        if (!_same(_ids(body, 'members', objects: true), ids) ||
            !_same(_ids(body, 'addedMembershipIds'), ids.difference(shared)) ||
            !_same(
              _ids(body, 'removedMembershipIds'),
              shared.difference(ids),
            )) {
          throw ApiError.contract();
        }
      } else {
        final results = reqList(body, 'items', asObject);
        if (results.length != 1 ||
            reqCount(body, 'changed') != 1 ||
            reqCount(body, 'unchanged') != 0) {
          throw ApiError.contract();
        }
        final result = results.single;
        _target(result, id);
        final to = reqId(result, 'assigneeMembershipId');
        if (!reqBool(result, 'changed') ||
            reqId(result, 'version') != version + 1 ||
            reqId(result, 'previousMembershipId') != task.assigneeId ||
            !members.containsKey(to) ||
            (claim && to != self) ||
            (action == AssignmentAction.reassign && to != ids.single)) {
          throw ApiError.contract();
        }
      }
    } catch (error) {
      if (error is! ApiError || error.isWriteOutcomeUnknown) {
        _repo._assignmentReviews[id] = _AssignmentReview(
          task.officeId!,
          task.hasWorkFields,
          version,
        );
      }
      rethrow;
    } finally {
      _repo._updating.remove(id);
    }
  }
}
