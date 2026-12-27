import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sairo_mobile/features/customers/customer_phone.dart';

void main() {
  test('전화 앱에는 국제 접두 표시와 숫자만 넘긴다', () {
    expect(customerPhoneUri('010-1234-5678').toString(), 'tel:01012345678');
    expect(customerPhoneUri('+82 (2) 123-4567').toString(), 'tel:+8221234567');
    for (final number in [
      null,
      '',
      '123',
      '*1234567#',
      '010-1234-5678;ext=9',
      '1234567890123456',
      '01012345678?body=abc',
      'tel:01012345678',
    ]) {
      expect(customerPhoneUri(number), isNull);
    }
  });

  testWidgets('직접 누를 때 한 번만 열고 실패하면 사용자 안내만 보인다', (tester) async {
    final opened = <Uri>[];
    final result = Completer<bool>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CustomerPhoneButton(
            phone: '010-1234-5678',
            label: '전화 걸기',
            open: (uri) {
              opened.add(uri);
              return result.future;
            },
          ),
        ),
      ),
    );
    expect(opened, isEmpty);
    await tester.tap(find.text('전화 걸기'));
    await tester.tap(find.text('전화 걸기'));
    expect(opened, [Uri.parse('tel:01012345678')]);
    result.completeError(Exception('private-error'));
    await tester.pumpAndSettle();
    expect(find.textContaining('전화 앱을 열 수 없습니다'), findsOneWidget);
    expect(find.textContaining('private-error'), findsNothing);
    expect(find.textContaining('01012345678'), findsNothing);
  });
}
