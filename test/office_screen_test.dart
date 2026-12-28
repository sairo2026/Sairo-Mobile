import 'dart:async';

import 'package:dio/dio.dart' show CancelToken, ResponseBody;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sairo_mobile/core/api_client.dart';
import 'package:sairo_mobile/core/api_error.dart';
import 'package:sairo_mobile/features/auth/session_info.dart';
import 'package:sairo_mobile/features/auth/session_scope.dart';
import 'package:sairo_mobile/features/office/office_api.dart';
import 'package:sairo_mobile/features/office/office_screen.dart';

import 'support/fake_server.dart';

void main() {
  const staff = SessionInfo(
    userId: 1,
    displayName: '시험 직원',
    accessCondition: AccessCondition.preVerification,
  );
  const owner = SessionInfo(
    userId: 2,
    displayName: '시험 대표',
    accessCondition: AccessCondition.active,
    role: OfficeRole.owner,
    roleGroup: 'OWNER',
    officeId: 4,
    officeName: '시험 사무소',
  );
  const office = {
    'officeId': 4,
    'name': '시험 사무소',
    'regionLabel': '시험시',
    'registrationAuthority': '시험구',
    'licenseNumberMasked': '*****1234',
  };
  const request = {
    'officeId': 4,
    'membershipId': 21,
    'officeName': '시험 사무소',
    'displayName': '시험 직원',
    'requestSource': 'REQUEST',
    'role': 'AGENT',
    'roleGroup': 'STAFF',
    'status': 'PENDING',
    'expiresAt': '2099-12-30T00:00:00Z',
    'version': 0,
  };
  const context = {
    'accessCondition': 'PRE_VERIFICATION',
    'reconsentRequired': false,
  };
  const ownerContext = {
    'accessCondition': 'ACTIVE',
    'reconsentRequired': false,
    'role': 'OWNER',
    'roleGroup': 'OWNER',
    'officeId': 4,
  };
  const mine = 'GET /api/memberships/me';
  const join = '/api/offices/4/memberships';
  const list = 'GET /api/offices/current/memberships';
  const catalog = 'GET /api/legal-notices/catalog';
  const availability = 'GET /api/public/launch-availability';
  const query = '/api/offices/search';
  const membership = '/api/memberships/21';
  late FakeSairoServer server;
  late ApiClient client;

  Map<String, Object?> page(List<Object?> items) => {
    'page': 0,
    'size': 25,
    'items': items,
    'totalElements': items.length,
  };
  Map<String, Object?> notice(String route) {
    final item = OfficeNotice(route);
    return {
      'routeCode': route,
      ...item.confirmation,
      'title': item.title,
      'body': item.body,
      'confirmationMethod': 'CHECKBOX',
      'confirmText': OfficeNotice.confirm,
    };
  }

  void mineIs(Map<String, Object?> value) {
    server.context = {
      ...context,
      if (value['status'] == 'PENDING') 'pendingMembershipId': 21,
    };
    server.overrides[mine] = (_) => jsonBody(200, value);
  }

  setUp(() {
    server = FakeSairoServer()..context = context;
    client = clientFor(server);
    server.overrides['GET /api/auth/context'] = (_) =>
        jsonBody(200, server.context);
    server.overrides[mine] = (_) =>
        jsonBody(404, errorBody('RESOURCE_NOT_FOUND'));
    server.overrides[availability] = (_) =>
        jsonBody(200, {'officeAdmission': true});
    server.overrides['GET $query'] = (_) => jsonBody(200, page([office]));
    server.overrides[list] = (_) => jsonBody(200, page([request]));
    server.overrides['GET /api/subscriptions/seat-capacity'] = (_) =>
        jsonBody(200, {'contractStatus': 'ACTIVE', 'remainingSeats': 1});
    server.overrides[catalog] = (_) => jsonBody(200, {
      'items': [
        notice('STAFF_REQUEST'),
        notice('INVITE_ACCEPT'),
        notice('STAFF_APPROVE'),
      ],
    });
  });
  tearDown(() => client.dispose());

  Future<void> show(
    WidgetTester tester, {
    SessionInfo session = staff,
    ValueNotifier<SessionInfo>? active,
  }) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    if (session == owner) server.context = ownerContext;
    final screen = OfficeScreen(client: client, session: session);
    await tester.pumpWidget(
      MaterialApp(
        home: active == null
            ? screen
            : SessionScope(session: active, child: screen),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String text) async {
    final target = find.text(text);
    await tester.ensureVisible(target);
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  Future<void> selectOffice(WidgetTester tester) async {
    await tester.enterText(find.byKey(const Key('search-field')), '시험');
    await tester.pump(const Duration(milliseconds: 450));
    await tester.pumpAndSettle();
    await tap(tester, '시험 사무소');
    await tap(tester, OfficeNotice.confirm);
  }

  test('역할 또는 사무소가 모순되거나 재동의가 필요하면 진입 불가', () {
    expect(OfficeScreen.allowed(staff), isTrue);
    expect(OfficeScreen.allowed(owner), isTrue);
    for (final candidate in const [
      SessionInfo(
        userId: 1,
        displayName: '',
        accessCondition: AccessCondition.preVerification,
        officeId: 4,
      ),
      SessionInfo(
        userId: 1,
        displayName: '',
        accessCondition: AccessCondition.preVerification,
        role: OfficeRole.agent,
      ),
      SessionInfo(
        userId: 1,
        displayName: '',
        accessCondition: AccessCondition.preVerification,
        reconsentRequired: true,
      ),
      SessionInfo(
        userId: 1,
        displayName: '',
        accessCondition: AccessCondition.active,
        role: OfficeRole.owner,
        roleGroup: 'STAFF',
        officeId: 4,
      ),
      SessionInfo(
        userId: 1,
        displayName: '',
        accessCondition: AccessCondition.paymentOverdue,
        role: OfficeRole.owner,
        roleGroup: 'OWNER',
        officeId: 4,
      ),
    ]) {
      expect(OfficeScreen.allowed(candidate), isFalse);
    }
  });

  testWidgets('검색 → 고지 확인 → 참여 신청 → 상태와 철회, 역할·자격 및 멱등 키 임의 전송 없음', (
    tester,
  ) async {
    server.overrides['POST $join'] = (_) {
      mineIs(request);
      return jsonBody(201, request);
    };
    server.overrides['POST $membership/cancel'] = (_) {
      final result = {...request, 'status': 'CANCELLED', 'expiresAt': null};
      mineIs(result);
      return jsonBody(200, result);
    };
    await show(tester);
    await selectOffice(tester);
    await tap(tester, '참여 요청 확정');
    final post = server.where('POST', join).single;
    expect(post.data, {
      'legalNoticeConfirmation': const OfficeNotice('STAFF_REQUEST')
          .confirmation,
    });
    expect(post.headers[ApiClient.xsrfHeaderName], server.xsrf);
    expect(post.headers[ApiClient.idempotencyHeaderName], isNull);
    expect(find.text('승인 대기'), findsOneWidget);
    await tap(tester, '요청 철회');
    await tap(tester, '요청 철회 확정');
    expect(find.text('철회됨'), findsOneWidget);
    expect(server.where('POST', '$membership/cancel'), hasLength(1));
  });

  testWidgets('신청 전송 중 이중 탭과 응답 유실 후 재진입에서는 신청 내역만 재조회한다', (tester) async {
    final gate = Completer<ResponseBody>();
    server.overrides['POST $join'] = (_) => gate.future;
    await show(tester);
    await selectOffice(tester);
    final submit = find.text('참여 요청 확정');
    await tester.tap(submit);
    await tester.tap(submit);
    await tester.pump();
    gate.complete(jsonBody(503, errorBody('TEMPORARY_ERROR')));
    await tester.pumpAndSettle();
    expect(find.text('처리 결과 다시 확인'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await show(tester);
    expect(find.text('사무소 찾기'), findsNothing);
    mineIs(request);
    await tap(tester, '처리 결과 다시 확인');
    expect(find.text('승인 대기'), findsOneWidget);
    expect(server.where('POST', join), hasLength(1));
    expect(find.textContaining(serverMessageSentinel), findsNothing);
  });

  testWidgets('승인 전 정원과 고지를 확인하고 법적 신분을 채워 보내지 않는다', (tester) async {
    server.overrides['POST $membership/approve'] = (_) {
      server.overrides[list] = (_) => jsonBody(200, page([]));
      return jsonBody(200, {...request, 'status': 'APPROVED'});
    };
    await show(tester, session: owner);
    await tap(tester, '승인');
    await tap(tester, OfficeNotice.confirm);
    await tap(tester, '승인 확정');
    expect(server.where('POST', '$membership/approve').single.data, {
      'legalNoticeConfirmation': const OfficeNotice('STAFF_APPROVE')
          .confirmation,
    });
    expect(find.text('승인 대기 중인 요청이 없습니다.'), findsOneWidget);
  });

  testWidgets('신청 개방 전에도 대표가 거절할 수 있고 필수 사유를 확인한다', (tester) async {
    server.overrides[availability] = (_) =>
        jsonBody(200, {'officeAdmission': false});
    server.overrides['POST $membership/reject'] = (_) =>
        jsonBody(200, {...request, 'status': 'REJECTED'});
    await show(tester, session: owner);
    await tap(tester, '거절');
    await tap(tester, '거절 확정');
    expect(server.where('POST', '$membership/reject'), isEmpty);
    await tester.enterText(find.byType(TextField), '  시험 사유  ');
    await tap(tester, '거절 확정');
    expect(server.where('POST', '$membership/reject').single.data, {
      'reason': '시험 사유',
    });
  });

  testWidgets('직원 수 제한을 우회할 수 없다', (tester) async {
    server.overrides['GET /api/subscriptions/seat-capacity'] = (_) =>
        jsonBody(200, {'contractStatus': 'ACTIVE', 'remainingSeats': 0});
    await show(tester, session: owner);
    await tap(tester, '승인');
    expect(find.textContaining('정원을 확인해 주세요'), findsOneWidget);
    expect(server.where('POST', '$membership/approve'), isEmpty);
  });

  test('고지 본문이 달라진 경우 신청할 수 없다', () async {
    server.overrides[catalog] = (_) => jsonBody(200, {
      'items': [
        {...notice('STAFF_REQUEST'), 'body': '달라진 안내'},
      ],
    });
    await expectLater(
      OfficeApi(client, staff).notice(OfficeAction.apply, CancelToken()),
      throwsA(
        isA<ApiError>().having((e) => e.code, '고지', 'LEGAL_NOTICE_STALE'),
      ),
    );
  });

  testWidgets('다른 사무소 행과 수락 전 초대에는 승인·거절을 제공하지 않는다', (tester) async {
    server.overrides[list] = (_) => jsonBody(
      200,
      page([
        {...request, 'officeId': 5},
      ]),
    );
    await show(tester, session: owner);
    expect(find.text('시험 직원'), findsNothing);
    server.overrides[list] = (_) => jsonBody(
      200,
      page([
        {...request, 'requestSource': 'INVITE'},
      ]),
    );
    await tap(tester, '신청 내역 새로고침');
    expect(find.textContaining('초대 수락 대기'), findsOneWidget);
    expect(find.text('승인'), findsNothing);
    expect(find.text('거절'), findsNothing);
  });

  testWidgets('확인 중 권한이 사라지면 신청자 정보와 확인 동작을 지운다', (tester) async {
    final active = ValueNotifier(owner);
    addTearDown(active.dispose);
    await show(tester, session: owner, active: active);
    await tap(tester, '승인');
    active.value = staff;
    await tester.pumpAndSettle();
    expect(find.text('시험 직원'), findsNothing);
    expect(find.text('승인 확정'), findsNothing);
    expect(server.where('POST', '$membership/approve'), isEmpty);
  });

  testWidgets('번호는 입력만으로 조회하지 않고 동일 번호의 다음 지점도 페이지로 읽는다', (tester) async {
    server.overrides['GET $query'] = (call) {
      final second = call.queryParameters['page'] == 1;
      return jsonBody(200, {
        'size': 25,
        'page': second ? 1 : 0,
        'totalElements': 26,
        'items': [
          {
            ...office,
            'officeId': second ? 5 : 4,
            'name': second ? '시험 지점' : '시험 본점',
          },
        ],
      });
    };
    await show(tester);
    await tap(tester, '사업자등록번호');
    await tester.enterText(find.byType(TextField), '000-00-00000');
    await tester.pump(const Duration(seconds: 1));
    expect(server.where('GET', query), isEmpty);
    await tap(tester, '사무소 찾기');
    expect(find.text('시험 본점'), findsOneWidget);
    await tap(tester, '다음 페이지');
    expect(find.text('시험 지점'), findsOneWidget);
    expect(find.text('시험 본점'), findsNothing);
    expect(server.where('GET', query).last.queryParameters, {
      'page': 1,
      'size': 25,
      'businessRegistrationNumber': '0000000000',
    });
  });

  testWidgets('사무소 선택 후 다른 곳의 참여 요청이 생기면 기존 신청을 보내지 않는다', (tester) async {
    await show(tester);
    await selectOffice(tester);
    mineIs({...request, 'officeId': 6});
    await tap(tester, '참여 요청 확정');
    expect(server.where('POST', join), isEmpty);
    expect(find.textContaining('신청 상태가 달라졌거나'), findsOneWidget);
  });

  testWidgets('대표의 승인 직전 대기 행 버전이 바뀌면 전송을 차단한다', (tester) async {
    await show(tester, session: owner);
    await tap(tester, '승인');
    await tap(tester, OfficeNotice.confirm);
    server.overrides[list] = (_) => jsonBody(
      200,
      page([
        {...request, 'version': 1},
      ]),
    );
    await tap(tester, '승인 확정');
    expect(server.where('POST', '$membership/approve'), isEmpty);
    expect(find.textContaining('신청 상태가 달라졌거나'), findsOneWidget);
  });

  testWidgets('승인 응답이 유실돼도 미확정 신청만 잠그고 다른 신청은 확인할 수 있다', (tester) async {
    server.overrides[list] = (_) => jsonBody(
      200,
      page([
        request,
        {...request, 'membershipId': 22, 'displayName': '다른 시험 직원'},
      ]),
    );
    server.overrides['POST $membership/approve'] = (_) =>
        jsonBody(503, errorBody('TEMPORARY_ERROR'));
    await show(tester, session: owner);
    await tester.tap(find.text('승인').first);
    await tester.pumpAndSettle();
    await tap(tester, OfficeNotice.confirm);
    await tap(tester, '승인 확정');
    await tap(tester, '처리 결과 다시 확인');
    expect(find.text('처리 결과 확인 중'), findsOneWidget);
    await tap(tester, '승인');
    expect(find.text('다른 시험 직원'), findsOneWidget);
    expect(server.where('POST', '$membership/approve'), hasLength(1));
  });

  testWidgets('본인 퇴사자만 재참여할 수 있고 서버 퇴사 구분이 달라지면 전송하지 않는다', (tester) async {
    SessionInfo removed(String reason) => SessionInfo(
      userId: 1,
      displayName: '시험 직원',
      accessCondition: AccessCondition.removed,
      removalReason: reason,
    );
    expect(OfficeScreen.allowed(removed('REMOVED')), isFalse);
    expect(OfficeScreen.allowed(removed('SUSPENDED')), isFalse);
    final self = removed('RESIGNED');
    expect(OfficeScreen.allowed(self), isTrue);
    server.context = {
      ...context,
      'accessCondition': 'REMOVED',
      'removalReason': 'RESIGNED',
    };
    server.overrides[mine] = (_) => jsonBody(200, {
      ...request,
      'officeName': '이전 사무소',
      'officeId': 8,
      'status': 'REVOKED',
      'expiresAt': null,
    });
    await show(tester, session: self);
    await selectOffice(tester);
    server.context = {...server.context, 'removalReason': 'REMOVED'};
    await tap(tester, '참여 요청 확정');
    expect(server.where('POST', join), isEmpty);
    expect(find.textContaining('접근 상태 새로 확인'), findsOneWidget);
  });

  testWidgets('사무소 등록 초안이 있으면 참여 전에 웹 등록 상태 확인을 안내한다', (tester) async {
    server.context = {...context, 'pendingRegistrationId': 8};
    await show(tester);
    expect(find.textContaining('등록 초안과 신청 상태'), findsOneWidget);
    expect(find.text('사무소 찾기'), findsNothing);
  });
}
