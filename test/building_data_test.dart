import 'package:flutter_test/flutter_test.dart';
import 'package:sairo_mobile/core/api_error.dart';
import 'package:sairo_mobile/features/properties/building_data.dart';

void main() {
  final building = <String, dynamic>{
    'buildingKey': '1234567890123456789012345',
    'roadAddress': '가상로 10',
  };
  final body = <String, dynamic>{
    'source': 'OFFICIAL',
    'available': true,
    'status': 'OK',
    'items': [building],
    'page': 0,
    'hasNext': true,
  };
  final ledger = <String, dynamic>{
    'dongName': '가동',
    'landArea': {'sqm': 150, 'pyeong': 45.38},
    'grossFloorArea': {'sqm': 200},
  };
  final unit = <String, dynamic>{'dongName': '가동', 'unitName': '101호'};
  final area = <String, dynamic>{
    ...unit,
    'exclusiveArea': {'sqm': 81.12, 'pyeong': 24.54},
    'supplyArea': {'reasonCode': 'AMBIGUOUS', 'sqm': 90},
  };
  test('공식 자료와 요청한 쪽만 받고 빈 쪽의 다음 표시를 유지한다', () {
    expect(parseBuildingPage({...body, 'items': []}, page: 0).hasNext, isTrue);
    expect(() => parseBuildingPage(body, page: 1), throwsA(isA<ApiError>()));
    expect(
      () => parseBuildingPage({...body, 'source': 'OTHER'}, page: 0),
      throwsA(isA<ApiError>()),
    );
    expect(
      () => parseBuildingPage({...body, 'available': false}, page: 0),
      throwsA(isA<BuildingLookupError>()),
    );
  });
  test('건물 주소와 호실이 일치하는 온전한 자료만 제안한다', () {
    expect(
      () =>
          buildingPreview(building, {...ledger, 'roadAddress': '다른로 1'}, null),
      throwsA(isA<BuildingLookupError>()),
    );
    for (final row in [
      <String, dynamic>{...area, 'unitName': '102호'},
      <String, dynamic>{...area, 'dongName': '나동'},
    ]) {
      expect(
        () => confirmUnit(unit, (
          items: [row],
          hasNext: false,
          complete: true,
        ), ledger),
        throwsA(isA<BuildingLookupError>()),
      );
    }
    expect(
      () => confirmUnit(unit, (
        items: [area],
        hasNext: false,
        complete: false,
      ), ledger),
      throwsA(isA<BuildingLookupError>()),
    );
    expect(
      () => confirmUnit(unit, (
        items: [area, area],
        hasNext: false,
        complete: true,
      ), ledger),
      throwsA(isA<BuildingLookupError>()),
    );
    final exact = confirmUnit(unit, (
      items: [area],
      hasNext: false,
      complete: true,
    ), ledger);
    final proposed = buildingPreview(building, ledger, exact);
    expect(proposed['exclusiveAreaSqm']!.value, '81.12');
    expect(proposed['exclusiveAreaSqm']!.display, contains('24.54평'));
    expect(proposed.containsKey('supplyAreaSqm'), isFalse);
    expect(proposed['grossFloorAreaSqm']!.value, '200.00');
    expect(proposed['landAreaSqm']!.value, '150.00');
    expect(proposed['addressDetail']!.value, '가동 101호');
  });

  test('공식 정밀값을 임의 반올림하지 않고 수동 검수와 모호성 사유를 표시한다', () {
    final exact = {
      ...area,
      'exclusiveArea': {'sqm': 84.1234},
    };
    final values = buildingPreview(building, ledger, exact);
    expect(values.containsKey('exclusiveAreaSqm'), isFalse);
    final notes = buildingAreaNotes(ledger, exact, values).join(' ');
    expect(notes, contains('84.1234㎡'));
    expect(notes, contains('여러 건'));
    expect(
      buildingAreaNotes(ledger, null, buildingPreview(building, ledger, null)),
      isEmpty,
    );
  });
}
