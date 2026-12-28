import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sairo_mobile/app/app.dart';
import 'package:sairo_mobile/core/api_client.dart';
import 'package:sairo_mobile/core/api_error.dart';
import 'package:sairo_mobile/features/auth/session_info.dart';
import 'package:sairo_mobile/features/auth/session_scope.dart';
import 'package:sairo_mobile/features/records/record_api.dart';
import 'package:sairo_mobile/features/records/record_screen.dart';

import 'support/fake_server.dart';
import 'support/shell_helpers.dart';

void main() {
  const billing = '/api/subscriptions/current';
  const privacy = '/api/privacy-requests/me';
  const request = '/api/privacy-requests/25';
  const contracts = '/api/contracts/search';
  const contract = '/api/contracts/17';
  const sub = RecordKind.subscription;
  const priv = RecordKind.privacy;
  const deals = RecordKind.contracts;
  const owner = SessionInfo(
    userId: 7,
    officeId: 3,
    displayName: '시험 대표',
    role: OfficeRole.owner,
    accessCondition: AccessCondition.active,
  );
  const agent = SessionInfo(
    userId: 7,
    officeId: 3,
    displayName: '시험 직원',
    role: OfficeRole.agent,
    accessCondition: AccessCondition.paymentOverdue,
  );
  const deputy = SessionInfo(
    userId: 7,
    officeId: 3,
    displayName: '시험 직원',
    role: OfficeRole.deputy,
    accessCondition: AccessCondition.active,
  );
  const unpaid = SessionInfo(
    userId: 7,
    officeId: 3,
    displayName: '시험 대표',
    role: OfficeRole.owner,
    accessCondition: AccessCondition.verifiedUnpaid,
  );
  const pending = SessionInfo(
    userId: 7,
    displayName: '확인 중',
    accessCondition: AccessCondition.preVerification,
  );
  const bill = {
    'officeId': 3,
    'status': 'ACTIVE',
    'plan': 'TEAM',
    'memberCount': 2,
    'nextChargeAt': '2026-12-29T19:02:00Z',
    'nextChargeAmount': 59000,
    'outstandingAmount': 0,
    'paymentMethod': {'cardIssuer': '화면 금지'},
  };
  const breakdown = {
    'supplyAmount': 53636,
    'vatAmount': 5364,
    'totalAmount': 59000,
  };
  const privacyRow = {
    'requestId': 25,
    'requestType': 'CORRECTION',
    'status': 'WAITING_FOR_INFO',
    'identityStatus': 'VERIFIED',
    'receivedAt': '2026-12-26T12:03:00Z',
    'legalDueAt': '2026-12-31T12:03:00Z',
    'supplementRequest': '정정할 항목을 알려 주세요.',
  };
  const contractRow = {
    'officeId': 3,
    'contractId': 17,
    'propertyAddress': '합성 매물',
    'dealType': 'JEONSE',
    'contractStatus': 'SIGNED',
    'leasePeriodStatus': 'IN_PROGRESS',
    'leaseEndDate': '2027-11-11',
    'settlementStatus': 'SCHEDULED',
    'depositAmount': 140000000,
    'openFollowupTaskCount': 1,
    'sellerLandlordParties': [
      {'name': '시험 임대인', 'phone': '화면 금지'},
    ],
    'buyerTenantParties': [
      {'name': '시험 임차인'},
    ],
  };
  late FakeSairoServer server;
  late ApiClient client;
  late RecordRepository repo;

  ResponseBody page(List<Object?> items, {int number = 0, int? total}) =>
      jsonBody(200, {
        'items': items,
        'totalElements': total ?? items.length,
        'page': number,
        'size': 25,
      });
  setUp(() {
    server = FakeSairoServer();
    client = clientFor(server);
    addTearDown(client.dispose);
    repo = RecordRepository(client, owner);
    server.overrides['GET $billing'] = (_) => jsonBody(200, bill);
    server.overrides['GET $privacy'] = (_) => page([privacyRow]);
    server.overrides['GET $request'] = (_) => jsonBody(200, privacyRow);
    server.overrides['POST $contracts'] = (_) => page([contractRow]);
    server.overrides['GET $contract'] = (_) => jsonBody(200, contractRow);
  });

  test('대표·직원 표시와 별도로 업무 권한 및 계정 범위를 확인하고 허용하지 않는 요청은 보내지 않는다', () async {
    expect(sub.allowed(owner), isTrue);
    expect(sub.allowed(unpaid), isTrue);
    expect(sub.allowed(agent), isFalse);
    expect(deals.allowed(unpaid), isFalse);
    expect(deals.allowed(agent), isTrue);
    expect(deals.allowed(deputy), isFalse);
    expect(priv.allowed(deputy), isTrue);
    expect(priv.allowed(pending), isTrue);
    expect(
      priv.allowed(
        const SessionInfo(
          userId: 0,
          displayName: '',
          accessCondition: AccessCondition.active,
          reconsentRequired: true,
        ),
      ),
      isFalse,
    );
    await expectLater(
      repo.detail(priv, agent, 25, CancelToken()),
      throwsA(isA<ApiError>()),
    );
    await expectLater(
      RecordRepository(client, agent).detail(sub, agent, null, CancelToken()),
      throwsA(isA<ApiError>()),
    );
    await expectLater(
      RecordRepository(
        client,
        deputy,
      ).list(kind: deals, active: deputy, page: 0, cancel: CancelToken()),
      throwsA(isA<ApiError>()),
    );
    expect(server.requests, isEmpty);
  });

  test('구독의 실제 원화·한국 시각만 사용하고 공급가액과 부가세는 제공돼야 표시한다', () async {
    final legacy = await repo.detail(sub, owner, null, CancelToken());
    expect(legacy.fields['다음 결제 예정'], '2026년 12월 30일 04:02');
    expect(legacy.fields['다음 결제 금액'], '59,000원');
    expect(legacy.fields.containsKey('공급가액'), isFalse);
    expect(legacy.fields.toString(), isNot(contains('화면 금지')));
    server.overrides['GET $billing'] = (_) =>
        jsonBody(200, {...bill, 'nextChargeBreakdown': breakdown});
    final current = await repo.detail(sub, owner, null, CancelToken());
    expect(current.fields['공급가액'], '53,636원');
    expect(current.fields['부가세'], '5,364원');
    server.overrides['GET $billing'] = (_) => jsonBody(200, {
      ...bill,
      'status': 'PRE_PAYMENT',
      'nextChargeAt': null,
      'nextChargeAmount': null,
    });
    final first = await RecordRepository(
      client,
      unpaid,
    ).detail(sub, unpaid, null, CancelToken());
    expect(first.fields['첫 결제 금액'], '금액 미제공');
    expect(first.fields.containsKey('다음 결제 예정'), isFalse);
  });

  test('읽기 전용 대표에게 미납액과 결제 예정액, 종료 후 반환 기한을 구분한다', () async {
    const restricted = SessionInfo(
      userId: 7,
      officeId: 3,
      displayName: '시험 대표',
      role: OfficeRole.owner,
      accessCondition: AccessCondition.paymentOverdue,
    );
    final readOnly = RecordRepository(client, restricted);
    server.overrides['GET $billing'] = (_) => jsonBody(200, {
      ...bill,
      'status': 'PAST_DUE_RESTRICTED',
      'outstandingAmount': 12345,
    });
    final due = await readOnly.detail(sub, restricted, null, CancelToken());
    expect(due.heading, '미납 제한');
    expect(due.fields['미납액'], '12,345원');
    expect(due.fields['다음 결제 금액'], '59,000원');
    server.overrides['GET $billing'] = (_) => jsonBody(200, {
      ...bill,
      'status': 'ENDED',
      'outstandingAmount': 12345,
      'nextChargeAt': null,
      'nextChargeAmount': null,
      'isInReturnPeriod': true,
      'returnPeriodEndsAt': '2026-12-31T15:00:00Z',
    });
    final ended = await readOnly.detail(sub, restricted, null, CancelToken());
    expect(ended.heading, '종료');
    expect(ended.fields['미납액'], '12,345원');
    expect(ended.fields['다음 결제 금액'], '금액 미제공');
    expect(ended.fields['자료 반환 기간 종료'], '2027년 1월 1일 00:00');
  });
  test('사무소·상세 식별자·금액이 일치하지 않으면 화면 데이터로 반환하지 않는다', () async {
    for (final changes in [
      {'officeId': 4},
      {'officeId': null},
      {
        'nextChargeBreakdown': {...breakdown, 'supplyAmount': 0},
      },
      {'nextChargeAmount': 1, 'nextChargeBreakdown': breakdown},
    ]) {
      server.overrides['GET $billing'] = (_) =>
          jsonBody(200, {...bill, ...changes});
      await expectLater(
        repo.detail(sub, owner, null, CancelToken()),
        throwsA(isA<ApiError>()),
      );
    }
    server.overrides['GET $request'] = (_) =>
        jsonBody(200, {...privacyRow, 'requestId': 90});
    await expectLater(
      repo.detail(priv, owner, 25, CancelToken()),
      throwsA(isA<ApiError>()),
    );
    for (final change in [
      {'officeId': 4},
      {'contractId': 18},
    ]) {
      server.overrides['GET $contract'] = (_) =>
          jsonBody(200, {...contractRow, ...change});
      await expectLater(
        repo.detail(deals, owner, 17, CancelToken()),
        throwsA(isA<ApiError>()),
      );
    }
    server.overrides['POST $contracts'] = (_) => page([
      contractRow,
      {...contractRow, 'contractId': 18, 'officeId': 4},
    ]);
    await expectLater(
      repo.list(kind: deals, active: owner, page: 0, cancel: CancelToken()),
      throwsA(isA<ApiError>()),
    );
  });

  test('계약 당사자 조건과 쪽 번호는 XSRF를 붙인 조회 본문에만 보낸다', () async {
    server.overrides['POST $contracts'] = (r) {
      expect(r.uri.query, isEmpty);
      expect(r.data, {
        'criteria': {'partyName': '시험'},
        'page': 1,
        'size': 25,
      });
      expect(r.headers['X-XSRF-TOKEN'], server.xsrf);
      expect(r.headers['Idempotency-Key'], isNull);
      return page([contractRow], number: 1, total: 26);
    };
    final result = await RecordRepository(client, agent).list(
      kind: deals,
      active: agent,
      page: 1,
      search: ContractSearch.party,
      keyword: ' 시험 ',
      cancel: CancelToken(),
    );
    expect(result.hasNext, isFalse);
    expect(result.items.single.title, '합성 매물');
    final data = await repo.detail(deals, owner, 17, CancelToken());
    expect(data.fields['임대인'], '시험 임대인');
    expect(data.fields['보증금'], '140,000,000원');
    expect(data.fields.toString(), isNot(contains('화면 금지')));
  });

  test('개인정보 내역은 본인 경로만 사용하고 잘못된 페이지와 중복 항목을 거절한다', () async {
    server.overrides['GET $privacy'] = (r) {
      expect(r.queryParameters, {'page': 0, 'size': 25});
      return page(
        List.generate(25, (i) => {...privacyRow, 'requestId': i + 1}),
        total: 26,
      );
    };
    final first = await repo.list(
      kind: priv,
      active: owner,
      page: 0,
      cancel: CancelToken(),
    );
    expect(first.nextToken, '1');
    for (final result in [
      page([], total: 1),
      page([privacyRow, privacyRow]),
      page([], number: 1),
    ]) {
      server.overrides['GET $privacy'] = (_) => result;
      await expectLater(
        repo.list(kind: priv, active: owner, page: 0, cancel: CancelToken()),
        throwsA(isA<ApiError>()),
      );
    }
  });

  Future<void> tap(WidgetTester tester, String label) async {
    final button = find.text(label);
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
  }

  Future<void> more(WidgetTester tester) async {
    tester.view.physicalSize = const Size(720, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(SairoApp(client: client));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('login-email')),
      'synthetic@example.com',
    );
    await tester.enterText(
      find.byKey(const Key('login-password')),
      server.password,
    );
    await tester.tap(find.byKey(const Key('login-submit')));
    await tester.pumpAndSettle();
    await openTab(tester, '더보기');
    await tester.pumpAndSettle();
  }

  testWidgets('더보기에서 선택하기 전에는 조회하지 않고 대표만 구독 상태를 조회한다', (tester) async {
    await more(tester);
    expect(server.where('GET', billing), isEmpty);
    expect(server.where('GET', privacy), isEmpty);
    expect(server.where('POST', contracts), isEmpty);
    await tap(tester, '구독 상태 보기');
    expect(find.text('59,000원'), findsOneWidget);
    expect(find.text('화면 금지'), findsNothing);
    expect(server.where('GET', billing), hasLength(1));
  });
  testWidgets('보조원에게는 계약과 구독이 보이지 않으며 본인 개인정보 요청의 보완 내용을 확인한다', (tester) async {
    server.context.addAll({'role': 'DEPUTY', 'roleGroup': 'STAFF'});
    await more(tester);
    expect(find.text('구독 상태 보기'), findsNothing);
    expect(find.text('계약 관리'), findsNothing);
    expect(find.textContaining('보조원'), findsNothing);
    await tap(tester, '내 개인정보 요청');
    await tap(tester, '정정 요청 · 보완 대기');
    expect(find.text('정정할 항목을 알려 주세요.'), findsOneWidget);
    expect(server.where('GET', request), hasLength(1));
  });

  testWidgets('계약 검색어 변경 직후 기존 결과를 지우고 늦게 온 응답과 검색 조건을 섞지 않는다', (tester) async {
    final lateResponse = Completer<ResponseBody>();
    server.overrides['POST $contracts'] = (r) {
      final criteria = (r.data as Map)['criteria'] as Map;
      if (criteria['propertyAddress'] == '옛 주소') {
        return lateResponse.future;
      }
      return page([contractRow]);
    };
    await more(tester);
    await tap(tester, '계약 관리');
    await tester.enterText(find.byKey(const Key('search-field')), '옛 주소');
    await tester.pump();
    expect(find.text('합성 매물'), findsNothing);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    await tester.tap(find.text('계약 당사자'));
    await tester.pumpAndSettle();
    lateResponse.complete(
      page([
        {...contractRow, 'propertyAddress': '지연 응답'},
      ]),
    );
    await tester.pumpAndSettle();
    expect(find.text('지연 응답'), findsNothing);
    await tap(tester, '합성 매물');
    expect(find.text('시험 임차인'), findsOneWidget);
    expect(find.text('화면 금지'), findsNothing);
  });
  testWidgets('기존 행이 보이는 새로고침 도중에는 상세를 열지 않고 403이면 명단을 지운다', (tester) async {
    await more(tester);
    await tap(tester, '계약 관리');
    final gate = Completer<ResponseBody>();
    server.overrides['POST $contracts'] = (_) => gate.future;
    final indicator = tester.widget<RefreshIndicator>(
      find.descendant(
        of: find.byType(RecordScreen),
        matching: find.byType(RefreshIndicator),
      ),
    );
    final pending = indicator.onRefresh();
    await tester.pump();
    await tester.tap(find.text('합성 매물'));
    await tester.pump();
    expect(server.where('GET', contract), isEmpty);
    gate.complete(jsonBody(403, errorBody('FORBIDDEN')));
    await tester.pumpAndSettle();
    await pending;
    expect(find.text('합성 매물'), findsNothing);
    expect(find.text('권한이 없습니다'), findsOneWidget);
  });
  testWidgets('계약 상세가 403이면 이전 계약 목록도 지운다', (tester) async {
    server.overrides['GET $contract'] = (_) =>
        jsonBody(403, errorBody('FORBIDDEN'));
    await more(tester);
    await tap(tester, '계약 관리');
    await tap(tester, '합성 매물');
    expect(find.text('권한이 없습니다'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('합성 매물'), findsNothing);
    expect(find.text('권한이 없습니다'), findsOneWidget);
  });

  testWidgets('사무소나 역할이 바뀌면 열린 상세를 지우고 권한이 돌아와도 옛 응답을 노출하지 않는다', (
    tester,
  ) async {
    final current = ValueNotifier(owner);
    addTearDown(current.dispose);
    await tester.pumpWidget(
      SessionScope(
        session: current,
        child: MaterialApp(
          home: RecordScreen(kind: sub, repository: repo),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('59,000원'), findsOneWidget);
    current.value = agent;
    await tester.pumpAndSettle();
    expect(find.text('59,000원'), findsNothing);
    current.value = owner;
    await tester.pumpAndSettle();
    expect(find.text('59,000원'), findsNothing);
    expect(server.where('GET', billing), hasLength(1));
  });
}
