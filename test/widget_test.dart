import 'package:flutter_test/flutter_test.dart';

import 'package:sairo_mobile/main.dart';

void main() {
  testWidgets('앱 뼈대가 사이로 제목을 보여 준다', (tester) async {
    await tester.pumpWidget(const SairoApp());
    expect(find.text('사이로'), findsOneWidget);
  });
}
