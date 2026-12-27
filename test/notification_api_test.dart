import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_test/flutter_test.dart';
import 'package:sairo_mobile/core/api_error.dart';
import 'package:sairo_mobile/features/notifications/notification_api.dart';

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
}
