import '../../core/api_error.dart';
import '../../core/wire.dart';

const buildingFields = {
  'address': '도로명 주소',
  'addressDetail': '동·호수',
  'exclusiveAreaSqm': '전용면적',
  'supplyAreaSqm': '공급면적',
  'landAreaSqm': '대지면적',
  'grossFloorAreaSqm': '연면적',
};

const _areas = {
  'exclusiveAreaSqm': 'exclusiveArea',
  'supplyAreaSqm': 'supplyArea',
  'landAreaSqm': 'landArea',
  'grossFloorAreaSqm': 'grossFloorArea',
};

class BuildingLookupError implements Exception {
  const BuildingLookupError(this.message);
  final String message;
}

typedef BuildingPage = ({List<Json> items, bool hasNext, bool complete});

BuildingPage parseBuildingPage(Object? raw, {int? page}) {
  final body = asObject(raw);
  if (body['source'] != 'OFFICIAL') throw ApiError.contract();
  if (body['status'] == 'RATE_LIMITED') {
    throw const BuildingLookupError('조회 횟수를 초과했습니다. 잠시 후 다시 시도해 주세요.');
  }
  if (body['available'] != true ||
      (body['status'] != 'OK' && body['status'] != 'NOT_FOUND')) {
    throw const BuildingLookupError('지금은 공식 자료를 조회할 수 없습니다. 직접 입력해 주세요.');
  }
  if (page != null && body['page'] != null && reqCount(body, 'page') != page) {
    throw ApiError.contract();
  }
  final rows = reqList(body, 'items', asObject);
  if (body['status'] == 'NOT_FOUND' && rows.isNotEmpty) {
    throw ApiError.contract();
  }
  for (final item in rows) {
    if (page != null) {
      if (!RegExp(r'^\d{25}$').hasMatch(reqString(item, 'buildingKey')) ||
          reqText(item, 'roadAddress').length > 300) {
        throw ApiError.contract();
      }
    }
    for (final key in [
      'buildingName',
      'dongName',
      'unitName',
      'roadAddress',
      'jibunAddress',
      'ledgerKind',
    ]) {
      optString(item, key);
    }
  }
  return (
    items: rows,
    hasNext: body['hasNext'] == true,
    complete: body['complete'] == true,
  );
}

bool sameBuildingAddress(Json building, Json ledger) {
  String? clean(Json row, String key) =>
      optString(row, key)?.replaceAll(RegExp(r'\s+'), ' ');
  for (final key in ['roadAddress', 'jibunAddress']) {
    final a = clean(building, key);
    final b = clean(ledger, key);
    if (a != null && b != null && a != b) return false;
  }
  return true;
}

Json confirmUnit(Json unit, BuildingPage page, Json? ledger) {
  const error = BuildingLookupError(
    '호실이 하나로 확인되지 않습니다. 동·호수를 확인하거나 직접 입력해 주세요.',
  );
  if (!page.complete || page.items.length != 1) throw error;
  final match = page.items.single;
  if (reqText(unit, 'unitName') != match['unitName']) throw error;
  for (final field in ['buildingName', 'dongName']) {
    for (final expected in [unit[field], ledger?[field]]) {
      if (expected != null && expected != match[field]) throw error;
    }
  }
  return match;
}

typedef BuildingValue = ({String value, String display});
Map<String, BuildingValue> buildingPreview(
  Json building,
  Json? ledger,
  Json? area,
) {
  if (ledger != null && !sameBuildingAddress(building, ledger)) {
    throw const BuildingLookupError('검색 주소와 건축물대장 주소가 다릅니다. 다른 동을 선택해 주세요.');
  }
  final road = reqText(building, 'roadAddress');
  final fields = <String, BuildingValue>{
    'address': (value: road, display: road),
  };
  final detail = [
    optString(area ?? ledger ?? {}, 'dongName'),
    if (area != null) reqText(area, 'unitName'),
  ].whereType<String>().join(' ');
  if (detail.isNotEmpty && detail.length <= 100) {
    fields['addressDetail'] = (value: detail, display: detail);
  }
  for (final entry in _areas.entries) {
    final source =
        entry.key == 'exclusiveAreaSqm' || entry.key == 'supplyAreaSqm'
        ? area
        : ledger;
    final value = source?[entry.value];
    if (value is! Json || value['reasonCode'] != null) continue;
    final sqm = value['sqm'];
    if (sqm is! num || !sqm.isFinite || sqm <= 0 || sqm > 9999999999.99) {
      continue;
    }
    final text = sqm.toStringAsFixed(2);
    if (num.parse(text) != sqm) continue;
    final py = value['pyeong'];
    fields[entry.key] = (
      value: text,
      display: py is num && py.isFinite && py >= 0 ? '$text㎡ · $py평' : '$text㎡',
    );
  }
  return fields;
}

List<String> buildingAreaNotes(
  Json? ledger,
  Json? area,
  Map<String, BuildingValue> proposed,
) {
  final notes = <String>[];
  for (final entry in _areas.entries) {
    if (proposed.containsKey(entry.key)) {
      continue;
    }
    final source =
        entry.key == 'exclusiveAreaSqm' || entry.key == 'supplyAreaSqm'
        ? area
        : ledger;
    if (source == null) {
      continue;
    }
    final field = source[entry.value];
    final label = buildingFields[entry.key];
    final value = field is Json ? field['sqm'] : null;
    if (field is Json && field['reasonCode'] == 'AMBIGUOUS') {
      notes.add('$label · 공식 자료가 여러 건입니다. 확인 후 직접 입력해 주세요.');
    } else if (value is num && value > 0 && value.isFinite) {
      notes.add('$label · 공식값 $value㎡. 저장 범위와 소수 둘째 자리까지 확인하여 직접 입력해 주세요.');
    } else {
      notes.add('$label · 제공된 면적이 없습니다. 직접 입력해 주세요.');
    }
  }
  return notes;
}
