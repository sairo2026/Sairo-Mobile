import 'package:uuid/uuid.dart';

class IdempotencyKeys {
  IdempotencyKeys({Uuid? uuid}) : _uuid = uuid ?? const Uuid();

  final Uuid _uuid;

  String newKey() => _uuid.v4();
}

enum WriteKind {
  idempotentCreate,
  nonIdempotentCreate,
  update,
}

class WritePolicy {
  const WritePolicy._();

  static final _idempotentCreates = <RegExp>[
    RegExp(r'^/api/customers$'),
    RegExp(r'^/api/work/(reassign|recall)$'),
    RegExp(r'^/api/tasks/[1-9][0-9]*/claim$'),
    RegExp(r'^/api/properties$'),
    RegExp(r'^/api/import-batches$'),
    RegExp(r'^/api/enterprise-leads$'),
    RegExp(r'^/api/subscriptions/purchase-consent$'),
    RegExp(r'^/api/subscriptions/flat-rate-quotes$'),
    RegExp(r'^/api/subscriptions/flat-rate-contract$'),
    RegExp(r'^/api/subscriptions/flat-rate-paid-conversion$'),
    RegExp(r'^/api/subscriptions/launch-paid-promotion/contract$'),
    RegExp(r'^/api/subscriptions/launch-paid-promotion/consent$'),
    RegExp(r'^/api/subscriptions/launch-paid-promotion/withdraw$'),
    RegExp(r'^/api/properties/[^/]+/contracts$'),
    RegExp(r'^/api/properties/[^/]+/contracts/drafts$'),
    RegExp(r'^/api/contracts/[^/]+/fees$'),
    RegExp(r'^/api/contract-fees/[^/]+/transactions$'),
    RegExp(r'^/api/contracts/[^/]+/payment-schedules$'),
    RegExp(r'^/api/payment-schedules/[^/]+/transactions$'),
  ];

  static WriteKind classify(String method, String path) {
    if (method.toUpperCase() != 'POST') {
      return WriteKind.update;
    }
    final bare = path.split('?').first;
    if (_idempotentCreates.any((pattern) => pattern.hasMatch(bare))) {
      return WriteKind.idempotentCreate;
    }
    return WriteKind.nonIdempotentCreate;
  }

  static bool mayAutoRetry(WriteKind kind) => kind == WriteKind.idempotentCreate;
}
