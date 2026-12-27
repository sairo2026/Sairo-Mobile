import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sairo_mobile/core/api_error.dart';
import 'package:sairo_mobile/features/auth/session_info.dart';
import 'package:sairo_mobile/features/auth/session_scope.dart';
import 'package:sairo_mobile/features/notifications/notification_api.dart';
import 'package:sairo_mobile/features/notifications/notification_screen.dart';

import 'support/fake_server.dart';

const fixture = {
  'notificationId': 7,
  'message': '합성 알림',
  'read': false,
  'createdAt': '2026-12-27T12:00:00+09:00',
};

void main() {
  test('새 알림과 페이지 조건을 보낸 뒤 본인 알림을 읽는다', () async {
    final server = FakeSairoServer()
      ..overrides['GET /api/notifications'] = (request) {
        expect(request.queryParameters, {
          'page': 0,
          'size': 25,
          'unreadOnly': true,
        });
        return jsonBody(200, {
          'page': 0,
          'size': 25,
          'totalElements': 2,
          'items': [fixture],
        });
      };
    final client = clientFor(server);
    addTearDown(client.dispose);

    final result = await NotificationRepository(client)
        .list(page: 0, unreadOnly: true, cancel: CancelToken());
    final item = result.items.single;
    expect(item.id, 7);
    expect(item.message, '합성 알림');
    expect(item.read, isFalse);
    expect(item.createdAt, DateTime.parse('2026-12-27T03:00:00Z'));
    expect(result.hasNext, isTrue);
    expect(result.nextToken, '1');
  });

  test('잘못된 날짜나 읽음 형식을 API 계약 오류로 처리한다', () {
    for (final malformed in [
      {...fixture, 'createdAt': '없는 날'},
      {...fixture, 'read': 'true'},
    ]) {
      expect(
        () => InboxNotification.fromJson(malformed),
        throwsA(
          isA<ApiError>().having(
            (error) => error.isContractError,
            'contract',
            true,
          ),
        ),
      );
    }
  });

  test('읽음 단건과 전체는 XSRF를 적용하고 서버 204를 확인한다', () async {
    final server = FakeSairoServer();
    for (final path in [
      '/api/notifications/7/read',
      '/api/notifications/read-all',
    ]) {
      server.overrides['POST $path'] = (request) {
        expect(request.headers['X-XSRF-TOKEN'], server.xsrf);
        return jsonBody(204, '');
      };
    }
    final client = clientFor(server);
    addTearDown(client.dispose);
    final repository = NotificationRepository(client);
    await repository.markRead(7);
    await repository.markRead(null);
    expect(server.where('POST', '/api/notifications/7/read'), hasLength(1));
    expect(server.where('POST', '/api/notifications/read-all'), hasLength(1));
  });
  testWidgets('읽음 처리가 권한 오류면 화면의 알림 내용을 비우고 다시 읽을 수 없다', (tester) async {
    final server = FakeSairoServer()
      ..overrides['GET /api/notifications'] = (_) =>
          jsonBody(200, {
              'page': 0,
              'size': 25,
              'totalElements': 1,
              'items': [fixture],
            })
            ..overrides['POST /api/notifications/7/read'] = (_) =>
                jsonBody(403, errorBody('FORBIDDEN'));
    final client = clientFor(server);
    final session = ValueNotifier(
      SessionInfo.fromResponses(
        {
          'accessCondition': 'ACTIVE',
          'officeId': 3,
          'reconsentRequired': false,
          'role': 'OWNER',
          'roleGroup': 'OWNER',
        },
        {'userId': 7, 'displayName': '합성 계정'},
      ),
    );
    addTearDown(session.dispose);
    addTearDown(client.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: SessionScope(
          session: session,
          child: NotificationScreen(repository: NotificationRepository(client)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('합성 알림'), findsOneWidget);

    await tester.tap(find.text('읽음', findRichText: true));
    await tester.pumpAndSettle();

    expect(find.text('합성 알림'), findsNothing);
    expect(find.text('모두 읽음'), findsNothing);
    expect(find.text('권한이 없습니다'), findsOneWidget);
  });
}
