import 'dart:async';

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:material_ui/material_ui.dart';

import 'app/app.dart';
import 'app/theme.dart';
import 'core/api_client.dart';
import 'core/team_access.dart';

void main() {
  if (!kDebugMode || apiBaseUrl != trialOrigin) {
    runApp(const SairoApp());
    return;
  }
  runApp(const TrialApp());
}

class TrialApp extends StatefulWidget {
  const TrialApp({super.key});
  @override
  State<TrialApp> createState() => _TrialAppState();
}

class _TrialAppState extends State<TrialApp> {
  final _access = TeamAccess();
  final _code = TextEditingController();
  ApiClient? _client;
  bool _busy = false;
  String? _message;

  Future<void> _enter() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    final code = _code.text.trim();
    _code.clear();
    final failure = await _access.enter(code);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _message = failure;
      if (failure == null) {
        _client = _access.createClient(
          () => scheduleMicrotask(() => _leave(expired: true)),
        );
      }
    });
  }

  void _leave({bool expired = false}) {
    final client = _client;
    if (!mounted || client == null) return;
    setState(() {
      _client = null;
      _message = expired
          ? '팀 접속이 끝났습니다. 다시 접속한 뒤에는 저장 결과를 확인하고 작업을 이어가세요.'
          : '이 기기에서 팀 접속을 종료했습니다.';
    });
    client.startNewSession();
    client.dio.close(force: true);
    unawaited(client.clearSession());
    unawaited(_access.exit());
    WidgetsBinding.instance.addPostFrameCallback((_) => client.dispose());
  }

  @override
  void dispose() {
    _code.dispose();
    _access.dispose();
    _client?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final client = _client;
    if (client != null) {
      return Directionality(
        textDirection: TextDirection.ltr,
        child: Column(
          children: [
            Material(
              color: const Color(0xff3237b6),
              child: SafeArea(
                bottom: false,
                child: Row(
                  children: [
                    const SizedBox(width: 16),
                    const Expanded(
                      child: Text(
                        '팀 시험 · 합성 자료만 사용',
                        style: TextStyle(color: Colors.white, fontSize: 14),
                      ),
                    ),
                    GestureDetector(
                      onTap: () => _leave(),
                      child: const Padding(
                        padding: EdgeInsets.all(16),
                        child: Text(
                          '접속 종료',
                          style: TextStyle(color: Colors.white, fontSize: 14),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Expanded(child: SairoApp(client: client, checkVersion: true)),
          ],
        ),
      );
    }

    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildSairoTheme(),
      home: Scaffold(
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 460),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      '사이로 팀 시험',
                      style: TextStyle(
                        fontSize: 26,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      '대표와 직원 전용입니다. 개인별 접속 코드를 입력한 뒤 시험 계정으로 로그인하세요.',
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      '같은 코드로 접속한 다른 창은 종료됩니다. 먼저 작업을 저장하세요. 실제 고객 정보나 카드 정보를 입력하지 마세요.',
                    ),
                    const SizedBox(height: 24),
                    TextField(
                      controller: _code,
                      enabled: !_busy,
                      obscureText: true,
                      enableSuggestions: false,
                      autocorrect: false,
                      keyboardType: TextInputType.visiblePassword,
                      autofillHints: null,
                      decoration: const InputDecoration(labelText: '팀 접속 코드'),
                      onSubmitted: (_) => _enter(),
                    ),
                    if (_message != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Semantics(
                          liveRegion: true,
                          child: Text(_message!),
                        ),
                      ),
                    const SizedBox(height: 20),
                    FilledButton(
                      onPressed: _busy ? null : _enter,
                      child: Text(_busy ? '확인 중…' : '팀 시험 시작'),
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
