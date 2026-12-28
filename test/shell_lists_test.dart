import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sairo_mobile/app/app.dart';
import 'package:sairo_mobile/app/theme.dart';
import 'package:sairo_mobile/core/api_client.dart';
import 'package:sairo_mobile/core/api_error.dart';
import 'package:sairo_mobile/core/error_messages.dart';
import 'package:sairo_mobile/features/auth/auth_controller.dart';
import 'package:sairo_mobile/features/auth/auth_repository.dart';
import 'package:sairo_mobile/features/auth/login_screen.dart';
import 'package:sairo_mobile/features/auth/session_info.dart';
import 'package:sairo_mobile/features/customers/customer_api.dart';
import 'package:sairo_mobile/features/customers/customer_list_screen.dart';
import 'package:sairo_mobile/features/shell/app_shell.dart';

import 'support/fake_server.dart';
import 'support/fixtures.dart';
import 'support/shell_helpers.dart';

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
}

Future<void> signIn(WidgetTester tester) async {
  await tester.enterText(find.byKey(const Key('login-email')), 'hana@example.com');
  await tester.enterText(find.byKey(const Key('login-password')), 'correct-pw');
  await tester.tap(find.byKey(const Key('login-submit')));
  await settle(tester);
}

Map<String, Object?> staffContext(String role, {String condition = 'ACTIVE', Map<String, Object?> more = const {}}) => {
      'reconsentRequired': false, 'accessCondition': condition,
      'officeId': 3,
      'officeName': '가나다 공인중개사사무소',
      'role': role,
      'roleGroup': role == 'OWNER' ? 'OWNER' : 'STAFF',
      ...more,
    };

Map<String, Object?> customer(int id, {String? name, String? phone = '010-1234-5678'}) => {
      ...customerItem(name: name ?? '고객$id', phone: phone),
      'customerId': id,
    };

Map<String, Object?> propertyRow(int id, {String? name}) => {
      ...propertyItem(),
      'propertyId': id,
      'name': name ?? '매물$id',
    };

Widget screen(Widget home) => MaterialApp(theme: buildSairoTheme(), home: home);

void main() {
  late FakeSairoServer server;
  late ApiClient client;

  setUp(() {
    server = FakeSairoServer();
    client = clientFor(server);
  });

  Future<void> openApp(WidgetTester tester) async {
    await tester.pumpWidget(SairoApp(client: client));
    await settle(tester);
    await signIn(tester);
  }

  Finder navLabel(String label) => find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text(label),
      );

  group('고객 등록과 기본정보 수정', () {
    Future<void> start(WidgetTester tester) async {
      server.overrides['POST /api/customers/slice'] =
          (_) => jsonBody(200, sliceBody([customer(7, name: '테스트 고객')]));
      server.overrides['GET /api/memberships/me'] = (_) => jsonBody(200, {
        'membershipId': 8, 'officeId': 3, 'role': 'OWNER', 'status': 'APPROVED',
      });
      server.overrides['GET /api/customers/7'] = (_) => jsonBody(200, {
        ...customerDetail(), 'officeId': 3, 'version': 5,
      });
      await openApp(tester);
      await openTab(tester, '고객');
    }

    Future<void> press(WidgetTester tester, Finder target) async {
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    final save = find.byKey(const Key('customer-save'));

    testWidgets('중복 후보를 확인한 뒤 등록하고 결과 유실 시 같은 키·본문으로만 재시도한다', (tester) async {
      server.overrides['POST /api/customers/duplicate-candidates'] =
          (_) => jsonBody(200, {'items': [customer(12, name: '테스트 고객')]});
      server.overrides['POST /api/customers'] =
          (_) => jsonBody(503, errorBody('SERVICE_UNAVAILABLE'));
      await start(tester);
      await press(tester, find.text('고객 등록'));
      for (final field in {
        'name': '테스트 고객', 'phone': '010-1234-5678', 'dataSource': '전화', 'dataPurpose': '매물 상담',
        'retentionUntil': '2099-12-31',
      }.entries) {
        final input = find.byKey(Key('customer-${field.key}'));
        await tester.ensureVisible(input);
        await tester.enterText(input, field.value);
        await settle(tester);
      }
      await press(tester, find.text('동의'));
      await press(tester, save);
      expect(find.textContaining('같은 고객이 있습니다'), findsOneWidget);
      expect(server.where('POST', '/api/customers/duplicate-candidates').single.data,
          {'name': '테스트 고객', 'phone': '010-1234-5678'});
      expect(server.where('POST', '/api/customers'), isEmpty);
      await press(tester, save);
      expect(find.text('같은 등록 요청으로 확인'), findsOneWidget);
      server.overrides['POST /api/customers'] =
          (_) => jsonBody(201, {'customerId': 7, 'officeId': 3, 'processingBasis': 'CONSENT'});
      await press(tester, save);
      final calls = server.where('POST', '/api/customers').toList();
      expect(calls, hasLength(2));
      expect(calls.first.headers['Idempotency-Key'], isNotEmpty);
      expect(calls.last.headers['Idempotency-Key'], calls.first.headers['Idempotency-Key']);
      expect(calls.last.data, calls.first.data);
      expect(calls.first.data['managingMembershipId'], 8);
      expect(find.text('고객 상세'), findsOneWidget);
    });

    testWidgets('연락처 없이 등록하면 중복 조회를 보내지 않는다', (tester) async {
      server.overrides['POST /api/customers'] =
          (_) => jsonBody(201, {'customerId': 7, 'officeId': 3, 'processingBasis': 'CONSENT'});
      await start(tester);
      await press(tester, find.text('고객 등록'));
      for (final field in {
        'name': '이름만 등록', 'dataSource': '방문', 'dataPurpose': '매물 상담',
        'retentionUntil': '2099-12-31',
      }.entries) {
        final input = find.byKey(Key('customer-${field.key}'));
        await tester.ensureVisible(input);
        await tester.enterText(input, field.value);
        await settle(tester);
      }
      await press(tester, find.text('동의'));
      await press(tester, save);
      expect(server.where('POST', '/api/customers/duplicate-candidates'), isEmpty);
      expect(server.where('POST', '/api/customers').single.data.containsKey('phone'), false);
      expect(find.text('고객 상세'), findsOneWidget);
    });

    testWidgets('연락처를 지울 때는 중복 조회 없이 null을 보낸다', (tester) async {
      await start(tester);
      server.overrides['GET /api/customers/7'] = (_) => jsonBody(200, {
        ...customerDetail(), 'officeId': 3, 'version': 5, 'phone': '010-1234-5678',
      });
      server.overrides['PATCH /api/customers/7'] = (_) => jsonBody(200, {
        ...customerDetail(), 'officeId': 3, 'version': 6,
      });
      await press(tester, find.text('테스트 고객'));
      await press(tester, find.text('수정'));
      await tester.enterText(find.byKey(const Key('customer-phone')), '');
      await press(tester, save);
      expect(server.where('POST', '/api/customers/duplicate-candidates'), isEmpty);
      expect(server.where('PATCH', '/api/customers/7').single.data, {'phone': null});
    });

    testWidgets('수정 응답 유실 시 서버가 정규화한 두 연락처를 조회하고 다시 쓰지 않는다', (tester) async {
      await start(tester);
      server.overrides['POST /api/customers/duplicate-candidates'] =
          (_) => jsonBody(200, {'items': <Object?>[]});
      server.overrides['PATCH /api/customers/7'] =
          (_) => jsonBody(503, errorBody('SERVICE_UNAVAILABLE'));
      await press(tester, find.text('테스트 고객'));
      await press(tester, find.text('수정'));
      final phone = find.byKey(const Key('customer-phone'));
      expect(tester.widget<TextField>(phone).enableIMEPersonalizedLearning, false);
      await tester.enterText(phone, '01012345678');
      await tester.enterText(find.byKey(const Key('customer-secondaryPhone')), '0111234567');
      await press(tester, save);
      expect(find.text('저장 결과 조회'), findsOneWidget);
      server.overrides['GET /api/customers/7'] = (_) => jsonBody(200, {
        ...customerDetail(), 'officeId': 3, 'version': 6,
        'phone': '010-1234-5678', 'secondaryPhone': '011-123-4567',
      });
      await press(tester, save);
      expect(server.where('PATCH', '/api/customers/7'), hasLength(1));
      expect(find.text('고객 상세'), findsOneWidget);
      expect(find.text('011-123-4567'), findsOneWidget);
    });

    testWidgets('수정할 때 바뀐 값만 보내고 버전 충돌 시 입력 내용을 남긴다', (tester) async {
      server.overrides['PATCH /api/customers/7'] =
          (_) => jsonBody(409, errorBody('VERSION_CONFLICT'));
      await start(tester);
      await press(tester, find.text('테스트 고객'));
      await press(tester, find.text('수정'));
      await tester.enterText(find.byKey(const Key('customer-memo')), '연락 희망');
      await press(tester, save);
      final call = server.where('PATCH', '/api/customers/7').single;
      expect(call.headers['If-Match'], '5');
      expect(call.data, {'memo': '연락 희망'});
      expect(find.textContaining('다른 수정이 있습니다'), findsOneWidget);
      expect(find.text('연락 희망'), findsOneWidget);
      expect(tester.widget<FilledButton>(save).onPressed, isNull);
    });

    testWidgets('읽기 전용 사무소는 고객 등록과 수정 버튼을 볼 수 없다', (tester) async {
      server.context = staffContext('OWNER', condition: 'PAYMENT_OVERDUE');
      await start(tester);
      expect(find.text('고객 등록'), findsNothing);
      await press(tester, find.text('테스트 고객'));
      expect(find.text('수정'), findsNothing);
      expect(server.where('PATCH', '/api/customers/7'), isEmpty);
    });
  });

  group('기존 이용자 변경 고지', () {
    const status = 'GET /api/legal-notices/status';
    const catalog = 'GET /api/legal-notices/catalog';
    const submit = '/api/legal-notices/confirmations';
    const item = {
      'routeCode': 'EXISTING_USER_NOTICE',
      'itemCode': 'LN_ROLE_CHANGE_NOTICE',
      'version': '2026-12-24.v1',
      'contentHash': '7016cb9c66a3c4f24daec4fa2d3ad2c01e49d4b745e1038e59c25263205d98e6',
      'title': '계정 역할 변경 안내',
      'body': '사이로의 계정 역할이 대표와 직원 두 가지로 단순해졌습니다. 기존에 입력된 자격·고용 관련 기록은 삭제되지 않으며 대표만 볼 수 있습니다. 사이로의 계정 역할은 소프트웨어 이용 권한이며 법적 자격이나 중개행위 권한과 별개입니다.',
      'confirmText': '확인',
      'confirmationMethod': 'BUTTON',
    };

    setUp(() {
      server.context['legalNoticePending'] = true;
      server.overrides[status] = (_) => jsonBody(200, {'legalNoticePending': true});
      server.overrides[catalog] = (_) => jsonBody(200, {'items': [item]});
    });

    testWidgets('현행 문구를 본 뒤 명시적으로 한 번만 확인하고 서버 응답을 검증한다', (tester) async {
      server.overrides['POST $submit'] = (_) => jsonBody(200, {
        ...item, 'confirmedAt': '2026-12-27T03:00:00Z', 'alreadyConfirmed': false,
      });
      await openApp(tester);
      expect(find.text(item['body']!), findsOneWidget);
      expect(server.where('POST', submit), isEmpty);
      server.context['legalNoticePending'] = false;
      await tester.tap(find.text('확인'));
      await settle(tester);
      final request = server.where('POST', submit).single;
      expect(request.headers['X-XSRF-TOKEN'], server.xsrf);
      expect(request.data, {
        for (final key in ['routeCode', 'itemCode', 'version', 'contentHash']) key: item[key],
      });
      expect(navLabel('홈'), findsOneWidget);
      await openTab(tester, '더보기');
      expect(find.text('직원 참여 관리'), findsOneWidget);
    });

    testWidgets('문구가 다를 때는 서버에 확인을 보내지 않는다', (tester) async {
      server.overrides[catalog] = (_) => jsonBody(200, {
        'items': [{...item, 'body': '변경된 본문'}],
      });
      await openApp(tester);
      expect(find.text('확인'), findsNothing);
      expect(find.text('변경된 본문'), findsNothing);
      await tester.tap(find.text('나중에 다시 확인'));
      await settle(tester);
      await openTab(tester, '더보기');
      expect(find.text('직원 참여 관리'), findsNothing);
      expect(server.where('POST', submit), isEmpty);
      expect(navLabel('홈'), findsOneWidget);
    });

    testWidgets('저장 응답 유실 뒤 다시 시도하면 상태만 조회하고 중복 기록하지 않는다', (tester) async {
      server.overrides['POST $submit'] = (_) => jsonBody(503, errorBody('SERVICE_UNAVAILABLE'));
      await openApp(tester);
      await tester.tap(find.text('확인'));
      await settle(tester);
      expect(find.textContaining('저장됐는지 알 수 없습니다'), findsOneWidget);
      server.overrides[status] = (_) => jsonBody(200, {'legalNoticePending': false});
      await tester.tap(find.text('다시 시도'));
      await settle(tester);
      expect(server.where('POST', submit), hasLength(1));
      expect(navLabel('홈'), findsOneWidget);
    });
  });

  group('방문 조율', () {
    const path = '/api/visit-coordinations';
    final visit = {
      'coordinationId': 1,
      'officeId': 3,
      'customerName': '테스트 고객',
      'managerName': '테스트 담당',
      'periodStartDate': '2026-12-27',
      'periodEndDate': '2026-12-29',
      'candidatePropertyCount': 1,
      'candidateProperties': [{
        'candidatePropertyId': 11,
        'propertyName': '테스트빌 302호',
        'visitDurationMinutes': 20,
        'listingClosed': false,
        'applicableSlots': <Object?>[],
      }],
      'status': 'RESCHEDULE_REQUIRED',
    };
    Map<String, Object?> page(List<Object?> items) => {
      'items': items, 'size': 25, 'page': 0, 'totalElements': items.length,
    };

    testWidgets('중개보조원이 조율 상태별 목록에서 상세와 한국 시각을 확인한다', (tester) async {
      server.context = staffContext('DEPUTY');
      server.overrides['GET $path'] = (request) =>
          jsonBody(200, page(request.uri.queryParametersAll['status']!.contains('RESCHEDULE_REQUIRED')
              ? [visit] : []));
      server.overrides['GET $path/1'] = (_) => jsonBody(200, {
        ...visit, 'scheduleItems': [
          {'candidatePropertyId': 11, 'result': 'CANCELLED', 'state': 'VALID',
           'scheduledStartAt': '2026-12-27T01:00:00Z', 'scheduledEndAt': '2026-12-27T01:30:00Z'},
        ],
        'customerTimeSlots': [
          {'startsAt': '2026-12-27T01:00:00Z', 'endsAt': '2026-12-27T02:00:00Z'},
        ],
      });
      await openApp(tester);
      await openTab(tester, '방문 조율');
      expect(find.text('재조율 필요'), findsOneWidget);
      await tester.tap(find.text('테스트빌 302호'));
      await settle(tester);
      expect(find.text('방문 조율 상세'), findsOneWidget);
      expect(find.text('2026년 12월 27일 10:00 ~ 2026년 12월 27일 11:00'), findsOneWidget);
      expect(find.textContaining('취소된 일정'), findsOneWidget);
      expect(find.text('신청 가능 시간'), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text('확정'));
      await settle(tester);
      expect(find.text('테스트빌 302호'), findsNothing);
      expect(find.text('이 상태에 해당하는 방문 조율이 없습니다.'), findsOneWidget);
      expect(server.where('GET', path).last.uri.queryParametersAll['status'], ['CONFIRMED']);
    });

    testWidgets('다른 사무소의 행과 상세의 권한 거절 응답은 표시하지 않는다', (tester) async {
      server.overrides['GET $path'] = (_) => jsonBody(200, page([{...visit, 'officeId': 99}]));
      await openApp(tester);
      await openTab(tester, '방문 조율');
      expect(find.text('테스트빌 302호'), findsNothing);
      server.overrides['GET $path'] = (_) => jsonBody(200, page([visit]));
      server.overrides['GET $path/1'] = (_) => jsonBody(403, errorBody('FORBIDDEN'));
      await tester.tap(find.text('다시 시도'));
      await settle(tester);
      await tester.tap(find.text('테스트빌 302호'));
      await settle(tester);
      expect(find.text('권한이 없습니다'), findsOneWidget);
      expect(find.text(serverMessageSentinel), findsNothing);
      expect(find.text('다시 시도'), findsNothing);
    });
  });

  testWidgets('재동의 판정 누락 또는 잘못된 계정 번호는 업무 요청 전에 차단한다', (tester) async {
    for (final missing in [true, false]) {
      server = FakeSairoServer();
      client = clientFor(server);
      if (missing) {
        server.context.remove('reconsentRequired');
      } else {
        server.userId = 0;
      }
      await openApp(tester);
      expect(find.text('다시 시도'), findsOneWidget);
      expect(server.where('GET', '/api/home'), isEmpty);
      expect(find.byType(NavigationBar), findsNothing);
      await tester.pumpWidget(const SizedBox());
    }
  });

  group('하단 탭 셸', () {
    testWidgets('대표는 방문 조율을 포함한 다섯 탭을 보고 선택 전에는 조율 요청이 없다', (tester) async {
      await openApp(tester);
      expect(navLabel('홈'), findsOneWidget);
      expect(navLabel('매물'), findsOneWidget);
      expect(navLabel('고객'), findsOneWidget);
      expect(navLabel('더보기'), findsOneWidget);
      expect(navLabel('방문 조율'), findsOneWidget);
      expect(server.where('GET', '/api/visit-coordinations'), isEmpty);
      expect(find.textContaining('준비 중'), findsNothing);
    });

    testWidgets('소속공인중개사도 매물·고객 탭을 본다', (tester) async {
      server.context = staffContext('AGENT');
      await openApp(tester);
      expect(navLabel('매물'), findsOneWidget);
      expect(navLabel('고객'), findsOneWidget);
    });

    testWidgets('중개보조원은 매물·고객 탭이 없고 홈 요약은 받는다', (tester) async {
      server.context = staffContext('DEPUTY');
      await openApp(tester);
      expect(navLabel('홈'), findsOneWidget);
      expect(navLabel('더보기'), findsOneWidget);
      expect(navLabel('매물'), findsNothing);
      expect(navLabel('고객'), findsNothing);
      expect(server.where('GET', '/api/home'), hasLength(1));
      expect(server.where('POST', '/api/customers/slice'), isEmpty);
      expect(server.where('POST', '/api/properties/slice'), isEmpty);
    });

    testWidgets('미납·구독 종료 읽기 전용 계정은 탭과 읽기 전용 안내를 함께 본다', (tester) async {
      server.context = staffContext('OWNER', condition: 'PAYMENT_OVERDUE');
      await openApp(tester);
      expect(navLabel('매물'), findsOneWidget);
      expect(find.text('결제가 지연되어 읽기만 가능합니다'), findsOneWidget);
      expect(find.text('오늘 방문 일정 0건'), findsOneWidget);
    });

    testWidgets('업무 데이터를 열 수 없는 접근 상태는 홈·더보기만 보이고 업무 요청을 보내지 않는다', (tester) async {
      for (final condition in ['OFFICE_UNDER_REVIEW', 'VERIFIED_UNPAID', 'AUTH_REVOKED', 'RETURN_EXPIRED']) {
        server = FakeSairoServer()..context = staffContext('OWNER', condition: condition);
        client = clientFor(server);
        await openApp(tester);
        expect(navLabel('매물'), findsNothing, reason: condition);
        expect(navLabel('고객'), findsNothing, reason: condition);
        expect(navLabel('방문 조율'), findsNothing, reason: condition);
        expect(server.where('GET', '/api/home'), isEmpty, reason: condition);
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('약관 재동의가 필요하면 업무 탭과 요약을 열지 않는다', (tester) async {
      server.context = staffContext('OWNER', more: {'reconsentRequired': true});
      await openApp(tester);
      // 서버는 이 계정의 /api/me를 403 RECONSENT_REQUIRED로 막는다. 그래도 세션 조회 실패 화면이 아니라
      // 약관 재동의 안내가 있는 홈으로 들어온다.
      // XSRF 발급 전 요청은 한 번 재시도될 수 있으므로 로그인 성공 직전의 마지막 시도를 기준으로 본다.
      final login = server.where('POST', '/api/auth/login').last;
      expect(server.signedIn, isTrue);
      final me = server.where('GET', '/api/me').toList();
      expect(me, hasLength(2));
      expect(server.requests.indexOf(me.first), lessThan(server.requests.indexOf(login)));
      expect(server.requests.indexOf(me.last), greaterThan(server.requests.indexOf(login)));
      expect(find.byKey(const Key('login-submit')), findsNothing);
      expect(find.text('다시 시도'), findsNothing);
      expect(find.text('약관 재동의가 필요합니다'), findsOneWidget);
      expect(
        find.textContaining('동의한 뒤 앱에서 다시 로그인하면 이용할 수 있습니다'),
        findsOneWidget,
      );
      expect(find.text('안녕하세요.'), findsOneWidget);
      expect(find.textContaining('님, 안녕하세요'), findsNothing);
      expect(navLabel('홈'), findsOneWidget);
      expect(navLabel('더보기'), findsOneWidget);
      expect(navLabel('매물'), findsNothing);
      expect(navLabel('고객'), findsNothing);
      for (final path in ['/api/home', '/api/tasks']) {
        expect(server.where('GET', path), isEmpty, reason: path);
      }
      expect(server.where('POST', '/api/customers/slice'), isEmpty);
      await openTab(tester, '더보기');
      expect(find.byKey(const Key('logout')), findsOneWidget);
      expect(find.text('이름'), findsNothing);
    });

    testWidgets('/api/me가 재동의가 아닌 이유로 거절되면 세션 조회 실패로 처리하고 다시 시도할 수 있다', (tester) async {
      server.overrides['GET /api/me'] = (_) => jsonBody(403, errorBody('FORBIDDEN'));
      await openApp(tester);
      expect(find.text('권한이 없습니다'), findsOneWidget);
      expect(navLabel('홈'), findsNothing);
      expect(find.text('로그아웃'), findsOneWidget);
    });

    testWidgets('context가 재동의 필요를 알려 주지 않는데 /api/me만 재동의로 막으면 세션을 만들지 않는다', (tester) async {
      server.overrides['GET /api/me'] = (_) => jsonBody(403, errorBody('RECONSENT_REQUIRED'));
      await openApp(tester);
      expect(find.text(contractErrorCopy), findsOneWidget);
      expect(navLabel('홈'), findsNothing);
    });

    testWidgets('탭은 처음 열 때 만들어지고 다시 열어도 상태를 유지한다', (tester) async {
      server.overrides['POST /api/customers/slice'] = (_) => jsonBody(200, sliceBody([customer(1)]));
      server.overrides['POST /api/properties/slice'] = (_) => jsonBody(200, sliceBody([propertyRow(2)]));
      await openApp(tester);
      expect(server.where('POST', '/api/customers/slice'), isEmpty);
      expect(server.where('POST', '/api/properties/slice'), isEmpty);

      await openTab(tester, '고객');
      await settle(tester);
      expect(server.where('POST', '/api/customers/slice'), hasLength(1));
      await tester.enterText(find.byKey(const Key('search-field')), '임시 입력');
      await tester.pump(const Duration(milliseconds: 450));
      await settle(tester);
      final customerRequests = server.where('POST', '/api/customers/slice').length;
      expect(customerRequests, 2);

      await openTab(tester, '매물');
      await settle(tester);
      expect(server.where('POST', '/api/properties/slice'), hasLength(1));
      await openTab(tester, '고객');
      await settle(tester);
      expect(
        tester.widget<TextField>(find.byKey(const Key('search-field'))).controller!.text,
        '임시 입력',
      );
      expect(server.where('POST', '/api/customers/slice'), hasLength(customerRequests));
      expect(server.where('POST', '/api/properties/slice'), hasLength(1));
    });

    testWidgets('더보기는 계정 정보와 로그아웃만 둔다', (tester) async {
      await openApp(tester);
      await openTab(tester, '더보기');
      expect(find.text('계정 정보'), findsOneWidget);
      expect(find.text('김하나'), findsOneWidget);
      expect(find.byKey(const Key('logout')), findsOneWidget);
      expect(find.textContaining('준비 중'), findsNothing);
    });
  });

  group('홈 요약', () {
    testWidgets('오늘 방문과 오늘까지 마감인 미완료 업무를 서버 값 그대로 보인다', (tester) async {
      server.home = home(
        visits: [visit(id: 1), visit(id: 2, at: '2026-12-27T09:05:00+09:00', customer: '이두리')],
        count: 7,
        tasks: [openTask(overdue: true), openTask(id: 2, due: '2026-12-27')],
      );
      await openApp(tester);
      expect(find.text('오늘 방문 일정 7건'), findsOneWidget);
      expect(find.text('14:30 · 서울 강남구 테헤란로 1'), findsOneWidget);
      expect(find.text('09:05 · 서울 강남구 테헤란로 1'), findsOneWidget);
      expect(find.text('이두리'), findsOneWidget);
      expect(find.text('나머지 5건은 날짜별 일정에서 확인할 수 있습니다.'), findsOneWidget);
      expect(find.text('오늘까지 마감인 미완료 업무 2건'), findsOneWidget);
      expect(find.textContaining('기한이 지났습니다'), findsOneWidget);
      expect(
        server.where('GET', '/api/home').single.queryParameters,
        {'todayVisitLimit': 20},
      );
    });

    testWidgets('업무가 서버 상한에 닿으면 건수를 이상으로 표시한다', (tester) async {
      server.home = home(
        visits: <Object?>[],
        count: 0,
        tasks: [for (var i = 1; i <= 100; i++) openTask(id: i)],
      );
      await openApp(tester);
      expect(find.text('오늘까지 마감인 미완료 업무 100건 이상'), findsOneWidget);
      expect(find.text('오늘 예정된 방문이 없습니다.'), findsOneWidget);
    });

    testWidgets('요약을 못 받아도 인사와 사무소는 보이고 다시 시도로 복구한다', (tester) async {
      server.overrides['GET /api/home'] = (_) => jsonBody(500, errorBody('INTERNAL_ERROR'));
      await openApp(tester);
      expect(find.text('김하나님, 안녕하세요.'), findsOneWidget);
      expect(find.text('가나다 공인중개사사무소'), findsOneWidget);
      expect(find.text(serverErrorCopy), findsOneWidget);
      expect(find.textContaining(serverMessageSentinel), findsNothing);

      server.overrides.remove('GET /api/home');
      await tester.tap(find.text('다시 시도'));
      await settle(tester);
      expect(find.text('오늘 방문 일정 0건'), findsOneWidget);
      expect(find.text(serverErrorCopy), findsNothing);
    });

    testWidgets('계약과 다른 본문은 서버 문구 없이 확인 불가 안내를 보인다', (tester) async {
      server.home = home(visits: [visit(at: '2026-02-30T10:00:00+09:00')]);
      await openApp(tester);
      expect(find.text(contractErrorCopy), findsOneWidget);
      expect(find.text('오늘 방문 일정 1건'), findsNothing);
    });

    testWidgets('업무 목록 보기로 업무 화면을 연다', (tester) async {
      server.overrides['GET /api/tasks'] = (_) => jsonBody(200, taskPageBody([taskItem()], total: 1));
      await openApp(tester);
      await tester.tap(find.byKey(const Key('open-tasks')));
      await settle(tester);
      expect(find.text('잔금 일정 확인'), findsOneWidget);
      expect(find.text('총 1건'), findsOneWidget);
    });
  });

  group('업무 목록·상세', () {
    Future<void> openTasks(WidgetTester tester) async {
      await openApp(tester);
      await tester.tap(find.byKey(const Key('open-tasks')));
      await settle(tester);
    }

    testWidgets('대표는 담당자 조건 없이 미완료 업무 첫 쪽을 읽는다', (tester) async {
      server.overrides['GET /api/tasks'] = (_) => jsonBody(200, taskPageBody([taskItem()], total: 1));
      await openTasks(tester);
      final request = server.where('GET', '/api/tasks').single;
      expect(request.queryParameters, {'status': 'TODO', 'page': 0, 'size': 25});
    });

    testWidgets('내 업무는 내 소속 번호를 확인한 뒤에만 담당자 조건으로 읽는다', (tester) async {
      server.overrides['GET /api/tasks'] = (_) => jsonBody(200, taskPageBody([taskItem()], total: 1));
      server.overrides['GET /api/memberships/me'] = (_) => jsonBody(200, {
            'membershipId': 11,
            'officeId': 3,
            'role': 'OWNER',
            'status': 'APPROVED',
          });
      await openTasks(tester);
      await tester.tap(find.byKey(const Key('task-assignee-mine')));
      await settle(tester);
      final requests = server.where('GET', '/api/tasks').toList();
      expect(requests, hasLength(2));
      expect(requests.last.queryParameters, {
        'status': 'TODO',
        'assigneeMembershipId': 11,
        'page': 0,
        'size': 25,
      });
      // 번호는 한 번만 확인하고 다시 전체로 갔다 와도 재사용한다.
      await tester.tap(find.byKey(const Key('task-assignee-all')));
      await settle(tester);
      await tester.tap(find.byKey(const Key('task-assignee-mine')));
      await settle(tester);
      expect(server.where('GET', '/api/memberships/me'), hasLength(1));
    });

    testWidgets('내 소속이 지금 사무소와 맞지 않으면 담당자 조건 없는 목록으로 대신하지 않는다', (tester) async {
      server.overrides['GET /api/tasks'] = (_) => jsonBody(200, taskPageBody([taskItem()], total: 1));
      server.overrides['GET /api/memberships/me'] = (_) => jsonBody(200, {
            'membershipId': 11,
            'officeId': 99,
            'role': 'OWNER',
            'status': 'APPROVED',
          });
      await openTasks(tester);
      await tester.tap(find.byKey(const Key('task-assignee-mine')));
      await settle(tester);
      expect(server.where('GET', '/api/tasks'), hasLength(1));
      expect(find.text(contractErrorCopy), findsOneWidget);
      expect(find.text('잔금 일정 확인'), findsNothing);
    });

    testWidgets('중개보조원은 담당자 조건 없이 본인 업무 안내만 본다', (tester) async {
      server.context = staffContext('DEPUTY');
      server.overrides['GET /api/tasks'] = (_) => jsonBody(200, taskPageBody([taskItem()], total: 1));
      await openTasks(tester);
      expect(find.text('본인에게 배정된 업무만 보입니다.'), findsOneWidget);
      expect(find.byKey(const Key('task-assignee-mine')), findsNothing);
      expect(server.where('GET', '/api/tasks').single.queryParameters.containsKey('assigneeMembershipId'), false);
    });

    testWidgets('상태 거름을 바꾸면 처음 쪽부터 다시 읽고 전체는 상태 조건을 보내지 않는다', (tester) async {
      server.overrides['GET /api/tasks'] = (_) => jsonBody(200, taskPageBody([taskItem()], total: 1));
      await openTasks(tester);
      await tester.tap(find.byKey(const Key('task-status-done')));
      await settle(tester);
      await tester.tap(find.byKey(const Key('task-status-all')));
      await settle(tester);
      final requests = server.where('GET', '/api/tasks').toList();
      expect(requests.map((r) => r.queryParameters['status']), ['TODO', 'DONE', null]);
      expect(requests.every((r) => r.queryParameters['page'] == 0), true);
    });

    testWidgets('아래로 내리면 다음 쪽을 쪽 번호로 이어 읽고 총 건수를 보인다', (tester) async {
      server.overrides['GET /api/tasks'] = (o) {
        final page = o.queryParameters['page'] as int;
        return jsonBody(
          200,
          page == 0
              ? taskPageBody([for (var i = 1; i <= 25; i++) taskItem(id: i)], total: 27)
              : taskPageBody([taskItem(id: 26), taskItem(id: 27)], page: 1, total: 27),
        );
      };
      await openTasks(tester);
      expect(find.text('총 27건'), findsOneWidget);
      expect(server.where('GET', '/api/tasks'), hasLength(1));
      await tester.drag(find.byType(ListView).last, const Offset(0, -3000));
      await settle(tester);
      final requests = server.where('GET', '/api/tasks').toList();
      expect(requests, hasLength(2));
      expect(requests.last.queryParameters['page'], 1);
      expect(find.byKey(const Key('load-more')), findsNothing);
      expect(find.text('잔금 일정 확인'), findsWidgets);
    });

    testWidgets('권한이 없으면 다시 시도 없이 권한 안내만 보인다', (tester) async {
      server.overrides['GET /api/tasks'] = (_) => jsonBody(403, errorBody('FORBIDDEN'));
      await openTasks(tester);
      expect(find.text('권한이 없습니다'), findsOneWidget);
      expect(find.text('다시 시도'), findsNothing);
    });

    testWidgets('업무 상세는 목록에서 받은 내용을 그대로 보인다', (tester) async {
      server.overrides['GET /api/tasks'] = (_) => jsonBody(
            200,
            taskPageBody([taskItem(time: '09:30', memo: '잔금 서류를 챙길 것')], total: 1),
          );
      await openTasks(tester);
      await tester.tap(find.text('잔금 일정 확인'));
      await settle(tester);
      expect(find.text('업무 상세'), findsOneWidget);
      expect(find.text('2026년 12월 27일 09:30'), findsOneWidget);
      expect(find.text('잔금 서류를 챙길 것'), findsOneWidget);
      expect(server.where('GET', '/api/tasks'), hasLength(1));
    });
  });

  group('고객 목록', () {
    Future<void> pumpList(WidgetTester tester) async {
      await tester.pumpWidget(screen(CustomerListScreen(repository: CustomerRepository(client))));
      await settle(tester);
    }

    Iterable<RequestOptions> slices() => server.where('POST', '/api/customers/slice');

    testWidgets('불러오는 중 → 카드 목록(이름·연락처·구분)', (tester) async {
      final gate = Completer<ResponseBody>();
      server.overrides['POST /api/customers/slice'] = (_) => gate.future;
      await tester.pumpWidget(screen(CustomerListScreen(repository: CustomerRepository(client))));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('불러오는 중입니다.'), findsOneWidget);

      gate.complete(jsonBody(200, sliceBody([customer(1, name: '홍길동'), customer(2, phone: null)])));
      await settle(tester);
      expect(find.text('홍길동'), findsOneWidget);
      expect(find.text('010-1234-5678'), findsOneWidget);
      expect(find.text('수요 고객'), findsNWidgets(2));
      expect(find.text('등록된 연락처가 없습니다'), findsOneWidget);
      expect(find.byType(SelectableText), findsNothing);
    });

    testWidgets('첫 요청은 criteria만 보내고 검색어가 없으면 keyword 키가 없다', (tester) async {
      server.overrides['POST /api/customers/slice'] = (_) => jsonBody(200, sliceBody([customer(1)]));
      await pumpList(tester);
      final body = slices().single.data as Map;
      expect(body, {'criteria': <String, Object?>{}, 'size': 25});
      expect(slices().single.method, 'POST');
    });

    testWidgets('빈 목록과 검색 결과 없음을 구분해 안내한다', (tester) async {
      server.overrides['POST /api/customers/slice'] = (_) => jsonBody(200, sliceBody([]));
      await pumpList(tester);
      expect(find.text('등록된 고객이 없습니다.'), findsOneWidget);

      await tester.enterText(find.byKey(const Key('search-field')), '없는이름');
      await tester.pump(const Duration(milliseconds: 450));
      await settle(tester);
      expect(find.text('조건에 맞는 고객이 없습니다.'), findsOneWidget);
      expect(find.text('등록된 고객이 없습니다.'), findsNothing);
    });

    testWidgets('연결 실패·서버 오류·권한 부족을 각각 안내하고 재시도할 수 있다', (tester) async {
      var mode = 'network';
      server.overrides['POST /api/customers/slice'] = (o) {
        switch (mode) {
          case 'network':
            throw DioException(requestOptions: o, type: DioExceptionType.connectionError);
          case 'server':
            return jsonBody(500, errorBody('INTERNAL_ERROR'));
          case 'forbidden':
            return jsonBody(403, errorBody('FORBIDDEN'));
          default:
            return jsonBody(200, sliceBody([customer(1)]));
        }
      };
      await pumpList(tester);
      expect(find.text('연결하지 못했습니다'), findsOneWidget);
      expect(find.text(connectionErrorCopy), findsOneWidget);

      mode = 'server';
      await tester.tap(find.text('다시 시도'));
      await settle(tester);
      expect(find.text('서버가 응답하지 못했습니다'), findsOneWidget);
      expect(find.textContaining(serverMessageSentinel), findsNothing);

      mode = 'forbidden';
      await tester.tap(find.text('다시 시도'));
      await settle(tester);
      expect(find.text('권한이 없습니다'), findsOneWidget);
      expect(find.text('다시 시도'), findsNothing);
    });

    testWidgets('계약과 다른 응답은 서버 문구 없이 확인 불가 안내를 보인다', (tester) async {
      server.overrides['POST /api/customers/slice'] =
          (_) => jsonBody(200, sliceBody([customer(1)], hasNext: true));
      await pumpList(tester);
      expect(find.text(contractErrorCopy), findsOneWidget);
      expect(find.text('고객1'), findsNothing);
    });

    testWidgets('검색은 입력이 멈춘 뒤 한 번만 보내고 검색어는 요청 본문에만 싣는다', (tester) async {
      server.overrides['POST /api/customers/slice'] = (_) => jsonBody(200, sliceBody([customer(1)]));
      await pumpList(tester);
      expect(slices(), hasLength(1));

      await tester.enterText(find.byKey(const Key('search-field')), '홍');
      await tester.pump(const Duration(milliseconds: 200));
      await tester.enterText(find.byKey(const Key('search-field')), '홍길');
      await tester.pump(const Duration(milliseconds: 399));
      expect(slices(), hasLength(1), reason: '입력이 이어지는 동안은 요청하지 않는다');
      await tester.pump(const Duration(milliseconds: 2));
      await settle(tester);
      expect(slices(), hasLength(2));
      final request = slices().last;
      expect(request.data, {
        'criteria': {'keyword': '홍길'},
        'size': 25,
      });
      expect(request.queryParameters, isEmpty);
      expect(request.uri.toString(), isNot(contains('%ED%99%8D')));
      expect(request.uri.toString(), isNot(contains('홍')));
    });

    testWidgets('앞뒤 공백만 다른 같은 검색어는 다시 보내지 않는다', (tester) async {
      server.overrides['POST /api/customers/slice'] = (_) => jsonBody(200, sliceBody([customer(1)]));
      await pumpList(tester);
      await tester.enterText(find.byKey(const Key('search-field')), '홍길');
      await tester.pump(const Duration(milliseconds: 450));
      await settle(tester);
      expect(slices(), hasLength(2));
      await tester.enterText(find.byKey(const Key('search-field')), ' 홍길 ');
      await tester.pump(const Duration(milliseconds: 450));
      await settle(tester);
      expect(slices(), hasLength(2));
    });

    testWidgets('한글 조합 중에는 검색하지 않고 조합이 끝난 뒤에 검색한다', (tester) async {
      server.overrides['POST /api/customers/slice'] = (_) => jsonBody(200, sliceBody([customer(1)]));
      await pumpList(tester);
      await tester.tap(find.byKey(const Key('search-field')));
      await tester.pump();

      tester.testTextInput.updateEditingValue(const TextEditingValue(
        text: 'ㅎ',
        selection: TextSelection.collapsed(offset: 1),
        composing: TextRange(start: 0, end: 1),
      ));
      await tester.pump(const Duration(seconds: 2));
      expect(slices(), hasLength(1), reason: '조합 중인 글자는 검색하지 않는다');

      tester.testTextInput.updateEditingValue(const TextEditingValue(
        text: '한',
        selection: TextSelection.collapsed(offset: 1),
        composing: TextRange(start: 0, end: 1),
      ));
      await tester.pump(const Duration(seconds: 2));
      expect(slices(), hasLength(1));

      tester.testTextInput.updateEditingValue(const TextEditingValue(
        text: '한',
        selection: TextSelection.collapsed(offset: 1),
      ));
      await tester.pump(const Duration(milliseconds: 399));
      expect(slices(), hasLength(1));
      await tester.pump(const Duration(milliseconds: 2));
      await settle(tester);
      expect(slices(), hasLength(2));
      expect((slices().last.data as Map)['criteria'], {'keyword': '한'});
    });

    testWidgets('검색 키는 조합 중이어도 바로 검색한다', (tester) async {
      server.overrides['POST /api/customers/slice'] = (_) => jsonBody(200, sliceBody([customer(1)]));
      await pumpList(tester);
      await tester.tap(find.byKey(const Key('search-field')));
      await tester.pump();
      tester.testTextInput.updateEditingValue(const TextEditingValue(
        text: '홍길도',
        selection: TextSelection.collapsed(offset: 3),
        composing: TextRange(start: 2, end: 3),
      ));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await settle(tester);
      expect(slices(), hasLength(2));
      expect((slices().last.data as Map)['criteria'], {'keyword': '홍길도'});
    });

    testWidgets('검색 버튼과 지우기 버튼은 바로 검색한다', (tester) async {
      server.overrides['POST /api/customers/slice'] = (_) => jsonBody(200, sliceBody([customer(1)]));
      await pumpList(tester);
      await tester.enterText(find.byKey(const Key('search-field')), '이두리');
      await tester.tap(find.byKey(const Key('search-submit')));
      await settle(tester);
      expect(slices(), hasLength(2));
      expect((slices().last.data as Map)['criteria'], {'keyword': '이두리'});

      await tester.tap(find.byKey(const Key('search-clear')));
      await settle(tester);
      expect(slices(), hasLength(3));
      expect((slices().last.data as Map)['criteria'], <String, Object?>{});
      expect(
        tester.widget<TextField>(find.byKey(const Key('search-field'))).controller!.text,
        isEmpty,
      );
    });

    testWidgets('새 검색은 이전 요청을 취소하고 늦게 도착한 이전 응답은 화면에 반영하지 않는다', (tester) async {
      final slow = Completer<ResponseBody>();
      var call = 0;
      server.overrides['POST /api/customers/slice'] = (o) {
        call++;
        if (call == 2) {
          return slow.future;
        }
        final keyword = (o.data as Map)['criteria']['keyword'];
        return jsonBody(200, sliceBody([customer(call, name: keyword == null ? '처음 고객' : '결과-$keyword')]));
      };
      await pumpList(tester);
      expect(find.text('처음 고객'), findsOneWidget);

      await tester.enterText(find.byKey(const Key('search-field')), '가');
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pump(const Duration(milliseconds: 50));
      expect(slices(), hasLength(2));

      await tester.enterText(find.byKey(const Key('search-field')), '나');
      await tester.pump(const Duration(milliseconds: 450));
      await settle(tester);
      expect(slices(), hasLength(3));
      expect(slices().elementAt(1).cancelToken?.isCancelled, true, reason: '이전 요청은 취소된다');
      expect(find.text('결과-나'), findsOneWidget);

      slow.complete(jsonBody(200, sliceBody([customer(99, name: '결과-가')])));
      await settle(tester);
      expect(find.text('결과-가'), findsNothing);
      expect(find.text('결과-나'), findsOneWidget);
    });

    testWidgets('다음 쪽은 서버가 준 cursor로 이어 읽고 page는 보내지 않으며 겹친 항목은 한 번만 보인다', (tester) async {
      server.overrides['POST /api/customers/slice'] = (o) {
        final cursor = (o.data as Map)['cursor'];
        return jsonBody(
          200,
          cursor == null
              ? sliceBody([customer(1), customer(2)], hasNext: true, next: 'cursor-1')
              : sliceBody([customer(2), customer(3)]),
        );
      };
      await pumpList(tester);
      expect(find.text('고객3'), findsNothing);
      await tester.tap(find.byKey(const Key('load-more')));
      await settle(tester);
      final second = slices().last.data as Map;
      expect(second['cursor'], 'cursor-1');
      expect(second.containsKey('page'), false);
      expect(second['criteria'], <String, Object?>{});
      expect(find.text('고객2'), findsOneWidget);
      expect(find.text('고객3'), findsOneWidget);
      expect(find.byKey(const Key('load-more')), findsNothing);
    });

    testWidgets('다음 쪽 실패는 목록을 지우지 않고 사용자가 누를 때만 다시 보낸다', (tester) async {
      var fail = true;
      server.overrides['POST /api/customers/slice'] = (o) {
        final cursor = (o.data as Map)['cursor'];
        if (cursor == null) {
          return jsonBody(200, sliceBody([customer(1)], hasNext: true, next: 'c1'));
        }
        return fail ? jsonBody(500, errorBody('INTERNAL_ERROR')) : jsonBody(200, sliceBody([customer(2)]));
      };
      await pumpList(tester);
      await tester.tap(find.byKey(const Key('load-more')));
      await settle(tester);
      expect(slices(), hasLength(2));
      expect(find.text(serverErrorCopy), findsOneWidget);
      expect(find.text('고객1'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      expect(slices(), hasLength(2), reason: '자동으로 다시 보내지 않는다');

      fail = false;
      await tester.tap(find.text('다시 시도'));
      await settle(tester);
      expect(slices(), hasLength(3));
      expect(find.text('고객2'), findsOneWidget);
      expect(find.text(serverErrorCopy), findsNothing);
    });

    testWidgets('다음 쪽을 기다리는 중 검색을 바꾸면 늦게 온 다음 쪽은 버린다', (tester) async {
      final next = Completer<ResponseBody>();
      server.overrides['POST /api/customers/slice'] = (o) {
        final data = o.data as Map;
        if (data['cursor'] != null) {
          return next.future;
        }
        final keyword = data['criteria']['keyword'];
        return jsonBody(
          200,
          keyword == null
              ? sliceBody([customer(1)], hasNext: true, next: 'c1')
              : sliceBody([customer(5, name: '검색결과')]),
        );
      };
      await pumpList(tester);
      await tester.tap(find.byKey(const Key('load-more')));
      await tester.pump(const Duration(milliseconds: 50));

      await tester.enterText(find.byKey(const Key('search-field')), '새검색');
      await tester.pump(const Duration(milliseconds: 450));
      await settle(tester);
      expect(find.text('검색결과'), findsOneWidget);

      next.complete(jsonBody(200, sliceBody([customer(77, name: '늦은 다음 쪽')])));
      await settle(tester);
      expect(find.text('늦은 다음 쪽'), findsNothing);
      expect(find.text('검색결과'), findsOneWidget);
    });

    testWidgets('당겨서 새로고침하면 처음 쪽부터 다시 읽고 실패해도 이전 목록을 남긴다', (tester) async {
      var fail = false;
      server.overrides['POST /api/customers/slice'] =
          (_) => fail ? jsonBody(500, errorBody('INTERNAL_ERROR')) : jsonBody(200, sliceBody([customer(1)]));
      await pumpList(tester);
      expect(slices(), hasLength(1));

      await tester.fling(find.text('고객1'), const Offset(0, 400), 1000);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await settle(tester);
      expect(slices(), hasLength(2));

      fail = true;
      await tester.fling(find.text('고객1'), const Offset(0, 400), 1000);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await settle(tester);
      expect(slices(), hasLength(3));
      expect(find.text('고객1'), findsOneWidget);
      expect(find.text(serverErrorCopy), findsOneWidget);
    });
  });

  group('고객 상세', () {
    Future<void> openDetail(WidgetTester tester) async {
      server.overrides['POST /api/customers/slice'] = (_) => jsonBody(200, sliceBody([customer(7, name: '홍길동')]));
      await tester.pumpWidget(screen(CustomerListScreen(repository: CustomerRepository(client))));
      await settle(tester);
      await tester.tap(find.text('홍길동'));
      await settle(tester);
    }

    testWidgets('연락처는 화면에 보이기만 하고 복사·전화로 넘기지 않는다', (tester) async {
      final clipboardCalls = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        clipboardCalls.add(call.method);
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
      server.overrides['GET /api/customers/7'] = (_) => jsonBody(200, {
            ...customerDetail(),
            'phone': '010-9999-8888',
            'email': 'hong@example.com',
            'memo': '급하게 찾는 중',
          });
      await openDetail(tester);
      expect(find.text('고객 상세'), findsOneWidget);
      expect(find.text('010-9999-8888'), findsOneWidget);
      expect(find.text('hong@example.com'), findsOneWidget);
      expect(find.text('급하게 찾는 중'), findsOneWidget);
      expect(find.text('역삼 센터빌 · 소유'), findsOneWidget);
      expect(find.text('연락'), findsOneWidget);
      expect(find.byType(SelectableText), findsNothing);
      await tester.longPress(find.text('010-9999-8888'));
      await settle(tester);
      // 입력 칸이 붙여넣기 가능 여부를 묻는 읽기(hasStrings)는 막을 수 없으므로, 클립보드에 쓰는 호출만 확인한다.
      expect(clipboardCalls.where((m) => m == 'Clipboard.setData'), isEmpty);
      expect(find.byType(TextButton), findsNothing);
      expect(find.textContaining('전화 걸기'), findsNothing);
      expect(find.textContaining('문자 보내기'), findsNothing);
    });

    testWidgets('연락처가 없으면 없다고 알리고 병합된 고객은 그 사실을 알린다', (tester) async {
      server.overrides['GET /api/customers/7'] =
          (_) => jsonBody(200, customerDetail(status: 'MERGED', merged: 9));
      await openDetail(tester);
      expect(find.text('등록된 연락처가 없습니다'), findsOneWidget);
      expect(find.textContaining('합쳐진 고객입니다'), findsOneWidget);
    });

    testWidgets('보관된 고객은 보관 안내를 보인다', (tester) async {
      server.overrides['GET /api/customers/7'] = (_) =>
          jsonBody(200, customerDetail(status: 'ARCHIVED', deletedAt: '2026-12-01T10:00:00+09:00'));
      await openDetail(tester);
      expect(find.text('보관된 고객입니다.'), findsOneWidget);
    });

    testWidgets('상세를 못 불러오면 서버 문구 없이 안내하고 다시 시도로 복구한다', (tester) async {
      server.overrides['GET /api/customers/7'] = (_) => jsonBody(404, errorBody('RESOURCE_NOT_FOUND'));
      await openDetail(tester);
      expect(find.text('대상을 찾을 수 없습니다. 삭제되었거나 볼 수 없는 항목일 수 있습니다.'), findsOneWidget);
      expect(find.textContaining(serverMessageSentinel), findsNothing);
      server.overrides['GET /api/customers/7'] = (_) => jsonBody(200, customerDetail());
      await tester.tap(find.text('다시 시도'));
      await settle(tester);
      expect(find.text('홍길동'), findsWidgets);
      expect(find.text('개인'), findsOneWidget);
    });
  });

  group('매물 목록·상세', () {
    testWidgets('카드에 주소·종류·거래 제안·임시저장을 보이고 검색어는 본문으로만 보낸다', (tester) async {
      server.overrides['POST /api/properties/slice'] = (_) => jsonBody(200, sliceBody([
            propertyRow(1, name: '역삼 센터빌 301호'),
            {...propertyRow(2, name: '임시 매물'), 'registrationStage': 'DRAFT'},
          ]));
      await openApp(tester);
      await openTab(tester, '매물');
      await settle(tester);
      expect(find.text('역삼 센터빌 301호'), findsOneWidget);
      expect(find.text('서울 강남구 역삼동 1'), findsWidgets);
      expect(find.text('월세 1,000만원 / 50만원 · 거래 가능'), findsWidgets);
      expect(find.text('임시저장'), findsOneWidget);

      await tester.enterText(find.byKey(const Key('search-field')), '센터빌');
      await tester.pump(const Duration(milliseconds: 450));
      await settle(tester);
      final request = server.where('POST', '/api/properties/slice').last;
      expect(request.data, {
        'criteria': {'keyword': '센터빌'},
        'size': 25,
      });
      expect(request.uri.toString(), isNot(contains('센터빌')));
    });

    testWidgets('매물 상세는 서버 값만 보이고 모르는 값은 짐작하지 않는다', (tester) async {
      server.overrides['POST /api/properties/slice'] = (_) => jsonBody(200, sliceBody([propertyRow(2)]));
      server.overrides['GET /api/properties/2'] = (_) => jsonBody(200, {
            ...propertyDetail(area: 84.5),
            'offers': [
              {'dealType': 'SALE', 'status': 'AVAILABLE', 'salePrice': 123450000},
              {'dealType': 'LEASE_NEW', 'status': 'AVAILABLE', 'salePrice': 1},
            ],
            'moveInNegotiable': false,
            'maintenanceFeeAmount': 150000,
            'maintenanceFeeItems': '청소비',
          });
      await openApp(tester);
      await openTab(tester, '매물');
      await settle(tester);
      await tester.tap(find.text('매물2'));
      await settle(tester);
      expect(find.text('매물 상세'), findsOneWidget);
      expect(find.text('84.5㎡'), findsOneWidget);
      expect(find.text('매매 1억 2,345만원 · 거래 가능'), findsOneWidget);
      expect(find.text('15만원 (청소비)'), findsOneWidget);
      expect(find.textContaining('LEASE_NEW'), findsNothing);
      expect(find.text('홍길동 · 소유자 · 2020년 1월 1일부터'), findsOneWidget);
      expect(find.text('입주'), findsNothing);
    });

    Future<void> openParty(WidgetTester tester, {int responseId = 2}) async {
      server.overrides['POST /api/properties/slice'] =
          (_) => jsonBody(200, sliceBody([propertyRow(2)]));
      server.overrides['GET /api/properties/2'] = (_) => jsonBody(200, {
            ...propertyDetail(),
            'propertyId': responseId,
            'ownerOccupants': [
              {'customerName': '동명고객', 'role': 'OWNER', 'customerId': 8, 'startDate': '2020-01-01'},
              {'customerName': '동명고객', 'role': 'OCCUPANT', 'customerId': 7, 'startDate': '2023-01-01'},
            ],
          });
      await openApp(tester);
      await openTab(tester, '매물');
      await settle(tester);
      await tester.tap(find.text('매물2'));
      await settle(tester);
    }

    testWidgets('동명이인 중 선택한 점유자만 새로 조회하고 돌아오면 연결을 갱신한다', (tester) async {
      server.overrides['GET /api/customers/7'] = (_) => jsonBody(200, {
            ...customerDetail(),
            'officeId': 3,
            'phone': '010-1234-5678',
          });
      await openParty(tester);
      expect(server.where('GET', '/api/customers/7'), isEmpty);
      await tester.tap(find.textContaining('동명고객 · 점유자'));
      await settle(tester);
      expect(server.where('GET', '/api/customers/7'), hasLength(1));
      expect(server.where('GET', '/api/customers/8'), isEmpty);
      expect(find.text('고객 상세'), findsOneWidget);
      expect(find.text('전화 걸기'), findsOneWidget);
      Navigator.of(tester.element(find.text('고객 상세'))).pop();
      await settle(tester);
      expect(server.where('GET', '/api/properties/2'), hasLength(2));
      expect(find.text('매물 상세'), findsOneWidget);
    });

    testWidgets('소유자 고객 조회가 거부되면 연락처와 전화 동작을 노출하지 않는다', (tester) async {
      server.overrides['GET /api/customers/8'] =
          (_) => jsonBody(403, errorBody('FORBIDDEN'));
      await openParty(tester);
      await tester.tap(find.textContaining('동명고객 · 소유자'));
      await settle(tester);
      expect(find.text('권한이 없습니다'), findsOneWidget);
      expect(find.text('전화 걸기'), findsNothing);
      expect(find.text('다시 시도'), findsNothing);
    });

    testWidgets('요청한 매물과 다른 상세 응답은 연결된 고객을 노출하지 않는다', (tester) async {
      await openParty(tester, responseId: 9);
      expect(find.textContaining('동명고객'), findsNothing);
      expect(find.text('다시 시도'), findsOneWidget);
    });

    testWidgets('매물 목록이 비면 안내하고 권한이 없으면 다시 시도 없이 권한 안내만 보인다', (tester) async {
      server.overrides['POST /api/properties/slice'] = (_) => jsonBody(200, sliceBody([]));
      await openApp(tester);
      await openTab(tester, '매물');
      await settle(tester);
      expect(find.text('등록된 매물이 없습니다.'), findsOneWidget);

      server.overrides['POST /api/properties/slice'] = (_) => jsonBody(403, errorBody('FORBIDDEN'));
      await tester.enterText(find.byKey(const Key('search-field')), '센터빌');
      await tester.pump(const Duration(milliseconds: 450));
      await settle(tester);
      expect(find.text('권한이 없습니다'), findsOneWidget);
      expect(find.text('다시 시도'), findsNothing);
    });
  });

  group('세션 만료와 글자 크기', () {
    testWidgets('목록 요청이 세션 만료로 거절되면 로그인 화면이 뜨고 다시 로그인하면 상세 화면이 이어진다', (tester) async {
      server.overrides['POST /api/customers/slice'] = (_) => jsonBody(200, sliceBody([customer(7, name: '홍길동')]));
      server.overrides['GET /api/customers/7'] = (_) => jsonBody(200, customerDetail());
      await openApp(tester);
      await openTab(tester, '고객');
      await settle(tester);
      await tester.tap(find.text('홍길동'));
      await settle(tester);
      expect(find.text('고객 상세'), findsOneWidget);

      server.expireSession();
      unawaited(client.send('GET', '/api/me').then<void>((_) {}, onError: (Object _) {}));
      await settle(tester);
      expect(find.text(sessionExpiredNoticeCopy), findsOneWidget);
      expect(find.byKey(const Key('login-submit')), findsOneWidget);
      expect(find.text('고객 상세'), findsNothing);

      await signIn(tester);
      expect(find.byKey(const Key('login-submit')), findsNothing);
      expect(find.text('고객 상세'), findsOneWidget);
    });

    testWidgets('목록 요청이 401이면 로그인으로 돌아가고 재로그인 뒤 다시 시도로 이어진다', (tester) async {
      var expired = true;
      server.overrides['POST /api/customers/slice'] = (_) =>
          expired ? jsonBody(401, errorBody('UNAUTHENTICATED')) : jsonBody(200, sliceBody([customer(1)]));
      await openApp(tester);
      await openTab(tester, '고객');
      await settle(tester);
      expect(find.text(sessionExpiredNoticeCopy), findsOneWidget);

      expired = false;
      await signIn(tester);
      await tester.tap(find.text('다시 시도'));
      await settle(tester);
      expect(find.text('고객1'), findsOneWidget);
    });

    testWidgets('기기 글자 크기는 1.5배까지만 키우고 큰 글씨에서도 화면이 깨지지 않는다', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      tester.view.physicalSize = const Size(360 * 3, 640 * 3);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      server.home = home(
        visits: [visit(), visit(id: 2)],
        count: 9,
        tasks: [openTask(overdue: true)],
      );
      server.overrides['POST /api/customers/slice'] = (_) => jsonBody(200, sliceBody([
            customer(1, name: '아주 긴 이름을 가진 고객님의 이름이 줄바꿈되는지 확인합니다'),
          ]));
      server.overrides['POST /api/properties/slice'] = (_) => jsonBody(200, sliceBody([
            propertyRow(1, name: '아주 긴 이름을 가진 매물의 이름이 줄바꿈되는지 확인합니다'),
          ]));
      await openApp(tester);
      expect(MediaQuery.textScalerOf(tester.element(find.byType(NavigationBar))).scale(10), 15);
      for (final tab in ['고객', '매물', '더보기', '홈']) {
        await openTab(tester, tab);
        await settle(tester);
      }
      expect(tester.takeException(), isNull);

      // 터치 영역은 44 이상이다.
      await openTab(tester, '고객');
      await settle(tester);
      for (final key in ['search-submit']) {
        final size = tester.getSize(find.byKey(Key(key)));
        expect(size.width, greaterThanOrEqualTo(44));
        expect(size.height, greaterThanOrEqualTo(44));
      }
      final card = tester.getSize(find.ancestor(of: find.textContaining('아주 긴 이름'), matching: find.byType(InkWell)).first);
      expect(card.height, greaterThanOrEqualTo(56));
    });
  });

  group('접근 권한이 바뀐 재로그인과 세션 세대', () {
    const phone = '010-9999-8888';

    Future<void> openCustomerDetail(WidgetTester tester) async {
      server.overrides['POST /api/customers/slice'] =
          (_) => jsonBody(200, sliceBody([customer(7, name: '홍길동')]));
      server.overrides['GET /api/customers/7'] = (_) => jsonBody(200, {
            ...customerDetail(),
            'phone': phone,
            'email': 'hong@example.com',
          });
      await openApp(tester);
      await openTab(tester, '고객');
      await settle(tester);
      await tester.tap(find.text('홍길동'));
      await settle(tester);
      expect(find.text(phone), findsOneWidget);
    }

    Future<void> expireAndSignIn(WidgetTester tester) async {
      server.expireSession();
      unawaited(client.send('GET', '/api/me').then<void>((_) {}, onError: (Object _) {}));
      await settle(tester);
      expect(find.text(sessionExpiredNoticeCopy), findsOneWidget);
      await signIn(tester);
    }

    testWidgets('같은 계정이 권한이 줄어든 채 다시 로그인하면 열려 있던 상세와 개인정보가 트리에서 사라진다', (tester) async {
      server.context = staffContext('AGENT');
      await openCustomerDetail(tester);

      server.context = staffContext('DEPUTY');
      await expireAndSignIn(tester);

      for (final hidden in [true, false]) {
        // skipOffstage: false로 화면 밖에 남아 있는 위젯까지 찾는다.
        expect(find.text(phone, skipOffstage: !hidden), findsNothing);
        expect(find.text('hong@example.com', skipOffstage: !hidden), findsNothing);
        expect(find.text('고객 상세', skipOffstage: !hidden), findsNothing);
        expect(find.text('홍길동', skipOffstage: !hidden), findsNothing);
      }
      expect(navLabel('고객'), findsNothing);
      expect(navLabel('매물'), findsNothing);
      expect(navLabel('홈'), findsOneWidget);
      expect(find.text('김하나님, 안녕하세요.'), findsOneWidget);
    });

    testWidgets('역할이 달라지면 권한이 줄지 않아도 이전 화면을 이어 쓰지 않는다', (tester) async {
      server.context = staffContext('AGENT');
      await openCustomerDetail(tester);

      server.context = staffContext('OWNER');
      await expireAndSignIn(tester);

      expect(find.text('고객 상세', skipOffstage: false), findsNothing);
      expect(find.text(phone, skipOffstage: false), findsNothing);
      expect(navLabel('고객'), findsOneWidget);
    });

    testWidgets('접근 상태가 달라지면 이어 쓰지 않는다', (tester) async {
      await openCustomerDetail(tester);

      server.context = staffContext('OWNER', condition: 'PAYMENT_OVERDUE');
      await expireAndSignIn(tester);

      expect(find.text('고객 상세', skipOffstage: false), findsNothing);
      expect(find.text(phone, skipOffstage: false), findsNothing);
    });

    testWidgets('약관 재동의가 필요해진 채 다시 로그인해도 이전 상세를 이어 쓰지 않는다', (tester) async {
      await openCustomerDetail(tester);

      server.context = staffContext('OWNER', more: {'reconsentRequired': true});
      await expireAndSignIn(tester);

      expect(find.text(phone, skipOffstage: false), findsNothing);
      expect(find.text('고객 상세', skipOffstage: false), findsNothing);
      expect(find.text('약관 재동의가 필요합니다'), findsOneWidget);
    });

    testWidgets('같은 계정·같은 권한이면 열려 있던 상세를 그대로 이어 간다', (tester) async {
      server.context = staffContext('AGENT');
      await openCustomerDetail(tester);

      await expireAndSignIn(tester);

      expect(find.text('고객 상세'), findsOneWidget);
      expect(find.text(phone), findsOneWidget);
    });

    testWidgets('다른 계정이 로그인하면 이전 계정의 상세는 버린다', (tester) async {
      await openCustomerDetail(tester);

      server.userId = 8;
      await expireAndSignIn(tester);

      expect(find.text(phone, skipOffstage: false), findsNothing);
      expect(find.text('고객 상세', skipOffstage: false), findsNothing);
    });

    testWidgets('상세 화면은 현재 세션 권한을 스스로 다시 확인해 권한이 줄면 내용을 보이지 않는다', (tester) async {
      server.overrides['GET /api/home'] = (_) => jsonBody(200, server.home);
      server.overrides['POST /api/customers/slice'] =
          (_) => jsonBody(200, sliceBody([customer(7, name: '홍길동')]));
      server.overrides['GET /api/customers/7'] = (_) => jsonBody(200, {
            ...customerDetail(),
            'phone': phone,
          });
      final controller = AuthController(AuthRepository(client), client);
      addTearDown(controller.dispose);
      const agent = SessionInfo(
        userId: 7,
        displayName: '김하나',
        accessCondition: AccessCondition.active,
        roleGroup: 'STAFF',
        officeId: 3,
        role: OfficeRole.agent,
      );
      const deputy = SessionInfo(
        userId: 7,
        displayName: '김하나',
        accessCondition: AccessCondition.active,
        roleGroup: 'STAFF',
        officeId: 3,
        role: OfficeRole.deputy,
      );
      Widget shell(SessionInfo session) => MaterialApp(
            theme: buildSairoTheme(),
            home: AppShell(session: session, controller: controller, client: client),
          );

      await tester.pumpWidget(shell(agent));
      await settle(tester);
      await openTab(tester, '고객');
      await settle(tester);
      await tester.tap(find.text('홍길동'));
      await settle(tester);
      expect(find.text(phone), findsOneWidget);

      await tester.pumpWidget(shell(deputy));
      await settle(tester);

      expect(find.text(phone, skipOffstage: false), findsNothing);
      expect(find.text('권한이 없습니다'), findsOneWidget);
      expect(find.text('다시 시도'), findsNothing);
    });

    test('세션 세대: 이전 세션에서 보낸 요청의 늦은 401은 새 세션을 만료시키지 않는다', () async {
      final controller = AuthController(AuthRepository(client), client);
      addTearDown(controller.dispose);
      expect(await controller.signIn('hana@example.com', 'correct-pw'), isNull);
      expect(controller.status, AuthStatus.signedIn);
      final firstGeneration = client.sessionGeneration;

      final gate = Completer<ResponseBody>();
      server.overrides['GET /api/slow'] = (_) => gate.future;
      final pending = client
          .send('GET', '/api/slow')
          .then<Object?>((_) => null, onError: (Object error) => error);
      await Future<void>.delayed(Duration.zero);

      await controller.signOut();
      expect(await controller.signIn('hana@example.com', 'correct-pw'), isNull);
      expect(controller.status, AuthStatus.signedIn);
      expect(client.sessionGeneration, greaterThan(firstGeneration));

      // 이전 세션에서 보낸 요청이 이제야 401로 돌아온다.
      gate.complete(jsonBody(401, errorBody('UNAUTHENTICATED')));
      expect(await pending, anyOf(isA<RequestCancelledException>(), isA<ApiError>()));
      for (var i = 0; i < 5; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(controller.status, AuthStatus.signedIn);
      expect(controller.notice, isNull);
    });

    test('세션 세대: 지금 세션의 401은 그 요청의 세대 번호와 함께 만료로 처리한다', () async {
      final controller = AuthController(AuthRepository(client), client);
      addTearDown(controller.dispose);
      final generations = <int>[];
      final subscription = client.sessionExpired.listen(generations.add);
      addTearDown(subscription.cancel);
      expect(await controller.signIn('hana@example.com', 'correct-pw'), isNull);

      server.overrides['GET /api/now'] = (_) => jsonBody(401, errorBody('UNAUTHENTICATED'));
      await expectLater(client.send('GET', '/api/now'), throwsA(isA<ApiError>()));
      for (var i = 0; i < 5; i++) {
        await Future<void>.delayed(Duration.zero);
      }

      expect(generations, [client.sessionGeneration]);
      expect(controller.status, AuthStatus.signedOut);
      expect(controller.notice, SignedOutNotice.sessionExpired);
    });

    test('새 세션을 시작하면 진행 중인 요청은 호출자의 취소 토큰까지 취소된다', () async {
      final gate = Completer<ResponseBody>();
      server.overrides['GET /api/slow'] = (_) => gate.future;
      final token = CancelToken();
      final pending = client
          .send('GET', '/api/slow', cancelToken: token)
          .then<Object?>((_) => null, onError: (Object error) => error);
      await Future<void>.delayed(Duration.zero);
      final before = client.sessionGeneration;

      expect(client.startNewSession(), before + 1);

      expect(token.isCancelled, isTrue);
      gate.complete(jsonBody(200, <String, Object?>{}));
      expect(await pending, anyOf(isNull, isA<RequestCancelledException>()));
    });
  });
}
