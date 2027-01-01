import 'dart:convert';

/// 웹 화면에서 앱으로 오는 메시지. 토큰·계정 정보는 담지 않는다.
sealed class BridgeMessage {
  const BridgeMessage();

  static const version = 1;
  static const maxLength = 400000;
  static const maxFileBytes = 50 * 1024 * 1024;

  /// 보낸 문서와 형식을 모두 확인한 메시지만 돌려준다. 하나라도 어긋나면 null이다.
  static BridgeMessage? parse(
    String raw, {
    required String sourceOrigin,
    required bool isMainFrame,
    required Uri webOrigin,
  }) {
    if (!isMainFrame || sourceOrigin != webOrigin.origin) return null;
    if (raw.isEmpty || raw.length > maxLength) return null;
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      return null;
    }
    if (decoded is! Map<String, dynamic> ||
        decoded.length != 3 ||
        decoded['v'] != version) {
      return null;
    }
    final name = decoded['name'];
    final args = decoded['args'];
    if (name is! String || args is! Map<String, dynamic>) return null;
    return _read(name, args);
  }

  static BridgeMessage? _read(String name, Map<String, dynamic> args) {
    bool only(Set<String> keys) =>
        args.length == keys.length && keys.every(args.containsKey);
    String? text(String key, int max) {
      final value = args[key];
      return value is String && value.length <= max ? value : null;
    }

    int? number(String key, int max) {
      final value = args[key];
      return value is int && value >= 0 && value <= max ? value : null;
    }

    String? id() {
      final value = text('id', 32);
      return value != null && RegExp(r'^[a-z0-9]{1,32}$').hasMatch(value)
          ? value
          : null;
    }

    switch (name) {
      case 'ready':
        final known = args['hasPrincipal'];
        if (!only({'hasPrincipal'}) || known is! bool) return null;
        return PageReady(hasPrincipal: known);
      case 'session.confirmed':
        return args.isEmpty ? const SessionConfirmed() : null;
      case 'session.expired':
        return args.isEmpty ? const SessionExpired() : null;
      case 'session':
        final type = text('type', 16);
        if (!only({'type'})) return null;
        return switch (type) {
          'signed-in' => const SessionSignedIn(),
          'signed-out' => const SessionSignedOut(),
          _ => null,
        };
      case 'window.open':
        final url = text('url', 16384);
        if (!only({'url'}) || url == null || url.isEmpty) return null;
        return OpenWindow(url);
      case 'print':
        return args.isEmpty ? const PrintPage() : null;
      case 'settings.open':
        return args.isEmpty ? const OpenAppSettings() : null;
      case 'download.begin':
        final fileId = id();
        final fileName = text('name', 512);
        final mime = text('mime', 128);
        final size = number('size', maxFileBytes);
        if (!only({'id', 'name', 'mime', 'size'}) ||
            fileId == null ||
            fileName == null ||
            mime == null ||
            size == null) {
          return null;
        }
        return DownloadBegin(fileId, fileName, mime, size);
      case 'download.chunk':
        final fileId = id();
        final seq = number('seq', 1000000);
        final data = text('data', maxLength);
        if (!only({'id', 'seq', 'data'}) ||
            fileId == null ||
            seq == null ||
            data == null) {
          return null;
        }
        return DownloadChunk(fileId, seq, data);
      case 'download.end':
        final fileId = id();
        if (!only({'id'}) || fileId == null) return null;
        return DownloadEnd(fileId);
      case 'download.error':
        final reason = text('reason', 32);
        if (reason == null) return null;
        final fileId = id();
        if (!only({'reason'}) && (!only({'reason', 'id'}) || fileId == null)) {
          return null;
        }
        return DownloadFailed(tooLarge: reason == 'tooLarge', id: fileId);
      default:
        return null;
    }
  }
}

class PageReady extends BridgeMessage {
  const PageReady({required this.hasPrincipal});

  /// 웹이 이전에 로그인한 계정을 기억하고 있는지. 누구인지는 전달하지 않는다.
  final bool hasPrincipal;
}

class SessionSignedIn extends BridgeMessage {
  const SessionSignedIn();
}

class SessionConfirmed extends BridgeMessage {
  const SessionConfirmed();
}

class SessionExpired extends BridgeMessage {
  const SessionExpired();
}

class SessionSignedOut extends BridgeMessage {
  const SessionSignedOut();
}

class OpenWindow extends BridgeMessage {
  const OpenWindow(this.url);
  final String url;
}

class PrintPage extends BridgeMessage {
  const PrintPage();
}

class OpenAppSettings extends BridgeMessage {
  const OpenAppSettings();
}

sealed class DownloadMessage extends BridgeMessage {
  const DownloadMessage();
}

class DownloadBegin extends DownloadMessage {
  const DownloadBegin(this.id, this.name, this.mime, this.size);
  final String id;
  final String name;
  final String mime;
  final int size;
}

class DownloadChunk extends DownloadMessage {
  const DownloadChunk(this.id, this.seq, this.data);
  final String id;
  final int seq;
  final String data;
}

class DownloadEnd extends DownloadMessage {
  const DownloadEnd(this.id);
  final String id;
}

class DownloadFailed extends DownloadMessage {
  const DownloadFailed({required this.tooLarge, this.id});
  final String? id;
  final bool tooLarge;
}
