import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sairo_mobile/core/api_client.dart';
import 'package:sairo_mobile/core/api_error.dart';
import 'package:sairo_mobile/features/auth/session_info.dart';
import 'package:sairo_mobile/features/auth/session_scope.dart';
import 'package:sairo_mobile/features/tasks/task_api.dart';
import 'package:sairo_mobile/features/tasks/task_detail_screen.dart';
import 'package:sairo_mobile/features/tasks/task_list_screen.dart';

import 'support/fake_server.dart';

const active = SessionInfo(
  userId: 7,
  displayName: '합성 계정',
  accessCondition: AccessCondition.active,
  role: OfficeRole.owner,
  officeId: 3,
);

const readOnly = SessionInfo(
  userId: 7,
  displayName: '합성 계정',
  accessCondition: AccessCondition.paymentOverdue,
  role: OfficeRole.owner,
  officeId: 3,
);

TaskItem task({int? version = 8}) => TaskItem(
      taskId: 47,
      title: '합성 업무',
      assigneeName: '합성 담당자',
      dueDate: DateTime(2026, 12, 30),
      status: 'TODO',
      sourceType: 'VISIT',
      officeId: 3,
      version: version,
    );

Future<ApiClient> showDetail(
  WidgetTester tester,
  FakeSairoServer server,
  TaskItem item,
  SessionInfo openingSession,
  ValueChanged<Future<SaveOutcome?>> onWrite,
) async {
  final client = clientFor(server);
  final session = ValueNotifier(openingSession);
  addTearDown(client.dispose);
  addTearDown(session.dispose);
  await tester.pumpWidget(
    MaterialApp(
      home: SessionScope(
        session: session,
        child: TaskDetailScreen(
          task: item,
          session: openingSession,
          repository: TaskRepository(client),
          onWrite: onWrite,
        ),
      ),
    ),
  );
  return client;
}

void main() {
  const path = '/api/tasks/47';
  const complete = '완료 처리';
  const reopen = '완료 취소';

  testWidgets('업무 완료와 완료 취소에 서버 버전과 상태만 보내고 상세를 바꾼다',
      (tester) async {
    final server = FakeSairoServer();
    var version = 8;
    var changed = 0;
    server.overrides['PATCH $path'] = (request) {
      final status = version == 8 ? 'DONE' : 'TODO';
      expect(request.headers['If-Match'], '$version');
      expect(request.headers['X-XSRF-TOKEN'], server.xsrf);
      expect(request.data, {'status': status});
      return jsonBody(200, {
        'taskId': 47,
        'officeId': 3,
        'status': status,
        'version': ++version,
        'completedAt': status == 'DONE' ? '2026-12-27T12:00:00+09:00' : null,
      });
    };
    await showDetail(tester, server, task(), active, (_) => changed++);
    await tester.tap(find.text(complete));
    await tester.pumpAndSettle();
    expect(find.text('완료 시각'), findsOneWidget);
    expect(find.text(reopen), findsOneWidget);
    await tester.tap(find.text(reopen));
    await tester.pumpAndSettle();
    expect(find.text('완료 시각'), findsNothing);
    expect(find.text('미완료'), findsOneWidget);
    expect(changed, 2);
    expect(server.where('PATCH', path), hasLength(2));
  });

  testWidgets('서버가 저장하기 전에 돌아가면 응답을 기다려 최신 미완료 목록을 확인한다',
      (tester) async {
    final response = Completer<void>();
    var completed = false;
    final server = FakeSairoServer()
      ..overrides['GET /api/tasks'] = (request) {
        expect(request.queryParameters['status'], 'TODO');
        return jsonBody(200, {
          'page': 0,
          'size': 25,
          'totalElements': completed ? 0 : 1,
          'items': [
            if (!completed)
              {
                'taskId': 47,
                'officeId': 3,
                'version': 8,
                'title': '합성 업무',
                'assigneeName': '합성 담당자',
                'dueDate': '2026-12-30',
                'status': 'TODO',
                'sourceType': 'VISIT',
              },
          ],
        });
      }
      ..overrides['PATCH $path'] = (_) async {
        await response.future;
        completed = true;
        return jsonBody(200, {
          'taskId': 47,
          'officeId': 3,
          'version': 9,
          'status': 'DONE',
          'completedAt': '2026-12-27T12:00:00+09:00',
        });
      };
    final client = clientFor(server);
    addTearDown(client.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: TaskListScreen(session: active, repository: TaskRepository(client)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('합성 업무'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(complete));
    await tester.pumpAndSettle();
    expect(find.text('저장 중…'), findsOneWidget);
    expect(server.where('GET', '/api/tasks'), hasLength(1));
    await tester.pageBack();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('업무 변경 결과를 확인하는 중입니다.'), findsOneWidget);
    expect(server.where('GET', '/api/tasks'), hasLength(1));
    response.complete();
    await tester.pumpAndSettle();
    expect(server.where('GET', '/api/tasks'), hasLength(2));
    expect(find.text('표시할 업무가 없습니다.'), findsOneWidget);
    expect(find.text('합성 업무'), findsNothing);
  });

  testWidgets('읽기 전용 사무소와 버전 없는 업무는 상태를 바꿀 수 없다', (tester) async {
    final server = FakeSairoServer();
    await showDetail(tester, server, task(), readOnly, (_) {});
    expect(find.text('합성 업무'), findsOneWidget);
    expect(find.text(complete), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await showDetail(tester, server, task(version: null), active, (_) {});
    expect(find.text('합성 업무'), findsOneWidget);
    expect(find.text(complete), findsNothing);
    expect(server.where('PATCH', path), isEmpty);
  });

  testWidgets('버전 충돌 후 미확인 버전으로 쓰기 요청을 다시 보내지 않는다',
      (tester) async {
    final server = FakeSairoServer()
      ..overrides['PATCH $path'] = (_) =>
          jsonBody(409, errorBody('VERSION_CONFLICT'));
    var refreshed = 0;
    await showDetail(tester, server, task(), active, (_) => refreshed++);
    await tester.tap(find.text(complete));
    await tester.pumpAndSettle();
    expect(find.text('미완료'), findsOneWidget);
    expect(find.text('업무 목록에서 최신 상태를 확인해 주세요.'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNull);
    expect(refreshed, 1);
    expect(server.where('PATCH', path), hasLength(1));
  });

  testWidgets('쓰기 응답이 다른 사무소면 저장을 확정하지 않고 재요청을 막는다',
      (tester) async {
    final server = FakeSairoServer()
      ..overrides['PATCH $path'] = (_) => jsonBody(200, {
            'taskId': 47,
            'officeId': 5,
            'status': 'DONE',
            'version': 9,
            'completedAt': '2026-12-27T12:00:00+09:00',
          });
    await showDetail(tester, server, task(), active, (_) {});
    await tester.tap(find.text(complete));
    await tester.pumpAndSettle();
    expect(find.text('완료 시각'), findsNothing);
    expect(find.text('업무 목록에서 최신 상태를 확인해 주세요.'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNull);
    expect(server.where('PATCH', path), hasLength(1));
  });

  testWidgets('세션 갱신이 변경 요청을 취소하면 목록을 확인하기 전 재전송하지 않는다',
      (tester) async {
    final response = Completer<void>();
    final server = FakeSairoServer()
      ..overrides['PATCH $path'] = (_) async {
        await response.future;
        return jsonBody(500, errorBody('INTERNAL_ERROR'));
      };
    final client = await showDetail(tester, server, task(), active, (_) {});
    await tester.tap(find.text(complete));
    await tester.pumpAndSettle();
    expect(server.where('PATCH', path), hasLength(1));
    client.startNewSession();
    response.complete();
    await tester.pumpAndSettle();
    expect(find.text('업무 목록에서 최신 상태를 확인해 주세요.'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNull);
    expect(server.where('PATCH', path), hasLength(1));
  });
}
