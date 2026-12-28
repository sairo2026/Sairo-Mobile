import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sairo_mobile/app/app.dart';
import 'package:sairo_mobile/core/api_client.dart';
import 'package:sairo_mobile/core/api_error.dart';
import 'package:sairo_mobile/features/auth/email_entry_api.dart';

import 'support/fake_server.dart';

void main() {
  const launch = '/api/public/launch-availability';
  const signup = '/api/auth/signup/email';
  const verify = '$signup/verify';
  const send = '$signup/verification';
  const phonePath = '/api/auth/phone-verification';
  const reset = '/api/auth/password/reset';
  const address = 'synthetic@example.invalid';
  const digits = '01000000000';
  const sample = '보안예시암호!9';
  final token = 'a' * 43;
  final signupLink =
      'https://app.sairo.agency/signup/verify-email?token=$token';
  final resetLink = 'https://app.sairo.agency/password/reset?token=$token';
  const notice = {
    'routeCode': 'SIGNUP',
    'itemCode': 'LN_SIGNUP_ROLE_SCOPE',
    'version': '2026-12-24.v1',
    'contentHash':
        '070a3d6d220cf13629e2ecca439b38b3310488c5056f11b763bae51fdec2bb34',
    'title': signupNoticeTitle,
    'body': signupNoticeBody,
    'confirmText': signupNoticeConfirm,
    'confirmationMethod': 'CHECKBOX',
  };
  const terms = [
    {
      'termsCode': 'MARKETING',
      'version': '1.0',
      'category': 'MARKETING',
      'required': false,
      'documentUrl': '/legal/marketing',
    },
    {
      'termsCode': 'PRIVACY',
      'version': '1.1.3',
      'category': 'NOTICE',
      'required': false,
      'documentUrl': '/legal/privacy',
    },
    {
      'termsCode': 'TOS',
      'version': '1.1',
      'category': 'TERMS',
      'required': true,
      'documentUrl': '/legal/terms',
    },
  ];
  const signupTerms = {'items': terms, 'phoneVerificationRequired': false};
  const catalog = {
    'items': [notice],
  };
  late FakeSairoServer server;
  late ApiClient client;
  late EmailEntryApi api;
  late SignupPolicy policy;

  setUp(() {
    server = FakeSairoServer();
    client = clientFor(server);
    api = EmailEntryApi(client);
    addTearDown(client.dispose);
    addTearDown(api.dispose);
    policy = SignupPolicy.parse(signupTerms, catalog);
    server.overrides['GET $launch'] = (_) =>
        jsonBody(200, {'memberSignup': true});
    server.overrides['GET /api/terms'] = (_) => jsonBody(
      200,
      signupTerms,
      cookies: ['XSRF-TOKEN=${server.xsrf}; Path=/; Secure'],
    );
    server.overrides['GET /api/legal-notices/catalog'] = (_) =>
        jsonBody(200, catalog);
    server.overrides['POST $send'] = (_) =>
        jsonBody(202, {'accepted': true, 'resendAfterSeconds': 60});
    server.overrides['POST $verify'] = (_) => jsonBody(200, {
      'verifiedEmailTicket': 'proof',
      'existingAccountFound': false,
    });
    server.overrides['POST $signup'] = (_) =>
        jsonBody(201, {'accessCondition': 'PRE_VERIFICATION'});
    server.overrides['POST $reset-request'] = (_) =>
        jsonBody(200, {'accepted': true});
    server.overrides['POST $reset'] = (_) => ResponseBody.fromString('', 204);
  });
  test('가입 개방 확인이 거절되면 약관과 발송을 호출하지 않는다', () async {
    server.overrides['GET $launch'] = (_) =>
        jsonBody(200, {'memberSignup': false});
    expect(await api.policy(), isNull);
    expect(server.requests, hasLength(1));
  });

  test('필수 약관과 개인정보 고지, 서비스 이용 권한 확정 문구를 대조한다', () {
    expect(policy.phoneRequired, isFalse);
    expect(
      policy.document('PRIVACY').toString(),
      'https://app.sairo.agency/legal/privacy?version=1.1.3',
    );
    for (final rows in [
      [terms.first, terms.last],
      [...terms, terms.last],
      [
        terms.first,
        terms[1],
        {...terms.last, 'version': '99'},
      ],
      [
        {...terms.first, 'required': true},
        terms[1],
        terms.last,
      ],
      [
        terms.first,
        {...terms[1], 'documentUrl': '//example.invalid'},
        terms.last,
      ],
    ]) {
      expect(
        () => SignupPolicy.parse({...signupTerms, 'items': rows}, catalog),
        throwsA(isA<ApiError>()),
      );
    }
    expect(
      () => SignupPolicy.parse(signupTerms, {
        'items': [
          {...notice, 'body': '새 문구'},
        ],
      }),
      throwsA(isA<ApiError>()),
    );
    expect(
      () => SignupPolicy.parse(signupTerms, {
        'items': [notice, notice],
      }),
      throwsA(isA<ApiError>()),
    );
  });

  test('메일 링크를 목적별로 분리하고 다른 도메인·추가 파라미터·직접 토큰을 거절한다', () async {
    expect(entryToken(EmailFlow.signup, signupLink), token);
    expect(entryToken(EmailFlow.reset, resetLink), token);
    for (final invalid in [
      token,
      resetLink,
      '$signupLink&token=$token',
      '$signupLink#x',
      signupLink.replaceFirst('https', 'http'),
      signupLink.replaceFirst('.agency/', '.agency.invalid/'),
      signupLink.replaceFirst('app.sairo', 'user@app.sairo'),
    ]) {
      expect(entryToken(EmailFlow.signup, invalid), isNull);
    }
    await expectLater(api.reset(signupLink, sample), throwsA(isA<ApiError>()));
    expect(server.requests, isEmpty);
  });

  test('공백·약한 비밀번호와 길이 오류를 거르고 코드 포인트 수로 센다', () {
    expect(entryPasswordError(sample, sample), isNull);
    expect(entryPasswordError('🍊' * 8, '🍊' * 8), isNull);
    expect(entryPasswordError('a' * 13, 'a' * 13), isNotNull);
    expect(entryPasswordError('password', 'password'), isNotNull);
    expect(entryPasswordError('테스트 암호 입력', '테스트 암호 입력'), isNotNull);
    expect(entryPasswordError(sample, '불일치'), isNotNull);
    expect(signupPhone(digits), '010-0000-0000');
  });

  Future<void> register(
    SignupPolicy rules,
    EntryTicket mail, {
    EntryTicket? sms,
    String name = ' 시험 ',
    bool marketing = false,
    bool notice = true,
  }) => api.signup(
    policy: rules,
    displayName: name,
    phone: digits,
    emailProof: mail,
    phoneProof: sms,
    password: sample,
    terms: true,
    notice: notice,
    marketing: marketing,
  );
  test('이름은 양끝 공백을 정리하고 서버와 같은 코드 포인트 50자 한도를 적용한다', () async {
    final email = (await api.verifyEmail(signupLink))!;
    final limit = '가' * 49 + '🍊';
    for (final name in ['   ', '<b>시험</b>', '$limit나']) {
      await expectLater(
        register(policy, email, name: name),
        throwsA(isA<ApiError>()),
      );
    }
    expect(server.where('POST', signup), isEmpty);
    await register(policy, email, name: ' $limit ');
    expect(
      (server.where('POST', signup).single.data as Map)['displayName'],
      limit,
    );
  });

  test('비인증 휴대폰은 입력만 하며 선택 약관과 개인정보 고지를 동의 항목으로 전송하지 않는다', () async {
    expect(await api.sendEmail(EmailFlow.signup, address), 60);
    final email = (await api.verifyEmail(signupLink))!;
    expect(server.where('POST', verify).single.data, {'token': token});
    await expectLater(
      register(policy, email, notice: false),
      throwsA(isA<ApiError>()),
    );
    await expectLater(api.sendPhone(policy, digits), throwsA(isA<ApiError>()));
    await register(policy, email);
    final request = server.where('POST', signup).single;
    expect(request.headers['X-XSRF-TOKEN'], server.xsrf);
    expect(request.data, {
      'verifiedEmailTicket': 'proof',
      'phone': '010-0000-0000',
      'displayName': '시험',
      'password': sample,
      'agreedTerms': [
        {'termsCode': 'TOS', 'version': '1.1'},
      ],
      'legalNoticeConfirmation': {
        'itemCode': notice['itemCode'],
        'version': notice['version'],
        'contentHash': notice['contentHash'],
      },
    });
    expect(server.where('POST', phonePath), isEmpty);
    expect(
      server.requests.any((r) => r.uri.toString().contains(token)),
      isFalse,
    );
  });
  test('인증 필수일 때 휴대폰 인증을 거치고 선택 동의가 있을 때만 해당 버전을 보낸다', () async {
    final rules = SignupPolicy.parse({
      ...signupTerms,
      'phoneVerificationRequired': true,
    }, catalog);
    final mail = (await api.verifyEmail(signupLink))!;
    await expectLater(register(rules, mail), throwsA(isA<ApiError>()));
    server.overrides['POST $phonePath'] = (_) =>
        jsonBody(202, {'accepted': true, 'resendAfterSeconds': 63});
    server.overrides['POST $phonePath/verify'] = (_) => jsonBody(200, {
      'verifiedPhoneTicket': 'phone-proof',
      'expiresAt': '2099-01-01T00:00:00Z',
    });
    expect(await api.sendPhone(rules, digits), 63);
    final sms = await api.verifyPhone(rules, digits, '000000');
    await register(rules, mail, sms: sms, marketing: true);
    expect(server.where('POST', '$phonePath/verify').single.data, {
      'phone': '010-0000-0000',
      'purpose': 'SIGNUP',
      'code': '000000',
    });
    final body = server.where('POST', signup).single.data as Map;
    expect(body.containsKey('phone'), isFalse);
    expect(body['verifiedPhoneTicket'], 'phone-proof');
    expect(body['agreedTerms'], [
      {'termsCode': 'TOS', 'version': '1.1'},
      {'termsCode': 'MARKETING', 'version': '1.0'},
    ]);
  });
  test('세션을 바꾸면 이전 인증 흐름과 가입을 계속할 수 없다', () async {
    final email = (await api.verifyEmail(signupLink))!;
    client.startNewSession();
    await expectLater(
      register(policy, email),
      throwsA(isA<RequestCancelledException>()),
    );
    expect(server.where('POST', signup), isEmpty);
  });

  Finder field(String key) => find.byKey(Key(key));
  Future<void> tap(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target);
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  Future<void> enter(WidgetTester tester, String key, String value) async {
    await tester.ensureVisible(field(key));
    await tester.enterText(field(key), value);
    await tester.pump();
  }

  Future<void> open(WidgetTester tester, {bool recovery = false}) async {
    await tester.pumpWidget(SairoApp(client: client));
    await tester.pumpAndSettle();
    await tap(tester, field(recovery ? 'password-start' : 'signup-start'));
  }

  Future<void> inline(WidgetTester tester, {bool recovery = false}) async {
    await open(tester, recovery: recovery);
    await enter(tester, 'entry-email', address);
    await tap(tester, field('entry-send'));
    expect(find.text('로그인 화면으로 돌아가기'), findsOneWidget);
    expect(field('entry-link'), findsNothing);
    await tap(tester, field('entry-inline'));
    final link = tester.widget<TextField>(field('entry-link'));
    expect(link.obscureText, isTrue);
    expect(link.enableSuggestions, isFalse);
    expect(link.enableIMEPersonalizedLearning, isFalse);
    expect(link.autofillHints, isNull);
    await enter(tester, 'entry-link', recovery ? resetLink : signupLink);
  }

  testWidgets('메일과 문자 응답이 유실돼도 수신한 링크·번호로 진행하고 재전송을 차단한다', (tester) async {
    server.overrides['GET /api/terms'] = (_) =>
        jsonBody(200, {...signupTerms, 'phoneVerificationRequired': true});
    server.overrides['POST $send'] = (_) =>
        jsonBody(502, errorBody('BAD_GATEWAY'));
    server.overrides['POST $phonePath'] = (_) =>
        jsonBody(504, errorBody('GATEWAY_TIMEOUT'));
    server.overrides['POST $phonePath/verify'] = (_) => jsonBody(200, {
      'verifiedPhoneTicket': 'phone-proof',
      'expiresAt': '2099-01-01T00:00:00Z',
    });
    await inline(tester);
    expect(find.textContaining('메일 발송 여부가 미확정'), findsOneWidget);
    expect(find.textContaining('인증 링크 요청을 접수'), findsNothing);
    expect(tester.widget<TextButton>(field('entry-send')).onPressed, isNull);
    await tap(tester, field('entry-verify'));
    await enter(tester, 'entry-phone', digits);
    await tap(tester, field('entry-sms'));
    expect(find.textContaining('문자 발송 여부가 미확정'), findsOneWidget);
    expect(tester.widget<FilledButton>(field('entry-sms')).onPressed, isNull);
    await enter(tester, 'entry-code', '000000');
    await tap(tester, field('entry-phone-verify'));
    expect(find.textContaining('휴대폰 인증 완료'), findsOneWidget);
    expect(server.where('POST', send), hasLength(1));
    expect(server.where('POST', phonePath), hasLength(1));
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('가입 닫힘은 안내만 제공하며 이메일 요청이 없다', (tester) async {
    server.overrides['GET $launch'] = (_) =>
        jsonBody(200, {'memberSignup': false});
    await open(tester);
    expect(find.text('지금은 회원가입을 받지 않습니다.'), findsOneWidget);
    expect(field('entry-email'), findsNothing);
    expect(server.where('POST', send), isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('인증 링크는 60초 뒤 지우고 직접 보낸 주소를 바꾸면 이전 단계로 돌아간다', (tester) async {
    await inline(tester);
    await tester.pump(const Duration(seconds: 61));
    expect(
      tester.widget<TextField>(field('entry-link')).controller!.text,
      isEmpty,
    );
    await enter(tester, 'entry-email', 'another@example.invalid');
    expect(field('entry-link'), findsNothing);
    expect(server.where('POST', verify), isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('복구 요청과 재설정을 분리하고 성공 시 새 로그인으로 돌아온다', (tester) async {
    await inline(tester, recovery: true);
    expect(server.where('GET', launch), isEmpty);
    expect(server.where('POST', '$reset-request').single.data, {
      'email': address,
    });
    await enter(tester, 'entry-password', sample);
    await enter(tester, 'entry-confirm', sample);
    await tap(tester, field('entry-complete'));
    expect(server.where('POST', reset).single.data, {
      'token': token,
      'newPassword': sample,
    });
    expect(field('login-email'), findsOneWidget);
    expect(find.textContaining('비밀번호 변경을 완료했습니다'), findsOneWidget);
  });
  testWidgets('미확정 재설정은 재전송하지 않고 로그인 확인 경로를 안내한다', (tester) async {
    final gate = Completer<ResponseBody>();
    server.overrides['POST $reset'] = (_) => gate.future;
    await inline(tester, recovery: true);
    await enter(tester, 'entry-password', sample);
    await enter(tester, 'entry-confirm', sample);
    await tester.ensureVisible(field('entry-complete'));
    await tester.tap(field('entry-complete'));
    await tester.pump();
    await tester.tap(field('entry-complete'));
    await tester.pump();
    gate.complete(jsonBody(502, errorBody('BAD_GATEWAY')));
    await tester.pumpAndSettle();
    expect(find.textContaining('변경 결과가 미확정'), findsOneWidget);
    expect(field('entry-complete'), findsNothing);
    expect(server.where('POST', reset), hasLength(1));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  Future<void> fillSignup(WidgetTester tester) async {
    await inline(tester);
    await tap(tester, field('entry-verify'));
    await enter(tester, 'entry-name', '시험');
    await enter(tester, 'entry-phone', digits);
    await tap(tester, field('entry-notice'));
    await tap(tester, field('entry-tos'));
    await enter(tester, 'entry-password', sample);
    await enter(tester, 'entry-confirm', sample);
  }

  testWidgets('이름 51자는 제출 전에 안내하고 이메일을 변경하면 이전 인증과 입력을 폐기한다', (tester) async {
    await fillSignup(tester);
    await enter(tester, 'entry-name', '가' * 51);
    await tap(tester, field('entry-complete'));
    expect(find.textContaining('50자 이하'), findsOneWidget);
    expect(server.where('POST', signup), isEmpty);
    await tap(tester, find.text('다른 이메일로 인증하기'));
    expect(
      tester.widget<TextField>(field('entry-email')).controller!.text,
      isEmpty,
    );
    expect(field('entry-name'), findsNothing);
    expect(field('entry-password'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('가입 완료 후 서버 세션을 읽으며 비밀번호 로그인을 반복하지 않는다', (tester) async {
    server.overrides['POST $signup'] = (_) {
      server.signedIn = true;
      return jsonBody(
        201,
        {'accessCondition': 'ACTIVE'},
        cookies: ['SESSION=sess-1; Path=/; Secure'],
      );
    };
    await fillSignup(tester);
    await tap(tester, field('entry-complete'));
    expect(field('login-email'), findsNothing);
    expect(server.where('POST', signup), hasLength(1));
    expect(server.where('POST', '/api/auth/login'), isEmpty);
    expect(server.where('GET', '/api/auth/context').length, greaterThan(1));
  });
  testWidgets('잘못된 201도 미확정으로 잠그고 상태만 조회한다', (tester) async {
    server.overrides['POST $signup'] = (_) => jsonBody(201, {});
    await fillSignup(tester);
    await tap(tester, field('entry-complete'));
    expect(find.textContaining('가입 결과가 미확정'), findsOneWidget);
    expect(field('entry-complete'), findsNothing);
    await tap(tester, find.text('로그인 상태 확인'));
    expect(server.where('POST', signup), hasLength(1));
    expect(field('login-email'), findsOneWidget);
  });
}
