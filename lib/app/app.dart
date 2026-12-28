import 'package:material_ui/material_ui.dart';

import '../core/api_client.dart';
import '../core/widgets/status_views.dart';
import '../features/auth/auth_controller.dart';
import '../features/auth/auth_repository.dart';
import '../features/auth/login_screen.dart';
import '../features/auth/session_info.dart';
import '../features/shell/app_shell.dart';
import '../features/version/version_gate.dart';
import 'theme.dart';

/// 서버 주소. 빌드할 때 `--dart-define=API_BASE_URL=...`로 넣는다(저장소에는 두지 않는다).
const apiBaseUrl = String.fromEnvironment('API_BASE_URL');

/// 기기의 글자 크기 설정을 따르는 최대 배율.
const maxTextScale = 1.5;

class SairoApp extends StatelessWidget {
  /// [client]가 없으면(서버 주소가 없거나 https가 아닌 빌드) 요청을 만들지 않고 안내 화면만 보인다.
  const SairoApp({super.key, this.client, this.checkVersion = false});

  final bool checkVersion;

  final ApiClient? client;

  @override
  Widget build(BuildContext context) {
    final api = client;
    return MaterialApp(
      title: '사이로',
      debugShowCheckedModeBanner: false,
      theme: buildSairoTheme(),
      // 글자 크기는 기기 설정을 따르되 1.5배까지만 키운다(그 이상이면 화면이 깨진다).
      builder: (context, child) => MediaQuery.withClampedTextScaling(
        maxScaleFactor: maxTextScale,
        child: child ?? const SizedBox.shrink(),
      ),
      home: api == null
          ? const _ConfigMissingScreen()
          : checkVersion
          ? VersionGate(client: api, child: AuthGate(client: api))
          : AuthGate(client: api),
    );
  }
}

class _ConfigMissingScreen extends StatelessWidget {
  const _ConfigMissingScreen();

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      body: Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('사이로', key: Key('app-title')),
              SizedBox(height: 8),
              Text(
                '서버 주소가 설정되지 않았거나 안전하지 않은 주소(https가 아님)라 시작하지 않았습니다.',
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

typedef SignedInBuilder = Widget Function(
  BuildContext context,
  SessionInfo session,
  AuthController controller,
);

/// 로그인 상태에 따라 화면을 고른다. 세션이 만료되면 로그인 화면이 기존 화면 위에 뜨고,
/// 같은 사람이 다시 로그인하면 아래에 남겨 둔 화면(입력하던 내용 포함)이 그대로 이어진다.
class AuthGate extends StatefulWidget {
  const AuthGate({super.key, required this.client, this.signedInBuilder});

  final ApiClient client;

  /// 로그인한 뒤 화면. 기본은 [AppShell]이다.
  final SignedInBuilder? signedInBuilder;

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  late final AuthController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AuthController(AuthRepository(widget.client), widget.client);
    _controller.restore();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Widget _signedIn(BuildContext context, SessionInfo session) {
    final builder = widget.signedInBuilder;
    return builder != null
        ? builder(context, session, _controller)
        : AppShell(
            session: session,
            controller: _controller,
            client: widget.client,
          );
  }

  Widget _overlay(BuildContext context) {
    switch (_controller.status) {
      case AuthStatus.restoring:
        return const Scaffold(
          body: LoadingView(label: '로그인 상태를 확인하고 있습니다.'),
        );
      case AuthStatus.loadFailed:
        return Scaffold(
          body: ErrorView(
            error: _controller.loadError!,
            onRetry: _controller.busy ? null : _controller.retryLoad,
            secondaryLabel: '로그아웃',
            onSecondary: _controller.busy ? null : _controller.signOut,
          ),
        );
      case AuthStatus.signedOut:
        return LoginScreen(controller: _controller);
      case AuthStatus.signedIn:
        return const SizedBox.shrink();
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        final signedIn = _controller.status == AuthStatus.signedIn;
        final below = _controller.session ?? _controller.suspendedSession;
        return Stack(
          fit: StackFit.expand,
          children: [
            Offstage(
              offstage: !signedIn,
              child: TickerMode(
                enabled: signedIn,
                child: below == null
                    ? const SizedBox.shrink()
                    : KeyedSubtree(
                        // 계정·사무소·역할·접근 상태·약관 재동의 여부 가운데 하나라도 바뀌면 이전 화면 스택과 데이터를 모두 버린다.
                        key: ValueKey(below.accessKey),
                        child: _signedIn(context, below),
                      ),
              ),
            ),
            _overlay(context),
          ],
        );
      },
    );
  }
}
