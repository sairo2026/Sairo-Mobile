import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../core/api_error.dart';
import '../../core/error_messages.dart';
import '../../core/widgets/status_views.dart';
import 'auth_controller.dart';
import 'email_entry_api.dart';
import 'email_entry_screen.dart';

const loginMismatchLead = '이메일 또는 비밀번호가 맞지 않습니다.';
const _lockNoticeFallback = '5회 불일치 시 15분 뒤 다시 시도할 수 있습니다.';
const sessionExpiredNoticeCopy = '로그인 시간이 지나 로그아웃되었습니다. 다시 로그인해 주세요.';
const _loginOverrides = <String, String>{
  'FORBIDDEN': '로그인 요청을 확인하지 못했습니다. 잠시 뒤에 다시 시도해 주세요.',
};
const loggedOutLocallyOnlyCopy = '서버에서 로그아웃을 확인하지 못했지만 이 기기에서는 로그아웃했습니다.';

/// 이메일·비밀번호 로그인 화면.
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key, required this.controller});

  final AuthController controller;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  late final TextEditingController _email;
  final _password = TextEditingController();
  final _passwordFocus = FocusNode();
  bool _showPassword = false;
  EmailFlow? _entry;
  String? _entryResult;
  String? _emailError;
  String? _passwordError;
  ErrorCopy? _failure;
  String? _failureExtra;

  @override
  void initState() {
    super.initState();
    _email = TextEditingController(text: widget.controller.lastEmail);
  }

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _passwordFocus.dispose();
    super.dispose();
  }

  bool _validate() {
    final email = _email.text.trim();
    setState(() {
      _emailError = email.isEmpty
          ? '이메일을 입력해 주세요.'
          : !RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email)
          ? '이메일 주소를 올바르게 입력해 주세요.'
          : null;
      _passwordError = _password.text.isEmpty ? '비밀번호를 입력해 주세요.' : null;
    });
    return _emailError == null && _passwordError == null;
  }

  Future<void> _submit() async {
    if (widget.controller.busy || !_validate()) {
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _failure = null;
      _failureExtra = null;
    });
    final error = await widget.controller.signIn(_email.text, _password.text);
    if (!mounted || error == null) {
      return;
    }
    setState(() {
      _failure = describeError(error, overrides: _loginOverrides);
      _failureExtra = _extraLine(error);
    });
  }

  void _startEntry(EmailFlow flow) {
    if (widget.controller.busy ||
        widget.controller.status != AuthStatus.signedOut ||
        (flow == EmailFlow.signup &&
            widget.controller.suspendedSession != null)) {
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    _email.clear();
    _password.clear();
    setState(() {
      _showPassword = false;
      _failure = null;
      _failureExtra = null;
      _passwordError = null;
      _emailError = null;
      _entryResult = null;
      _entry = flow;
    });
  }

  String? _extraLine(ApiError error) {
    if (error.code != 'INVALID_CREDENTIALS') {
      return null;
    }
    final remaining = error.details['remainingAttempts'];
    final max = error.details['maxAttempts'];
    final minutes = error.details['lockMinutes'];
    if (remaining is! int) {
      return _lockNoticeFallback;
    }
    final policy = max is int && minutes is int
        ? '$max회 불일치 시 $minutes분 뒤 다시 시도할 수 있습니다.'
        : _lockNoticeFallback;
    return '$policy 남은 시도 $remaining회';
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final flow = _entry;
    if (flow != null && controller.status == AuthStatus.signedOut) {
      return EmailEntryScreen(
        controller: controller,
        flow: flow,
        onExit: (result) => setState(() {
          _entry = null;
          _entryResult = result;
        }),
      );
    }
    final notice =
        _entryResult ??
        switch (controller.notice) {
          SignedOutNotice.signupUnknown =>
            '가입 결과가 미확정입니다. 같은 계정으로 먼저 로그인해 확인해 주세요.',
          SignedOutNotice.sessionExpired => sessionExpiredNoticeCopy,
          SignedOutNotice.loggedOutLocallyOnly => loggedOutLocallyOnlyCopy,
          null => null,
        };
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              // 입력 칸이 사라져도(로그인 성공 포함) 운영체제에 비밀번호 저장을 요청하지 않는다.
              // 사용자가 비밀번호 관리자에서 직접 골라 채우는 것은 막지 않는다.
              child: AutofillGroup(
                onDisposeAction: AutofillContextAction.cancel,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Semantics(
                      header: true,
                      child: Text(
                        '사이로',
                        style: Theme.of(context).textTheme.headlineMedium
                            ?.copyWith(
                              color: SairoColors.primary,
                              fontWeight: FontWeight.w700,
                            ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      '사이로 계정으로 로그인해 업무를 이어가세요.',
                      style: TextStyle(color: SairoColors.ink2),
                    ),
                    const SizedBox(height: 24),
                    if (notice != null) ...[
                      Semantics(
                        liveRegion: true,
                        container: true,
                        child: Text(
                          notice,
                          key: const Key('login-notice'),
                          style: const TextStyle(color: SairoColors.ink2),
                        ),
                      ),
                      const SizedBox(height: 16),
                    ],
                    TextField(
                      key: const Key('login-email'),
                      controller: _email,
                      enabled: !controller.busy,
                      keyboardType: TextInputType.emailAddress,
                      textInputAction: TextInputAction.next,
                      autofillHints: const [AutofillHints.username],
                      autocorrect: false,
                      onSubmitted: (_) => _passwordFocus.requestFocus(),
                      decoration: InputDecoration(
                        labelText: '이메일 주소',
                        errorText: _emailError,
                        border: const OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 16),
                    TextField(
                      key: const Key('login-password'),
                      controller: _password,
                      focusNode: _passwordFocus,
                      enabled: !controller.busy,
                      obscureText: !_showPassword,
                      enableSuggestions: false,
                      autocorrect: false,
                      textInputAction: TextInputAction.done,
                      autofillHints: const [AutofillHints.password],
                      onSubmitted: (_) => _submit(),
                      decoration: InputDecoration(
                        labelText: '비밀번호',
                        errorText: _passwordError,
                        border: const OutlineInputBorder(),
                        suffixIcon: IconButton(
                          key: const Key('login-password-toggle'),
                          tooltip: _showPassword ? '비밀번호 숨기기' : '비밀번호 표시',
                          icon: Icon(
                            _showPassword
                                ? Icons.visibility_off_outlined
                                : Icons.visibility_outlined,
                          ),
                          onPressed: () =>
                              setState(() => _showPassword = !_showPassword),
                        ),
                      ),
                    ),
                    if (_failure != null) ...[
                      const SizedBox(height: 16),
                      ErrorBanner(copy: _failure!, extra: _failureExtra),
                    ],
                    const SizedBox(height: 24),
                    FilledButton(
                      key: const Key('login-submit'),
                      onPressed: controller.busy ? null : _submit,
                      child: controller.busy
                          ? Semantics(
                              label: '로그인하는 중',
                              child: const SizedBox.square(
                                dimension: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              ),
                            )
                          : const Text('로그인하기'),
                    ),
                    Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 12,
                      children: [
                        if (controller.suspendedSession == null)
                          TextButton(
                            key: const Key('signup-start'),
                            onPressed: controller.busy
                                ? null
                                : () => _startEntry(EmailFlow.signup),
                            child: const Text('이메일 가입'),
                          ),
                        TextButton(
                          key: const Key('password-start'),
                          onPressed: controller.busy
                              ? null
                              : () => _startEntry(EmailFlow.reset),
                          child: const Text('비밀번호 찾기'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
