import 'dart:async';

import 'package:dio/dio.dart' show CancelToken, ResponseBody;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sairo_mobile/app/app.dart';
import 'package:sairo_mobile/core/api_error.dart';
import 'package:sairo_mobile/features/home/calendar_api.dart';

import 'support/fake_server.dart';

Map<String, Object?> visit(String day, int id) => {
  'scheduleItemId': id,
  'coordinationId': id + 50,
  'scheduledStartAt': '${day}T14:00:00+09:00',
  'scheduledEndAt': '${day}T14:30:00+09:00',
  'propertyName': '합성 매물$id',
  'status': 'SCHEDULED',
};

Map<String, Object?> calendar(
  String day,
  List<int> ids, {
  int? count,
  bool task = false,
}) => {
  'date': day,
  'visits': [for (final id in ids) visit(day, id)],
  'visitTotal': count ?? ids.length,
  'tasks': [
    if (task)
      {'taskId': 31, 'title': '합성 업무', 'dueDate': day, 'dueTime': '09:30:00'},
  ],
};

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 22; i++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
}

Future<void> openCalendar(WidgetTester tester, FakeSairoServer server) async {
  await tester.pumpWidget(SairoApp(client: clientFor(server)));
  await settle(tester);
  await tester.enterText(
    find.byKey(const Key('login-email')),
    'test@example.com',
  );
  await tester.enterText(find.byKey(const Key('login-password')), 'correct-pw');
  await tester.tap(find.byKey(const Key('login-submit')));
  await settle(tester);
  expect(server.where('GET', '/api/home/calendar'), isEmpty);
  await tester.tap(find.text('날짜별 일정'));
  await settle(tester);
}

void main() {
  const path = 'GET /api/home/calendar';
  const day = '2026-12-27';
  final date = DateTime.utc(2026, 12, 27);

  test('기기 시간대와 무관하게 한국 날짜를 경계로 한다', () {
    expect(
      seoulDay(DateTime.utc(2026, 12, 26, 14, 59)),
      DateTime.utc(2026, 12, 26),
    );
    expect(seoulDay(DateTime.utc(2026, 12, 26, 15)), date);
  });

  test('시각이 포함된 조회는 한국 자정 전후의 날짜로 요청하고 응답도 같은 날짜로 검증한다', () async {
    final server = FakeSairoServer();
    final client = clientFor(server);
    addTearDown(client.dispose);
    final repository = CalendarRepository(client);
    for (final (instant, expected) in [
      (DateTime.utc(2026, 12, 26, 14, 59, 59, 999), '2026-12-26'),
      (DateTime.utc(2026, 12, 26, 15), day),
      (DateTime.utc(2026, 12, 27, 6, 15).toLocal(), day),
      (date, day),
    ]) {
      server.overrides[path] = (_) =>
          jsonBody(200, calendar(expected, [1], task: true));
      final result = await repository.fetch(instant, CancelToken());
      final request = server.where('GET', '/api/home/calendar').last;
      expect(request.queryParameters['date'], expected);
      expect(result.date, DateTime.parse('${expected}T00:00:00Z'));
      expect(result.visits.single.id, 1);
      expect(result.tasks.single.id, 31);
    }
  });

  test('한국 자정 뒤 서버가 전날 일정을 보내면 거부한다', () async {
    final server = FakeSairoServer();
    final client = clientFor(server);
    addTearDown(client.dispose);
    server.overrides[path] = (_) => jsonBody(200, calendar('2026-12-26', []));
    await expectLater(
      CalendarRepository(client)
          .fetch(DateTime.utc(2026, 12, 26, 15), CancelToken()),
      throwsA(isA<ApiError>().having((e) => e.isContractError, '계약 오류', true)),
    );
  });

  test('다른 날짜, 종료 역전, 다른 날의 업무와 잘못된 시간은 거부한다', () {
    for (final value in [
      calendar('2026-12-26', []),
      {
        ...calendar(day, [1]),
        'visits': [
          {...visit(day, 1), 'scheduledEndAt': '2026-12-27T13:50:00+09:00'},
        ],
      },
      {
        ...calendar(day, [1]),
        'visits': [visit('2026-12-28', 1)],
      },
      {
        ...calendar(day, []),
        'tasks': [
          {'taskId': 1, 'dueDate': '2026-12-28', 'title': '목록 밖'},
        ],
      },
      {
        ...calendar(day, []),
        'tasks': [
          {'taskId': 1, 'dueDate': day, 'title': '업무', 'dueTime': '09:59:99'},
        ],
      },
    ]) {
      expect(() => DaySchedule.parse(value, date), throwsA(isA<ApiError>()));
    }
  });

  test('겹친 방문 하나만 빼고 21번째를 붙이며 순서 변경·중복·건수 변경을 감지한다', () {
    final first = DaySchedule.parse(
      calendar(day, List.generate(20, (i) => i + 1), count: 21),
      date,
    );
    final next = DaySchedule.parse(
      calendar(day, [20, 21], count: 21),
      date,
      previous: first,
    );
    expect(next.visits.length, 21);
    expect(next.visits.last.id, 21);
    for (final raw in [
      calendar(day, [19, 21], count: 21),
      calendar(day, [20, 19], count: 21),
      calendar(day, [20, 21], count: 22),
      calendar(day, [], count: 21),
    ]) {
      expect(
        () => DaySchedule.parse(raw, date, previous: first),
        throwsA(isA<CalendarChanged>()),
      );
    }
  });

  test('이전 서버 전체 응답과 미등록 매물명, 자정 이후 종료를 읽는다', () {
    final raw = calendar(day, [1])..remove('visitTotal');
    raw['visits'] = [
      {
        ...visit(day, 1),
        'propertyName': null,
        'scheduledEndAt': '2026-12-28T00:20:00+09:00',
      },
    ];
    final result = DaySchedule.parse(raw, date);
    expect(result.total, 1);
    expect(result.visits.single.property, isNull);
    expect(
      seoulDay(result.visits.single.end),
      date.add(const Duration(days: 1)),
    );
  });

  testWidgets('홈은 날짜 선택 시에만 조회하며 방문과 업무, 선택한 조율만 연다', (tester) async {
    final server = FakeSairoServer();
    server.overrides[path] = (request) => jsonBody(
      200,
      calendar(request.queryParameters['date'] as String, [1], task: true),
    );
    server.overrides['GET /api/visit-coordinations/51'] = (_) =>
        jsonBody(403, errorBody('FORBIDDEN'));
    await openCalendar(tester, server);
    expect(
      server
          .where('GET', '/api/home/calendar')
          .single
          .queryParameters['visitLimit'],
      20,
    );
    expect(find.text('14:00 ~ 14:30 · 방문 예정'), findsOneWidget);
    expect(find.text('09:30 · 합성 업무'), findsOneWidget);
    expect(server.where('GET', '/api/visit-coordinations/51'), isEmpty);
    await tester.tap(find.text('합성 매물1'));
    await settle(tester);
    expect(server.where('GET', '/api/visit-coordinations/51'), hasLength(1));
    expect(find.text('권한이 없습니다'), findsOneWidget);
  });

  testWidgets('날짜를 바꾸면 지연 도착한 이전 날짜는 보이지 않는다', (tester) async {
    final server = FakeSairoServer();
    final first = Completer<ResponseBody>();
    server.overrides[path] = (_) => first.future;
    await openCalendar(tester, server);
    final prior =
        server.where('GET', '/api/home/calendar').single.queryParameters['date']
            as String;
    server.overrides[path] = (request) =>
        jsonBody(200, calendar(request.queryParameters['date'] as String, []));
    await tester.tap(find.text('다음 날'));
    await settle(tester);
    first.complete(jsonBody(200, calendar(prior, [1])));
    await settle(tester);
    expect(find.text('방문 0건'), findsOneWidget);
    expect(find.text('업무 0건'), findsOneWidget);
    expect(find.text('합성 매물1'), findsNothing);
    final next =
        server.where('GET', '/api/home/calendar').last.queryParameters['date']
            as String;
    expect(DateTime.parse(next).difference(DateTime.parse(prior)).inDays, 1);
  });

  testWidgets('추가 조회에 서버가 권한을 거절하면 기존 일정과 재시도를 지운다', (tester) async {
    final server = FakeSairoServer();
    server.overrides[path] = (request) => jsonBody(
      200,
      calendar(request.queryParameters['date'] as String, [1, 2], count: 3),
    );
    await openCalendar(tester, server);
    expect(find.text('합성 매물1'), findsOneWidget);
    server.overrides[path] = (_) => jsonBody(403, errorBody('FORBIDDEN'));
    await tester.tap(find.text('방문 더 보기'));
    await settle(tester);
    final query = server
        .where('GET', '/api/home/calendar')
        .last
        .queryParameters;
    expect(query['visitLimit'], 21);
    expect(query['visitOffset'], 1);
    expect(find.text('합성 매물1'), findsNothing);
    expect(find.text('권한이 없습니다'), findsOneWidget);
    expect(find.text('다시 시도'), findsNothing);
  });

  testWidgets('조회 중 일정이 바뀌면 재조회로 첫 화면부터 복구한다', (tester) async {
    final server = FakeSairoServer();
    server.overrides[path] = (request) => jsonBody(
      200,
      calendar(request.queryParameters['date'] as String, [1, 2], count: 3),
    );
    await openCalendar(tester, server);
    server.overrides[path] = (request) => jsonBody(
      200,
      calendar(request.queryParameters['date'] as String, [3, 4], count: 3),
    );
    await tester.tap(find.text('방문 더 보기'));
    await settle(tester);
    expect(find.text('합성 매물1'), findsNothing);
    server.overrides[path] = (request) => jsonBody(
      200,
      calendar(request.queryParameters['date'] as String, [3, 4]),
    );
    await tester.tap(find.text('일정 다시 불러오기'));
    await settle(tester);
    expect(find.text('합성 매물4'), findsOneWidget);
    expect(
      server
          .where('GET', '/api/home/calendar')
          .last
          .queryParameters
          .containsKey('visitOffset'),
      isFalse,
    );
  });
}
