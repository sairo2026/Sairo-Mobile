import 'dart:io';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sairo_mobile/core/api_client.dart';
import 'package:sairo_mobile/core/api_error.dart';
import 'package:sairo_mobile/features/auth/auth_repository.dart';
import 'package:sairo_mobile/features/auth/email_entry_api.dart';
import 'package:sairo_mobile/features/auth/session_info.dart';
import 'package:sairo_mobile/features/version/version_gate.dart';
import 'package:sairo_mobile/features/office/office_api.dart';

const origin = 'http://127.0.0.1:8080';
const email = 'mobile-join@launch-e2e.example.invalid';
String password() =>
    'Aa9!${List.generate(8, (_) => String.fromCharCode(97 + Random.secure().nextInt(26))).join()}';
Future<String> mail(String path) async {
  final dio = Dio(
    BaseOptions(
      baseUrl: origin,
      followRedirects: false,
      validateStatus: (_) => true,
    ),
  );
  try {
    for (int i = 0; i < 25; i++) {
      final response = await dio.get(
        '/api/__e2e/messages/mail/latest',
        queryParameters: {'to': email},
        options: Options(
          headers: {'X-E2E-Token': Platform.environment['E2E_FIXTURE_TOKEN']!},
        ),
      );
      if (response.statusCode == 200) {
        final body = response.data['body'] as String;
        final found = RegExp(RegExp.escape(path) + r'\?token=[a-zA-Z0-9_-]+')
            .firstMatch(body);
        if (found != null) return 'https://app.sairo.agency${found[0]!}';
      }
      await Future<void>.delayed(const Duration(milliseconds: 600));
    }
    throw StateError('No local mail');
  } finally {
    dio.close(force: true);
  }
}

void check(bool pass) {
  if (!pass) throw StateError('contract');
}

void main() {
  test('Mobile repositories on loopback only', () async {
    check(
      Platform.environment['E2E_API_ORIGIN'] == origin &&
          Platform.environment['GITHUB_ACTIONS'] == 'true',
    );
    final client = ApiClient(baseUrl: origin);
    addTearDown(client.dispose);
    final auth = AuthRepository(client);
    final api = EmailEntryApi(client);
    final first = password(), second = password();
    String step = 'start';
    try {
      for (final p in ['ANDROID', 'IOS']) {
        step = p;
        final res = await client.send(
          'GET',
          '/api/public/app-version-policy',
          query: {'platform': p, 'build': 1},
        );
        VersionPolicy.read((platform: p, number: 1), res.data);
      }
      step = 'catalog';
      final rules = (await api.policy())!;
      check(!rules.phoneRequired);
      step = 'signup-send';
      check(await api.sendEmail(EmailFlow.signup, email) == 60);
      step = 'signup-capture';
      final link = await mail('/signup/verify-email');
      step = 'signup-verify';
      final proof = (await api.verifyEmail(link))!;
      step = 'signup';
      await api.signup(
        policy: rules,
        displayName: '시험계정',
        phone: '010-0000-0000',
        emailProof: proof,
        phoneProof: null,
        password: first,
        terms: true,
        notice: true,
        marketing: false,
      );
      api.dispose();
      client.startNewSession();
      step = 'session';
      final session = await auth.fetchSession();
      check(
        session.accessCondition == AccessCondition.preVerification &&
            session.identityKnown,
      );
      step = 'office-access';
      final office = OfficeApi(client, session);
      final token = CancelToken();
      check(await office.checkAccess(token) == null);
      step = 'office-mine';
      check(await office.mine(token) == null);
      step = 'office-search';
      await office.search({'name': '합성사무소'}, 0, token);
      step = 'logout';
      await auth.logout();
      await auth.clearLocalSession();
      client.startNewSession();
      final reset = EmailEntryApi(client);
      step = 'recovery-send';
      await reset.sendEmail(EmailFlow.reset, email);
      step = 'recovery-capture';
      final recovery = await mail('/password/reset');
      step = 'recovery';
      await reset.reset(recovery, second);
      reset.dispose();
      step = 'login';
      await auth.login(email, second);
      client.startNewSession();
      step = 'reauth';
      check((await auth.fetchSession()).userId == session.userId);
      await auth.logout();
      stdout.writeln(
        'ISOLATED_OK versions signup session office-search reset login logout',
      );
    } catch (e) {
      final safe = e is ApiError && RegExp(r'^[A-Z_]+$').hasMatch(e.code)
          ? e.code
          : 'unavailable';
      stdout.writeln('ISOLATED_FAIL $step $safe');
      fail('isolated check failed');
    }
  }, timeout: const Timeout(Duration(minutes: 3)));
}
