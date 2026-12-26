import 'package:material_ui/material_ui.dart';

import '../auth/auth_controller.dart';
import '../auth/session_info.dart';
import 'home_screen.dart';

/// 로그인한 사람의 화면 틀. 연결된 탭은 홈뿐이라 하단 탭은 두지 않는다(다른 기능을 연결할 때 함께 추가한다).
class AppShell extends StatelessWidget {
  const AppShell({super.key, required this.session, required this.controller});

  final SessionInfo session;
  final AuthController controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) => HomeScreen(
        session: session,
        signingOut: controller.busy,
        onSignOut: controller.signOut,
      ),
    );
  }
}
