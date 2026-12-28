import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sairo_mobile/core/api_error.dart';
import 'package:sairo_mobile/features/auth/session_info.dart';
import 'package:sairo_mobile/features/auth/session_scope.dart';
import 'package:sairo_mobile/features/tasks/task_api.dart';
import 'package:sairo_mobile/features/tasks/task_list_screen.dart';

import 'support/fake_server.dart';
import 'support/fixtures.dart';

void main() {
  const lookup = '/api/work/lookup';
  const shares = '/api/work/shares/TASK/1';
  const patch = '/api/tasks/1';
  const owner = SessionInfo(
    userId: 7,
    officeId: 3,
    displayName: '시험 계정',
    role: OfficeRole.owner,
    accessCondition: AccessCondition.active,
  );
  const agent = SessionInfo(
    userId: 7,
    officeId: 3,
    displayName: '시험 직원',
    role: OfficeRole.agent,
    accessCondition: AccessCondition.active,
  );
  const deputy = SessionInfo(
    userId: 7,
    officeId: 3,
    displayName: '시험 직원',
    role: OfficeRole.deputy,
    accessCondition: AccessCondition.active,
  );
  late FakeSairoServer server;
  late TaskRepository repo;
  late ValueNotifier<SessionInfo> active;
  late Map<String, Object?> row;
  late Map<String, Object?> attribution;
  const target = {'targetType': 'TASK', 'targetId': 1};
  const item = {...target, 'version': 1};
  const self = {'membershipId': 8, 'name': '시험8'};
  const other = {'membershipId': 5, 'name': '시험5'};
  Future<TaskAssignment> read() =>
      repo.assignment(TaskItem.fromJson(row), active.value, CancelToken());
  ResponseBody changed(int id) => jsonBody(200, {
    'changed': 1,
    'unchanged': 0,
    'items': [
      {
        ...target,
        'previousMembershipId': 5,
        'assigneeMembershipId': id,
        'version': 2,
        'changed': true,
      },
    ],
  });
  const token = 'Idempotency-Key';
  setUp(() {
    server = FakeSairoServer();
    final client = clientFor(server);
    addTearDown(client.dispose);
    repo = TaskRepository(client);
    active = ValueNotifier(owner);
    addTearDown(active.dispose);
    row = {
      ...taskItem(),
      'scope': 'SHARED',
      'shared': true,
      'claimed': false,
      'assigneeName': '시험5',
    };
    attribution = {
      ...target,
      'assigneeMembershipId': 5,
      'assignedByMembershipId': 5,
      'action': 'ASSIGN',
      'shared': true,
      'sharedMembers': [self],
    };
    server.overrides['GET /api/tasks'] = (_) => jsonBody(200, {
      'page': 0,
      'size': 25,
      'totalElements': 1,
      'items': [row],
    });
    server.overrides['GET /api/memberships/me'] = (_) => jsonBody(200, {
      'membershipId': 8,
      'officeId': 3,
      'role': active.value.role!.wire,
      'status': 'APPROVED',
    });
    server.overrides['GET /api/offices/current/memberships'] = (_) =>
        jsonBody(200, {
          'page': 0,
          'size': 50,
          'totalElements': 3,
          'items': [
            for (final id in [5, 8, 9])
              {
                'officeId': 3,
                'membershipId': id,
                'displayName': '시험$id',
                'status': 'APPROVED',
                'role': id == 8
                    ? active.value.role!.wire
                    : id == 9
                    ? 'DEPUTY'
                    : 'AGENT',
              },
          ],
        });
    server.overrides['GET $lookup'] = (request) {
      expect(request.queryParameters, {'targetType': 'TASK', 'ids': '1'});
      return jsonBody(200, {
        'items': [attribution],
      });
    };
  });

  test('타 사무소, 자동 업무, 완료 업무, 불완전한 조회 필드와 보조원은 변경할 수 없다', () async {
    for (final change in [
      {'officeId': 4},
      {'sourceType': 'VISIT'},
      {'status': 'DONE'},
      {'scope': 'PERSONAL'},
      {'shared': null},
      {'claimed': null},
      {'version': null},
    ]) {
      expect(TaskItem.fromJson({...row, ...change}).canAssign(owner), isFalse);
    }
    for (final key in [
      'assignedByMembershipId',
      'assignedByName',
      'assignedAt',
      'originMembershipId',
      'originName',
    ]) {
      expect(
        TaskItem.fromJson({...taskItem(), key: null}).canAssign(owner),
        isFalse,
      );
    }
    active.value = deputy;
    await expectLater(read(), throwsA(isA<ApiError>()));
    expect(server.requests, isEmpty);
  });
  test('구버전은 직접 변경만 허용하고 현재 버전과 XSRF를 보낸다', () async {
    row = taskItem();
    final info = await read();
    expect(server.where('GET', lookup), isEmpty);
    expect(info.canRecall || info.canClaim, isFalse);
    expect(info.allows(AssignmentAction.share, {8}), isFalse);
    server.overrides['PATCH $patch'] = (r) {
      expect(r.data, {'assigneeMembershipId': 9});
      expect(r.headers['If-Match'], '1');
      expect(r.headers['X-XSRF-TOKEN'], server.xsrf);
      return jsonBody(200, {...row, 'assigneeMembershipId': 9, 'version': 2});
    };
    await info.save(owner, AssignmentAction.reassign, {9}, CancelToken());
    await expectLater(
      info.save(owner, AssignmentAction.reassign, {9}, CancelToken()),
      throwsA(isA<ApiError>()),
    );
    expect(server.where('PATCH', patch), hasLength(1));
  });
  test('변경 전 사무소와 역할, 조회 대상 확인 실패 시 쓰기를 거절한다', () async {
    final info = await read();
    await expectLater(
      info.save(agent, AssignmentAction.reassign, {9}, CancelToken()),
      throwsA(isA<ApiError>()),
    );
    attribution['targetId'] = 2;
    await expectLater(read(), throwsA(isA<ApiError>()));
    attribution['targetId'] = 1;
    attribution['assigneeMembershipId'] = 8;
    await expectLater(read(), throwsA(isA<ApiError>()));
    server.overrides['GET $lookup'] = (_) =>
        jsonBody(403, errorBody('FORBIDDEN'));
    await expectLater(read(), throwsA(isA<ApiError>()));
    expect(server.requests.where((r) => r.method != 'GET'), isEmpty);
  });
  test('재배정에 버전과 멱등 키를 포함하고 미승인 대상과 중복 요청을 막는다', () async {
    final info = await read();
    expect(info.allows(AssignmentAction.reassign, {5}), isFalse);
    expect(info.allows(AssignmentAction.reassign, {10}), isFalse);
    server.overrides['POST /api/work/reassign'] = (r) {
      expect(r.headers[token], isNotEmpty);
      expect(r.headers['X-XSRF-TOKEN'], server.xsrf);
      expect(r.data, {
        'toMembershipId': 9,
        'items': [item],
      });
      return changed(9);
    };
    final first = info.save(owner, AssignmentAction.reassign, {
      9,
    }, CancelToken());
    await expectLater(
      info.save(owner, AssignmentAction.reassign, {9}, CancelToken()),
      throwsA(isA<ApiError>()),
    );
    await first;
    expect(server.where('POST', '/api/work/reassign'), hasLength(1));
  });
  test('대표 또는 배정자만 회수하고 회수한 업무의 재회수는 막는다', () async {
    expect((await read()).canRecall, isTrue);
    active.value = agent;
    expect((await read()).canRecall, isFalse);
    attribution['assignedByMembershipId'] = 8;
    final info = await read();
    expect(info.canRecall, isTrue);
    server.overrides['POST /api/work/recall'] = (r) {
      expect(r.data, {
        'items': [item],
      });
      expect(r.headers[token], isNotEmpty);
      return changed(8);
    };
    await info.save(agent, AssignmentAction.recall, {}, CancelToken());
    attribution['action'] = 'RECALL';
    expect((await read()).canRecall, isFalse);
  });
  test('아직 맡지 않은 업무의 공동 담당자만 직접 맡을 수 있다', () async {
    final info = await read();
    expect(info.canClaim, isTrue);
    server.overrides['POST $patch/claim'] = (r) {
      expect(r.headers[token], isNotEmpty);
      expect(r.headers['If-Match'], '1');
      expect(r.data, isNull);
      return changed(8);
    };
    await info.save(owner, AssignmentAction.claim, {}, CancelToken());
    attribution['sharedMembers'] = [other];
    expect((await read()).canClaim, isFalse);
    attribution['sharedMembers'] = [self];
    attribution['action'] = 'CLAIM';
    row['claimed'] = true;
    expect((await read()).canClaim, isFalse);
  });
  test('공동 담당 수정은 승인된 대표·중개사만 선택하고 바뀐 인원을 대사한다', () async {
    final info = await read();
    expect(info.allows(AssignmentAction.share, {9}), isFalse);
    expect(info.allows(AssignmentAction.share, {8}), isFalse);
    server.overrides['PUT $shares'] = (r) {
      expect(r.data, {
        'membershipIds': [5],
        'expectedMembershipIds': [8],
      });
      expect(r.headers['X-XSRF-TOKEN'], server.xsrf);
      return jsonBody(200, {
        ...target,
        'members': [other],
        'addedMembershipIds': [5],
        'removedMembershipIds': [8],
      });
    };
    await info.save(owner, AssignmentAction.share, {5}, CancelToken());
  });
  test('공동 담당 충돌은 재전송하지 않고, 누락된 응답은 최신 목록과 관계 재조회까지 잠근다', () async {
    server.overrides['PUT $shares'] = (_) =>
        jsonBody(409, errorBody('VERSION_CONFLICT'));
    row['version'] = 2;
    final first = await read();
    await expectLater(
      first.save(owner, AssignmentAction.share, {}, CancelToken()),
      throwsA(isA<ApiError>()),
    );
    expect(first.allows(AssignmentAction.share, {}), isFalse);
    server.overrides['PUT $shares'] = (_) => jsonBody(200, {
      ...target,
      'members': [],
      'addedMembershipIds': [],
      'removedMembershipIds': [],
    });
    final attempt = await read();
    await expectLater(
      attempt.save(owner, AssignmentAction.share, {}, CancelToken()),
      throwsA(
        isA<ApiError>().having(
          (e) => e.isWriteOutcomeUnknown,
          'uncertain',
          true,
        ),
      ),
    );
    await expectLater(read(), throwsA(isA<ApiError>()));
    // 순차 배포 중 확장 필드 없는 응답으로는 공유 관계를 대사할 수 없다.
    final expanded = row;
    row = {...taskItem(), "version": 2};
    final legacy = await repo.list(
      page: 0,
      status: TaskStatusFilter.all,
      officeId: 3,
      cancel: CancelToken(),
    );
    await expectLater(
      repo.assignment(legacy.items.single, owner, CancelToken()),
      throwsA(isA<ApiError>()),
    );
    row = {...expanded, 'version': 1};
    final older = await repo.list(
      page: 0,
      status: TaskStatusFilter.all,
      officeId: 3,
      cancel: CancelToken(),
    );
    await expectLater(
      repo.assignment(older.items.single, owner, CancelToken()),
      throwsA(isA<ApiError>()),
    );
    row = expanded;
    final fresh = await repo.list(
      page: 0,
      status: TaskStatusFilter.all,
      officeId: 3,
      cancel: CancelToken(),
    );
    final newItem = fresh.items.single;
    final lookupOk = server.overrides['GET $lookup']!;
    server.overrides['GET $lookup'] = (_) =>
        jsonBody(503, errorBody('SERVICE_UNAVAILABLE'));
    await expectLater(
      repo.assignment(newItem, owner, CancelToken()),
      throwsA(isA<ApiError>()),
    );
    server.overrides['GET $lookup'] = lookupOk;
    final check = await repo.assignment(newItem, owner, CancelToken());
    expect(check.needsReview, isTrue);
    expect(check.allows(AssignmentAction.share, {}), isFalse);
    check.confirmReview();
    expect(check.allows(AssignmentAction.share, {}), isTrue);
    expect(server.where('PUT', shares), hasLength(2));
  });

  Future<void> tap(WidgetTester tester, String text) async {
    final button = find.text(text);
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
  }

  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(750, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      SessionScope(
        session: active,
        child: MaterialApp(
          home: TaskListScreen(session: active.value, repository: repo),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tap(tester, '잔금 일정 확인');
    await tap(tester, '담당자 관리');
  }

  test('승인 명단에서 빠진 공동 담당이 있어도 재배정과 회수를 할 수 있다', () async {
    attribution['sharedMembers'] = [
      self,
      {'membershipId': 70, 'name': null},
    ];
    final info = await read();
    expect(info.allows(AssignmentAction.reassign, {9}), isTrue);
    expect(info.canRecall, isTrue);
    expect(info.allows(AssignmentAction.share, {5, 8, 70}), isFalse);
  });

  testWidgets('퇴사한 공동 담당은 기존 명단에 유지하고 해제를 명시한 경우만 전송한다', (tester) async {
    attribution['sharedMembers'] = [
      self,
      {'membershipId': 70, 'name': null},
    ];
    server.overrides['PUT $shares'] = (r) {
      expect(r.data, {
        'membershipIds': [8],
        'expectedMembershipIds': [8, 70],
      });
      return jsonBody(200, {
        ...target,
        'members': [self],
        'addedMembershipIds': [],
        'removedMembershipIds': [70],
      });
    };
    await open(tester);
    await tap(tester, '공동 담당');
    expect(find.textContaining('현재 선택 불가 · 소속 70'), findsWidgets);
    expect(server.where('PUT', shares), isEmpty);
    await tap(tester, '소속 70 공동 담당 해제');
    await tap(tester, '공동 담당 저장');
    expect(find.textContaining('해제 · 현재 선택 불가 · 소속 70'), findsOneWidget);
    await tap(tester, '변경 확정');
    expect(server.where('PUT', shares), hasLength(1));
    expect(find.text('담당자 관리'), findsNothing);
  });
  testWidgets('공동 담당 확인 단계에서 취소·권한 축소 시 전송하지 않는다', (tester) async {
    await open(tester);
    await tap(tester, '공동 담당');
    expect(find.textContaining('시험9'), findsNothing);
    await tap(tester, '시험8 · 대표 · 소속 8 (나)');
    await tap(tester, '공동 담당 저장');
    expect(find.textContaining('해제 · 시험8'), findsOneWidget);
    await tap(tester, '취소');
    await tap(tester, '공동 담당 저장');
    active.value = deputy;
    await tester.pumpAndSettle();
    expect(find.text('변경 확정'), findsNothing);
    expect(find.textContaining('시험8'), findsNothing);
    expect(server.where('PUT', shares), isEmpty);
  });
  testWidgets('결과 미확정 후 최신 업무의 담당을 확인하기 전까지 저장을 막는다', (tester) async {
    server.overrides['POST /api/work/reassign'] = (_) =>
        jsonBody(502, errorBody('BAD_GATEWAY'));
    await open(tester);
    await tap(tester, '시험9 · 직원 · 소속 9');
    await tap(tester, '담당자 저장');
    await tap(tester, '변경 확정');
    await tap(tester, '목록에서 확인하기');
    await tap(tester, '잔금 일정 확인');
    await tap(tester, '담당자 관리');
    expect(find.text('담당자 저장'), findsNothing);
    await tap(tester, '최신 담당 정보를 확인했습니다');
    expect(find.text('담당자 저장'), findsOneWidget);
    expect(server.where('POST', '/api/work/reassign'), hasLength(1));
  });
}
