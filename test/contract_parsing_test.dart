import 'package:flutter_test/flutter_test.dart';
import 'package:sairo_mobile/core/api_error.dart';
import 'package:sairo_mobile/core/format.dart';
import 'package:sairo_mobile/core/wire.dart';
import 'package:sairo_mobile/features/auth/session_info.dart';
import 'package:sairo_mobile/features/customers/customer_api.dart';
import 'package:sairo_mobile/features/home/home_summary.dart';
import 'package:sairo_mobile/features/properties/property_api.dart';
import 'package:sairo_mobile/features/shell/app_shell.dart';
import 'package:sairo_mobile/features/tasks/task_api.dart';

import 'support/fixtures.dart';

/// 서버 DTO(HomeSummaryResponse, TaskListItem, CustomerListItemResponse 등)와 같은 모양의 본문을
/// 읽는 시험. 선택 필드는 키가 없거나 null일 때만 "없음"이고, 그 밖의 잘못된 타입·형식은 계약 오류다.
Matcher get throwsContract => throwsA(
      isA<ApiError>().having((e) => e.isContractError, '계약 오류', true),
    );

void main() {
  group('공통 읽기 도우미', () {
    test('달력 날짜는 존재하지 않는 값을 보정하지 않고 거절한다', () {
      for (final bad in [
        '2026-02-30',
        '2026-02-29',
        '2026-13-01',
        '2026-00-10',
        '2026-12-32',
        '2026-1-1',
        '20261227',
        '2026-12-27T00:00:00Z',
        '',
        20261227,
        null,
      ]) {
        expect(() => parseCalendarDate(bad), throwsContract, reason: '$bad');
      }
      expect(parseCalendarDate('2028-02-29'), DateTime.utc(2028, 2, 29));
      expect(parseCalendarDate('2026-12-31'), DateTime.utc(2026, 12, 31));
    });

    test('선택 문자열은 키 없음·null만 없음이고 잘못된 타입은 계약 오류다', () {
      expect(optString(<String, dynamic>{}, 'a'), isNull);
      expect(optString({'a': null}, 'a'), isNull);
      expect(optString({'a': '  값 '}, 'a'), '값');
      // 빈 문자열·공백뿐인 문자열은 "없음"이 아니라 계약 오류다(서버는 빈 값을 null로 저장한다).
      for (final blank in ['', ' ', '   ', '\t', '\n']) {
        expect(() => optString({'a': blank}, 'a'), throwsContract, reason: '"$blank"');
      }
      for (final bad in [1, true, <Object?>[], <String, Object?>{}]) {
        expect(() => optString({'a': bad}, 'a'), throwsContract, reason: '$bad');
      }
    });

    test('번호·건수·금액의 타입과 범위를 확인한다', () {
      for (final bad in [0, -1, 1.5, '1', null, true]) {
        expect(() => reqId({'id': bad}, 'id'), throwsContract, reason: '$bad');
      }
      expect(reqId({'id': 3}, 'id'), 3);
      expect(() => reqCount({'n': -1}, 'n'), throwsContract);
      expect(reqCount({'n': 0}, 'n'), 0);
      expect(optAmount({}, 'a'), isNull);
      expect(optAmount({'a': 0}, 'a'), 0);
      expect(() => optAmount({'a': -1}, 'a'), throwsContract);
      expect(() => optAmount({'a': '100'}, 'a'), throwsContract);
      expect(() => optAmount({'a': 1.5}, 'a'), throwsContract);
    });

    test('시각 HH:mm는 24시·60분을 거절한다', () {
      expect(optTime({'t': null}, 't'), isNull);
      expect(optTime({'t': '00:00'}, 't'), '00:00');
      expect(optTime({'t': '23:59'}, 't'), '23:59');
      for (final bad in ['24:00', '12:60', '9:30', '12:30:00', 1230, '']) {
        expect(() => optTime({'t': bad}, 't'), throwsContract, reason: '$bad');
      }
    });

    test('표시 형식', () {
      expect(formatCount(0), '0');
      expect(formatCount(999), '999');
      expect(formatCount(1000), '1,000');
      expect(formatCount(1234567), '1,234,567');
      expect(formatWon(null), '미입력');
      expect(formatWon(0), '0원');
      expect(formatWon(35000), '3만 5,000원');
      expect(formatWon(100000000), '1억원');
      expect(formatWon(123450000), '1억 2,345만원');
      expect(formatArea(84), '84㎡');
      expect(formatArea(84.5), '84.5㎡');
      expect(formatArea(100), '100㎡');
      expect(formatArea(59.99), '59.99㎡');
      expect(formatKstTime(DateTime.utc(2026, 12, 27, 5, 30)), '14:30');
      expect(formatKstTime(DateTime.utc(2026, 12, 27, 15, 5)), '00:05');
      expect(formatCalendarDate(DateTime.utc(2026, 12, 7)), '2026년 12월 7일');
    });
  });

  group('홈 요약(GET /api/home)', () {
    test('서버 응답 모양을 읽는다', () {
      final summary = HomeSummary.fromJson(home(
        visits: [visit(), visit(id: 2)],
        count: 5,
        tasks: [openTask(overdue: true)],
      ));
      expect(summary.todayVisits, hasLength(2));
      expect(summary.todayVisitCount, 5);
      expect(summary.todayVisits.first.scheduledStartAt, DateTime.utc(2026, 12, 27, 5, 30));
      expect(summary.openTasks.single.overdue, true);
      expect(summary.openTasks.single.dueDate, DateTime.utc(2026, 12, 27));
      expect(summary.openTasksMayBeTruncated, false);
    });

    test('업무가 서버 상한(100)에 닿으면 건수가 잘렸을 수 있다고 본다', () {
      final summary = HomeSummary.fromJson(home(
        visits: <Object?>[],
        count: 0,
        tasks: [for (var i = 1; i <= 100; i++) openTask(id: i)],
      ));
      expect(summary.openTasksMayBeTruncated, true);
    });

    test('계약과 다른 모양은 계약 오류다', () {
      final cases = <String, Object?>{
        '본문이 객체가 아님': <Object?>[],
        '방문 목록 없음': {...home()}..remove('todayScheduledVisits'),
        '방문 건수가 목록보다 적음': home(visits: [visit(), visit(id: 2)], count: 1),
        '방문 건수 음수': home(count: -1),
        '방문 시각에 시간대 없음': home(visits: [visit(at: '2026-12-27T14:30:00')]),
        '존재하지 않는 방문 시각': home(visits: [visit(at: '2026-02-30T10:00:00+09:00')]),
        '방문 시각이 숫자': home(visits: [visit(at: 1798000000)]),
        '고객 이름 없음': home(visits: [visit(customer: null)]),
        '업무 마감일이 존재하지 않는 날짜': home(tasks: [openTask(due: '2026-02-30')]),
        '업무 마감일 없음': home(tasks: [openTask(due: null)]),
        '홈 업무가 미완료가 아님': home(tasks: [openTask(status: 'DONE')]),
        'overdue가 문자열': home(tasks: [openTask(overdue: 'false')]),
        '업무 번호가 0': home(tasks: [openTask(id: 0)]),
      };
      for (final entry in cases.entries) {
        expect(() => HomeSummary.fromJson(entry.value), throwsContract, reason: entry.key);
      }
    });
  });

  group('업무 목록(GET /api/tasks)', () {
    Map<String, Object?> page(List<Object?> items, {int p = 0, int size = 25, int total = 0}) =>
        {'items': items, 'page': p, 'size': size, 'totalElements': total};

    test('다음 쪽 유무를 전체 건수로 계산한다', () {
      final first = TaskRepository.parsePage(
        page([for (var i = 1; i <= 25; i++) taskItem(id: i)], total: 30),
        requestedPage: 0,
      );
      expect(first.hasNext, true);
      expect(first.nextToken, '1');
      expect(first.total, 30);
      final last = TaskRepository.parsePage(
        page([for (var i = 26; i <= 30; i++) taskItem(id: i)], p: 1, total: 30),
        requestedPage: 1,
      );
      expect(last.hasNext, false);
      expect(last.nextToken, isNull);
    });

    test('요청한 쪽이 사라져 빈 목록과 줄어든 건수가 오면 정상 응답이며 더 읽지 않는다', () {
      final gone = TaskRepository.parsePage(page([], p: 2, total: 30), requestedPage: 2);
      expect(gone.items, isEmpty);
      expect(gone.hasNext, false);
    });

    test('쪽 번호·크기가 요청과 다르거나 건수가 모순이면 계약 오류다', () {
      expect(
        () => TaskRepository.parsePage(page([taskItem()], p: 1, total: 30), requestedPage: 0),
        throwsContract,
      );
      expect(
        () => TaskRepository.parsePage(page([taskItem()], size: 50, total: 1), requestedPage: 0),
        throwsContract,
      );
      expect(
        () => TaskRepository.parsePage(page([taskItem(), taskItem(id: 2)], total: 1), requestedPage: 0),
        throwsContract,
      );
    });

    test('업무 한 건의 필드 검증', () {
      final item = TaskItem.fromJson(taskItem(time: '09:30', memo: '메모'));
      expect(item.dueTime, '09:30');
      expect(item.memo, '메모');
      expect(item.statusLabel, '미완료');
      expect(item.sourceLabel, '직접 만든 업무');
      expect(TaskItem.fromJson(taskItem(status: 'SOMETHING_NEW')).statusLabel, isNull);
      expect(() => TaskItem.fromJson(taskItem(due: '2026-02-30')), throwsContract);
      expect(() => TaskItem.fromJson(taskItem(time: '24:00')), throwsContract);
      expect(() => TaskItem.fromJson(taskItem(time: 930)), throwsContract);
      expect(() => TaskItem.fromJson(taskItem(memo: 5)), throwsContract);
      expect(() => TaskItem.fromJson(taskItem(id: null)), throwsContract);
      expect(() => TaskItem.fromJson(taskItem(status: null)), throwsContract);
    });

    test('내 소속 번호는 로그인한 사무소·역할의 승인된 소속일 때만 쓴다', () {
      const session = SessionInfo(
        userId: 7,
        displayName: '김하나',
        accessCondition: AccessCondition.active,
        officeId: 3,
        role: OfficeRole.agent,
      );
      Map<String, Object?> me({Object? office = 3, Object? role = 'AGENT', Object? status = 'APPROVED'}) => {
            'membershipId': 11,
            'officeId': office,
            'role': role,
            'status': status,
          };
      expect(MyMembership.fromJson(me(), session).membershipId, 11);
      expect(() => MyMembership.fromJson(me(office: 4), session), throwsContract);
      expect(() => MyMembership.fromJson(me(role: 'OWNER'), session), throwsContract);
      expect(() => MyMembership.fromJson(me(status: 'PENDING'), session), throwsContract);
      expect(
        () => MyMembership.fromJson(
          me(),
          const SessionInfo(userId: 7, displayName: '김하나', accessCondition: null),
        ),
        throwsContract,
      );
    });
  });

  group('고객(POST /api/customers/slice, GET /api/customers/{id})', () {
    Map<String, Object?> slice(List<Object?> items, {Object? hasNext = false, Object? next}) => {
          'items': items,
          'page': 0,
          'size': 25,
          'hasNext': hasNext,
          'nextCursor': next,
          'prevCursor': null,
          'hasPrevious': false,
        };

    test('쪽 응답: 다음 쪽이 있으면 표지가 있어야 하고 없으면 표지도 없어야 한다', () {
      final more = parseCustomerSlice(slice([customerItem()], hasNext: true, next: 'abc=='));
      expect(more.hasNext, true);
      expect(more.nextToken, 'abc==');
      expect(parseCustomerSlice(slice([customerItem()])).hasNext, false);
      expect(() => parseCustomerSlice(slice([customerItem()], hasNext: true)), throwsContract);
      expect(() => parseCustomerSlice(slice([customerItem()], hasNext: true, next: '')), throwsContract);
      expect(() => parseCustomerSlice(slice([customerItem()], next: 'abc')), throwsContract);
      expect(() => parseCustomerSlice(slice([customerItem()], hasNext: 'true', next: 'abc')), throwsContract);
      expect(() => parseCustomerSlice(slice([customerItem()], next: 5)), throwsContract);
      expect(() => parseCustomerSlice({'hasNext': false}), throwsContract);
    });

    test('쪽 응답: 빈·공백 커서는 어느 경우에도 계약 오류다', () {
      // 다음 쪽이 없는데 빈 문자열 커서가 와도 "표지 없음"으로 보지 않는다.
      expect(() => parseCustomerSlice(slice([customerItem()], next: '')), throwsContract);
      expect(() => parseCustomerSlice(slice([customerItem()], next: ' ')), throwsContract);
      expect(() => parseCustomerSlice(slice([customerItem()], hasNext: true, next: '')), throwsContract);
      expect(() => parseCustomerSlice(slice([customerItem()], hasNext: true, next: ' ')), throwsContract);
      expect(() => parseCustomerSlice(slice([customerItem()], hasNext: true, next: '\n')), throwsContract);
      expect(() => parsePropertySlice(slice([propertyItem()], next: '')), throwsContract);
      expect(() => parsePropertySlice(slice([propertyItem()], hasNext: true, next: ' ')), throwsContract);
      // 커서는 서버가 준 그대로(앞뒤 공백 포함) 되돌려 보낸다.
      expect(
        parseCustomerSlice(slice([customerItem()], hasNext: true, next: ' ab= ')).nextToken,
        ' ab= ',
      );
    });

    test('목록 항목: 연락처는 키 없음·null만 없음이고 빈 문자열은 계약 오류다', () {
      expect(() => CustomerSummary.fromJson(customerItem(phone: '')), throwsContract);
      expect(() => CustomerSummary.fromJson(customerItem(phone: '  ')), throwsContract);
      expect(() => CustomerDetail.fromJson({...customerDetail(), 'memo': ''}), throwsContract);
      expect(() => CustomerDetail.fromJson({...customerDetail(), 'email': ' '}), throwsContract);
      expect(() => PropertySummary.fromJson({...propertyItem(), 'addressDetail': ''}), throwsContract);
      expect(() => PropertyDetail.fromJson({...propertyDetail(), 'memo': ' '}), throwsContract);
      expect(() => TaskItem.fromJson(taskItem(memo: '')), throwsContract);
    });

    test('목록 항목: 연락처는 키 없음·null만 없음이다', () {
      expect(CustomerSummary.fromJson(customerItem(phone: null)).phone, isNull);
      expect(CustomerSummary.fromJson({...customerItem()}..remove('phone')).phone, isNull);
      expect(CustomerSummary.fromJson(customerItem()).phone, '010-1234-5678');
      expect(() => CustomerSummary.fromJson(customerItem(phone: 1012345678)), throwsContract);
      expect(() => CustomerSummary.fromJson(customerItem(name: null)), throwsContract);
      expect(() => CustomerSummary.fromJson(customerItem(name: '  ')), throwsContract);
      expect(() => CustomerSummary.fromJson(customerItem(roles: ['DEMAND', 1])), throwsContract);
      expect(() => CustomerSummary.fromJson({...customerItem(), 'isCorporation': 'false'}), throwsContract);
      expect(customerRoleLabel('OTHER'), '기타');
      expect(customerRoleLabel('NEW_ROLE'), isNull);
    });

    test('상세: 병합·보관 상태', () {
      final merged = CustomerDetail.fromJson(customerDetail(status: 'MERGED', merged: 9));
      expect(merged.merged, true);
      expect(merged.mergedIntoCustomerId, 9);
      expect(() => CustomerDetail.fromJson(customerDetail(status: 'MERGED')), throwsContract);
      expect(CustomerDetail.fromJson(customerDetail(status: 'ARCHIVED')).archived, true);
      expect(
        CustomerDetail.fromJson(customerDetail(deletedAt: '2026-12-01T10:00:00+09:00')).archived,
        true,
      );
      expect(
        () => CustomerDetail.fromJson(customerDetail(deletedAt: '2026-02-30T10:00:00+09:00')),
        throwsContract,
      );
      final active = CustomerDetail.fromJson(customerDetail());
      expect(active.phone, isNull);
      expect(active.merged, false);
      expect(active.archived, false);
      expect(active.relatedProperties.single.roleLabel, '소유');
      expect(active.tasks.single.dueDate, DateTime.utc(2026, 12, 30));
      expect(() => CustomerDetail.fromJson({...customerDetail()}..remove('tasks')), throwsContract);
    });
  });

  group('매물(POST /api/properties/slice, GET /api/properties/{id})', () {
    test('목록 항목과 거래 제안 문구', () {
      final item = PropertySummary.fromJson(propertyItem(lease: '2027-03-31'));
      expect(item.leaseEndDate, DateTime.utc(2027, 3, 31));
      expect(item.isDraft, false);
      expect(item.fullAddress, '서울 강남구 역삼동 1');
      expect(item.offers.single.summaryText, '월세 1,000만원 / 50만원 · 거래 가능');
      expect(PropertySummary.fromJson(propertyItem(stage: 'DRAFT')).isDraft, true);
      expect(occupancyLabel('VACANT'), '공실');
      expect(occupancyLabel('SOMETHING'), isNull);
    });

    test('알 수 없는 거래 유형은 금액을 짐작하지 않고 표시하지 않는다', () {
      final offer = PropertyOffer.fromJson({
        'dealType': 'LEASE_NEW',
        'status': 'AVAILABLE',
        'salePrice': 1,
      });
      expect(offer.summaryText, isNull);
      final sale = PropertyOffer.fromJson({'dealType': 'SALE', 'status': 'NEGOTIATING', 'salePrice': 123450000});
      expect(sale.summaryText, '매매 1억 2,345만원 · 협의 중');
      final missing = PropertyOffer.fromJson({'dealType': 'JEONSE', 'status': 'AVAILABLE'});
      expect(missing.summaryText, '전세 미입력 · 거래 가능');
    });

    test('잘못된 타입·형식은 계약 오류다', () {
      for (final bad in <Object?>[
        propertyItem(lease: '2027-02-30'),
        propertyItem(offers: [
          {'dealType': 'SALE', 'status': 'AVAILABLE', 'salePrice': -1},
        ]),
        propertyItem(offers: [
          {'dealType': 'SALE', 'status': 'AVAILABLE', 'salePrice': '100'},
        ]),
        propertyItem(offers: [
          {'dealType': 'SALE', 'status': null},
        ]),
        {...propertyItem()}..remove('registrationStage'),
        {...propertyItem(), 'ownerNames': ['홍길동', 3]},
        {...propertyItem(), 'name': ''},
      ]) {
        expect(() => PropertySummary.fromJson(bad), throwsContract, reason: '$bad');
      }
    });

    test('상세: 면적·입주', () {
      final detail = PropertyDetail.fromJson(propertyDetail(area: 84.5));
      expect(detail.exclusiveAreaSqm, 84.5);
      expect(detail.moveInNegotiable, true);
      expect(detail.parties.single.roleLabel, '소유자');
      expect(PropertyDetail.fromJson(propertyDetail()).exclusiveAreaSqm, isNull);
      expect(() => PropertyDetail.fromJson(propertyDetail(area: -1)), throwsContract);
      expect(() => PropertyDetail.fromJson(propertyDetail(area: '84')), throwsContract);
      expect(() => PropertyDetail.fromJson(propertyDetail(negotiable: null)), throwsContract);
    });
  });

  group('세션의 역할·사무소·약관 재동의', () {
    const me = {'userId': 1, 'displayName': '김하나'};

    SessionInfo parse(Map<String, Object?> context) => SessionInfo.fromResponses({'reconsentRequired': false, ...context}, me);

    test('role은 알려진 값만 읽고 모르는 값은 권한을 넓히지 않는다', () {
      expect(parse({'accessCondition': 'ACTIVE', 'role': 'OWNER'}).role, OfficeRole.owner);
      expect(parse({'accessCondition': 'ACTIVE', 'role': 'AGENT'}).role, OfficeRole.agent);
      expect(parse({'accessCondition': 'ACTIVE', 'role': 'DEPUTY'}).role, OfficeRole.deputy);
      expect(parse({'accessCondition': 'ACTIVE', 'role': 'SOMETHING'}).role, isNull);
      expect(parse({'accessCondition': 'ACTIVE', 'role': null}).role, isNull);
      expect(parse({'accessCondition': 'ACTIVE'}).role, isNull);
      expect(() => parse({'accessCondition': 'ACTIVE', 'role': 1}), throwsContract);
    });

    test('officeId·reconsentRequired의 타입', () {
      expect(parse({'accessCondition': 'ACTIVE', 'officeId': 3}).officeId, 3);
      expect(parse({'accessCondition': 'ACTIVE'}).officeId, isNull);
      expect(() => parse({'accessCondition': 'ACTIVE', 'officeId': '3'}), throwsContract);
      expect(() => SessionInfo.fromResponses({'accessCondition': 'ACTIVE'}, me), throwsContract);
      for (final id in [0, -1, 17.5, '17']) {
        expect(() => SessionInfo.fromResponses({
          'accessCondition': 'ACTIVE', 'reconsentRequired': false,
        }, {...me, 'userId': id}), throwsContract);
      }
      for (final field in ['officeName', 'roleGroup', 'removalReason', 'restrictionReason']) {
        expect(() => parse({'accessCondition': 'ACTIVE', field: 12}), throwsContract);
      }
      expect(() => parse({'accessCondition': 'ACTIVE', 'reconsentRequired': null}), throwsContract);
      expect(parse({'accessCondition': 'ACTIVE', 'reconsentRequired': true}).reconsentRequired, true);
      expect(() => parse({'accessCondition': 'ACTIVE', 'reconsentRequired': 'true'}), throwsContract);
    });

    test('약관 재동의 계정은 context만으로 세션을 만들고 계정을 알 수 없는 세션은 이어 쓰지 않는다', () {
      final context = {
        'accessCondition': 'ACTIVE',
        'officeId': 3,
        'officeName': '가나다 공인중개사사무소',
        'role': 'OWNER',
        'roleGroup': 'OWNER',
        'reconsentRequired': true,
      };
      final session = SessionInfo.fromContextOnly(context);
      expect(session.reconsentRequired, true);
      expect(session.identityKnown, false);
      expect(session.displayName, isEmpty);
      expect(session.canViewBusinessData, false);
      expect(shellTabsFor(session).map((t) => t.label), ['홈', '더보기']);
      // 재동의가 필요하다고 알려 주지 않는 context는 me를 못 받은 이유를 설명하지 못하므로 계약 오류다.
      expect(
        () => SessionInfo.fromContextOnly({...context, 'reconsentRequired': false}),
        throwsContract,
      );
      expect(() => SessionInfo.fromContextOnly({...context}..remove('reconsentRequired')), throwsContract);
      expect(session.continuesAccessOf(session), false);
    });

    test('같은 계정이어도 사무소·역할·접근 상태·재동의가 바뀌면 이어 쓰지 않는다', () {
      SessionInfo s({
        String condition = 'ACTIVE',
        String role = 'AGENT',
        int office = 3,
        bool reconsent = false,
      }) =>
          parse({
            'accessCondition': condition,
            'role': role,
            'roleGroup': role == 'OWNER' ? 'OWNER' : 'STAFF',
            'officeId': office,
            'reconsentRequired': reconsent,
          });
      final base = s();
      expect(base.continuesAccessOf(s()), true);
      expect(base.accessKey, s().accessKey);
      expect(base.continuesAccessOf(s(role: 'DEPUTY')), false);
      expect(base.continuesAccessOf(s(role: 'OWNER')), false);
      expect(base.continuesAccessOf(s(office: 4)), false);
      expect(base.continuesAccessOf(s(condition: 'PAYMENT_OVERDUE')), false);
      expect(base.continuesAccessOf(s(reconsent: true)), false);
    });

    test('접근 상태·역할별 탭과 업무 데이터 접근', () {
      SessionInfo s(
        String condition, {
        String? role = 'OWNER',
        bool reconsent = false,
      }) =>
          parse({
            'accessCondition': condition,
            'role': role,
            'officeId': role == null ? null : 3,
            'reconsentRequired': reconsent,
          });
      List<String> tabs(SessionInfo session) => shellTabsFor(session).map((t) => t.label).toList();

      expect(tabs(s('ACTIVE')), ['홈', '매물', '고객', '방문 조율', '더보기']);
      expect(tabs(s('ACTIVE', role: 'AGENT')), ['홈', '매물', '고객', '방문 조율', '더보기']);
      expect(tabs(s('ACTIVE', role: 'DEPUTY')), ['홈', '방문 조율', '더보기']);
      expect(s('ACTIVE', role: 'DEPUTY').canViewBusinessData, true);
      expect(tabs(s('PAYMENT_OVERDUE')), ['홈', '매물', '고객', '방문 조율', '더보기']);
      expect(s('PAYMENT_OVERDUE').isReadOnlyOffice, true);
      expect(s('ACTIVE').isReadOnlyOffice, false);
      for (final condition in [
        'PRE_VERIFICATION',
        'OFFICE_UNDER_REVIEW',
        'VERIFIED_UNPAID',
        'AUTH_REVOKED',
        'REMOVED',
        'RETURN_EXPIRED',
        'SOMETHING_NEW',
      ]) {
        expect(tabs(s(condition)), ['홈', '더보기'], reason: condition);
        expect(s(condition).canViewBusinessData, false, reason: condition);
      }
      expect(tabs(s('ACTIVE', reconsent: true)), ['홈', '더보기']);
      expect(tabs(s('ACTIVE', role: null)), ['홈', '더보기']);
      expect(tabs(s('ACTIVE', role: 'SOMETHING')), ['홈', '더보기']);
      expect(
        shellTabsFor(s('ACTIVE')).map((t) => t.label),
        contains('방문 조율'),
        reason: '조율 목록을 열 수 있는 직원에게 탭을 보인다',
      );
    });
  });
}
