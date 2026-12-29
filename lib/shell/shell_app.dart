import 'package:material_ui/material_ui.dart';

import '../app/theme.dart';
import '../core/api_client.dart';
import '../features/version/version_gate.dart';
import 'app_environment.dart';
import 'shell_native.dart';
import 'shell_screen.dart';
import 'shell_status_view.dart';

/// 승인된 사이로 웹을 여는 앱.
class ShellApp extends StatelessWidget {
  const ShellApp({super.key, required this.services, this.versionClient});

  factory ShellApp.fromConfig(ShellConfig config) => ShellApp(
    services: ShellServices(
      webOrigin: config.webOrigin,
      native: MethodChannelShellNative(),
    ),
    versionClient: ApiClient(baseUrl: config.versionPolicyBase),
  );

  final ShellServices services;

  /// 있으면 시작할 때 지원하는 앱 버전인지 확인한다. 로그인 정보는 보내지 않는다.
  final ApiClient? versionClient;

  @override
  Widget build(BuildContext context) {
    final screen = ShellScreen(services: services);
    final client = versionClient;
    return MaterialApp(
      title: '사이로',
      debugShowCheckedModeBanner: false,
      theme: buildSairoTheme(),
      home: client == null ? screen : VersionGate(client: client, child: screen),
    );
  }
}

/// 빌드 설정이 잘못돼 어느 서버에도 연결하지 않은 상태.
class ConfigProblemApp extends StatelessWidget {
  const ConfigProblemApp({super.key, required this.problem});

  final ConfigProblem problem;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: '사이로',
    debugShowCheckedModeBanner: false,
    theme: buildSairoTheme(),
    home: Scaffold(
      body: ShellStatusView.message(
        title: '앱을 시작하지 않았습니다',
        body: problem.kind.message,
      ),
    ),
  );
}
