import 'package:flutter_test/flutter_test.dart';
import 'package:sairo_mobile/core/write_policy.dart';

void main() {
  test('멱등 키를 지원하는 생성만 자동 재시도할 수 있다', () {
    expect(WritePolicy.classify('POST', '/api/customers'), WriteKind.idempotentCreate);
    expect(WritePolicy.classify('POST', '/api/properties'), WriteKind.idempotentCreate);
    expect(WritePolicy.mayAutoRetry(WritePolicy.classify('POST', '/api/customers')), true);
  });

  test('업무·방문 조율·링크 발급·결제는 자동 재시도하지 않는다', () {
    for (final path in ['/api/tasks', '/api/visit-coordinations', '/api/subscriptions/payments']) {
      final kind = WritePolicy.classify('POST', path);
      expect(kind, WriteKind.nonIdempotentCreate);
      expect(WritePolicy.mayAutoRetry(kind), false);
    }
  });

  test('수정과 조회는 생성으로 취급하지 않는다', () {
    expect(WritePolicy.classify('PATCH', '/api/customers/1'), WriteKind.update);
    expect(WritePolicy.mayAutoRetry(WriteKind.update), false);
  });

  test('멱등 키는 요청마다 새로 만들어진다', () {
    final keys = IdempotencyKeys();
    expect(keys.newKey() == keys.newKey(), false);
    expect(keys.newKey().length, 36);
  });
}
