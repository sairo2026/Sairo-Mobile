import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/api_error.dart';
import '../../core/widgets/status_views.dart';
import 'auth_controller.dart';
import 'email_entry_api.dart';

enum _Operation {
  policy,
  sendMail,
  verifyMail,
  sendPhone,
  verifyPhone,
  signup,
  reset,
}

class EmailEntryScreen extends StatefulWidget {
  const EmailEntryScreen({
    super.key,
    required this.controller,
    required this.flow,
    required this.onExit,
  });
  final AuthController controller;
  final EmailFlow flow;
  final ValueChanged<String?> onExit;

  @override
  State<EmailEntryScreen> createState() => _EmailEntryScreenState();
}

class _EmailEntryScreenState extends State<EmailEntryScreen>
    with WidgetsBindingObserver {
  late final EmailEntryApi _api;
  final _email = TextEditingController();
  final _link = TextEditingController();
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _code = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  final _scroll = ScrollController();
  SignupPolicy? _policy;
  _Operation? _busy;
  bool _closed = false;
  bool _sent = false;
  bool _mailUnconfirmed = false;
  bool _smsUnconfirmed = false;
  bool _manual = false;
  bool _phoneSent = false;
  bool _tos = false;
  bool _marketing = false;
  bool _notice = false;
  bool _checkSignup = false;
  bool _checkReset = false;
  String? _message;
  DateTime? _mailWait, _smsWait, _smsExpiry, _blockedUntil;
  EntryTicket? _emailProof, _phoneProof;
  Timer? _linkTimer;
  late final Timer _clock;
  bool get _signup => widget.flow == EmailFlow.signup;
  bool get _working => _busy != null;
  bool get _locked => _checkSignup || _checkReset;
  bool get _canSend => !_working && !_locked && _remaining(_blockedUntil) == 0;

  int _remaining(DateTime? deadline) {
    if (deadline == null) {
      return 0;
    }
    final ms = deadline.difference(DateTime.now()).inMilliseconds;
    return ms <= 0 ? 0 : (ms + 999) ~/ 1000;
  }

  @override
  void initState() {
    super.initState();
    _api = widget.controller.openEmailEntry();
    WidgetsBinding.instance.addObserver(this);
    _clock = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
    if (_signup) {
      unawaited(_loadPolicy());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      _clearLink();
      _code.clear();
      _password.clear();
      _confirm.clear();
    } else {
      _tick();
    }
  }

  void _tick() {
    if (!mounted || _working || _locked) {
      return;
    }
    if (_emailProof?.valid == false) {
      _forgetProof();
      _alert('이메일 인증 유효시간이 지났습니다. 새 링크를 받아 주세요.');
    } else if (_phoneProof?.valid == false ||
        (_phoneSent && _phoneProof == null && _remaining(_smsExpiry) == 0)) {
      _forgetPhone();
      _alert('휴대폰 인증 유효시간이 지났습니다. 새 번호를 받아 주세요.');
    } else if (_mailWait != null || _smsWait != null || _blockedUntil != null) {
      setState(() {
        if (_remaining(_mailWait) == 0) {
          _mailWait = null;
        }
        if (_remaining(_smsWait) == 0) {
          _smsWait = null;
        }
        if (_remaining(_blockedUntil) == 0) {
          _blockedUntil = null;
        }
      });
    }
  }

  void _clearLink() {
    _linkTimer?.cancel();
    _link.clear();
  }

  void _forgetPhone() {
    _phoneProof = null;
    _phoneSent = false;
    _smsUnconfirmed = false;
    _smsExpiry = null;
    _code.clear();
  }

  void _forgetProof() {
    _emailProof = null;
    _email.clear();
    _name.clear();
    _phone.clear();
    _forgetPhone();
    _password.clear();
    _confirm.clear();
    _clearLink();
    _notice = false;
    _tos = false;
    _marketing = false;
    _manual = false;
    _sent = false;
    _mailUnconfirmed = false;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _clock.cancel();
    _linkTimer?.cancel();
    _api.dispose();
    _scroll.dispose();
    for (final field in [
      _email,
      _link,
      _name,
      _phone,
      _code,
      _password,
      _confirm,
    ]) {
      field.dispose();
    }
    super.dispose();
  }

  void _alert(String message) {
    if (!mounted) {
      return;
    }
    setState(() => _message = message);
    if (_scroll.hasClients) {
      _scroll.jumpTo(0);
    }
  }

  Future<void> _loadPolicy() => _run(_Operation.policy, () async {
    _policy = null;
    _closed = false;
    _notice = false;
    _tos = false;
    _marketing = false;
    final policy = await _api.policy();
    if (!mounted) {
      return;
    }
    _policy = policy;
    _closed = policy == null;
    _forgetPhone();
  });

  Future<void> _run(_Operation operation, Future<void> Function() work) async {
    if (!_canSend) {
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _busy = operation;
      _message = null;
    });
    try {
      await work();
    } catch (error) {
      if (!mounted) {
        return;
      }
      _handleError(operation, error);
    } finally {
      if (mounted) {
        setState(() => _busy = null);
      }
    }
  }

  void _handleError(_Operation action, Object error) {
    final apiError = error is ApiError ? error : null;
    if (apiError?.isRateLimited == true) {
      final seconds = apiError?.retryAfterSeconds ?? 60;
      _blockedUntil = DateTime.now().add(
        Duration(seconds: seconds > 0 ? seconds : 60),
      );
      _alert('요청이 많습니다. 대기 시간이 지나면 다시 시도해 주세요.');
      return;
    }
    if (action == _Operation.policy) {
      _policy = null;
      _alert('가입 가능 여부와 시행 중인 약관을 확인하지 못했습니다. 연결 상태와 앱 버전을 확인해 주세요.');
      return;
    }
    if (apiError == null || apiError.isWriteOutcomeUnknown) {
      if (action == _Operation.signup || action == _Operation.reset) {
        _checkSignup = action == _Operation.signup;
        _checkReset = !_checkSignup;
        _forgetProof();
        _alert(
          _checkSignup
              ? '가입 결과가 미확정입니다. 다시 가입하지 말고 먼저 로그인 상태를 확인해 주세요.'
              : '비밀번호 변경 결과가 미확정입니다. 새 비밀번호로 로그인해 확인해 주세요.',
        );
      } else if (action == _Operation.sendMail ||
          action == _Operation.sendPhone) {
        final wait = DateTime.now().add(const Duration(seconds: 60));
        if (action == _Operation.sendMail) {
          _mailWait = wait;
          _sent = true;
          _mailUnconfirmed = true;
        } else {
          _smsWait = wait;
          _phoneSent = _remaining(_smsExpiry) > 0;
          _smsUnconfirmed = true;
        }
      } else {
        _alert('인증 결과를 확인하지 못했습니다. 새 인증 메시지를 받아 주세요.');
      }
      return;
    }
    if (apiError.isLegalNoticeStale ||
        apiError.code == 'TERMS_VERSION_CHANGED') {
      _policy = null;
      _notice = false;
      _tos = false;
      _marketing = false;
      _password.clear();
      _confirm.clear();
      _alert('가입하시는 동안 약관이나 안내가 바뀌었습니다. 바뀐 항목을 확인하고 다시 동의해 주세요.');
      return;
    }
    if (action == _Operation.signup &&
        const {
          'TOKEN_EXPIRED',
          'TOKEN_INVALID',
          'EMAIL_ALREADY_REGISTERED',
          'PHONE_ALREADY_REGISTERED',
        }.contains(apiError.code)) {
      _forgetProof();
      _alert('인증이 만료되었거나 이미 가입한 정보입니다. 기존 계정으로 로그인하거나 새 인증을 받아 주세요.');
      return;
    }
    _alert(switch (action) {
      _Operation.sendMail => '메일을 요청하지 못했습니다. 주소를 확인하고 잠시 후 다시 시도해 주세요.',
      _Operation.verifyMail => '이메일 인증 링크를 확인하지 못했습니다. 새 링크를 받아 주세요.',
      _Operation.sendPhone => '문자를 요청하지 못했습니다. 휴대폰 번호를 확인해 주세요.',
      _Operation.verifyPhone => '인증번호가 맞지 않거나 만료되었습니다. 번호와 유효시간을 확인해 주세요.',
      _Operation.reset => '비밀번호를 변경하지 못했습니다. 비밀번호를 확인하거나 새 링크를 받아 주세요.',
      _ => '가입하지 못했습니다. 입력 내용과 가입 가능 여부를 확인해 주세요.',
    });
  }

  Future<void> _sendMail() async {
    if (_remaining(_mailWait) > 0 || (_signup && _policy == null)) {
      return;
    }
    if (!validEntryEmail(_email.text)) {
      _alert('이메일 주소를 올바르게 입력해 주세요.');
      return;
    }
    await _run(_Operation.sendMail, () async {
      _clearLink();
      _manual = false;
      _password.clear();
      _confirm.clear();
      final wait = await _api.sendEmail(widget.flow, _email.text);
      _mailWait = DateTime.now().add(Duration(seconds: wait));
      _sent = true;
      _mailUnconfirmed = false;
    });
  }

  Future<void> _verifyMail() async {
    if (entryToken(widget.flow, _link.text) == null) {
      _clearLink();
      _alert('사이로에서 직접 받은 가입 인증 링크 전체를 확인해 주세요.');
      return;
    }
    await _run(_Operation.verifyMail, () async {
      final link = _link.text;
      _clearLink();
      final proof = await _api.verifyEmail(link);
      if (!mounted) {
        return;
      }
      if (proof == null) {
        widget.onExit('이미 가입한 주소입니다. 기존 계정으로 로그인하거나 비밀번호를 찾아 주세요.');
        return;
      }
      _email.clear();
      _emailProof = proof;
      if (_scroll.hasClients) {
        _scroll.jumpTo(0);
      }
    });
  }

  Future<void> _sendPhone() async {
    if (_remaining(_smsWait) > 0 || _policy?.phoneRequired != true) {
      return;
    }
    if (signupPhone(_phone.text) == null) {
      _alert('휴대폰 번호를 010-0000-0000 형식으로 입력해 주세요.');
      return;
    }
    await _run(_Operation.sendPhone, () async {
      _forgetPhone();
      _smsExpiry = DateTime.now().add(const Duration(minutes: 5));
      final wait = await _api.sendPhone(_policy!, _phone.text);
      _smsWait = DateTime.now().add(Duration(seconds: wait));
      _phoneSent = true;
    });
  }

  Future<void> _verifyPhone() async {
    if (!_phoneSent || _remaining(_smsExpiry) == 0 || _code.text.length != 6) {
      _alert('유효시간 안에 인증번호 6자리를 입력해 주세요.');
      return;
    }
    await _run(_Operation.verifyPhone, () async {
      final code = _code.text;
      _code.clear();
      _phoneProof = await _api.verifyPhone(_policy!, _phone.text, code);
      _smsUnconfirmed = false;
    });
  }

  Future<void> _submit() async {
    if (!_canSend) {
      return;
    }
    if (_signup) {
      if (_policy == null || _emailProof?.valid != true) {
        _alert('이메일 인증을 완료해 주세요.');
        return;
      }
      final nameError = signupNameError(_name.text);
      if (nameError != null) {
        _alert(nameError);
        return;
      }
      if (signupPhone(_phone.text) == null) {
        _alert('휴대폰 번호를 확인해 주세요.');
        return;
      }
      if (_policy!.phoneRequired && _phoneProof?.valid != true) {
        _alert('휴대폰 번호 인증을 완료해 주세요.');
        return;
      }
      if (!_notice || !_tos) {
        _alert('서비스 이용 권한 안내와 필수 약관을 확인해 주세요.');
        return;
      }
    } else if (entryToken(widget.flow, _link.text) == null) {
      _clearLink();
      _alert('사이로에서 직접 받은 비밀번호 재설정 링크 전체를 확인해 주세요.');
      return;
    }
    final problem = entryPasswordError(_password.text, _confirm.text);
    if (problem != null) {
      _alert(problem);
      return;
    }
    await _run(_signup ? _Operation.signup : _Operation.reset, () async {
      if (_signup) {
        await _api.signup(
          policy: _policy!,
          displayName: _name.text,
          phone: _phone.text,
          emailProof: _emailProof!,
          phoneProof: _phoneProof,
          password: _password.text,
          terms: _tos,
          notice: _notice,
          marketing: _marketing,
        );
        if (mounted) {
          await widget.controller.readSignupSession(uncertain: false);
        }
      } else {
        final link = _link.text;
        _clearLink();
        await _api.reset(link, _password.text);
        if (!mounted) {
          return;
        }
        await widget.controller.resetLocalLogin();
        if (mounted) {
          widget.onExit('비밀번호 변경을 완료했습니다. 새 비밀번호로 다시 로그인해 주세요.');
        }
      }
    });
  }

  Future<void> _document(String code) async {
    try {
      if (await launchUrl(
        _policy!.document(code),
        mode: LaunchMode.externalApplication,
      )) {
        return;
      }
    } catch (_) {}
    _alert('약관 전문을 열지 못했습니다. 브라우저와 연결 상태를 확인해 주세요.');
  }

  void _exit() {
    if (_working) {
      return;
    }
    if (_checkSignup) {
      widget.onExit(null);
      unawaited(widget.controller.readSignupSession(uncertain: true));
    } else {
      widget.onExit(
        _checkReset ? '비밀번호 변경 결과가 미확정입니다. 새 비밀번호로 로그인해 확인해 주세요.' : null,
      );
    }
  }

  Widget _field(
    String id,
    TextEditingController controller,
    String title, {
    TextInputType? keyboard,
    bool hidden = false,
    bool readOnly = false,
    ValueChanged<String>? changed,
  }) => Padding(
    padding: const EdgeInsets.only(top: 14, bottom: 8),
    child: TextField(
      key: Key(id),
      controller: controller,
      enabled: !_working,
      readOnly: readOnly,
      keyboardType: keyboard,
      obscureText: hidden,
      enableSuggestions: false,
      autocorrect: false,
      enableIMEPersonalizedLearning: false,
      autofillHints: null,
      decoration: InputDecoration(
        labelText: title,
        border: const OutlineInputBorder(),
      ),
      onChanged: changed,
    ),
  );

  Widget _primary(String key, String label, VoidCallback? callback) =>
      FilledButton(
        key: Key(key),
        onPressed: _canSend ? callback : null,
        child: Text(label),
      );

  List<Widget> _mail() {
    final wait = _remaining(_mailWait);
    return [
      Text(
        _signup
            ? '이메일로 본인을 확인합니다. 인증 링크를 열어 웹에서 가입한 뒤 앱으로 돌아와 로그인해 주세요.'
            : '가입한 이메일 주소를 입력하면 비밀번호를 다시 만들 수 있는 링크를 보내드립니다.',
      ),
      _field(
        'entry-email',
        _email,
        _signup ? '이메일 주소' : '가입한 이메일 주소',
        keyboard: TextInputType.emailAddress,
        changed: (_) {
          if (_sent) {
            setState(() {
              _sent = false;
              _mailUnconfirmed = false;
              _manual = false;
              _clearLink();
              _password.clear();
              _confirm.clear();
            });
          }
        },
      ),
      if (_sent) ...[
        Text(
          _mailUnconfirmed
              ? '메일 발송 여부가 미확정입니다. 받은편지함과 스팸함을 확인하고 링크가 도착했다면 그대로 진행해 주세요.'
              : _signup
              ? '인증 링크 요청을 접수했습니다. 받은편지함과 스팸함을 확인해 주세요. 링크는 30분 동안 한 번만 사용할 수 있습니다.'
              : '입력한 주소로 가입한 계정이 있다면 재설정 링크를 보냈습니다. 링크는 30분 동안 한 번만 사용할 수 있고, 다시 요청하면 이전 링크는 사라집니다.',
        ),
        if (!_signup) const Text('메일에서 링크를 열어 비밀번호를 바꾼 뒤 앱으로 돌아와 로그인해 주세요.'),
        const SizedBox(height: 12),
        FilledButton(
          onPressed: _working ? null : _exit,
          child: const Text('로그인 화면으로 돌아가기'),
        ),
        TextButton(
          key: const Key('entry-inline'),
          onPressed: _working
              ? null
              : () => setState(() {
                  _manual = !_manual;
                  _clearLink();
                  _password.clear();
                  _confirm.clear();
                }),
          child: Text(_manual ? '앱에서 진행 취소' : '앱에서 계속하기'),
        ),
        if (_manual) ...[
          const Text(
            '본인이 요청한 메일의 링크만 복사해 붙여넣으세요. 다른 사람이 보낸 링크는 사용하지 마세요. 60초가 지나거나 다른 앱으로 이동하면 링크 입력을 지웁니다.',
          ),
          _field(
            'entry-link',
            _link,
            _signup ? '가입 인증 링크' : '비밀번호 재설정 링크',
            hidden: true,
            changed: (_) {
              _linkTimer?.cancel();
              _linkTimer = Timer(const Duration(seconds: 60), () {
                if (mounted) {
                  _clearLink();
                }
              });
            },
          ),
          if (_signup)
            _primary('entry-verify', '이메일 인증 확인', _verifyMail)
          else
            ..._passwordFields(),
        ],
      ],
      if (!_sent)
        _primary(
          'entry-send',
          wait > 0
              ? '$wait초 뒤에 다시 요청'
              : _signup
              ? '인증 메일 보내기'
              : '재설정 링크 받기',
          wait == 0 ? _sendMail : null,
        )
      else
        TextButton(
          key: const Key('entry-send'),
          onPressed: _canSend && wait == 0 ? _sendMail : null,
          child: Text(wait > 0 ? '$wait초 뒤에 다시 요청' : '새 링크 받기'),
        ),
    ];
  }

  List<Widget> _phoneFields(SignupPolicy policy) {
    final wait = _remaining(_smsWait);
    return [
      _field(
        'entry-phone',
        _phone,
        '휴대폰 번호',
        keyboard: TextInputType.phone,
        readOnly: _phoneProof != null,
        changed: (_) => setState(_forgetPhone),
      ),
      if (!policy.phoneRequired)
        const Text('이메일로 본인을 확인하며 휴대폰 번호는 인증 없이 저장됩니다.')
      else ...[
        const Text(
          '입력한 휴대폰 번호는 계정 소유 확인과 계정 복구에만 사용합니다. 인증번호는 문자로 보내며 5분 안에 입력해 주세요.',
        ),
        if (_phoneProof == null) ...[
          if (_smsUnconfirmed)
            const Text('문자 발송 여부가 미확정입니다. 도착한 인증번호가 있다면 입력해 주세요.'),
          _primary(
            'entry-sms',
            wait > 0 ? '$wait초 뒤에 다시 요청' : '인증번호 받기',
            wait == 0 ? _sendPhone : null,
          ),
          if (_phoneSent) ...[
            _field(
              'entry-code',
              _code,
              '문자 인증번호 6자리',
              keyboard: TextInputType.number,
              hidden: true,
            ),
            _primary(
              'entry-phone-verify',
              '인증번호 확인 · ${_remaining(_smsExpiry)}초 남음',
              _verifyPhone,
            ),
          ],
        ] else
          TextButton(
            onPressed: _working ? null : () => setState(_forgetPhone),
            child: const Text('휴대폰 인증 완료 · 번호 변경'),
          ),
      ],
    ];
  }

  Widget _agreement(
    String key,
    String title,
    bool value,
    ValueChanged<bool> update,
  ) => CheckboxListTile(
    key: Key(key),
    contentPadding: EdgeInsets.zero,
    value: value,
    onChanged: _working ? null : (next) => setState(() => update(next == true)),
    title: Text(title),
  );

  Widget _termsLink(SignupPolicy policy, String code, String title) =>
      TextButton(
        onPressed: _working ? null : () => _document(code),
        child: Text('$title 전문 보기 · ${policy.versions[code]}'),
      );

  List<Widget> _registration(SignupPolicy policy) => [
    const Text('인증 링크에 연결된 이메일로 가입합니다.'),
    TextButton(
      onPressed: _working ? null : () => setState(_forgetProof),
      child: const Text('다른 이메일로 인증하기'),
    ),
    _field('entry-name', _name, '이름'),
    ..._phoneFields(policy),
    const Divider(height: 32),
    Text(signupNoticeTitle, style: Theme.of(context).textTheme.titleMedium),
    const Text(signupNoticeBody),
    _agreement(
      'entry-notice',
      signupNoticeConfirm,
      _notice,
      (v) => _notice = v,
    ),
    const Divider(height: 32),
    Text('약관 동의', style: Theme.of(context).textTheme.titleMedium),
    const Text('회원가입과 서비스 이용에 필요한 정보는 개인정보처리방침에 따라 처리됩니다.'),
    _termsLink(policy, 'PRIVACY', '개인정보처리방침'),
    const ExpansionTile(
      title: Text('개인정보 수집·이용 안내'),
      children: [
        Text(
          '가입과 서비스 이용을 위해 다음 정보를 처리합니다. 아래 표의 처리는 서비스 이용계약의 이행에 필요하며 개인정보처리방침에서 자세히 안내합니다.',
        ),
        ListTile(
          title: Text('이메일 · 필수'),
          subtitle: Text('로그인, 인증 메일, 계정 복구, 보안 알림 · 탈퇴 시 삭제'),
        ),
        ListTile(
          title: Text('비밀번호 · 필수'),
          subtitle: Text('로그인. 암호화되어 저장되며 회사는 원문을 알 수 없습니다 · 탈퇴 시 삭제'),
        ),
        ListTile(
          title: Text('이름 · 필수'),
          subtitle: Text('계정 표시, 업무 기록의 담당자 표시 · 탈퇴 시 삭제'),
        ),
        ListTile(
          title: Text('휴대폰 번호와 인증 시각(인증 시각은 문자 인증을 제공하는 동안에만 기록) · 필수'),
          subtitle: Text('인증을 마친 번호의 계정 소유 확인과 계정 복구 · 탈퇴 시 삭제'),
        ),
        ListTile(
          title: Text('로그인 기록 · 자동 기록'),
          subtitle: Text('계정 보호와 부정 이용 방지 · 기록한 날부터 1년'),
        ),
        ListTile(
          title: Text('약관 동의와 철회 기록 · 자동 기록'),
          subtitle: Text('동의 사실의 확인과 분쟁 대응 · 탈퇴한 날부터 3년'),
        ),
        Text('동의를 거부할 권리가 있으며 필수 항목을 제공하지 않으면 회원가입이 되지 않습니다.'),
      ],
    ),
    _agreement(
      'entry-tos',
      '[필수] 만 14세 이상이며 사이로 이용약관에 동의합니다.',
      _tos,
      (v) => _tos = v,
    ),
    _termsLink(policy, 'TOS', '이용약관'),
    if (policy.versions.containsKey('MARKETING')) ...[
      _agreement(
        'entry-marketing',
        '[선택] 이메일로 이벤트·혜택 등 광고성 정보를 받고, 이를 위한 개인정보 수집·이용에 동의합니다.',
        _marketing,
        (v) => _marketing = v,
      ),
      const Text(
        '이메일 주소와 이름을 새 기능·이벤트·혜택 안내 이메일에 씁니다. 문자로는 광고를 보내지 않습니다. 동의를 철회하거나 회원 탈퇴할 때까지 보관합니다. 동의하지 않아도 사이로의 모든 기능을 그대로 쓸 수 있습니다.',
      ),
      _termsLink(policy, 'MARKETING', '이메일 공지·혜택 안내 수신 동의'),
    ],
    ..._passwordFields(),
  ];

  List<Widget> _passwordFields() => [
    _field(
      'entry-password',
      _password,
      _signup ? '비밀번호' : '새 비밀번호',
      hidden: true,
    ),
    const Text('공백 없이 8~12자로 설정해 주세요.'),
    _field(
      'entry-confirm',
      _confirm,
      _signup ? '비밀번호 확인' : '새 비밀번호 확인',
      hidden: true,
    ),
    _primary('entry-complete', _signup ? '가입하기' : '비밀번호 변경', _submit),
  ];

  @override
  Widget build(BuildContext context) {
    final policy = _policy;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          _exit();
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(_signup ? '이메일 가입' : '비밀번호 찾기'),
          leading: BackButton(onPressed: _exit),
        ),
        body: SafeArea(
          child: AutofillGroup(
            onDisposeAction: AutofillContextAction.cancel,
            child: SingleChildScrollView(
              controller: _scroll,
              padding: const EdgeInsets.all(24),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 460),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (_message != null)
                        Semantics(liveRegion: true, child: Text(_message!)),
                      if (_remaining(_blockedUntil) > 0)
                        Text('${_remaining(_blockedUntil)}초 뒤에 다시 시도해 주세요.'),
                      if (_working) const LinearProgressIndicator(),
                      if (_locked)
                        FilledButton(
                          onPressed: _exit,
                          child: Text(
                            _checkSignup ? '로그인 상태 확인' : '로그인 화면으로 돌아가기',
                          ),
                        )
                      else if (_signup && policy == null) ...[
                        if (_busy == _Operation.policy)
                          const LoadingView()
                        else ...[
                          if (_closed) const Text('지금은 회원가입을 받지 않습니다.'),
                          _primary(
                            'entry-policy-retry',
                            '다시 확인하기',
                            _loadPolicy,
                          ),
                        ],
                      ] else if (_emailProof != null && policy != null)
                        ..._registration(policy)
                      else
                        ..._mail(),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
