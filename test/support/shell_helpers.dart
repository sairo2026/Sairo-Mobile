import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// 하단 탭의 [label] 탭을 연다(탭 이름이 화면 제목과 겹치므로 탭 막대 안에서 찾는다).
Future<void> openTab(WidgetTester tester, String label) async {
  await tester.tap(
    find.descendant(
      of: find.byType(NavigationBar),
      matching: find.text(label),
    ),
  );
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// 더보기 탭에서 로그아웃 버튼을 누른다.
Future<void> tapLogout(WidgetTester tester) async {
  await openTab(tester, '더보기');
  await tester.tap(find.byKey(const Key('logout')));
}
