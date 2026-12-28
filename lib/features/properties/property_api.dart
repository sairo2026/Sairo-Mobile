import 'package:dio/dio.dart' show CancelToken, FormData;
import 'package:flutter/foundation.dart' show visibleForTesting;

import '../../core/api_client.dart';
import '../../core/api_error.dart';
import '../../core/format.dart';
import '../../core/paged_list.dart';
import '../../core/wire.dart';
import 'building_data.dart';
import 'property_photo.dart';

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

/// 매물 상세(`GET /api/properties/{id}`). 화면에 쓰는 값만 읽고 사용자 정의 항목·방문·계약은 이번 범위에서 읽지 않는다.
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
    this.photos = const [],
    this.storedPhotos = const [],
    this.officeId,
    this.version,
    this.managingMembershipId,
    this.address,
    this.addressDetail,
    this.managingMemberName,
    this.exclusiveAreaSqm,
    this.supplyAreaSqm,
    this.landAreaSqm,
    this.grossFloorAreaSqm,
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
  final List<PropertyPhoto?> photos;
  final List<StoredPhoto> storedPhotos;
  final int? officeId;
  final int? version;
  final int? managingMembershipId;
  final String? address;
  final String? addressDetail;
  final String? managingMemberName;
  final num? exclusiveAreaSqm;
  final num? supplyAreaSqm;
  final num? landAreaSqm;
  final num? grossFloorAreaSqm;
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
    final id = reqId(json, 'propertyId');
    final office = optId(json, 'officeId');
    // PropertyDetailResponse.PhotoItem에는 사무소 번호가 없다.
    // 상세 내부에서만 부모의 번호를 쓰며, 명시된 null이나 다른 번호는 덮어쓰지 않는다.
    final rawPhotos = json['photos'];
    final photos = rawPhotos is List
        ? [
            for (final raw in rawPhotos.take(21))
              if (raw is Json && !raw.containsKey('officeId'))
                <String, dynamic>{...raw, 'officeId': office}
              else
                raw,
          ]
        : null;
    // 갤러리의 부분 표시와 달리 저장 대사는 전체 목록이 일관될 때만 허용한다.
    final identities = [
      if (photos != null && photos.length <= 20)
        for (final photo in photos)
          ?PropertyPhoto.identity(photo, propertyId: id, officeId: office),
    ];
    final consistent = photos != null &&
        identities.length == photos.length &&
        identities.map((p) => p.id).toSet().length == identities.length &&
        identities.map((p) => p.objectKey).toSet().length == identities.length;
    return PropertyDetail(
      storedPhotos: consistent ? identities : const [],
      photos: [
        if (photos != null)
          for (final photo in photos.take(20))
            PropertyPhoto.parse(photo, propertyId: id, officeId: office),
      ],
      officeId: office,
      version: optId(json, "version"),
      managingMembershipId: optId(json, "managingMembershipId"),
      propertyId: id,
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
      landAreaSqm: optNonNegativeNum(json, 'landAreaSqm'),
      grossFloorAreaSqm: optNonNegativeNum(json, 'grossFloorAreaSqm'),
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

typedef PropertyCategory = ({int id, String name, bool active});

/// 주소 중복 사유는 조회 응답에 포함되지 않는다. 사용자 입력값을 지우는 변경도 키의 존재를 확인한다.
bool matchesPropertyChanges(Json saved, Json patch) => patch.entries.every(
  (entry) =>
      entry.key == 'duplicateOverrideReason' ||
      (saved.containsKey(entry.key) && saved[entry.key] == entry.value),
);

Json editableProperty(PropertyDetail? property) => {
  'name': property?.name,
  'address': property?.address,
  'addressDetail': property?.addressDetail,
  'exclusiveAreaSqm': property?.exclusiveAreaSqm,
  'supplyAreaSqm': property?.supplyAreaSqm,
  'landAreaSqm': property?.landAreaSqm,
  'grossFloorAreaSqm': property?.grossFloorAreaSqm,
  'description': property?.description,
  'memo': property?.memo,
};

typedef AddressCandidate = ({String road, String? jibun});

enum PropertySearchScope {
  all('전체 매물'),
  available('거래 가능'),
  draft('임시저장만');

  const PropertySearchScope(this.label);
  final String label;
}

class PropertyRepository {
  const PropertyRepository(this._client);

  final ApiClient _client;

  static const pageSize = 25;

  /// 검색어는 URL이 아니라 요청 본문(`criteria`)으로만 보낸다. [cursor]가 있으면 `page`는 보내지 않는다.
  Future<PageResult<PropertySummary>> list({
    required String keyword,
    int? officeId,
    PropertySearchScope scope = PropertySearchScope.all,
    String? cursor,
    required CancelToken cancel,
  }) async {
    final trimmed = keyword.trim();
    final response = await _client.send(
      'POST',
      '/api/properties/slice',
      requireXsrf: true,
      data: {
        'criteria': {
          if (trimmed.isNotEmpty) 'keyword': trimmed,
          if (scope == PropertySearchScope.available)
            'searchScope': 'AVAILABLE',
          if (scope == PropertySearchScope.draft) 'registrationStage': 'DRAFT',
        },
        'size': pageSize,
        'cursor': ?cursor,
      },
      cancelToken: cancel,
    );
    verifySliceOffice(response.data, officeId);
    return parsePropertySlice(response.data);
  }

  Future<bool> buildingAvailable(CancelToken token) async {
    final result = await _client.send(
      'GET',
      '/api/public/launch-availability',
      cancelToken: token,
    );
    return asObject(result.data)['buildingLookupAvailable'] == true;
  }

  Future<BuildingPage> buildingLookup(
    String path,
    Json body,
    CancelToken token,
  ) async {
    if (!const {'search', 'register', 'units', 'unit-area'}.contains(path)) {
      throw ApiError.contract();
    }
    final result = await _client.send(
      'POST',
      '/api/addresses/buildings/$path',
      data: body,
      cancelToken: token,
      requireXsrf: true,
    );
    return parseBuildingPage(
      result.data,
      page: path == 'search' ? reqCount(body, 'page') : null,
    );
  }

  Future<List<AddressCandidate>> searchAddresses(
    String query,
    CancelToken token,
  ) async {
    final response = await _client.send(
      'POST',
      '/api/addresses/search',
      data: {'query': query},
      cancelToken: token,
      requireXsrf: true,
    );
    final row = asObject(response.data);
    if (!reqBool(row, 'available')) {
      throw const ApiError(
        statusCode: 503,
        code: 'ADDRESS_UNAVAILABLE',
        message: '',
      );
    }
    final items = reqList(row, 'items', (raw) {
      final item = asObject(raw);
      final road = reqText(item, 'roadAddress');
      final jibun = optString(item, 'jibunAddress');
      if (road.length > 300 || (jibun?.length ?? 0) > 300) {
        throw ApiError.contract();
      }
      return (road: road, jibun: jibun);
    });
    if (items.length > 20) throw ApiError.contract();
    return items;
  }

  Future<List<PropertyCategory>> categories(CancelToken token) async {
    final response = await _client.send(
      'GET',
      '/api/property-categories',
      cancelToken: token,
    );
    final categories = reqList(asObject(response.data), 'items', (raw) {
      final item = asObject(raw);
      return (
        id: reqId(item, 'categoryId'),
        name: reqText(item, 'name'),
        active: reqBool(item, 'active'),
      );
    });
    if (categories.map((c) => c.id).toSet().length != categories.length) {
      throw ApiError.contract();
    }
    return categories.where((c) => c.active).toList();
  }

  Future<List<String>> duplicates(
    String address,
    String detail,
    int? exclude,
    CancelToken token,
  ) async {
    final response = await _client.send(
      'POST',
      '/api/properties/duplicate-check',
      data: {
        'address': address,
        if (detail.isNotEmpty) 'addressDetail': detail,
        'excludePropertyId': ?exclude,
      },
      cancelToken: token,
      requireXsrf: true,
    );
    return reqList(asObject(response.data), 'matches', (raw) {
      final item = asObject(raw);
      if (reqId(item, 'propertyId') == exclude) throw ApiError.contract();
      return [
        reqText(item, 'categoryName'),
        optString(item, 'address'),
        optString(item, 'addressDetail'),
      ].whereType<String>().join(' · ');
    });
  }

  Future<int> registerDraft(Json body, String key, int officeId) async {
    final response = await _client.send(
      'POST',
      '/api/properties',
      data: body,
      idempotencyKey: key,
      requireXsrf: true,
    );
    final row = asObject(response.data);
    if (reqId(row, 'officeId') != officeId ||
        reqString(row, 'registrationStage') != 'DRAFT') {
      throw ApiError.contract();
    }
    reqId(row, 'version');
    return reqId(row, 'propertyId');
  }

  Future<int> update(PropertyDetail original, Json patch) async {
    if (original.archived ||
        original.version == null ||
        original.officeId == null ||
        !(original.isDraft || original.registrationStage == 'ACTIVE')) {
      throw ApiError.contract();
    }
    final response = await _client.send(
      'PATCH',
      '/api/properties/${original.propertyId}',
      data: patch,
      ifMatch: original.version.toString(),
      requireXsrf: true,
    );
    // PATCH 응답에는 ownerOccupants 등 GET 전용 필드가 없으므로 변경한 값만 검증한다.
    final row = asObject(response.data);
    if (!_matchesSaved(row, original, patch)) {
      throw ApiError.contract();
    }
    return original.propertyId;
  }

  Future<bool> confirmPatch(
    PropertyDetail original,
    Json patch,
    CancelToken token,
  ) async {
    final response = await _client.send(
      'GET',
      '/api/properties/${original.propertyId}',
      cancelToken: token,
    );
    final row = asObject(response.data);
    return _matchesSaved(row, original, patch);
  }

  bool _matchesSaved(Json row, PropertyDetail original, Json patch) =>
      reqId(row, 'propertyId') == original.propertyId &&
      reqId(row, 'officeId') == original.officeId &&
      reqId(row, 'version') == original.version! + 1 &&
      reqString(row, 'registrationStage') ==
          (patch['registrationStage'] ?? original.registrationStage) &&
      row['deletedAt'] == null &&
      matchesPropertyChanges(row, patch);

  Future<int> uploadPhoto(
    PropertyDetail property,
    FormData body,
    CancelToken cancel,
  ) async {
    if (property.archived ||
        property.officeId == null ||
        property.photos.length >= 20) {
      throw ApiError.contract();
    }
    final result = await _client.send(
      'POST',
      '/api/properties/${property.propertyId}/photos',
      data: body,
      requireXsrf: true,
      cancelToken: cancel,
    );
    final saved = PropertyPhoto.identity(
      result.data,
      propertyId: property.propertyId,
      officeId: property.officeId,
    );
    if (result.statusCode != 201 || saved == null ||
        property.photos.any((item) => item?.id == saved.id) ||
        property.storedPhotos.any((item) => item.id == saved.id || item.objectKey == saved.objectKey)) {
      throw ApiError.contract();
    }
    final preview = PropertyPhoto.parse(
      result.data,
      propertyId: property.propertyId,
      officeId: property.officeId,
    );
    if (preview == null) {
      // 미리보기가 없어도 등록됐을 수 있다. 후속 조회 실패는 쓰기 결과 미확정으로 처리한다.
      try {
        final fresh = await detail(property.propertyId, cancel);
        if (property.photos.length != property.storedPhotos.length ||
            fresh.officeId != property.officeId ||
            fresh.storedPhotos.where((p) => p.id == saved.id || p.objectKey == saved.objectKey).singleOrNull != saved) {
          throw ApiError.contract();
        }
      } on ApiError {
        throw ApiError.contract();
      }
    }
    return saved.id;
  }

  Future<PropertyDetail> detail(int propertyId, CancelToken cancel) async {
    final response = await _client.send(
      'GET',
      '/api/properties/$propertyId',
      cancelToken: cancel,
    );
    if (response.statusCode != 200) throw ApiError.contract();
    final property = PropertyDetail.fromJson(response.data);
    if (property.propertyId != propertyId) throw ApiError.contract();
    return property;
  }
}

@visibleForTesting
PageResult<PropertySummary> parsePropertySlice(Object? body) =>
    parseSlicePage(body, PropertySummary.fromJson);
