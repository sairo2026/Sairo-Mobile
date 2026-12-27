import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/foundation.dart' show visibleForTesting;

import '../../core/api_client.dart';
import '../../core/api_error.dart';
import '../../core/format.dart';
import '../../core/paged_list.dart';
import '../../core/wire.dart';

String? dealTypeLabel(String dealType) => switch (dealType) {
      'SALE' => '매매',
      'JEONSE' => '전세',
      'MONTHLY' => '월세',
      _ => null,
    };

String? offerStatusLabel(String status) => switch (status) {
      'AVAILABLE' => '거래 가능',
      'NEGOTIATING' => '협의 중',
      'COMPLETED' => '완료',
      'WITHDRAWN' => '철회',
      _ => null,
    };

String? occupancyLabel(String status) => switch (status) {
      'VACANT' => '공실',
      'OWNER_OCCUPIED' => '소유자 거주',
      'TENANT_OCCUPIED' => '임차인 거주',
      'UNKNOWN' => '미확인',
      _ => null,
    };

/// 거래 제안 한 건. 금액은 원 단위이고 거래 유형에 필요한 값만 쓴다.
class PropertyOffer {
  const PropertyOffer({
    required this.dealType,
    required this.status,
    this.salePrice,
    this.depositAmount,
    this.monthlyRentAmount,
  });

  final String dealType;
  final String status;
  final int? salePrice;
  final int? depositAmount;
  final int? monthlyRentAmount;

  /// 알 수 없는 거래 유형이면 금액을 읽을 수 없어 null이다.
  String? get priceText => switch (dealType) {
        'SALE' => formatWon(salePrice),
        'JEONSE' => formatWon(depositAmount),
        'MONTHLY' =>
          '${formatWon(depositAmount)} / ${formatWon(monthlyRentAmount)}',
        _ => null,
      };

  /// 예: `월세 1,000만원 / 50만원 · 거래 가능`. 거래 유형을 모르면 null이라 표시하지 않는다.
  String? get summaryText {
    final deal = dealTypeLabel(dealType);
    final price = priceText;
    if (deal == null || price == null) {
      return null;
    }
    final state = offerStatusLabel(status);
    return state == null ? '$deal $price' : '$deal $price · $state';
  }

  factory PropertyOffer.fromJson(Object? raw) {
    final json = asObject(raw);
    return PropertyOffer(
      dealType: reqString(json, 'dealType'),
      status: reqString(json, 'status'),
      salePrice: optAmount(json, 'salePrice'),
      depositAmount: optAmount(json, 'depositAmount'),
      monthlyRentAmount: optAmount(json, 'monthlyRentAmount'),
    );
  }
}

/// 매물 목록의 한 건(`POST /api/properties/slice`의 items).
class PropertySummary {
  const PropertySummary({
    required this.propertyId,
    required this.name,
    required this.categoryName,
    required this.registrationStage,
    required this.occupancyStatus,
    required this.ownerNames,
    required this.occupantNames,
    required this.offers,
    this.address,
    this.addressDetail,
    this.managingMemberName,
    this.leaseEndDate,
  });

  final int propertyId;
  final String name;
  final String categoryName;

  /// `DRAFT`(임시저장)·`ACTIVE`.
  final String registrationStage;
  final String occupancyStatus;
  final List<String> ownerNames;
  final List<String> occupantNames;
  final List<PropertyOffer> offers;
  final String? address;
  final String? addressDetail;
  final String? managingMemberName;
  final DateTime? leaseEndDate;

  bool get isDraft => registrationStage == 'DRAFT';

  String? get fullAddress {
    final parts = [address, addressDetail].whereType<String>();
    return parts.isEmpty ? null : parts.join(' ');
  }

  factory PropertySummary.fromJson(Object? raw) {
    final json = asObject(raw);
    return PropertySummary(
      propertyId: reqId(json, 'propertyId'),
      name: reqText(json, 'name'),
      categoryName: reqString(json, 'categoryName').trim(),
      registrationStage: reqString(json, 'registrationStage'),
      occupancyStatus: reqString(json, 'occupancyStatus'),
      ownerNames: reqStringList(json, 'ownerNames'),
      occupantNames: reqStringList(json, 'occupantNames'),
      offers: reqList(json, 'activeOfferSummary', PropertyOffer.fromJson),
      address: optString(json, 'address'),
      addressDetail: optString(json, 'addressDetail'),
      managingMemberName: optString(json, 'managingMemberName'),
      leaseEndDate: optDate(json, 'leaseEndDate'),
    );
  }
}

/// 소유자·점유자 연결 한 건(매물 상세).
class PropertyParty {
  const PropertyParty({
    this.customerId,
    required this.customerName,
    required this.role,
    required this.startDate,
    this.endDate,
  });

  final int? customerId;
  final String customerName;

  /// `OWNER`·`OCCUPANT`.
  final String role;
  final DateTime startDate;
  final DateTime? endDate;

  String? get roleLabel => switch (role) {
        'OWNER' => '소유자',
        'OCCUPANT' => '점유자',
        _ => null,
      };

  factory PropertyParty.fromJson(Object? raw) {
    final json = asObject(raw);
    return PropertyParty(
      customerId: optId(json, 'customerId'),
      customerName: reqText(json, 'customerName'),
      role: reqString(json, 'role'),
      startDate: reqDate(json, 'startDate'),
      endDate: optDate(json, 'endDate'),
    );
  }
}

/// 매물 상세(`GET /api/properties/{id}`). 화면에 쓰는 값만 읽고 사진·사용자 정의 항목·방문·계약은 이번 범위에서 읽지 않는다.
class PropertyDetail {
  const PropertyDetail({
    required this.propertyId,
    required this.name,
    required this.categoryName,
    required this.registrationStage,
    required this.occupancyStatus,
    required this.moveInNegotiable,
    required this.offers,
    required this.parties,
    this.address,
    this.addressDetail,
    this.managingMemberName,
    this.exclusiveAreaSqm,
    this.supplyAreaSqm,
    this.moveInDate,
    this.maintenanceFeeAmount,
    this.maintenanceFeeItems,
    this.description,
    this.memo,
    this.leaseEndDate,
    this.archived = false,
  });

  final int propertyId;
  final String name;
  final String categoryName;
  final String registrationStage;
  final String occupancyStatus;
  final bool moveInNegotiable;
  final List<PropertyOffer> offers;
  final List<PropertyParty> parties;
  final String? address;
  final String? addressDetail;
  final String? managingMemberName;
  final num? exclusiveAreaSqm;
  final num? supplyAreaSqm;
  final DateTime? moveInDate;
  final int? maintenanceFeeAmount;
  final String? maintenanceFeeItems;
  final String? description;
  final String? memo;
  final DateTime? leaseEndDate;
  final bool archived;

  bool get isDraft => registrationStage == 'DRAFT';

  factory PropertyDetail.fromJson(Object? raw) {
    final json = asObject(raw);
    return PropertyDetail(
      propertyId: reqId(json, 'propertyId'),
      name: reqText(json, 'name'),
      categoryName: reqString(json, 'categoryName').trim(),
      registrationStage: reqString(json, 'registrationStage'),
      occupancyStatus: reqString(json, 'occupancyStatus'),
      moveInNegotiable: reqBool(json, 'moveInNegotiable'),
      offers: reqList(json, 'offers', PropertyOffer.fromJson),
      parties: reqList(json, 'ownerOccupants', PropertyParty.fromJson),
      address: optString(json, 'address'),
      addressDetail: optString(json, 'addressDetail'),
      managingMemberName: optString(json, 'managingMemberName'),
      exclusiveAreaSqm: optNonNegativeNum(json, 'exclusiveAreaSqm'),
      supplyAreaSqm: optNonNegativeNum(json, 'supplyAreaSqm'),
      moveInDate: optDate(json, 'moveInDate'),
      maintenanceFeeAmount: optAmount(json, 'maintenanceFeeAmount'),
      maintenanceFeeItems: optString(json, 'maintenanceFeeItems'),
      description: optString(json, 'description'),
      memo: optString(json, 'memo'),
      leaseEndDate: optDate(json, 'leaseEndDate'),
      archived: optInstant(json, 'deletedAt') != null,
    );
  }
}

class PropertyRepository {
  const PropertyRepository(this._client);

  final ApiClient _client;

  static const pageSize = 25;

  /// 검색어는 URL이 아니라 요청 본문(`criteria`)으로만 보낸다. [cursor]가 있으면 `page`는 보내지 않는다.
  Future<PageResult<PropertySummary>> list({
    required String keyword,
    String? cursor,
    required CancelToken cancel,
  }) async {
    final trimmed = keyword.trim();
    final response = await _client.send(
      'POST',
      '/api/properties/slice',
      data: {
        'criteria': {if (trimmed.isNotEmpty) 'keyword': trimmed},
        'size': pageSize,
        'cursor': ?cursor,
      },
      cancelToken: cancel,
    );
    return parsePropertySlice(response.data);
  }

  Future<PropertyDetail> detail(int propertyId, CancelToken cancel) async {
    final response = await _client.send(
      'GET',
      '/api/properties/$propertyId',
      cancelToken: cancel,
    );
    final property = PropertyDetail.fromJson(response.data);
    if (property.propertyId != propertyId) throw ApiError.contract();
    return property;
  }
}

@visibleForTesting
PageResult<PropertySummary> parsePropertySlice(Object? body) =>
    parseSlicePage(body, PropertySummary.fromJson);
