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

  static const idempotentEndpoints = <String>{
    '/api/customers',
    '/api/properties',
    '/api/import-batches',
  };

  static WriteKind classify(String method, String path) {
    if (method.toUpperCase() != 'POST') {
      return WriteKind.update;
    }
    if (idempotentEndpoints.contains(path)) {
      return WriteKind.idempotentCreate;
    }
    return WriteKind.nonIdempotentCreate;
  }

  static bool mayAutoRetry(WriteKind kind) => kind == WriteKind.idempotentCreate;
}
