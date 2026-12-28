import 'package:dio/dio.dart' show CancelToken;

import '../../core/api_client.dart';
import '../../core/api_error.dart';
import '../../core/wire.dart';

/// 시간대가 없는 날짜는 기존 달력 파서와 같이 UTC 자정으로 운반한다.
DateTime seoulDay(DateTime instant) {
  final kst = instant.toUtc().add(const Duration(hours: 9));
  return DateTime.utc(kst.year, kst.month, kst.day);
}

typedef CalendarVisit = ({
  int id,
  int coordinationId,
  DateTime start,
  DateTime end,
  String? property,
  String result,
});

typedef CalendarTask = ({int id, String title, String? time});

/// 두 요청 사이 일정이 바뀌었다. 서로 다른 목록을 합쳐서 보여 주지 않는다.
class CalendarChanged implements Exception {
  const CalendarChanged();
}

class DaySchedule {
  const DaySchedule._(this.date, this.visits, this.total, this.tasks);

  final DateTime date;
  final List<CalendarVisit> visits;
  final int total;
  final List<CalendarTask> tasks;

  static const pageSize = 20;

  factory DaySchedule.parse(
    Object? raw,
    DateTime day, {
    DaySchedule? previous,
  }) {
    final row = asObject(raw);
    if (reqDate(row, 'date') != day ||
        (previous != null && previous.date != day)) {
      throw ApiError.contract();
    }
    final page = reqList(row, 'visits', (value) {
      final item = asObject(value);
      final start = reqInstant(item, 'scheduledStartAt');
      final end = reqInstant(item, 'scheduledEndAt');
      if (seoulDay(start) != day || !end.isAfter(start)) {
        throw ApiError.contract();
      }
      return (
        id: reqId(item, 'scheduleItemId'),
        coordinationId: reqId(item, 'coordinationId'),
        start: start,
        end: end,
        property: optString(item, 'propertyName'),
        result: reqText(item, 'status'),
      );
    });
    final tasks = reqList(row, 'tasks', (value) {
      final item = asObject(value);
      if (reqDate(item, 'dueDate') != day) throw ApiError.contract();
      // LocalTime은 서버 버전에 따라 초가 포함될 수 있다.
      final rawTime = item['dueTime'];
      final time =
          rawTime is String &&
              RegExp(r'^([01]\d|2[0-3]):[0-5]\d:[0-5]\d(\.\d{1,9})?$')
                  .hasMatch(rawTime)
          ? (rawTime.endsWith(':00') ? rawTime.substring(0, 5) : rawTime)
          : optTime(item, 'dueTime');
      return (
        id: reqId(item, 'taskId'),
        title: reqText(item, 'title'),
        time: time,
      );
    });
    if (tasks.map((task) => task.id).toSet().length != tasks.length) {
      throw ApiError.contract();
    }
    // 이전 서버는 visitTotal 없이 그날의 방문을 한 번에 내려준다.
    final total = row.containsKey('visitTotal')
        ? reqCount(row, 'visitTotal')
        : page.length;
    if (previous != null &&
        (previous.visits.isEmpty ||
            previous.total != total ||
            page.length < 2 ||
            previous.visits.last != page.first)) {
      throw const CalendarChanged();
    }
    final visits = previous == null
        ? page
        : [...previous.visits, ...page.skip(1)];
    if (visits.length > total ||
        (visits.isEmpty && total != 0) ||
        visits.map((visit) => visit.id).toSet().length != visits.length) {
      throw const CalendarChanged();
    }
    return DaySchedule._(day, visits, total, tasks);
  }
}

class CalendarRepository {
  const CalendarRepository(this.client);

  final ApiClient client;

  Future<DaySchedule> fetch(
    DateTime date,
    CancelToken cancel, {
    DaySchedule? previous,
  }) async {
    // 서버는 한국 날짜만 받는다. 현재 시각과 화면에서 선택한 날짜 모두
    // 같은 날짜 값으로 요청하고, 응답도 그 날짜에 대해 검증한다.
    final day = seoulDay(date);
    // 웹과 동일하게 앞 페이지의 마지막 항목을 겹쳐 받아 삭제·삽입에 따른 밀림을 확인한다.
    final response = await client.send(
      'GET',
      '/api/home/calendar',
      query: {
        'date': day.toIso8601String().split('T').first,
        'visitLimit': DaySchedule.pageSize + (previous == null ? 0 : 1),
        if (previous != null) 'visitOffset': previous.visits.length - 1,
      },
      cancelToken: cancel,
    );
    return DaySchedule.parse(response.data, day, previous: previous);
  }
}
