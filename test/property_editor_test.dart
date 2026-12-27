import 'dart:async';

import 'package:dio/dio.dart' show ResponseBody;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sairo_mobile/app/app.dart';
import 'package:sairo_mobile/features/properties/property_api.dart';

import 'support/fake_server.dart';
import 'support/fixtures.dart';
import 'support/shell_helpers.dart';

void main() {
  late FakeSairoServer server;
  final save = find.byKey(const Key('property-save'));
  final activate = find.byKey(const Key('property-activate'));
  Finder field(String name) => find.byKey(Key('property-$name'));

  Map<String, Object?> current({int version = 3, String stage = 'DRAFT'}) => {
    ...propertyDetail(),
    'name': '합성 매물',
    'officeId': 3,
    'version': version,
    'managingMembershipId': 8,
    'registrationStage': stage,
    'address': '합성로 1',
    'memo': '기존 메모',
  };

  setUp(() {
    server = FakeSairoServer();
    server.overrides['POST /api/properties/slice'] = (_) => jsonBody(
      200,
      sliceBody([
        {...propertyItem(), 'name': '합성 매물'},
      ]),
    );
    server.overrides['GET /api/property-categories'] = (_) => jsonBody(200, {
      'items': [
        {'categoryId': 11, 'name': '합성 종류', 'active': true},
        {'categoryId': 12, 'name': '숨긴 종류', 'active': false},
      ],
    });
    server.overrides['GET /api/memberships/me'] = (_) => jsonBody(200, {
      'membershipId': 8,
      'officeId': 3,
      'role': 'OWNER',
      'status': 'APPROVED',
    });
    server.overrides['GET /api/properties/2'] = (_) => jsonBody(200, current());
    server.overrides['POST /api/properties/duplicate-check'] = (_) =>
        jsonBody(200, {'matches': []});
  });

  Future<void> press(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  Future<void> enter(WidgetTester tester, String key, String text) async {
    await tester.ensureVisible(field(key));
    await tester.enterText(field(key), text);
    await tester.pumpAndSettle();
  }

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(SairoApp(client: clientFor(server)));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('login-email')),
      'test@example.com',
    );
    await tester.enterText(
      find.byKey(const Key('login-password')),
      'correct-pw',
    );
    await tester.tap(find.byKey(const Key('login-submit')));
    await tester.pumpAndSettle();
    await openTab(tester, '매물');
    await tester.pumpAndSettle();
  }

  Future<void> edit(WidgetTester tester) async {
    await open(tester);
    await press(tester, find.text('합성 매물'));
    await press(tester, find.text('수정'));
  }

  testWidgets('다른 사무소의 매물 상세 전체가 오면 사진과 수정 화면을 열지 않는다', (tester) async {
    server.overrides['GET /api/properties/2'] = (_) => jsonBody(200, {
      ...current(),
      'officeId': 91,
      'memo': '다른 사무소 정보',
      'photos': [
        {'photoId': 1, 'officeId': 91},
      ],
    });
    await open(tester);
    await press(tester, find.text('합성 매물'));
    expect(server.where('GET', '/api/properties/2'), isNotEmpty);
    expect(find.text('다른 사무소 정보'), findsNothing);
    expect(find.text('매물 사진 1장'), findsNothing);
    expect(find.text('수정'), findsNothing);
  });

  testWidgets('등록 전 주소 중복을 확인하고 임시저장 응답 유실 시 원래 키와 본문만 사용한다', (tester) async {
    server.overrides['POST /api/properties/duplicate-check'] = (_) =>
        jsonBody(200, {
          'matches': [
            {
              'propertyId': 9,
              'categoryName': '합성 종류',
              'address': '합성로 1',
              'addressDetail': '가동',
            },
          ],
        });
    server.overrides['POST /api/properties'] = (_) =>
        jsonBody(503, errorBody('SERVICE_UNAVAILABLE'));
    await open(tester);
    await press(tester, find.text('매물 등록'));
    expect(find.text('숨긴 종류'), findsNothing);
    await press(tester, find.text('합성 종류'));
    await enter(tester, 'name', '합성 매물');
    await enter(tester, 'address', '합성로 1');
    await enter(tester, 'addressDetail', '나동');
    await enter(tester, 'exclusiveAreaSqm', '84.52');
    await press(tester, save);
    expect(server.where('POST', '/api/properties'), isEmpty);
    expect(
      server.where('POST', '/api/properties/duplicate-check').single.data,
      {'address': '합성로 1', 'addressDetail': '나동'},
    );
    expect(find.textContaining('합성 종류 · 합성로 1 · 가동'), findsOneWidget);
    await enter(tester, 'duplicateOverrideReason', '다른 동');
    await press(tester, save);
    expect(find.text('같은 등록 요청으로 확인'), findsOneWidget);
    server.overrides['POST /api/properties'] = (_) => jsonBody(201, {
      'propertyId': 2,
      'officeId': 3,
      'version': 1,
      'registrationStage': 'DRAFT',
    });
    await press(tester, save);
    final writes = server.where('POST', '/api/properties').toList();
    expect(writes, hasLength(2));
    expect(writes.first.headers['Idempotency-Key'], isNotEmpty);
    expect(writes.first.headers['X-XSRF-TOKEN'], isNotEmpty);
    expect(
      writes.last.headers['Idempotency-Key'],
      writes.first.headers['Idempotency-Key'],
    );
    expect(writes.last.data, writes.first.data);
    expect(writes.first.data, {
      'categoryId': 11,
      'managingMembershipId': 8,
      'name': '합성 매물',
      'address': '합성로 1',
      'addressDetail': '나동',
      'exclusiveAreaSqm': 84.52,
      'duplicateOverrideReason': '다른 동',
    });
    expect(find.text('매물 상세'), findsOneWidget);
    expect(server.where('PATCH', '/api/properties/2'), isEmpty);
  });

  testWidgets('면적 소수 셋째 자리와 사무소가 다른 담당자를 거절한다', (tester) async {
    server.overrides['GET /api/memberships/me'] = (_) => jsonBody(200, {
      'membershipId': 8,
      'officeId': 4,
      'role': 'OWNER',
      'status': 'APPROVED',
    });
    await open(tester);
    await press(tester, find.text('매물 등록'));
    await press(tester, find.text('합성 종류'));
    await enter(tester, 'name', '합성 매물');
    await enter(tester, 'supplyAreaSqm', '84.123');
    await press(tester, save);
    expect(find.textContaining('소수점 둘째'), findsOneWidget);
    await enter(tester, 'supplyAreaSqm', '84.1');
    await press(tester, save);
    expect(server.where('POST', '/api/properties'), isEmpty);
  });

  testWidgets('등록 완료는 기존 임시저장에 조건부 수정만 보내고 새로 생성하지 않는다', (tester) async {
    server.overrides['PATCH /api/properties/2'] = (_) =>
        jsonBody(200, current(version: 4, stage: 'ACTIVE'));
    await edit(tester);
    await press(tester, activate);
    final write = server.where('PATCH', '/api/properties/2').single;
    expect(write.data, {'registrationStage': 'ACTIVE'});
    expect(write.headers['If-Match'], '3');
    expect(write.headers['X-XSRF-TOKEN'], isNotEmpty);
    expect(server.where('POST', '/api/properties'), isEmpty);
    expect(find.text('매물 상세'), findsOneWidget);
  });

  testWidgets('활성 매물의 메모 삭제 응답이 유실되면 쓰기를 반복하지 않고 최신 값과 버전을 대조한다', (
    tester,
  ) async {
    server.overrides['GET /api/properties/2'] = (_) =>
        jsonBody(200, current(stage: 'ACTIVE'));
    server.overrides['PATCH /api/properties/2'] = (_) =>
        jsonBody(502, errorBody('GATEWAY_ERROR'));
    await edit(tester);
    expect(activate, findsNothing);
    await enter(tester, 'memo', '');
    await press(tester, save);
    expect(find.text('저장 결과 조회'), findsOneWidget);
    expect(server.where('PATCH', '/api/properties/2').single.data, {
      'memo': null,
    });
    await press(tester, save);
    expect(find.textContaining('저장 결과가 일치하지'), findsOneWidget);
    server.overrides['GET /api/properties/2'] = (_) =>
        jsonBody(200, {...current(version: 4, stage: 'ACTIVE'), 'memo': null});
    await press(tester, save);
    expect(server.where('PATCH', '/api/properties/2'), hasLength(1));
    expect(find.text('매물 상세'), findsOneWidget);
  });

  testWidgets('다른 직원의 수정과 충돌하면 입력을 유지하고 재저장을 막는다', (tester) async {
    server.overrides['PATCH /api/properties/2'] = (_) =>
        jsonBody(409, errorBody('VERSION_CONFLICT'));
    await edit(tester);
    await enter(tester, 'memo', '수정한 메모');
    await press(tester, save);
    expect(find.textContaining('충돌합니다'), findsOneWidget);
    expect(tester.widget<TextField>(field('memo')).controller!.text, '수정한 메모');
    expect(tester.widget<FilledButton>(save).onPressed, isNull);
    expect(server.where('PATCH', '/api/properties/2'), hasLength(1));
  });

  testWidgets('보관된 매물의 수정 동작은 숨긴다', (tester) async {
    server.overrides['GET /api/properties/2'] = (_) =>
        jsonBody(200, {...current(), 'deletedAt': '2026-12-10T12:00:00Z'});
    await open(tester);
    await press(tester, find.text('합성 매물'));
    expect(find.text('수정'), findsNothing);
  });

  testWidgets('읽기 전용 사무소는 매물을 등록·수정할 수 없다', (tester) async {
    server.context['accessCondition'] = 'PAYMENT_OVERDUE';
    await open(tester);
    expect(find.text('매물 등록'), findsNothing);
    await press(tester, find.text('합성 매물'));
    expect(find.text('수정'), findsNothing);
  });

  test('응답에서 빠진 필드를 명시적 삭제 확인으로 간주하지 않는다', () {
    expect(matchesPropertyChanges({}, {'memo': null}), isFalse);
    expect(matchesPropertyChanges({'memo': null}, {'memo': null}), isTrue);
  });
  testWidgets('호실 필터를 바꾸면 선택해 둔 면적과 늦게 도착한 이전 호실 응답을 폐기한다', (tester) async {
    server.overrides['GET /api/public/launch-availability'] = (_) =>
        jsonBody(200, {'buildingLookupAvailable': true});
    const path = 'POST /api/addresses/buildings';
    ResponseBody rows(List<Object?> items) => jsonBody(200, {
      'source': 'OFFICIAL',
      'available': true,
      'status': 'OK',
      'items': items,
      'complete': true,
    });
    server.overrides['$path/search'] = (_) => rows([
      {'buildingKey': '1234567890123456789012345', 'roadAddress': '가상로 10'},
    ]);
    server.overrides['$path/register'] = (_) => rows([
      {'dongName': '가동', 'roadAddress': '가상로 10'},
    ]);
    const unit = {'dongName': '가동', 'unitName': '101호'};
    server.overrides['$path/units'] = (_) => rows([
      unit,
      {'dongName': '가동', 'unitName': '202호'},
    ]);
    ResponseBody result() => rows([
      {
        ...unit,
        'exclusiveArea': {'sqm': 84.12},
      },
    ]);
    server.overrides['$path/unit-area'] = (_) => result();
    await open(tester);
    await press(tester, find.text('매물 등록'));
    await press(tester, find.text('건물·면적 조회'));
    await tester.enterText(find.byType(TextField).first, '가상로');
    await tester.pump(const Duration(milliseconds: 420));
    await tester.pumpAndSettle();
    await press(tester, find.text('가상로 10'));
    await press(tester, find.text('가동 · 가상로 10'));
    await press(tester, find.text('가동 · 101호'));
    await press(tester, find.textContaining('84.12㎡'));
    await tester.enterText(
      find.byKey(const Key('building-unit-filter')),
      '202',
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('84.12㎡'), findsNothing);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, '선택한 값만 입력'))
          .onPressed,
      isNull,
    );
    await tester.enterText(
      find.byKey(const Key('building-unit-filter')),
      '101',
    );
    await tester.pumpAndSettle();
    final pending = Completer<ResponseBody>();
    server.overrides['$path/unit-area'] = (_) => pending.future;
    await tester.ensureVisible(find.text('가동 · 101호'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('가동 · 101호'));
    await tester.pump();
    await tester.enterText(
      find.byKey(const Key('building-unit-filter')),
      '202',
    );
    pending.complete(result());
    await tester.pumpAndSettle();
    expect(find.textContaining('84.12㎡'), findsNothing);
    expect(find.text('가동 · 202호'), findsOneWidget);
  });
}
