import 'package:dio/dio.dart' show CancelToken;

import '../../core/api_client.dart';
import '../../core/api_error.dart';
import '../../core/paged_list.dart';
import '../../core/wire.dart';

enum VisitFilter {
  pending('진행 중', [
    'TIME_COLLECTING',
    'COORDINATABLE',
    'FINAL_CONFIRMATION_REQUIRED',
    'APPLYING',
    'RESCHEDULE_REQUIRED',
  ]),
  confirmed('확정', ['CONFIRMED']),
  ended('종료', ['VISIT_COMPLETED', 'VISIT_INCOMPLETE', 'CANCELLED']);

  const VisitFilter(this.label, this.codes);
  final String label;
  final List<String> codes;
}

const _labels = {
  'TIME_COLLECTING': '가능 시간 수집 중',
  'COORDINATABLE': '일정 조율 가능',
  'FINAL_CONFIRMATION_REQUIRED': '최종 확인 필요',
  'APPLYING': '신청 중',
  'CONFIRMED': '일정 확정',
  'RESCHEDULE_REQUIRED': '재조율 필요',
  'VISIT_COMPLETED': '방문 완료',
  'VISIT_INCOMPLETE': '방문 미완료',
  'CANCELLED': '취소',
};

class Visit {
  Visit(Json row, int officeId)
    : id = reqId(row, 'coordinationId'),
      customer = reqString(row, 'customerName').trim(),
      manager = reqString(row, 'managerName').trim(),
      status = reqText(row, 'status'),
      start = reqDate(row, 'periodStartDate'),
      end = reqDate(row, 'periodEndDate'),
      properties = Map.fromEntries(
        reqList(row, 'candidateProperties', (element) {
          final item = asObject(element);
          final name = reqString(item, 'propertyName').trim();
          return MapEntry(
            reqId(item, 'candidatePropertyId'),
            name.isEmpty ? '매물명 없음' : name,
          );
        }),
      ) {
    if (reqId(row, 'officeId') != officeId ||
        end.isBefore(start) ||
        !_labels.containsKey(status) ||
        properties.length != asList(row['candidateProperties']).length) {
      throw ApiError.contract();
    }
  }

  final int id;
  final String customer;
  final String manager;
  final String status;
  final DateTime start;
  final DateTime end;
  final Map<int, String> properties;

  String get statusLabel => _labels[status]!;
  String get customerLabel => customer.isEmpty ? '고객명 없음' : customer;
  String get managerLabel => manager.isEmpty ? '담당자 정보 없음' : manager;
}

class VisitTime {
  VisitTime(Json json)
    : start = reqInstant(json, 'startsAt'),
      end = reqInstant(json, 'endsAt') {
    if (!start.isBefore(end)) throw ApiError.contract();
  }
  final DateTime start;
  final DateTime end;
}

class VisitCandidate {
  VisitCandidate(Json row)
    : id = reqId(row, 'candidatePropertyId'),
      closed = reqBool(row, 'listingClosed'),
      available = reqList(
        row,
        'applicableSlots',
        (e) => VisitTime(asObject(e)),
      ),
      duration = reqCount(row, 'visitDurationMinutes');
  final int id;
  final bool closed;
  final List<VisitTime> available;
  final int duration;
}

class VisitSchedule {
  VisitSchedule(Json row)
    : candidateId = reqId(row, 'candidatePropertyId'),
      start = optInstant(row, 'scheduledStartAt'),
      end = optInstant(row, 'scheduledEndAt'),
      result = reqText(row, 'result'),
      state = reqText(row, 'state') {
    if ((start == null) != (end == null) ||
        (start != null && !start!.isBefore(end!))) {
      throw ApiError.contract();
    }
  }
  final int candidateId;
  final DateTime? start;
  final DateTime? end;
  final String state;
  final String result;
  String get resultLabel => visitResultLabel(result);
}

String visitResultLabel(String result) => switch (result) {
    'SCHEDULED' => '방문 예정',
    'COMPLETED' => '방문 완료',
    'NO_SHOW' => '방문 불참',
    'CANCELLED' => '취소된 일정',
    _ => '결과 확인 필요',
  };

class VisitDetails {
  VisitDetails(Json row, int officeId, int id)
    : visit = Visit(row, officeId),
      respondedAt = optInstant(row, 'customerRespondedAt'),
      preferences = reqList(
        row,
        'customerTimeSlots',
        (e) => VisitTime(asObject(e)),
      ),
      candidates = reqList(
        row,
        'candidateProperties',
        (e) => VisitCandidate(asObject(e)),
      ),
      schedule = reqList(
        row,
        'scheduleItems',
        (e) => VisitSchedule(asObject(e)),
      ) {
    if (visit.id != id) throw ApiError.contract();
  }
  final Visit visit;
  final DateTime? respondedAt;
  final List<VisitTime> preferences;
  final List<VisitCandidate> candidates;
  final List<VisitSchedule> schedule;

  // 서버가 이 두 상태에서 아직 취소되지 않은 일정이 없는 후보만 계산한다.
  bool showsApplicableTimes(int candidateId) =>
      (visit.status == 'FINAL_CONFIRMATION_REQUIRED' ||
          visit.status == 'APPLYING') &&
      !schedule.any(
        (item) => item.candidateId == candidateId && item.result != 'CANCELLED',
      );
}

class VisitRepository {
  const VisitRepository(this.client, this.officeId);
  final ApiClient client;
  final int officeId;
  static const path = '/api/visit-coordinations';
  static const pageSize = 25;

  Future<PageResult<Visit>> list(
    VisitFilter filter,
    int page,
    CancelToken cancel,
  ) async {
    final result = await client.send(
      'GET',
      path,
      query: {'status': filter.codes, 'page': page, 'size': pageSize},
      cancelToken: cancel,
    );
    final body = asObject(result.data);
    final total = reqCount(body, 'totalElements');
    final items = reqList(body, 'items', (element) {
      final row = asObject(element);
      final visit = Visit(row, officeId);
      if (!filter.codes.contains(visit.status) ||
          reqCount(row, 'candidatePropertyCount') != visit.properties.length) {
        throw ApiError.contract();
      }
      return visit;
    });
    final loaded = page * pageSize + items.length;
    final next = loaded < total;
    if (reqCount(body, 'page') != page ||
        reqCount(body, 'size') != pageSize ||
        items.length > pageSize ||
        (items.isNotEmpty && loaded > total) ||
        (next && items.length != pageSize)) {
      throw ApiError.contract();
    }
    return PageResult(
      items: items,
      hasNext: next,
      total: total,
      nextToken: next ? (page + 1).toString() : null,
    );
  }

  Future<VisitDetails> detail(int id, CancelToken cancel) async {
    final response = await client.send('GET', '$path/$id', cancelToken: cancel);
    return VisitDetails(asObject(response.data), officeId, id);
  }
}
