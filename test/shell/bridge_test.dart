import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sairo_mobile/shell/bridge_message.dart';
import 'package:sairo_mobile/shell/download_assembler.dart';

void main() {
  final origin = Uri.parse('https://app.sairo.agency');
  BridgeMessage? parse(
    Object? body, {
    String source = 'https://app.sairo.agency',
    bool main = true,
  }) => BridgeMessage.parse(
    body is String ? body : jsonEncode(body),
    sourceOrigin: source,
    isMainFrame: main,
    webOrigin: origin,
  );
  Map<String, Object?> message(String name, [Map<String, Object?>? args]) => {
    'v': 1,
    'name': name,
    'args': args ?? <String, Object?>{},
  };

  test('승인된 출처의 최상위 문서가 보낸 메시지만 받는다', () {
    final confirmed = message('session.confirmed');
    expect(parse(confirmed), isA<SessionConfirmed>());
    expect(parse(confirmed, main: false), isNull);
    expect(parse(confirmed, source: 'https://other.invalid'), isNull);
    expect(parse(message('session.confirmed', {'scope': 'member'})), isNull);
    final expired = message('session.expired');
    expect(parse(expired), isA<SessionExpired>());
    expect(parse(expired, main: false), isNull);
    expect(parse(expired, source: 'https://other.invalid'), isNull);
    expect(parse(message('session.expired', {'type': 'signed-out'})), isNull);
    final signedOut = message('session', {'type': 'signed-out'});
    expect(parse(signedOut), isA<SessionSignedOut>());
    expect(parse(signedOut, main: false), isNull);
    for (final source in [
      'https://kauth.kakao.com',
      'https://app.sairo.agency.evil.example',
      'http://app.sairo.agency',
      'null',
      '',
    ]) {
      expect(parse(signedOut, source: source), isNull, reason: source);
    }
  });

  test('이름·버전·인자가 정확히 맞지 않으면 버린다', () {
    for (final bad in <Object?>[
      'not json',
      '[]',
      '"text"',
      {'v': 2, 'name': 'print', 'args': <String, Object?>{}},
      {'v': 1, 'name': 'print'},
      {...message('print'), 'extra': 1},
      message('unknown'),
      message('print', {'x': 1}),
      message('ready'),
      message('ready', {'hasPrincipal': 'yes'}),
      message('ready', {'hasPrincipal': true, 'userId': 1}),
      message('session', {'type': 'other'}),
      message('window.open', {'url': ''}),
      message('window.open', {'url': 3}),
      message('download.begin', {'id': '../x', 'name': 'a', 'mime': '', 'size': 1}),
      message('download.begin', {'id': 'a', 'name': 'a', 'mime': '', 'size': -1}),
      message('download.begin', {
        'id': 'a',
        'name': 'a',
        'mime': '',
        'size': BridgeMessage.maxFileBytes + 1,
      }),
      message('download.chunk', {'id': 'a', 'seq': 0}),
      message('download.error', {'id': '../a', 'reason': 'read'}),
      message('download.error', {'id': null, 'reason': 'read'}),
    ]) {
      expect(parse(bad), isNull, reason: '$bad');
    }
    expect(
      parse(message('download.chunk', {
        'id': 'a',
        'seq': 0,
        'data': 'A' * BridgeMessage.maxLength,
      })),
      isNull,
    );
  });

  group('파일 조각', () {
    late Directory folder;
    late DownloadAssembler assembler;
    setUp(() {
      folder = Directory.systemTemp.createTempSync('shell-test');
      assembler = DownloadAssembler(() async => folder);
    });
    tearDown(() => folder.deleteSync(recursive: true));

    test('순서대로 온 조각을 원본과 같은 파일로 만든다', () async {
      final bytes = List.generate(700, (index) => index % 256);
      await assembler.accept(
        const DownloadBegin('a', '정산 2026-12.csv', 'text/csv; charset=utf-8', 700),
      );
      await assembler.accept(
        DownloadChunk('a', 0, base64Encode(bytes.sublist(0, 300))),
      );
      await assembler.accept(
        DownloadChunk('a', 1, base64Encode(bytes.sublist(300))),
      );
      final file = await assembler.accept(const DownloadEnd('a'));
      expect(file!.name, '정산 2026-12.csv');
      expect(file.mime, 'text/csv');
      expect(File(file.path).readAsBytesSync(), bytes);
    });

    test('순서·크기·내용이 어긋나면 받던 파일을 지운다', () async {
      Future<void> begin(String id) =>
          assembler.accept(DownloadBegin(id, 'a.csv', '', 3));
      final broken = throwsA(isA<DownloadException>());
      await begin('a');
      await expectLater(
        assembler.accept(DownloadChunk('a', 1, base64Encode([1]))),
        broken,
      );
      await begin('b');
      await expectLater(
        assembler.accept(DownloadChunk('b', 0, base64Encode([1, 2, 3, 4]))),
        broken,
      );
      await begin('c');
      await expectLater(
        assembler.accept(const DownloadChunk('c', 0, '%%%')),
        broken,
      );
      await begin('d');
      await assembler.accept(DownloadChunk('d', 0, base64Encode([1])));
      await expectLater(assembler.accept(const DownloadEnd('d')), broken);
      await expectLater(assembler.accept(const DownloadEnd('none')), broken);
      expect(folder.listSync(recursive: true).whereType<File>(), isEmpty);
    });

    test('동시에 받는 수를 제한하고 정리하면 받다 만 파일이 남지 않는다', () async {
      await assembler.accept(const DownloadBegin('a', 'a.csv', '', 3));
      await assembler.accept(const DownloadBegin('b', 'b.csv', '', 3));
      await expectLater(
        assembler.accept(const DownloadBegin('c', 'c.csv', '', 3)),
        throwsA(isA<DownloadException>()),
      );
      await assembler.discardAll();
      expect(folder.listSync(recursive: true).whereType<File>(), isEmpty);
    });

    test('다른 창에서 같은 이름으로 받아도 첫 창의 파일을 보존한다', () async {
      final second = DownloadAssembler(() async => folder);
      const begin = DownloadBegin('same', '목록.csv', 'text/csv', 1);
      const end = DownloadEnd('same');
      await assembler.accept(begin);
      await assembler.accept(DownloadChunk('same', 0, base64Encode([1])));
      final first = (await assembler.accept(end))!;
      await second.accept(begin);
      await second.accept(DownloadChunk('same', 0, base64Encode([2])));
      final next = (await second.accept(end))!;
      expect(next.path, isNot(first.path));
      expect(await File(first.path).readAsBytes(), [1]);
      expect(await File(next.path).readAsBytes(), [2]);
    });

    test('읽기 실패한 파일만 지우고 다른 파일을 받는 중에 다시 시작한다', () async {
      const begin = DownloadBegin('a', 'a.csv', 'text/csv', 2);
      await assembler.accept(begin);
      await assembler.accept(DownloadChunk('a', 0, base64Encode([1])));
      await assembler.accept(const DownloadBegin('b', 'b.csv', '', 1));
      final failure = parse(message('download.error', {
        'reason': 'read',
        'id': 'a',
      })) as DownloadFailed;
      await assembler.accept(failure);
      expect(folder.listSync(), hasLength(1));
      await assembler.accept(begin);
      await assembler.accept(DownloadChunk('b', 0, base64Encode([2])));
      final saved = (await assembler.accept(const DownloadEnd('b')))!;
      await assembler.discardAll();
      expect(await File(saved.path).readAsBytes(), [2]);
      expect(folder.listSync(), hasLength(1));
    });

    test('파일 이름에서 경로와 숨은 문자를 없애고 실행 파일은 이름을 바꾼다', () {
      String name(String raw) => DownloadAssembler.safeFileName(raw);
      expect(name('고객 목록.xlsx'), '고객 목록.xlsx');
      expect(name('../../etc/passwd'), '_.._etc_passwd.bin');
      expect(name('a.apk'), 'a.apk.bin');
      expect(name('report\u202Efdp.exe'), 'reportfdp.exe.bin');
      expect(name(''), 'sairo-file.bin');
      expect(name('...'), 'sairo-file.bin');
      expect(utf8.encode(name('${'가' * 300}.csv')).length, lessThan(255));
    });
  });
}
