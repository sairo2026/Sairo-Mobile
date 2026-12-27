import 'package:dio/dio.dart' show CancelToken;

import '../../core/api_client.dart';
import '../../core/api_error.dart';
import '../../core/paged_list.dart';
import '../../core/wire.dart';

class InboxNotification {
  const InboxNotification({
    required this.id,
    required this.message,
    required this.read,
    required this.createdAt,
  });

  final int id;
  final String message;
  final bool read;
  final DateTime createdAt;

  factory InboxNotification.fromJson(Object? raw) {
    final json = asObject(raw);
    return InboxNotification(
      id: reqId(json, 'notificationId'),
      message: reqText(json, 'message'),
      read: reqBool(json, 'read'),
      createdAt: reqInstant(json, 'createdAt'),
    );
  }
}

class NotificationRepository {
  const NotificationRepository(this._client);
  final ApiClient _client;
  static const _pageSize = 25;

  Future<PageResult<InboxNotification>> list({
    required int page,
    required bool unreadOnly,
    required CancelToken cancel,
  }) async {
    final response = await _client.send(
      'GET',
      '/api/notifications',
      query: {'page': page, 'size': _pageSize, 'unreadOnly': unreadOnly},
      cancelToken: cancel,
    );
    final json = asObject(response.data);
    final responsePage = reqCount(json, 'page');
    final size = reqCount(json, 'size');
    final total = reqCount(json, 'totalElements');
    final items = reqList(json, 'items', InboxNotification.fromJson);
    if (responsePage != page || size != _pageSize || items.length > size) {
      throw ApiError.contract();
    }
    final loaded = page * size + items.length;
    if (items.isNotEmpty && loaded > total) throw ApiError.contract();
    final hasNext = items.isNotEmpty && loaded < total;
    return PageResult(
      items: items,
      hasNext: hasNext,
      nextToken: hasNext ? (page + 1).toString() : null,
      total: total,
    );
  }

  Future<void> markRead(int? id) async {
    final path = id == null
        ? '/api/notifications/read-all'
        : '/api/notifications/$id/read';
    final response = await _client.send('POST', path, requireXsrf: true);
    if (response.statusCode != 204) throw ApiError.contract();
  }
}
