import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart' show CancelToken, ResponseBody;
import 'package:material_ui/material_ui.dart';
import 'package:sairo_mobile/features/auth/session_info.dart';
import 'package:sairo_mobile/features/auth/session_scope.dart';
import 'package:sairo_mobile/features/customers/customer_api.dart';
import 'package:sairo_mobile/features/properties/property_detail_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sairo_mobile/core/api_error.dart';
import 'package:sairo_mobile/features/properties/property_api.dart';
import 'package:sairo_mobile/features/properties/property_photo.dart';
import 'package:sairo_mobile/features/properties/property_photo_picker.dart';

import 'support/fake_server.dart';
import 'support/fixtures.dart';

void main() {
  const path = '/api/properties/2/photos';
  const key = 'properties/2/4abdcd41-09b2-4b69-8501-acb3c31048e1.jpg';
  const response = {
    'officeId': 3,
    'photoId': 9,
    'objectKey': key,
    'url':
        'https://fixture.s3.ap-northeast-2.amazonaws.com/$key?X-Amz-Signature=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
    'urlExpiresAt': '2030-01-01T01:00:00Z',
  };
  final detail = PropertyDetail.fromJson({
    ...propertyDetail(),
    'officeId': 3,
    'propertyId': 2,
    'photos': [],
  });
  final jpeg = Uint8List.fromList([255, 216, 255, 217]);
  test('서버가 지원하는 사진 파일만 이름을 바꿔 전송한다', () {
    expect(propertyPhotoForm(jpeg).files.single.value.filename, 'property.jpg');
    expect(
      propertyPhotoForm(Uint8List.fromList([137, 80, 78, 71, 13, 10, 26, 10]))
          .files
          .single
          .value
          .contentType
          .toString(),
      'image/png',
    );
    expect(
      propertyPhotoForm(Uint8List.fromList('RIFF0000WEBP'.codeUnits))
          .files
          .single
          .value
          .contentType
          .toString(),
      'image/webp',
    );
    expect(
      () => propertyPhotoForm(Uint8List.fromList('not an image'.codeUnits)),
      throwsFormatException,
    );
    expect(
      () => propertyPhotoForm(
        Uint8List(propertyPhotoMaxBytes + 1)..setAll(0, jpeg),
      ),
      throwsFormatException,
    );
  });
  test('사진은 XSRF를 사용하고 서버가 반환한 새 사진 번호를 검증한다', () async {
    final server = FakeSairoServer();
    final client = clientFor(server);
    addTearDown(client.dispose);
    final repository = PropertyRepository(client);
    server.overrides['POST $path'] = (_) => jsonBody(201, response);
    expect(
      await repository.uploadPhoto(
        detail,
        propertyPhotoForm(jpeg),
        CancelToken(),
      ),
      9,
    );
    final request = server.where('POST', path).single;
    expect(request.headers['X-XSRF-TOKEN'], server.xsrf);
    expect(request.headers['Idempotency-Key'], isNull);
    expect(request.contentType, startsWith('multipart/form-data'));
  });
  test('다른 사무소 응답 또는 통신 오류 시 미확정 상태를 유지하고 다시 올리지 않는다', () async {
    for (final status in [201, 503]) {
      final server = FakeSairoServer();
      final client = clientFor(server);
      addTearDown(client.dispose);
      final repository = PropertyRepository(client);
      server.overrides['POST $path'] = (_) =>
          jsonBody(status, {...response, 'officeId': 4});
      await expectLater(
        repository.uploadPhoto(detail, propertyPhotoForm(jpeg), CancelToken()),
        throwsA(
          isA<ApiError>().having(
            (e) => e.isWriteOutcomeUnknown,
            'unconfirmed',
            isTrue,
          ),
        ),
      );
      expect(server.where('POST', path), hasLength(1));
    }
  });
  testWidgets('응답 미확정 뒤 상세 재조회에 성공하고 확인하기 전에는 다시 올릴 수 없다', (tester) async {
    tester.view.physicalSize = const Size(1024, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final server = FakeSairoServer();
    final client = clientFor(server);
    addTearDown(client.dispose);
    final session = ValueNotifier(
      const SessionInfo(
        userId: 7,
        officeId: 3,
        displayName: '테스트',
        accessCondition: AccessCondition.active,
        role: OfficeRole.owner,
      ),
    );
    addTearDown(session.dispose);
    final saved = {
      ...propertyDetail(),
      'officeId': 3,
      'propertyId': 2,
      'photos': [],
      'registrationStage': 'ACTIVE',
      'version': 2,
    };
    int reads = 0;
    final pending = Completer<ResponseBody>();
    server.overrides['GET /api/properties/2'] = (_) {
      reads++;
      if (reads == 1) return jsonBody(200, saved);
      if (reads == 2) return jsonBody(503, errorBody('SERVICE_UNAVAILABLE'));
      return pending.future;
    };
    server.overrides['POST $path'] = (_) => jsonBody(201, {'officeId': 3});
    await tester.pumpWidget(
      SessionScope(
        session: session,
        child: MaterialApp(
          home: PropertyDetailScreen(
            propertyId: 2,
            repository: PropertyRepository(client),
            customers: CustomerRepository(client),
            pickPhoto: () async => propertyPhotoForm(jpeg),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('사진 추가'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('사진 등록'));
    await tester.pumpAndSettle();
    expect(reads, 2);
    expect(find.text('사진 추가'), findsNothing);
    final confirm = find.text('사진 목록을 확인했습니다');
    expect(confirm, findsNothing);
    await tester.tap(find.text('다시 시도'));
    // 쿠키 처리와 Dio 인터셉터를 거쳐 세 번째 조회가 실제로 시작될 때까지 기다린다.
    for (var i = 0; i < 20 && reads < 3; i++) {
      await tester.pump(const Duration(milliseconds: 25));
    }
    expect(reads, 3);
    final button = find.widgetWithText(TextButton, '사진 목록을 확인했습니다');
    expect(tester.widget<TextButton>(button).onPressed, isNull);
    pending.complete(jsonBody(200, saved));
    await tester.pumpAndSettle();
    expect(find.textContaining('등록 결과를 확인하지 못했습니다'), findsOneWidget);
    expect(find.text('사진 추가'), findsNothing);
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(find.text('사진 추가'), findsOneWidget);
    expect(server.where('POST', path), hasLength(1));
  });
}
