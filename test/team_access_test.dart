import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sairo_mobile/core/team_access.dart';
import 'package:sairo_mobile/team_main.dart';

class _Adapter implements HttpClientAdapter {
  _Adapter(this.reply);
  final ResponseBody Function(RequestOptions) reply;
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return reply(options);
  }

  @override
  void close({bool force = false}) {}
}

const _example = 'dummy-for-test-only-xxxxxxxxxxxxxxxxxxxxxxxxxx';
const _cookie =
    '__Host-sairoTeam=$_example; Path=/; Secure; HttpOnly; SameSite=Strict; Max-Age=28800';
ResponseBody _reply({
  String cookie = _cookie,
  String to = '/_team/seat',
  int status = 303,
}) => ResponseBody.fromString(
  '',
  status,
  headers: {
    'location': [to],
    'set-cookie': [
      'XSRF-TOKEN=; Path=/; Secure; Max-Age=0; SameSite=Strict',
      cookie,
    ],
  },
);
Dio _client(_Adapter adapter) =>
    Dio(BaseOptions(baseUrl: trialOrigin, validateStatus: (_) => true))
      ..httpClientAdapter = adapter;

ResponseBody _memberGate(RequestOptions req) {
  if (req.uri.path == '/api/me') {
    return ResponseBody.fromString(
      '{}',
      401,
      headers: {
        'content-type': ['application/json'],
      },
    );
  }
  return _reply();
}

void main() {
  test('서로 다른 팀 세션 쿠키가 중복되면 차단한다', () async {
    final gate = _Adapter(
      (_) => ResponseBody.fromString(
        '',
        303,
        headers: {
          'location': ['/_team/seat'],
          'set-cookie': [_cookie, _cookie.replaceAll('dummy-', 'other-')],
        },
      ),
    );
    final access = TeamAccess(transport: _client(gate));
    expect(await access.enter(_example), isNotNull);
    expect(gate.requests, hasLength(1));
    access.dispose();
  });
  test('회원 확인에서 한 번만 내려오는 XSRF로 첫 로그인 요청을 보호한다', () async {
    final gate = _Adapter(
      (req) => req.uri.path == '/api/me'
          ? ResponseBody.fromString(
              '{}',
              401,
              headers: {
                'content-type': ['application/json'],
                'set-cookie': [
                  'XSRF-TOKEN=test-only; Path=/; Secure; SameSite=Lax',
                  'SESSION=ignored; Path=/; Secure; HttpOnly',
                ],
              },
            )
          : _reply(),
    );
    final access = TeamAccess(transport: _client(gate));
    expect(await access.enter(_example), isNull);
    final api = _Adapter((_) => ResponseBody.fromString('{}', 200));
    final client = access.createClient(
      () => fail('expired'),
      transport: _client(api),
    );
    await client.send('POST', '/api/auth/login', requireXsrf: true);
    final request = api.requests.single;
    expect(request.headers['X-XSRF-TOKEN'], 'test-only');
    expect(request.headers['cookie'], contains('XSRF-TOKEN=test-only'));
    expect(request.headers['cookie'], contains('__Host-sairoTeam='));
    expect(request.headers['cookie'], isNot(contains('SESSION=ignored')));
    client.dispose();
    access.dispose();
  });

  test('공용 좌석 경로 이후 운영자 권한은 차단하고 암호가 든 HTML을 요청하지 않는다', () async {
    final gate = _Adapter(
      (req) => req.uri.path == '/api/me'
          ? ResponseBody.fromString('', 403)
          : _reply(),
    );
    final access = TeamAccess(transport: _client(gate));
    expect(await access.enter(_example), isNotNull);
    expect(gate.requests.map((r) => r.uri.path), ['/_team/login', '/api/me']);
    expect(() => access.createClient(() {}), throwsStateError);
    access.dispose();
  });

  test('로그아웃 때 게이트 세션도 종료하고 재접속 시 새 XSRF로 로그인한다', () async {
    var generation = 0;
    final gate = _Adapter((r) {
      if (r.uri.path != '/api/me') return _reply();
      generation++;
      return ResponseBody.fromString(
        '{}',
        401,
        headers: {
          'content-type': ['application/json'],
          'set-cookie': [
            'XSRF-TOKEN=issued-$generation; Path=/; Secure; SameSite=Lax',
          ],
        },
      );
    });
    final access = TeamAccess(transport: _client(gate));
    var exits = 0;
    for (var i = 1; i <= 2; i++) {
      expect(await access.enter(_example), isNull);
      final api = _Adapter((_) => ResponseBody.fromString('{}', 200));
      final client = access.createClient(
        () => exits++,
        transport: _client(api),
      );
      await client.send('POST', '/api/auth/login', requireXsrf: true);
      expect(api.requests.single.headers['X-XSRF-TOKEN'], 'issued-$i');
      await client.clearSession();
      expect(exits, i);
      expect(gate.requests.last.uri.path, '/_team/signout');
      await expectLater(
        client.dio.get<dynamic>('/api/me'),
        throwsA(isA<DioException>()),
      );
      client.dispose();
    }
    access.dispose();
  });

  test('접속 코드와 제품 쿠키를 분리하고 대상과 리다이렉트를 제한한다', () async {
    final gate = _Adapter(_memberGate);
    final access = TeamAccess(transport: _client(gate));
    expect(await access.enter(_example), isNull);
    expect(gate.requests.first.uri.toString(), '$trialOrigin/_team/login');
    expect(gate.requests.first.followRedirects, isFalse);
    expect(gate.requests.first.headers['Origin'], trialOrigin);
    final api = _Adapter((_) => ResponseBody.fromString('{}', 200));
    final client = access.createClient(
      () => fail('unexpected expiry'),
      transport: _client(api),
    );
    await client.dio.get<dynamic>('/api/me');
    expect(api.requests.single.headers['cookie'], '__Host-sairoTeam=$_example');
    expect(api.requests.single.followRedirects, isFalse);
    await client.dio.post<dynamic>('/api/auth/login');
    expect(api.requests.last.headers['Origin'], trialOrigin);
    expect(api.requests.last.headers['cookie'], '__Host-sairoTeam=$_example');
    for (final path in [
      'https://example.invalid/api/me',
      '/api/ops/me',
      '/_team/identity',
    ]) {
      await expectLater(
        client.dio.get<dynamic>(path),
        throwsA(isA<DioException>()),
      );
    }
    await access.exit();
    await expectLater(
      client.dio.get<dynamic>('/api/me'),
      throwsA(isA<DioException>()),
    );
    expect(api.requests, hasLength(2));
    expect(gate.requests.last.uri.path, '/_team/signout');
    client.dispose();
    access.dispose();
  });

  test('운영자 경로, 외부 이동, 보호 속성 없는 쿠키, 제한 응답을 허용하지 않는다', () async {
    for (final response in [
      _reply(to: '/ops/login'),
      _reply(to: 'https://example.invalid/login'),
      _reply(cookie: _cookie.replaceFirst('Secure;', '')),
      _reply(status: 403),
      _reply(status: 429),
      _reply(status: 410),
      _reply(status: 200),
    ]) {
      final access = TeamAccess(transport: _client(_Adapter((_) => response)));
      expect(await access.enter(_example), isNotNull);
      expect(() => access.createClient(() {}), throwsStateError);
      access.dispose();
    }
  });

  test('게이트 만료 시 제품 요청을 반복하지 않는다', () async {
    final access = TeamAccess(transport: _client(_Adapter(_memberGate)));
    await access.enter(_example);
    var expired = 0;
    final api = _Adapter((_) => ResponseBody.fromString('', 401));
    final client = access.createClient(
      () => expired++,
      transport: _client(api),
    );
    await client.dio.post<dynamic>('/api/tasks');
    expect(expired, 1);
    expect(api.requests, hasLength(1));
    client.dispose();
    access.dispose();
  });

  testWidgets('접속 전에는 회원 화면을 열지 않는다', (tester) async {
    await tester.pumpWidget(const TrialApp());
    expect(find.text('팀 접속 코드'), findsOneWidget);
    await tester.tap(find.text('팀 시험 시작'));
    await tester.pumpAndSettle();
    expect(find.textContaining('접속 코드를 확인하세요'), findsOneWidget);
  });
}
