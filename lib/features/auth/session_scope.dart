import 'package:material_ui/material_ui.dart';

import '../../core/api_error.dart';
import '../../core/widgets/status_views.dart';
import 'session_info.dart';

/// 지금 로그인한 세션을 화면 아래쪽에 알린다. 고객·매물 화면은 이 세션으로 자기 권한을 다시 확인해,
/// 권한이 줄어든 세션에서는 이미 열려 있던 화면도 내용을 보이지 않는다.
class SessionScope extends InheritedNotifier<ValueNotifier<SessionInfo>> {
  const SessionScope({
    super.key,
    required ValueNotifier<SessionInfo> session,
    required super.child,
  }) : super(notifier: session);

  /// 이 화면을 연 범위가 없으면(화면만 따로 띄운 경우) null이다.
  static SessionInfo? maybeOf(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<SessionScope>();
    return scope?.notifier?.value;
  }
}

/// 현재 세션이 고객·매물을 볼 수 없으면 true. 세션을 알 수 없는 화면(범위 밖)은 서버 권한 검사에 맡긴다.
bool lacksPropertyAndCustomerAccess(BuildContext context) {
  final session = SessionScope.maybeOf(context);
  return session != null &&
      (!session.identityKnown ||
          session.officeId == null ||
          !session.canViewPropertiesAndCustomers);
}

/// 권한이 줄어든 세션에서 개인정보가 담긴 화면 대신 보이는 안내.
class NoAccessScreen extends StatelessWidget {
  const NoAccessScreen({super.key, required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: const SafeArea(
        child: ErrorView(
          error: ApiError(statusCode: 403, code: 'FORBIDDEN', message: ''),
        ),
      ),
    );
  }
}
