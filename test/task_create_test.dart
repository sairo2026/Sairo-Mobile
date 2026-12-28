import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sairo_mobile/core/api_error.dart';
import 'package:sairo_mobile/features/auth/session_info.dart';
import 'package:sairo_mobile/features/auth/session_scope.dart';
import 'package:sairo_mobile/features/customers/customer_api.dart';
import 'package:sairo_mobile/features/properties/property_api.dart';
import 'package:sairo_mobile/features/tasks/task_api.dart';
import 'package:sairo_mobile/features/tasks/task_list_screen.dart';

import 'support/fake_server.dart';
import 'support/fixtures.dart';

void main() {
  late FakeSairoServer server;
  late TaskRepository repo;
  late CustomerRepository customers;
  late PropertyRepository properties;
  late ValueNotifier<SessionInfo> current;
  SessionInfo session({
    OfficeRole role = OfficeRole.owner,
    AccessCondition access = AccessCondition.active,
  }) => SessionInfo(
    userId: 7,
    officeId: 3,
    displayName: '합성 대표',
    role: role,
    accessCondition: access,
  );
  const path = '/api/tasks';
  const members = '/api/offices/current/memberships';
  const self = MyMembership(8);
  const draft = TaskDraft(
    title: '열쇠 인수',
    assigneeId: 8,
    dueDate: '2027-01-12',
    dueTime: '11:12',
  );
  final add = find.byKey(const Key('task-create'));
  final save = find.byKey(const Key('task-create-save'));
  final title = find.byKey(const Key('task-title'));
  ResponseBody page() =>
      jsonBody(200, {'page': 0, 'size': 25, 'totalElements': 0, 'items': []});
  ResponseBody created(RequestOptions request, {int office = 3}) =>
      jsonBody(201, {
        ...Map<String, dynamic>.from(request.data as Map),
        'taskId': 12,
        'version': 1,
        'status': 'TODO',
        'sourceType': 'MANUAL',
        'officeId': office,
      });
  Map<String, dynamic> member(int id) => {
    'membershipId': id,
    'displayName': '테스트 직원 $id',
    'role': 'AGENT',
    'status': 'APPROVED',
    'officeId': 3,
  };

  setUp(() {
    server = FakeSairoServer();
    final client = clientFor(server);
    addTearDown(client.dispose);
    repo = TaskRepository(client);
    customers = CustomerRepository(client);
    properties = PropertyRepository(client);
    current = ValueNotifier(session());
    addTearDown(current.dispose);
    server.overrides['GET $path'] = (_) => page();
    server.overrides['GET /api/memberships/me'] = (_) => jsonBody(200, {
      'membershipId': 8,
      'officeId': 3,
      'role': current.value.role!.wire,
      'status': 'APPROVED',
    });
    server.overrides['POST $path'] = (r) => created(r);
  });
  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(750, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      SessionScope(
        session: current,
        child: MaterialApp(
          home: TaskListScreen(
            session: current.value,
            repository: repo,
            customers: customers,
            properties: properties,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  test('예정일과 예정 시간 및 제목을 검증하고 빈 선택 필드는 생략한다', () {
    expect(draft.invalid, isNull);
    expect(draft.data, {
      'title': '열쇠 인수',
      'assigneeMembershipId': 8,
      'dueDate': '2027-01-12',
      'dueTime': '11:12',
    });
    expect(
      const TaskDraft(title: ' ', assigneeId: 8, dueDate: '2027-01-12').invalid,
      isNotNull,
    );
    expect(
      const TaskDraft(
        title: '시험',
        assigneeId: 8,
        dueDate: '2027-02-29',
      ).invalid,
      isNotNull,
    );
    expect(
      const TaskDraft(
        title: '시험',
        assigneeId: 8,
        dueDate: '2027-01-12',
        dueTime: '24:00',
      ).invalid,
      isNotNull,
    );
  });
  test('승인된 직원이 100명을 넘으면 끝까지 읽고 타 사무소 데이터를 거절한다', () async {
    server.overrides['GET $members'] = (request) {
      final number = request.queryParameters['page'] as int;
      return jsonBody(200, {
        'page': number,
        'size': 50,
        'totalElements': 101,
        'items': List.generate(
          number < 2 ? 50 : 1,
          (i) => member(50 * number + i + 1),
        ),
      });
    };
    final items = await repo.assignees(session(), CancelToken());
    expect(items.last.id, 101);
    expect(server.where('GET', members), hasLength(3));
    server.overrides['GET $members'] = (_) => jsonBody(200, {
      'page': 0,
      'size': 50,
      'totalElements': 1,
      'items': [
        {...member(9), 'officeId': 4},
      ],
    });
    await expectLater(
      repo.assignees(session(), CancelToken()),
      throwsA(isA<ApiError>()),
    );
  });
  test('잘못된 사무소의 생성 응답은 저장 미확정이며 자동 재시도하지 않는다', () async {
    server.overrides['POST $path'] = (request) => created(request, office: 99);
    Future<int> send() => repo.createTask(
      draft: draft,
      session: session(),
      self: self,
      cancel: CancelToken(),
    );
    await expectLater(send(), throwsA(isA<ApiError>()));
    expect(repo.needsCreateReview, isTrue);
    repo.confirmCreateReview();
    expect(repo.needsCreateReview, isTrue);
    await expectLater(send(), throwsStateError);
    expect(server.where('POST', path), hasLength(1));
  });
  testWidgets('중개보조원은 본인 업무만 만들고 사무소 구성원 또는 고객·매물을 요청하지 않는다', (tester) async {
    current.value = session(role: OfficeRole.deputy);
    await open(tester);
    await tap(tester, add);
    expect(find.text('관련 고객'), findsNothing);
    expect(find.text('관련 매물'), findsNothing);
    await tester.enterText(title, '합성 업무');
    await tap(tester, save);
    final req = server.where('POST', path).single;
    expect((req.data as Map)['assigneeMembershipId'], 8);
    expect(req.headers['Idempotency-Key'], isNull);
    expect(req.headers['X-XSRF-TOKEN'], server.xsrf);
    expect(server.where('GET', members), isEmpty);
    expect(server.where('POST', '/api/properties/slice'), isEmpty);
    expect(server.where('POST', '/api/customers/slice'), isEmpty);
  });
  testWidgets('담당자 검색과 고객·매물 선택 결과를 식별자로 한 번만 전송한다', (tester) async {
    server.overrides['GET $members'] = (_) => jsonBody(200, {
      'items': [member(4), member(9)],
      'page': 0,
      'size': 50,
      'totalElements': 2,
    });
    server.overrides['POST /api/customers/slice'] = (_) =>
        jsonBody(200, sliceBody([customerItem(name: '합성 고객')]));
    server.overrides['POST /api/properties/slice'] = (_) => jsonBody(
      200,
      sliceBody([
        {...propertyItem(), 'name': '합성 매물'},
      ]),
    );
    final gate = Completer<ResponseBody>();
    server.overrides['POST $path'] = (_) => gate.future;
    await open(tester);
    await tap(tester, add);
    await tester.enterText(title, '  합성 업무 ');
    await tap(tester, find.text('담당자'));
    await tester.enterText(find.byKey(const Key('search-field')), '직원 9');
    await tester.pump(const Duration(milliseconds: 460));
    await tester.pumpAndSettle();
    expect(find.text('테스트 직원 4'), findsNothing);
    await tap(tester, find.text('테스트 직원 9'));
    await tap(tester, find.text('관련 고객'));
    await tap(tester, find.text('합성 고객'));
    await tap(tester, find.text('관련 매물'));
    await tap(tester, find.text('합성 매물'));
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    final req = server.where('POST', path).single;
    expect(req.data, containsPair('title', '합성 업무'));
    expect(req.data, containsPair('assigneeMembershipId', 9));
    expect(req.data, containsPair('relatedCustomerId', 7));
    expect(req.data, containsPair('relatedPropertyId', 2));
    gate.complete(created(req));
    await tester.pumpAndSettle();
    expect(find.text('업무를 만들었습니다.'), findsOneWidget);
    expect(server.where('POST', path), hasLength(1));
  });
  testWidgets('저장 응답과 뒤이은 조회가 실패해도 새 저장을 잠그고 전체 조회 후에만 해제한다', (tester) async {
    await open(tester);
    await tap(tester, add);
    await tester.enterText(title, '응답 유실 시험');
    server.overrides['POST $path'] = (_) =>
        jsonBody(503, errorBody('SERVICE_UNAVAILABLE'));
    server.overrides['GET $path'] = (_) =>
        jsonBody(503, errorBody('SERVICE_UNAVAILABLE'));
    await tap(tester, save);
    expect(find.text('응답 유실 시험'), findsOneWidget);
    await tap(tester, find.text('목록에서 확인하기'));
    expect(add, findsNothing);
    final acknowledge = find.widgetWithText(TextButton, '전체 업무 목록을 확인했습니다');
    expect(tester.widget<TextButton>(acknowledge).onPressed, isNull);
    server.overrides['GET $path'] = (_) => page();
    await tap(tester, find.text('다시 시도'));
    await tap(tester, acknowledge);
    expect(add, findsOneWidget);
    expect(server.where('POST', path), hasLength(1));
  });
  testWidgets('읽기 전용·권한 변경은 등록 요청 전에 차단한다', (tester) async {
    current.value = session(access: AccessCondition.paymentOverdue);
    await open(tester);
    expect(add, findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    current.value = session();
    await open(tester);
    await tap(tester, add);
    current.value = session(role: OfficeRole.deputy);
    await tester.pumpAndSettle();
    expect(save, findsNothing);
    expect(server.where('POST', path), isEmpty);
  });
  test('26번째 일치 업무를 받기 전과 추가 조회 실패 중에는 미확정 잠금을 유지한다', () async {
    server.overrides['POST $path'] = (_) =>
        jsonBody(503, errorBody('SERVICE_UNAVAILABLE'));
    await expectLater(
      repo.createTask(
        draft: draft,
        session: session(),
        self: self,
        cancel: CancelToken(),
      ),
      throwsA(isA<ApiError>()),
    );
    var fail = true;
    server.overrides['GET $path'] = (request) {
      final page = request.queryParameters['page'] as int;
      if (page == 1 && fail) {
        return jsonBody(503, errorBody('SERVICE_UNAVAILABLE'));
      }
      return jsonBody(200, {
        'page': page,
        'size': 25,
        'totalElements': 26,
        'items': [
          if (page == 0)
            for (int i = 1; i <= 25; i++) {...taskItem(), 'taskId': i}
          else
            {...taskItem(), ...draft.data, 'taskId': 26},
        ],
      });
    };
    Future<void> read(int page) async {
      await repo.list(
        page: page,
        status: TaskStatusFilter.all,
        officeId: 3,
        cancel: CancelToken(),
      );
    }

    await read(0);
    expect(repo.canConfirmCreateReview, isFalse);
    repo.confirmCreateReview();
    expect(repo.needsCreateReview, isTrue);
    await expectLater(read(1), throwsA(isA<ApiError>()));
    expect(repo.canConfirmCreateReview, isFalse);
    fail = false;
    await read(1);
    expect(repo.canConfirmCreateReview, isTrue);
    expect(repo.matchingTasks, 1);
    repo.confirmCreateReview();
    expect(repo.needsCreateReview, isFalse);
    expect(server.where('POST', path), hasLength(1));
  });

  test('전체 수와 불일치하는 빈 쪽과 중복 업무는 확인을 허용하지 않는다', () async {
    server.overrides['POST $path'] = (_) =>
        jsonBody(503, errorBody('SERVICE_UNAVAILABLE'));
    await expectLater(
      repo.createTask(
        draft: draft,
        session: session(),
        self: self,
        cancel: CancelToken(),
      ),
      throwsA(isA<ApiError>()),
    );
    for (final items in [
      [],
      [taskItem(), taskItem()],
    ]) {
      server.overrides['GET $path'] = (_) => jsonBody(200, {
        'page': 0,
        'size': 25,
        'totalElements': 2,
        'items': items,
      });
      await expectLater(
        repo.list(
          page: 0,
          status: TaskStatusFilter.all,
          officeId: 3,
          cancel: CancelToken(),
        ),
        throwsA(isA<ApiError>()),
      );
      expect(repo.canConfirmCreateReview, isFalse);
    }
  });
}
