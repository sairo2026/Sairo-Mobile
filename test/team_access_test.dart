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
  String to = '/login',
  int status = 303,
}) => ResponseBody.fromString(
  '',
  status,
  headers: {
    'location': [to],
    'set-cookie': [cookie],
  },
);
Dio _client(_Adapter adapter) =>
    Dio(BaseOptions(baseUrl: trialOrigin, validateStatus: (_) => true))
      ..httpClientAdapter = adapter;

void main() {
  test('접속 코드와 제품 쿠키를 분리하고 대상과 리다이렉트를 제한한다', () async {
    final gate = _Adapter((_) => _reply());
    final access = TeamAccess(transport: _client(gate));
    expect(await access.enter(_example), isNull);
    expect(gate.requests.single.uri.toString(), '$trialOrigin/_team/login');
    expect(gate.requests.single.followRedirects, isFalse);
    expect(gate.requests.single.headers['Origin'], trialOrigin);
    final api = _Adapter((_) => ResponseBody.fromString('{}', 200));
    final client = access.createClient(
      () => fail('unexpected expiry'),
      transport: _client(api),
    );
    await client.dio.get<dynamic>('/api/me');
    expect(api.requests.single.headers['cookie'], '__Host-sairoTeam=$_example');
    expect(api.requests.single.followRedirects, isFalse);
    await client.clearSession();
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
    final access = TeamAccess(transport: _client(_Adapter((_) => _reply())));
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
