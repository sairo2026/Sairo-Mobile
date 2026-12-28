import 'package:dio/dio.dart' show CancelToken;

import '../../core/api_client.dart';
import '../../core/api_error.dart';
import '../../core/wire.dart';
import 'session_info.dart';

enum EmailFlow { signup, reset }

const _signupNotice = {
  'itemCode': 'LN_SIGNUP_ROLE_SCOPE',
  'version': '2026-12-24.v1',
  'contentHash':
      '070a3d6d220cf13629e2ecca439b38b3310488c5056f11b763bae51fdec2bb34',
};
const signupNoticeTitle = '서비스 이용 권한 안내';
const signupNoticeBody =
    '사이로는 공인중개사무소의 업무와 정보 관리를 돕는 소프트웨어 서비스입니다. 이용자를 대신해 부동산 중개행위를 하거나 공인중개사 자격을 부여하지 않습니다. 사이로에서 정해지는 계정 역할(대표·직원)과 기능 이용 권한은 법에 따른 중개행위 권한과 별개입니다.';
const signupNoticeConfirm = '위 내용을 확인했습니다.';

class SignupPolicy {
  const SignupPolicy._(this.phoneRequired, this.versions);
  final bool phoneRequired;
  final Map<String, String> versions;
  static const paths = {
    'TOS': '/legal/terms',
    'PRIVACY': '/legal/privacy',
    'MARKETING': '/legal/marketing',
  };

  Uri document(String code) =>
      Uri.https('app.sairo.agency', paths[code]!, {'version': versions[code]!});

  factory SignupPolicy.parse(Object? terms, Object? catalog) {
    final signups = reqList(
      asObject(catalog),
      'items',
      asObject,
    ).where((r) => r['routeCode'] == 'SIGNUP').toList();
    const expected = {
      ..._signupNotice,
      'title': signupNoticeTitle,
      'body': signupNoticeBody,
      'confirmText': signupNoticeConfirm,
      'confirmationMethod': 'CHECKBOX',
    };
    if (signups.length != 1 ||
        expected.entries.any((e) => signups.single[e.key] != e.value)) {
      throw ApiError.contract();
    }
    final data = asObject(terms);
    final versions = <String, String>{};
    // 웹 전문이 있는 버전만 허용한다. 시행 여부는 매번 서버의 SIGNUP 목록으로 판단한다.
    const known = {
      'TOS': {'1.1', '1.2'},
      'PRIVACY': {'1.1.3', '1.2'},
      'MARKETING': {'1.0'},
    };
    const categories = {
      'TOS': 'TERMS',
      'PRIVACY': 'NOTICE',
      'MARKETING': 'MARKETING',
    };
    for (final row in reqList(data, 'items', asObject)) {
      final code = reqText(row, 'termsCode');
      final version = reqText(row, 'version');
      if (versions.containsKey(code) ||
          known[code]?.contains(version) != true ||
          row['category'] != categories[code] ||
          row['documentUrl'] != paths[code] ||
          reqBool(row, 'required') != (code == 'TOS')) {
        throw ApiError.contract();
      }
      versions[code] = version;
    }
    if (!versions.containsKey('TOS') || !versions.containsKey('PRIVACY')) {
      throw ApiError.contract();
    }
    return SignupPolicy._(
      reqBool(data, 'phoneVerificationRequired'),
      Map.unmodifiable(versions),
    );
  }
}

bool validEntryEmail(String email) =>
    email.trim().length <= 254 &&
    RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email.trim());

String? signupNameError(String text) {
  final name = text.trim();
  if (name.isEmpty || name.runes.length > 50) {
    return '이름을 1자 이상 50자 이하로 입력해 주세요.';
  }
  if (RegExp(r'<\s*[/!?a-zA-Z]').hasMatch(name)) {
    return '이름에 HTML 태그를 사용할 수 없습니다.';
  }
  return null;
}

String? signupPhone(String text) {
  final value = text.trim();
  if (RegExp(r'^01\d-\d{3,4}-\d{4}$').hasMatch(value)) {
    return value;
  }
  if (!RegExp(r'^01\d{8,9}$').hasMatch(value)) {
    return null;
  }
  return '${value.substring(0, 3)}-${value.substring(3, value.length - 4)}-${value.substring(value.length - 4)}';
}

String? entryPasswordError(String value, String confirm) {
  if (value.runes.length < 8 || value.runes.length > 12) {
    return '8~12자 이내로 설정해 주세요.';
  }
  if (RegExp(r'[\s\u0085\u001c-\u001f\ufeff]').hasMatch(value)) {
    return '비밀번호에 공백을 사용할 수 없습니다.';
  }
  if (const {
    '12345678',
    '123456789',
    '1234567890',
    '11111111',
    '00000000',
    'password',
    'password1',
    'qwerty123',
    'qwertyuiop',
    'abcd1234',
    'asdf1234',
    'iloveyou',
  }.contains(value.toLowerCase())) {
    return '안전성이 낮은 비밀번호입니다. 다른 비밀번호를 입력해 주세요.';
  }
  if (value != confirm) {
    return '비밀번호가 일치하지 않습니다.';
  }
  return null;
}

/// 메일의 링크를 열거나 주소 전체를 API로 보내지 않는다. 두 목적은 서로 바꿔 쓸 수 없다.
String? entryToken(EmailFlow flow, String link) {
  final match = RegExp(
    r'^https://app\.sairo\.agency/(signup/verify-email|password/reset)\?token=([a-zA-Z0-9_-]{43})$',
  ).firstMatch(link.trim());
  if (match == null ||
      match[1] !=
          (flow == EmailFlow.signup
              ? 'signup/verify-email'
              : 'password/reset')) {
    return null;
  }
  return match[2];
}

class EntryTicket {
  const EntryTicket(this.value, this.expires);
  final String value;
  final DateTime expires;
  bool get valid => value.isNotEmpty && expires.isAfter(DateTime.now());
}

/// 로그인 전 요청만 다룬다. 세션이 바뀐 경우 이전 가입 화면에서 추가 호출하지 않는다.
class EmailEntryApi {
  EmailEntryApi(this._client) : _generation = _client.sessionGeneration;
  final ApiClient _client;
  final int _generation;
  CancelToken? _pending;
  bool _disposed = false;
  bool get active => !_disposed && _generation == _client.sessionGeneration;
  void dispose() {
    _disposed = true;
    _pending?.cancel();
  }

  Future<Object?> _call(
    String path, {
    Json? body,
    Json? query,
    int expected = 200,
  }) async {
    if (!active || _pending != null) {
      throw const RequestCancelledException();
    }
    final token = _pending = CancelToken();
    try {
      final response = await _client.send(
        body == null ? 'GET' : 'POST',
        path,
        data: body,
        query: query,
        cancelToken: token,
        requireXsrf: body != null,
        reportSessionExpiry: false,
      );
      if (!active) {
        throw const RequestCancelledException();
      }
      if (response.statusCode != expected) {
        throw ApiError.contract();
      }
      return response.data;
    } finally {
      _pending = null;
    }
  }

  Future<SignupPolicy?> policy() async {
    final availability = asObject(
      await _call('/api/public/launch-availability'),
    );
    if (!reqBool(availability, 'memberSignup')) {
      return null;
    }
    final terms = await _call('/api/terms', query: {'context': 'SIGNUP'});
    final catalog = await _call('/api/legal-notices/catalog');
    return SignupPolicy.parse(terms, catalog);
  }

  Future<int> sendEmail(EmailFlow flow, String email) async {
    if (!validEntryEmail(email)) {
      throw ApiError.contract();
    }
    final signup = flow == EmailFlow.signup;
    final response = asObject(
      await _call(
        signup
            ? '/api/auth/signup/email/verification'
            : '/api/auth/password/reset-request',
        body: {'email': email.trim()},
        expected: signup ? 202 : 200,
      ),
    );
    if (!reqBool(response, 'accepted')) {
      throw ApiError.contract();
    }
    return signup ? reqCount(response, 'resendAfterSeconds') : 60;
  }

  Future<EntryTicket?> verifyEmail(String link) async {
    final token = entryToken(EmailFlow.signup, link);
    if (token == null) {
      throw ApiError.contract();
    }
    final start = DateTime.now();
    final result = asObject(
      await _call('/api/auth/signup/email/verify', body: {'token': token}),
    );
    if (reqBool(result, 'existingAccountFound')) {
      return null;
    }
    return EntryTicket(
      reqText(result, 'verifiedEmailTicket'),
      start.add(const Duration(minutes: 10)),
    );
  }

  Future<int> sendPhone(SignupPolicy policy, String input) async {
    final phone = signupPhone(input);
    if (!policy.phoneRequired || phone == null) {
      throw ApiError.contract();
    }
    final result = asObject(
      await _call(
        '/api/auth/phone-verification',
        body: {'phone': phone, 'purpose': 'SIGNUP'},
        expected: 202,
      ),
    );
    if (!reqBool(result, 'accepted')) {
      throw ApiError.contract();
    }
    return reqCount(result, 'resendAfterSeconds');
  }

  Future<EntryTicket> verifyPhone(
    SignupPolicy policy,
    String input,
    String code,
  ) async {
    final phone = signupPhone(input);
    if (!policy.phoneRequired ||
        phone == null ||
        !RegExp(r'^\d{6}$').hasMatch(code)) {
      throw ApiError.contract();
    }
    final result = asObject(
      await _call(
        '/api/auth/phone-verification/verify',
        body: {'phone': phone, 'purpose': 'SIGNUP', 'code': code},
      ),
    );
    return EntryTicket(
      reqText(result, 'verifiedPhoneTicket'),
      reqInstant(result, 'expiresAt'),
    );
  }

  Future<void> signup({
    required SignupPolicy policy,
    required String displayName,
    required String phone,
    required EntryTicket emailProof,
    required EntryTicket? phoneProof,
    required String password,
    required bool terms,
    required bool notice,
    required bool marketing,
  }) async {
    final formatted = signupPhone(phone);
    if (!terms ||
        !notice ||
        !emailProof.valid ||
        formatted == null ||
        signupNameError(displayName) != null ||
        entryPasswordError(password, password) != null ||
        (policy.phoneRequired && phoneProof?.valid != true) ||
        (marketing && !policy.versions.containsKey('MARKETING'))) {
      throw ApiError.contract();
    }
    final response = asObject(
      await _call(
        '/api/auth/signup/email',
        expected: 201,
        body: {
          'displayName': displayName.trim(),
          'password': password,
          'verifiedEmailTicket': emailProof.value,
          if (policy.phoneRequired)
            'verifiedPhoneTicket': phoneProof!.value
          else
            'phone': formatted,
          'agreedTerms': [
            for (final code in ['TOS', if (marketing) 'MARKETING'])
              {'termsCode': code, 'version': policy.versions[code]},
          ],
          'legalNoticeConfirmation': _signupNotice,
        },
      ),
    );
    if (AccessCondition.parse(reqString(response, 'accessCondition')) == null) {
      throw ApiError.contract();
    }
  }

  Future<void> reset(String link, String password) async {
    final token = entryToken(EmailFlow.reset, link);
    if (token == null || entryPasswordError(password, password) != null) {
      throw ApiError.contract();
    }
    await _call(
      '/api/auth/password/reset',
      expected: 204,
      body: {'token': token, 'newPassword': password},
    );
  }
}
