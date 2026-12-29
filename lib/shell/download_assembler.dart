import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'bridge_message.dart';

class DownloadedFile {
  const DownloadedFile({
    required this.path,
    required this.name,
    required this.mime,
  });

  final String path;
  final String name;
  final String mime;
}

class DownloadException implements Exception {
  const DownloadException();
}

class _Pending {
  _Pending(this.begin, this.file, this.sink);

  final DownloadBegin begin;
  final File file;
  final RandomAccessFile sink;
  int nextSeq = 0;
  int received = 0;
}

/// 웹에서 나눠 보낸 파일 조각을 앱 임시 폴더에 모은다. 순서·크기가 어긋나면 지운다.
class DownloadAssembler {
  DownloadAssembler(this._directory);

  static const maxConcurrent = 2;

  final Future<Directory> Function() _directory;
  final _pending = <String, _Pending>{};
  Future<void> _queue = Future.value();
  int _serial = 0;

  /// 조각은 도착한 순서대로 하나씩 처리한다. 파일이 완성되면 돌려주고, 아니면 null이다.
  Future<DownloadedFile?> accept(DownloadMessage message) {
    final result = _queue.then((_) => _accept(message));
    _queue = result.then<void>((_) {}, onError: (_) {});
    return result;
  }

  Future<DownloadedFile?> _accept(DownloadMessage message) async {
    switch (message) {
      case DownloadBegin():
        if (_pending.containsKey(message.id) ||
            _pending.length >= maxConcurrent) {
          throw const DownloadException();
        }
        final root = await _directory();
        final folder = Directory('${root.path}/download-${_serial++}');
        if (await folder.exists()) await folder.delete(recursive: true);
        await folder.create(recursive: true);
        final file = File('${folder.path}/${safeFileName(message.name)}');
        final sink = await file.open(mode: FileMode.writeOnly);
        _pending[message.id] = _Pending(message, file, sink);
        return null;
      case DownloadChunk():
        final item = _pending[message.id];
        if (item == null) throw const DownloadException();
        final Uint8List bytes;
        try {
          bytes = base64Decode(message.data);
        } on FormatException {
          await _drop(message.id);
          throw const DownloadException();
        }
        if (message.seq != item.nextSeq ||
            item.received + bytes.length > item.begin.size) {
          await _drop(message.id);
          throw const DownloadException();
        }
        await item.sink.writeFrom(bytes);
        item.nextSeq++;
        item.received += bytes.length;
        return null;
      case DownloadEnd():
        final item = _pending[message.id];
        if (item == null) throw const DownloadException();
        if (item.received != item.begin.size) {
          await _drop(message.id);
          throw const DownloadException();
        }
        _pending.remove(message.id);
        await item.sink.close();
        return DownloadedFile(
          path: item.file.path,
          name: item.file.uri.pathSegments.last,
          mime: safeMime(item.begin.mime),
        );
      case DownloadFailed():
        throw const DownloadException();
    }
  }

  Future<void> _drop(String id) async {
    final item = _pending.remove(id);
    if (item == null) return;
    await item.sink.close();
    if (await item.file.exists()) await item.file.delete();
  }

  /// 받다 만 파일을 모두 지운다(로그아웃·화면 교체).
  Future<void> discardAll() {
    final done = _queue.then((_) async {
      for (final id in [..._pending.keys]) {
        await _drop(id);
      }
    });
    _queue = done.then<void>((_) {}, onError: (_) {});
    return done;
  }

  static const _extensions = {
    'csv', 'xlsx', 'xls', 'pdf', 'png', 'jpg', 'jpeg', 'webp', //
    'txt', 'zip', 'json', 'jsonl', 'docx', 'hwp', 'hwpx', 'bin',
  };

  /// 경로 이동·제어 문자·방향 전환 문자를 없애고, 모르는 확장자는 실행되지 않게 `.bin`을 붙인다.
  static String safeFileName(String raw) {
    var name = raw
        .replaceAll(RegExp(r'[\x00-\x1F\x7F\u200E\u200F\u202A-\u202E\u2066-\u2069]'), '')
        .replaceAll(RegExp(r'[/\\:*?"<>|]'), '_')
        .trim()
        .replaceFirst(RegExp(r'^\.+'), '');
    if (name.isEmpty) name = 'sairo-file';
    final dot = name.lastIndexOf('.');
    var stem = dot > 0 ? name.substring(0, dot) : name;
    final extension = dot > 0 ? name.substring(dot + 1).toLowerCase() : '';
    if (!_extensions.contains(extension)) {
      stem = name;
    }
    final runes = stem.runes.toList();
    // 한글 파일 이름이 기기의 파일 이름 길이 한도(255바이트)를 넘지 않게 한다.
    if (runes.length > 60) stem = String.fromCharCodes(runes.take(60));
    return _extensions.contains(extension) ? '$stem.$extension' : '$stem.bin';
  }

  static String safeMime(String raw) {
    final bare = raw.split(';').first.trim().toLowerCase();
    return RegExp(r'^[a-z0-9.+-]+/[a-z0-9.+-]+$').hasMatch(bare)
        ? bare
        : 'application/octet-stream';
  }
}
