// 서버 DTO와 같은 모양의 시험용 응답 본문.

Map<String, Object?> visit({Object? id = 1, Object? at, Object? customer = '홍길동'}) => {
      'scheduleItemId': id,
      'coordinationId': 9,
      'scheduledStartAt': at ?? '2026-12-27T14:30:00+09:00',
      'propertyAddress': '서울 강남구 테헤란로 1',
      'customerName': customer,
    };

Map<String, Object?> openTask({
  Object? id = 1,
  Object? due = '2026-12-27',
  Object? status = 'TODO',
  Object? overdue = false,
}) =>
    {
      'taskId': id,
      'title': '계약서 확인',
      'dueDate': due,
      'status': status,
      'assigneeMembershipId': 5,
      'assigneeName': '김하나',
      'overdue': overdue,
      'sourceType': 'MANUAL',
      'sourceId': null,
    };

Map<String, Object?> home({List<Object?>? visits, Object? count, List<Object?>? tasks}) => {
      'todayScheduledVisits': visits ?? [visit()],
      'todayScheduledVisitCount': count ?? (visits ?? [visit()]).length,
      'openTasks': tasks ?? [openTask()],
      'unreadNotificationCount': 0,
    };

Map<String, Object?> taskItem({
  Object? id = 1,
  Object? due = '2026-12-27',
  Object? time,
  Object? status = 'TODO',
  Object? memo,
}) =>
    {
      'taskId': id,
      'title': '잔금 일정 확인',
      'assigneeMembershipId': 5,
      'assigneeName': '김하나',
      'dueDate': due,
      'dueTime': time,
      'relatedCustomerId': null,
      'relatedCustomerName': null,
      'relatedPropertyId': null,
      'relatedPropertyName': null,
      'memo': memo,
      'completedAt': null,
      'status': status,
      'sourceType': 'MANUAL',
      'sourceId': null,
      'officeId': 3,
      'version': 1,
    };

Map<String, Object?> customerItem({Object? name = '홍길동', Object? phone = '010-1234-5678', Object? roles}) => {
      'officeId': 3,
      'customerId': 7,
      'name': name,
      'isCorporation': false,
      'phone': phone,
      'roles': roles ?? ['DEMAND'],
      'deletedAt': null,
    };

Map<String, Object?> customerDetail({
  Object? status = 'ACTIVE',
  Object? merged,
  Object? deletedAt,
}) =>
    {
      'officeId': 3,
      'customerId': 7,
      'name': '홍길동',
      'isCorporation': false,
      'phone': null,
      'secondaryPhone': null,
      'email': null,
      'memo': null,
      'deletedAt': deletedAt,
      'status': status,
      'mergedIntoCustomerId': merged,
      'roles': ['OWNER'],
      'relatedProperties': [
        {'propertyId': 2, 'propertyName': '역삼 센터빌', 'role': 'OWNER'},
      ],
      'tasks': [
        {'taskId': 3, 'title': '연락', 'dueDate': '2026-12-30', 'status': 'TODO'},
      ],
    };

Map<String, Object?> propertyItem({Object? offers, Object? lease, Object? stage = 'ACTIVE'}) => {
      'officeId': 3,
      'propertyId': 2,
      'name': '역삼 센터빌 301호',
      'address': '서울 강남구 역삼동 1',
      'addressDetail': null,
      'categoryName': '오피스텔',
      'registrationStage': stage,
      'occupancyStatus': 'VACANT',
      'ownerNames': ['홍길동'],
      'occupantNames': <String>[],
      'leaseEndDate': lease,
      'activeOfferSummary': offers ??
          [
            {
              'dealType': 'MONTHLY',
              'status': 'AVAILABLE',
              'salePrice': null,
              'depositAmount': 10000000,
              'monthlyRentAmount': 500000,
              'premiumAmount': null,
            },
          ],
    };

Map<String, Object?> propertyDetail({Object? area, Object? negotiable = true}) => {
      'officeId': 3,
      'propertyId': 2,
      'name': '역삼 센터빌 301호',
      'address': null,
      'categoryName': '오피스텔',
      'registrationStage': 'ACTIVE',
      'occupancyStatus': 'UNKNOWN',
      'exclusiveAreaSqm': area,
      'moveInNegotiable': negotiable,
      'offers': <Object?>[],
      'ownerOccupants': [
        {
          'customerName': '홍길동',
          'role': 'OWNER',
          'startDate': '2020-01-01',
          'endDate': null,
        },
      ],
    };


/// 고객·매물 `POST .../slice` 응답.
Map<String, Object?> sliceBody(
  List<Object?> items, {
  Object? hasNext = false,
  Object? next,
}) =>
    {
      'items': items,
      'page': 0,
      'size': 25,
      'hasNext': hasNext,
      'nextCursor': next,
      'prevCursor': null,
      'hasPrevious': false,
    };

/// `GET /api/tasks` 응답.
Map<String, Object?> taskPageBody(
  List<Object?> items, {
  int page = 0,
  int size = 25,
  int total = 0,
}) =>
    {'items': items, 'page': page, 'size': size, 'totalElements': total};
