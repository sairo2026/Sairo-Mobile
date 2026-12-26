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

  test('계약 초안·즉시 체결·수수료·입금 기록처럼 경로에 번호가 들어가는 생성도 멱등 키 대상이다', () {
    for (final path in [
      '/api/properties/12/contracts',
      '/api/properties/12/contracts/drafts',
      '/api/contracts/7/fees',
      '/api/contract-fees/3/transactions',
      '/api/contracts/7/payment-schedules',
      '/api/payment-schedules/9/transactions',
    ]) {
      expect(WritePolicy.classify('POST', path), WriteKind.idempotentCreate, reason: path);
    }
  });

  test('첫 결제·재결제·카드 등록은 멱등 키가 없어 자동 재시도하지 않는다', () {
    for (final path in [
      '/api/subscriptions/first-payment',
      '/api/subscriptions/retry-payment',
      '/api/subscriptions/billing-key',
    ]) {
      expect(WritePolicy.mayAutoRetry(WritePolicy.classify('POST', path)), false, reason: path);
    }
  });

  test('구독 구매 동의·정액 계약·견적·유료 전환·출시 유료 프로모션은 멱등 키 대상이다', () {
    for (final path in [
      '/api/subscriptions/purchase-consent',
      '/api/subscriptions/flat-rate-quotes',
      '/api/subscriptions/flat-rate-contract',
      '/api/subscriptions/flat-rate-paid-conversion',
      '/api/subscriptions/launch-paid-promotion/contract',
      '/api/subscriptions/launch-paid-promotion/consent',
      '/api/subscriptions/launch-paid-promotion/withdraw',
    ]) {
      expect(WritePolicy.classify('POST', path), WriteKind.idempotentCreate, reason: path);
    }
  });
}
