import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sairo_mobile/app/app.dart';
import 'package:sairo_mobile/features/office/office_screen.dart';

import 'support/fake_server.dart';
import 'support/shell_helpers.dart';

void main() {
  late FakeSairoServer server;
  const pending = {
    'accessCondition': 'PRE_VERIFICATION',
    'reconsentRequired': false,
  };

  Future<void> start(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final client = clientFor(server);
    addTearDown(client.dispose);
    await tester.pumpWidget(SairoApp(client: client));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('login-email')),
      'app@example.invalid',
    );
    await tester.enterText(
      find.byKey(const Key('login-password')),
      server.password,
    );
    await tester.tap(find.byKey(const Key('login-submit')));
    await tester.pumpAndSettle();
  }

  setUp(() => server = FakeSairoServer());

  testWidgets('대표도 권한을 다시 확인할 수 있고 정지되면 기존 업무 탭을 닫는다', (tester) async {
    await start(tester);
    expect(find.text('고객'), findsOneWidget);
    server.context = {
      ...pending,
      'accessCondition': 'REMOVED',
      'removalReason': 'SUSPENDED',
    };
    final refresh = find.text('접근 상태 새로 확인');
    await tester.ensureVisible(refresh);
    await tester.tap(refresh);
    await tester.pumpAndSettle();
    expect(find.text('고객'), findsNothing);
    expect(find.text('방문 조율'), findsNothing);
    await openTab(tester, '더보기');
    expect(find.text('직원 참여 관리'), findsNothing);
  });

  testWidgets('웹에서 미납을 해소한 뒤 홈에서 권한을 다시 확인하면 읽기 제한이 풀린다', (tester) async {
    server.context['accessCondition'] = 'PAYMENT_OVERDUE';
    await start(tester);
    expect(find.text('결제가 지연되어 읽기만 가능합니다'), findsOneWidget);
    server.context['accessCondition'] = 'ACTIVE';
    await tester.tap(find.text('접근 상태 새로 확인'));
    await tester.pumpAndSettle();
    expect(find.text('접근 상태 새로 확인'), findsOneWidget);
    expect(find.text('결제가 지연되어 읽기만 가능합니다'), findsNothing);
    expect(find.text('고객'), findsOneWidget);
    expect(server.requests.where((r) => r.path == '/api/home'), hasLength(2));
  });

  testWidgets('미소속 계정은 업무 요청 없이 참여 화면을 열고 승인 후 서버 권한으로 전환한다', (tester) async {
    server.context = pending;
    await start(tester);
    expect(server.requests.where((r) => r.path == '/api/home'), isEmpty);
    expect(find.text('고객'), findsNothing);
    const entry = '사무소 참여·신청 내역';
    expect(find.text(entry), findsOneWidget);
    await openTab(tester, '더보기');
    await tester.tap(find.text(entry));
    await tester.pumpAndSettle();
    expect(find.byType(OfficeScreen), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await openTab(tester, '홈');
    server.context = {
      ...pending,
      'accessCondition': 'ACTIVE',
      'officeId': 4,
      'officeName': '시험 사무소',
      'role': 'DEPUTY',
      'roleGroup': 'STAFF',
    };
    final refresh = find.text('접근 상태 새로 확인');
    await tester.tap(refresh);
    await tester.tap(refresh);
    await tester.pumpAndSettle();
    expect(find.text('직원'), findsOneWidget);
    expect(find.text('시험 사무소'), findsOneWidget);
    expect(find.text('고객'), findsNothing);
    expect(find.text('방문 조율'), findsOneWidget);
    expect(server.requests.where((r) => r.path == '/api/home'), hasLength(1));
    await openTab(tester, '더보기');
    expect(find.text(entry), findsNothing);
    expect(find.text('직원 참여 관리'), findsNothing);
  });

  testWidgets('대표만 더보기에서 직원 참여를 관리하고 선택 전에는 신청자 정보를 조회하지 않는다', (tester) async {
    await start(tester);
    expect(find.text('접근 상태 새로 확인'), findsOneWidget);
    await openTab(tester, '더보기');
    expect(
      server.requests.where((r) => r.path.contains('membership')),
      isEmpty,
    );
    await tester.tap(find.text('직원 참여 관리'));
    await tester.pumpAndSettle();
    expect(find.byType(OfficeScreen), findsOneWidget);
  });

  testWidgets('재동의 대기 중 접근 상태 확인이 실패하면 이전 권한으로 업무를 열지 않는다', (tester) async {
    server.context = {...pending, 'reconsentRequired': true};
    await start(tester);
    expect(find.text('사무소 참여·신청 내역'), findsNothing);
    server.signedIn = false;
    await tester.tap(find.text('접근 상태 새로 확인'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('login-email')), findsOneWidget);
    expect(server.requests.where((r) => r.path == '/api/home'), isEmpty);
  });
}
