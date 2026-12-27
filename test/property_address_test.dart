import 'dart:async';

import 'package:dio/dio.dart' show ResponseBody;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sairo_mobile/features/properties/property_address_suggestions.dart';
import 'package:sairo_mobile/features/properties/property_api.dart';

import 'support/fake_server.dart';

void main() {
  late FakeSairoServer server;
  late TextEditingController address;
  late PropertyRepository repository;
  const path = 'POST /api/addresses/search';
  var selected = 0;
  setUp(() {
    server = FakeSairoServer();
    repository = PropertyRepository(clientFor(server));
    address = TextEditingController(text: '기존 주소');
    selected = 0;
  });

  ResponseBody matches(String value) => jsonBody(200, {
    'available': true,
    'items': [
      {'roadAddress': value, 'jibunAddress': '합성 지번'},
    ],
  });

  Future<void> show(WidgetTester tester, {bool locked = false}) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PropertyAddressSuggestions(
            controller: address,
            repository: repository,
            locked: locked,
            onSelected: () => selected++,
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Future<void> debounce(WidgetTester tester) async {
    await tester.pump(const Duration(milliseconds: 410));
    await tester.pumpAndSettle();
  }

  testWidgets('기존 값·숫자·한글 조합은 전송하지 않고 확정한 주소만 본문으로 보낸다', (tester) async {
    server.overrides[path] = (_) => matches('테스트로 1');
    await show(tester);
    await debounce(tester);
    address.text = '12345';
    await debounce(tester);
    address.value = const TextEditingValue(
      text: '테스트',
      composing: TextSelection(baseOffset: 2, extentOffset: 3),
    );
    await debounce(tester);
    expect(server.where('POST', '/api/addresses/search'), isEmpty);
    address.value = const TextEditingValue(text: '테스트');
    await tester.pump(const Duration(milliseconds: 399));
    expect(server.where('POST', '/api/addresses/search'), isEmpty);
    await tester.pump(const Duration(milliseconds: 10));
    await tester.pumpAndSettle();
    final call = server.where('POST', '/api/addresses/search').single;
    expect(call.queryParameters, isEmpty);
    expect(call.data, {'query': '테스트'});
    expect(address.text, '테스트');
    expect(find.text('지번 합성 지번'), findsOneWidget);
    await tester.tap(find.text('테스트로 1'));
    await debounce(tester);
    expect(address.text, '테스트로 1');
    expect(selected, 1);
    expect(find.text('테스트로 1'), findsNothing);
    expect(server.where('POST', '/api/addresses/search'), hasLength(1));
  });

  testWidgets('늦은 이전 응답을 배제하고 저장 중 후보를 숨긴다', (tester) async {
    final first = Completer<ResponseBody>();
    server.overrides[path] = (_) => first.future;
    await show(tester);
    address.text = '이전 주소';
    await debounce(tester);
    server.overrides[path] = (_) => matches('최신 후보');
    address.text = '새 주소';
    await debounce(tester);
    first.complete(matches('예전 후보'));
    await tester.pumpAndSettle();
    expect(find.text('최신 후보'), findsOneWidget);
    expect(find.text('예전 후보'), findsNothing);
    await show(tester, locked: true);
    expect(find.text('최신 후보'), findsNothing);
    expect(address.text, '새 주소');
    expect(selected, 0);
  });

  testWidgets('검색 장애 시 직접 입력값을 지키고 재조회와 빈 결과를 구분한다', (tester) async {
    server.overrides[path] = (_) =>
        jsonBody(503, errorBody('SERVICE_UNAVAILABLE'));
    await show(tester);
    address.text = '직접 주소';
    await debounce(tester);
    expect(address.text, '직접 주소');
    expect(find.textContaining('직접 입력해 주세요'), findsOneWidget);
    server.overrides[path] = (_) =>
        jsonBody(200, {'available': true, 'items': []});
    await tester.tap(find.text('주소 검색 다시 시도'));
    await tester.pumpAndSettle();
    expect(find.textContaining('주소 후보가 없습니다'), findsOneWidget);
    expect(address.text, '직접 주소');
  });

  testWidgets('요청 제한 중에는 새 글자와 재시도 동작이 추가 요청을 만들지 않는다', (tester) async {
    server.overrides[path] = (_) => jsonBody(
      429,
      errorBody('RATE_LIMITED', extra: {'retryAfterSeconds': 20}),
    );
    await show(tester);
    address.text = '도로명';
    await debounce(tester);
    address.text = '도로명 123';
    await debounce(tester);
    await tester.tap(find.text('주소 검색 다시 시도'));
    await tester.pumpAndSettle();
    expect(server.where('POST', '/api/addresses/search'), hasLength(1));
    expect(address.text, '도로명 123');
  });
}
