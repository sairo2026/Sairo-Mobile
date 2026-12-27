import 'package:dio/dio.dart' show CancelToken;

import '../../core/api_client.dart';
import '../../core/api_error.dart';
import '../../core/wire.dart';

/// 오늘 방문 일정 한 건(`GET /api/home`의 todayScheduledVisits).
class TodayVisit {
  const TodayVisit({
    required this.scheduleItemId,
    required this.scheduledStartAt,
    required this.propertyAddress,
    required this.customerName,
  });

  final int scheduleItemId;
  final DateTime scheduledStartAt;
  final String propertyAddress;
  final String customerName;

  factory TodayVisit.fromJson(Object? raw) {
    final json = asObject(raw);
    return TodayVisit(
      scheduleItemId: reqId(json, 'scheduleItemId'),
      scheduledStartAt: reqInstant(json, 'scheduledStartAt'),
      propertyAddress: reqText(json, 'propertyAddress'),
      customerName: reqText(json, 'customerName'),
    );
  }
}

/// 오늘까지 마감인 미완료 업무 한 건(`openTasks`).
class OpenTask {
  const OpenTask({
    required this.taskId,
    required this.title,
    required this.dueDate,
    required this.overdue,
    required this.assigneeName,
  });

  final int taskId;
  final String title;
  final DateTime dueDate;

  /// 마감일이 서버 기준 오늘보다 앞선다(기기 시계로 다시 계산하지 않는다).
  final bool overdue;
  final String assigneeName;

  factory OpenTask.fromJson(Object? raw) {
    final json = asObject(raw);
    // 홈의 업무 목록은 서버가 미완료(TODO)만 담는다. 다른 상태가 오면 계약과 다르다.
    if (reqString(json, 'status') != 'TODO') {
      throw ApiError.contract();
    }
    return OpenTask(
      taskId: reqId(json, 'taskId'),
      title: reqText(json, 'title'),
      dueDate: reqDate(json, 'dueDate'),
      overdue: reqBool(json, 'overdue'),
      assigneeName: reqString(json, 'assigneeName').trim(),
    );
  }
}

/// 홈에 보이는 요약. 서버 응답 가운데 화면에 쓰는 값만 읽는다.
class HomeSummary {
  const HomeSummary({
    required this.todayVisits,
    required this.todayVisitCount,
    required this.openTasks,
  });

  /// 예정 시작 시각 순 앞쪽 일부(요청한 상한까지).
  final List<TodayVisit> todayVisits;

  /// 오늘 방문 전체 건수. 목록보다 많을 수 있다.
  final int todayVisitCount;

  /// 서버가 마감이 오늘까지인 미완료 업무를 최대 [openTaskServerLimit]건까지만 준다. 길이를 전체 건수로 쓰지 않는다.
  final List<OpenTask> openTasks;

  static const openTaskServerLimit = 100;

  bool get openTasksMayBeTruncated => openTasks.length >= openTaskServerLimit;

  factory HomeSummary.fromJson(Object? raw) {
    final json = asObject(raw);
    final visits = reqList(json, 'todayScheduledVisits', TodayVisit.fromJson);
    final count = reqCount(json, 'todayScheduledVisitCount');
    if (count < visits.length) {
      throw ApiError.contract();
    }
    return HomeSummary(
      todayVisits: visits,
      todayVisitCount: count,
      openTasks: reqList(json, 'openTasks', OpenTask.fromJson),
    );
  }
}

class HomeRepository {
  const HomeRepository(this._client);

  final ApiClient _client;

  /// 오늘 방문은 앞쪽 [visitLimit]건만 받는다(서버 상한 1~100).
  static const visitLimit = 20;

  Future<HomeSummary> fetch(CancelToken cancel) async {
    final response = await _client.send(
      'GET',
      '/api/home',
      query: {'todayVisitLimit': visitLimit},
      cancelToken: cancel,
    );
    return HomeSummary.fromJson(response.data);
  }
}
