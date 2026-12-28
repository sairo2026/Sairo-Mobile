import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:sairo_mobile/features/properties/property_gallery.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sairo_mobile/features/properties/property_api.dart';
import 'package:sairo_mobile/features/properties/property_photo.dart';

import 'support/fixtures.dart';

const _key = 'properties/2/4abdcd41-09b2-4b69-8501-acb3c31048e1.jpg';
const _url =
    'https://fixture.s3.ap-northeast-2.amazonaws.com/$_key?X-Amz-Signature=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
const _data = <String, Object?>{
  'photoId': 42,
  'officeId': 3,
  'description': '합성 썸네일',
  'objectKey': _key,
  'url': _url,
  'urlExpiresAt': '2000-11-01T10:00:00+09:00',
};

PropertyPhoto? parse(Map<String, Object?> values) =>
    PropertyPhoto.parse({..._data, ...values}, propertyId: 2, officeId: 3);

void main() {
  test('상세 목록의 사진만 부모의 사무소 번호를 사용하고 명시된 값과 업로드 응답은 그대로 검증한다', () {
    final nested = Map.of(_data)..remove('officeId');
    final item = PropertyDetail.fromJson({
      ...propertyDetail(),
      'officeId': 3,
      'propertyId': 2,
      'photos': [nested],
    });
    expect(item.storedPhotos.single, (id: 42, objectKey: _key));
    expect(item.photos.single?.id, 42);
    expect(PropertyPhoto.parse(nested, propertyId: 2, officeId: 3), isNull);
    for (final bad in [
      {...nested, 'officeId': null},
      {...nested, 'officeId': 7},
      {...nested, 'objectKey': _key.replaceFirst('/2/', '/3/')},
    ]) {
      final row = PropertyDetail.fromJson({
        ...propertyDetail(),
        'officeId': 3,
        'propertyId': 2,
        'photos': [bad],
      });
      expect(row.photos.single, isNull);
      expect(row.storedPhotos, isEmpty);
    }
  });
  test('잘못된 만료 시각은 해당 사진만 차단하고 매물과 다른 사진을 남긴다', () {
    final detail = PropertyDetail.fromJson({
      ...propertyDetail(),
      'propertyId': 2,
      'officeId': 3,
      'photos': [
        {..._data, 'urlExpiresAt': 'not a date'},
        {..._data, 'urlExpiresAt': '2026-02-31T22:00:00Z'},
        _data,
      ],
    });
    expect(detail.photos[0], isNull);
    expect(detail.photos[1], isNull);
    expect(detail.photos[2]?.id, 42);
  });
  test('매물과 사무소가 일치하는 임시 사진 주소만 연결한다', () {
    final detail = PropertyDetail.fromJson({
      ...propertyDetail(),
      'propertyId': 2,
      'officeId': 3,
      'photos': [
        _data,
        {..._data, 'officeId': 2},
        null,
      ],
    });
    expect(detail.photos.length, 3);
    expect(detail.photos.first?.id, 42);
    expect(detail.photos.first?.description, '합성 썸네일');
    expect(detail.photos.first.toString(), isNot(contains('X-Amz')));
    expect(detail.photos.skip(1), everyElement(isNull));
    expect(parse({'photoId': 0}), isNull);
    expect(parse({'objectKey': 'properties/3/other'}), isNull);
    expect(PropertyPhoto.parse(_data, propertyId: 5, officeId: 3), isNull);
    expect(PropertyPhoto.parse(_data, propertyId: 2, officeId: null), isNull);
  });

  test('일반 주소, 다른 호스트와 자격증명이 든 주소는 표시하지 않는다', () {
    for (final uri in [
      _url.replaceFirst('https:', 'http:'),
      _url.replaceFirst('amazonaws.com', 'amazonaws.com.invalid'),
      _url.replaceFirst('fixture.', 'person@fixture.'),
      _url.replaceFirst('amazonaws.com', 'amazonaws.com:9999'),
      _url.split('?').first,
      'file:///private',
    ]) {
      expect(parse({'url': uri}), isNull);
    }
  });

  test('만료된 주소를 재사용하지 않는다', () async {
    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    await expectLater(parse({})!.read(client), throwsFormatException);
  });

  testWidgets('사진 만료 시 상세정보를 다시 불러올 수 있고 확대를 닫을 수 있다', (tester) async {
    int refreshed = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PropertyGallery(
            photos: [parse({}), null],
            refresh: () async {
              refreshed++;
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('확인 불가'), findsOneWidget);
    await tester.tap(find.text('사진을 다시\n불러오세요.'));
    await tester.pumpAndSettle();
    expect(find.text('합성 썸네일'), findsOneWidget);
    await tester.tap(find.text('확대 닫기'));
    await tester.pumpAndSettle();
    expect(find.text('합성 썸네일'), findsNothing);
    await tester.tap(find.text('다시 불러오기'));
    await tester.pumpAndSettle();
    expect(refreshed, 1);
  });
}
