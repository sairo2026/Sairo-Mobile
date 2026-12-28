import 'dart:async';

import 'package:dio/dio.dart';
import 'package:sairo_mobile/core/api_error.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sairo_mobile/features/auth/session_info.dart';
import 'package:sairo_mobile/features/auth/session_scope.dart';
import 'package:sairo_mobile/features/customers/customer_api.dart';
import 'package:sairo_mobile/features/customers/customer_list_screen.dart';
import 'package:sairo_mobile/features/properties/property_api.dart';
import 'package:sairo_mobile/features/properties/property_list_screen.dart';

import 'support/fake_server.dart';
import 'support/fixtures.dart';

void main() {
  late FakeSairoServer server;
  late CustomerRepository customers;
  late PropertyRepository properties;
  late ValueNotifier<SessionInfo> session;
  const cp = '/api/customers/slice', pp = '/api/properties/slice';
  final input = find.byKey(const Key('search-field'));
  SessionInfo access({int office = 3, OfficeRole role = OfficeRole.owner}) =>
      SessionInfo(
        userId: 7,
        displayName: '합성',
        officeId: office,
        role: role,
        accessCondition: AccessCondition.active,
      );
  setUp(() {
    server = FakeSairoServer();
    final client = clientFor(server);
    addTearDown(client.dispose);
    customers = CustomerRepository(client);
    properties = PropertyRepository(client);
    session = ValueNotifier(access());
    addTearDown(session.dispose);
  });
  Future<void> open(WidgetTester tester, {bool property = false}) async {
    await tester.pumpWidget(
      SessionScope(
        session: session,
        child: MaterialApp(
          home: property
              ? PropertyListScreen(repository: properties, customers: customers)
              : CustomerListScreen(repository: customers),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('조합 중 이전 응답과 결과를 버리고 원래 검색어로 되돌아가도 조회한다', (tester) async {
    final slow = Completer<ResponseBody>();
    server.overrides['POST $cp'] = (request) {
      if ((request.data as Map)['criteria']['keyword'] == '가') {
        return slow.future;
      }
      return jsonBody(200, sliceBody([customerItem(name: '처음 결과')]));
    };
    await open(tester);
    await tester.enterText(input, '가');
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('처음 결과'), findsNothing);
    await tester.pump(const Duration(milliseconds: 350));
    for (var i = 0; i < 10 && server.where('POST', cp).length < 2; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    final previous = server.where('POST', cp).last;
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: '간',
        selection: TextSelection.collapsed(offset: 1),
        composing: TextRange(start: 0, end: 1),
      ),
    );
    await tester.pump();
    expect(previous.cancelToken?.isCancelled, isTrue);
    slow.complete(jsonBody(200, sliceBody([customerItem(name: '이전 결과')])));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('이전 결과'), findsNothing);
    expect(server.where('POST', cp), hasLength(2));
    server.overrides['POST $cp'] = (_) =>
        jsonBody(200, sliceBody([customerItem(name: '새 결과')]));
    await tester.enterText(input, '가');
    await tester.pump(const Duration(milliseconds: 450));
    await tester.pumpAndSettle();
    expect(find.text('새 결과'), findsOneWidget);
    expect(server.where('POST', cp), hasLength(3));
  });
  testWidgets('첫 쪽에 섞인 다른 사무소와 사무소 번호 누락은 목록 전체를 차단한다', (tester) async {
    server.overrides['POST $cp'] = (_) => jsonBody(
      200,
      sliceBody([
        customerItem(name: '정상 행'),
        {...customerItem(name: '혼입 행'), 'officeId': 99, 'customerId': 88},
      ]),
    );
    await open(tester);
    expect(find.text('권한이 없습니다'), findsOneWidget);
    expect(find.text('정상 행'), findsNothing);
    expect(find.text('혼입 행'), findsNothing);
    server.overrides['POST $pp'] = (_) => jsonBody(
      200,
      sliceBody([
        {...propertyItem(), 'officeId': null},
      ]),
    );
    await open(tester, property: true);
    expect(find.text('권한이 없습니다'), findsOneWidget);
    expect(find.text('역삼 센터빌 301호'), findsNothing);
  });
  testWidgets('권한 축소 시 검색 입력과 목록을 폐기하고 다른 사무소의 새 데이터만 연다', (tester) async {
    server.overrides['POST $cp'] = (_) =>
        jsonBody(200, sliceBody([customerItem(name: '앞선 고객')]));
    await open(tester);
    await tester.enterText(input, '앞선');
    await tester.pump(const Duration(milliseconds: 450));
    await tester.pumpAndSettle();
    session.value = access(role: OfficeRole.deputy);
    await tester.pumpAndSettle();
    expect(input, findsNothing);
    expect(find.text('앞선 고객'), findsNothing);
    expect(server.where('POST', cp), hasLength(2));
    server.overrides['POST $cp'] = (_) => jsonBody(
      200,
      sliceBody([
        {...customerItem(name: '새 사무소 고객'), 'officeId': 8},
      ]),
    );
    session.value = access(office: 8);
    await tester.pumpAndSettle();
    expect(find.text('새 사무소 고객'), findsOneWidget);
    expect((server.where('POST', cp).last.data as Map)['criteria'], isEmpty);
  });
  testWidgets('입력 대기 중 매물 범위 변경 시 이전 검색어로 요청하지 않는다', (tester) async {
    server.overrides['POST $pp'] = (_) =>
        jsonBody(200, sliceBody([propertyItem()]));
    await open(tester, property: true);
    await tester.enterText(input, '합성빌딩');
    await tester.pump();
    await tester.tap(find.text('거래 가능'));
    await tester.pump(const Duration(milliseconds: 450));
    await tester.pumpAndSettle();
    expect(server.where('POST', pp), hasLength(2));
    final filtered = server.where('POST', pp).last;
    expect((filtered.data as Map)['criteria'], {
      'keyword': '합성빌딩',
      'searchScope': 'AVAILABLE',
    });
    expect(filtered.queryParameters, isEmpty);
    await tester.tap(find.text('임시저장만'));
    await tester.pumpAndSettle();
    expect((server.where('POST', pp).last.data as Map)['criteria'], {
      'keyword': '합성빌딩',
      'registrationStage': 'DRAFT',
    });
  });
  test('이어 읽기에도 범위와 사무소 확인을 유지한다', () async {
    server.overrides['POST $pp'] = (_) => jsonBody(
      200,
      sliceBody([
        {...propertyItem(), 'officeId': 11},
      ]),
    );
    await expectLater(
      properties.list(
        keyword: '합성',
        cursor: 'next',
        cancel: CancelToken(),
        officeId: 3,
        scope: PropertySearchScope.available,
      ),
      throwsA(isA<ApiError>().having((e) => e.statusCode, 'status', 403)),
    );
    final req = server.where('POST', pp).single;
    expect(req.data, {
      'criteria': {'keyword': '합성', 'searchScope': 'AVAILABLE'},
      'size': 25,
      'cursor': 'next',
    });
    expect(req.headers['X-XSRF-TOKEN'], server.xsrf);
  });

  testWidgets('한글 조합 중 검색 아이콘을 눌러도 확정된 입력만 한 번 전송한다', (tester) async {
    server.overrides['POST $cp'] = (_) =>
        jsonBody(200, sliceBody([customerItem(name: '이전 행')]));
    await open(tester);
    await tester.tap(input);
    await tester.pump();
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'ㅎ',
        selection: TextSelection.collapsed(offset: 1),
        composing: TextRange(start: 0, end: 1),
      ),
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('search-submit')));
    await tester.pump(const Duration(milliseconds: 500));
    expect(server.where('POST', cp), hasLength(1));
    expect(find.text('이전 행'), findsNothing);
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: '한',
        selection: TextSelection.collapsed(offset: 1),
      ),
    );
    await tester.pump(const Duration(milliseconds: 450));
    await tester.pumpAndSettle();
    final calls = server.where('POST', cp);
    expect(calls, hasLength(2));
    expect((calls.last.data as Map)['criteria'], {'keyword': '한'});
  });

  testWidgets('상세 열람 중 권한이 줄어들면 돌아올 때 목록을 요청하지 않는다', (tester) async {
    server.overrides['POST $cp'] = (_) =>
        jsonBody(200, sliceBody([customerItem(name: '첫 고객')]));
    server.overrides['GET /api/customers/7'] = (_) =>
        jsonBody(200, customerDetail());
    await open(tester);
    await tester.tap(find.text('첫 고객'));
    await tester.pumpAndSettle();
    expect(server.where('GET', '/api/customers/7'), hasLength(1));
    session.value = access(role: OfficeRole.deputy);
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(server.where('POST', cp), hasLength(1));
    expect(find.text('첫 고객'), findsNothing);
    expect(find.text('권한이 없습니다'), findsOneWidget);
  });
}
