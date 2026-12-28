import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/foundation.dart' show visibleForTesting;

import '../../core/api_client.dart';
import '../../core/api_error.dart';
import '../../core/paged_list.dart';
import '../../core/wire.dart';
import '../auth/session_info.dart';
import '../tasks/task_api.dart';

/// 고객 역할 표시 이름. 이 앱이 모르는 값이면 null이라 표시하지 않는다.
String? customerRoleLabel(String role) => switch (role) {
      'DEMAND' => '수요 고객',
      'OWNER' => '소유자',
      'OCCUPANT' => '점유자',
      'OTHER' => '기타',
      _ => null,
    };

/// 고객 목록의 한 건(`POST /api/customers/slice`의 items).
class CustomerSummary {
  const CustomerSummary({
    required this.customerId,
    required this.name,
    required this.isCorporation,
    required this.roles,
    this.phone,
    this.archived = false,
  });

  final int customerId;
  final String name;
  final bool isCorporation;
  final List<String> roles;

  /// 등록된 연락처가 없으면 null.
  final String? phone;
  final bool archived;

  factory CustomerSummary.fromJson(Object? raw) {
    final json = asObject(raw);
    return CustomerSummary(
      customerId: reqId(json, 'customerId'),
      name: reqText(json, 'name'),
      isCorporation: reqBool(json, 'isCorporation'),
      roles: reqStringList(json, 'roles'),
      phone: optString(json, 'phone'),
      archived: optInstant(json, 'deletedAt') != null,
    );
  }
}

/// 연관 매물 한 건(고객 상세).
class CustomerRelatedProperty {
  const CustomerRelatedProperty({
    required this.propertyId,
    required this.propertyName,
    required this.role,
  });

  final int propertyId;
  final String propertyName;

  /// `OWNER`·`OCCUPANT`·`INTEREST`.
  final String role;

  String? get roleLabel => switch (role) {
        'OWNER' => '소유',
        'OCCUPANT' => '점유',
        'INTEREST' => '관심',
        _ => null,
      };

  factory CustomerRelatedProperty.fromJson(Object? raw) {
    final json = asObject(raw);
    return CustomerRelatedProperty(
      propertyId: reqId(json, 'propertyId'),
      propertyName: reqText(json, 'propertyName'),
      role: reqString(json, 'role'),
    );
  }
}

/// 고객에게 걸린 업무 한 건(고객 상세).
class CustomerTask {
  const CustomerTask({
    required this.taskId,
    required this.title,
    required this.dueDate,
    required this.status,
  });

  final int taskId;
  final String title;
  final DateTime dueDate;
  final String status;

  String? get statusLabel => switch (status) {
        'TODO' => '미완료',
        'DONE' => '완료',
        'CANCELLED' => '취소',
        _ => null,
      };

  factory CustomerTask.fromJson(Object? raw) {
    final json = asObject(raw);
    return CustomerTask(
      taskId: reqId(json, 'taskId'),
      title: reqText(json, 'title'),
      dueDate: reqDate(json, 'dueDate'),
      status: reqString(json, 'status'),
    );
  }
}

/// 고객 상세(`GET /api/customers/{id}`). 화면에 쓰는 값만 읽는다.
class CustomerDetail {
  const CustomerDetail({
    required this.customerId,
    required this.name,
    required this.isCorporation,
    required this.status,
    required this.roles,
    required this.relatedProperties,
    required this.tasks,
    this.phone,
    this.secondaryPhone,
    this.email,
    this.memo,
    this.archived = false,
    this.mergedIntoCustomerId,
    this.officeId,
    this.version,
  });

  final int customerId;
  final String name;
  final bool isCorporation;

  /// `ACTIVE`·`ARCHIVED`·`MERGED`.
  final String status;
  final List<String> roles;
  final List<CustomerRelatedProperty> relatedProperties;
  final List<CustomerTask> tasks;
  final String? phone;
  final String? secondaryPhone;
  final String? email;
  final String? memo;
  final bool archived;
  final int? mergedIntoCustomerId;
  final int? officeId;
  final int? version;

  /// 다른 고객으로 합쳐진 고객. 서버는 200으로 이 상태와 합쳐진 고객 번호를 돌려준다.
  bool get merged => status == 'MERGED';

  factory CustomerDetail.fromJson(Object? raw) {
    final json = asObject(raw);
    final status = reqString(json, 'status');
    final mergedInto = optId(json, 'mergedIntoCustomerId');
    final deletedAt = optInstant(json, 'deletedAt');
    if (status == 'MERGED' && mergedInto == null) {
      throw ApiError.contract();
    }
    return CustomerDetail(
      customerId: reqId(json, 'customerId'),
      name: reqText(json, 'name'),
      isCorporation: reqBool(json, 'isCorporation'),
      status: status,
      roles: reqStringList(json, 'roles'),
      relatedProperties:
          reqList(json, 'relatedProperties', CustomerRelatedProperty.fromJson),
      tasks: reqList(json, 'tasks', CustomerTask.fromJson),
      phone: optString(json, 'phone'),
      secondaryPhone: optString(json, 'secondaryPhone'),
      email: optString(json, 'email'),
      memo: optString(json, 'memo'),
      archived: status == 'ARCHIVED' || deletedAt != null,
      mergedIntoCustomerId: mergedInto,
      officeId: optId(json, 'officeId'),
      version: optId(json, 'version'),
    );
  }
}

class CustomerRepository {
  const CustomerRepository(this._client);

  final ApiClient _client;

  static const pageSize = 25;

  /// 검색어는 URL이 아니라 요청 본문(`criteria`)으로만 보낸다. [cursor]가 있으면 `page`는 보내지 않는다.
  Future<PageResult<CustomerSummary>> list({
    required String keyword,
    int? officeId,
    String? cursor,
    required CancelToken cancel,
  }) async {
    final trimmed = keyword.trim();
    final response = await _client.send(
      'POST',
      '/api/customers/slice',
      requireXsrf:true,
      data: {
        'criteria': {if (trimmed.isNotEmpty) 'keyword': trimmed},
        'size': pageSize,
        'cursor': ?cursor,
      },
      cancelToken: cancel,
    );
    verifySliceOffice(response.data,officeId);
    return parseCustomerSlice(response.data);
  }

  Future<CustomerDetail> detail(int customerId, CancelToken cancel) async {
    final response = await _client.send(
      'GET',
      '/api/customers/$customerId',
      cancelToken: cancel,
    );
    final customer = CustomerDetail.fromJson(response.data);
    if (customer.customerId != customerId) throw ApiError.contract();
    return customer;
  }

  Future<int> myMembershipId(SessionInfo session, CancelToken cancel) async {
    final response = await _client.send('GET', '/api/memberships/me', cancelToken: cancel);
    return MyMembership.fromJson(response.data, session).membershipId;
  }

  Future<List<CustomerSummary>> duplicates(
      String name, String phone, int? excludeId, CancelToken cancel) async {
    final result = await _client.send('POST', '/api/customers/duplicate-candidates',
      data: {'name': name, 'phone': phone, 'excludeCustomerId': ?excludeId},
      requireXsrf: true, cancelToken: cancel);
    return reqList(asObject(result.data), 'items', CustomerSummary.fromJson);
  }

  Future<int> register(Json body, String key, int officeId) async {
    final result = await _client.send('POST', '/api/customers', data: body,
      idempotencyKey: key, requireXsrf: true);
    final row = asObject(result.data);
    if (reqId(row, 'officeId') != officeId || row['processingBasis'] != body['processingBasis']) {
      throw ApiError.contract();
    }
    return reqId(row, 'customerId');
  }

  Future<int> update(CustomerDetail original, Json changes) async {
    final id = original.customerId;
    if (original.version == null || original.officeId == null ||
        original.status != 'ACTIVE' || original.archived) {
      throw ApiError.contract();
    }
    final result = await _client.send('PATCH', '/api/customers/$id',
        data: changes, ifMatch: original.version.toString(), requireXsrf: true);
    final saved = CustomerDetail.fromJson(result.data);
    if (saved.customerId != id || saved.officeId != original.officeId || saved.version == null) {
      throw ApiError.contract();
    }
    return id;
  }
}

@visibleForTesting
PageResult<CustomerSummary> parseCustomerSlice(Object? body) =>
    parseSlicePage(body, CustomerSummary.fromJson);
