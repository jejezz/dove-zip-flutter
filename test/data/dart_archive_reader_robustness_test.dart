import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart' as pkg;
import 'package:dove_zip/data/dart_archive_reader.dart';
import 'package:dove_zip/domain/entities/extract_conflict.dart';
import 'package:dove_zip/domain/entities/extract_failure.dart';
import 'package:dove_zip/domain/repositories/archive_reader.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// 경로 탈출·손상·어긋난 헤더처럼, 이 앱이 만들지 않은 압축파일을 다룰 때의 동작.
void main() {
  const reader = DartArchiveReader();
  late Directory root;
  late Directory out;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('dove_zip_robustness_');
    out = await Directory(p.join(root.path, 'out')).create();
  });
  // Windows에서는 열린 파일이 남아 있으면 이 삭제가 실패한다.
  tearDown(() => root.delete(recursive: true));

  Future<Uri> write(String name, List<int> bytes) async {
    final file = File(p.join(root.path, name));
    await file.writeAsBytes(bytes);
    return file.uri;
  }

  Future<List<ExtractFailure>> extract(Uri uri, {String? password}) => reader.extractAll(
        uri,
        destination: out.uri,
        password: password,
        onConflict: (_) async => ConflictAction.overwrite,
      );

  pkg.Archive archiveOf(Map<String, List<int>> files) {
    final archive = pkg.Archive();
    files.forEach((name, bytes) => archive.addFile(pkg.ArchiveFile.bytes(name, bytes)));
    return archive;
  }

  group('entries outside the destination', () {
    for (final (kind, name) in [
      ('dot-dot', '../evil.txt'),
      ('nested dot-dot', 'a/../../evil.txt'),
      ('backslash dot-dot', r'..\evil.txt'),
    ]) {
      test('$kind is reported, not written', () async {
        final uri = await write('a.zip', _rawZip(utf8.encode(name), utf8.encode('evil')));
        final failures = await extract(uri);
        expect(File(p.join(root.path, 'evil.txt')).existsSync(), isFalse);
        expect(failures, hasLength(1));
      });
    }

    test('absolute path is reported, not written', () async {
      final target = p.join(root.path, 'evil.txt');
      final uri = await write('a.zip', _rawZip(utf8.encode(target), utf8.encode('evil')));
      final failures = await extract(uri);
      expect(File(target).existsSync(), isFalse);
      expect(failures, hasLength(1));
    });

    test('dot-dot in a tar is reported, and the rest is still extracted', () async {
      final uri = await write(
        'a.tar',
        pkg.TarEncoder().encode(archiveOf({'../evil.txt': [1], 'ok.txt': [2]})),
      );
      final failures = await extract(uri);
      expect(File(p.join(root.path, 'evil.txt')).existsSync(), isFalse);
      expect(File(p.join(out.path, 'ok.txt')).existsSync(), isTrue);
      expect(failures, hasLength(1));
    });

    test('dot-dot that stays inside is extracted', () async {
      final uri = await write('a.zip', _rawZip(utf8.encode('a/../ok.txt'), utf8.encode('x')));
      expect(await extract(uri), isEmpty);
      expect(File(p.join(out.path, 'ok.txt')).existsSync(), isTrue);
    });
  });

  test('backslash separators become folders', () async {
    final uri = await write('a.zip', _rawZip(utf8.encode(r'dir\a.txt'), [1]));
    expect((await reader.listEntries(uri)).single.pathInArchive, 'dir/a.txt');
  });

  test('CP949 names whose trail byte is a letter survive the separator fix', () async {
    // "똠" = 0x8C 0x63
    final uri = await write('a.zip', _rawZip([0x8C, 0x63, 0x5C, 0x61], [1]));
    expect((await reader.listEntries(uri)).single.pathInArchive, '똠/a');
  });

  test('UTF-8 names without the UTF-8 flag are read as UTF-8', () async {
    for (final name in ['한글 문서.txt', 'café.txt', '日本語.txt']) {
      final uri = await write('a.zip', _rawZip(utf8.encode(name), [1]));
      expect((await reader.listEntries(uri)).single.pathInArchive, name);
    }
  });

  test('zip modification time keeps the wall clock written in the archive', () async {
    // 2024-05-06 07:08:10
    final uri = await write('a.zip',
        _rawZip(utf8.encode('a'), [1], date: (44 << 9) | (5 << 5) | 6, time: (7 << 11) | (8 << 5) | 5));
    final t = (await reader.listEntries(uri)).single.modifiedAt!;
    expect([t.year, t.month, t.day, t.hour, t.minute, t.second], [2024, 5, 6, 7, 8, 10]);
  });

  test('tar modification time is read as epoch seconds', () async {
    final time = DateTime(2024, 5, 6, 7, 8, 10);
    final archive = archiveOf({'a': [1]});
    archive.first.lastModTime = time.millisecondsSinceEpoch ~/ 1000;
    final uri = await write('a.tar', pkg.TarEncoder().encode(archive));
    expect((await reader.listEntries(uri)).single.modifiedAt!.isAtSameMomentAs(time), isTrue);
  });

  test('AES entry with another extra field opens and extracts', () async {
    final plain = pkg.ZipEncoder(password: 'pw').encode(archiveOf({'a.txt': utf8.encode('hello')}));
    final uri = await write('a.zip', _prependLocalExtra(Uint8List.fromList(plain)));
    expect(await reader.listEntries(uri), hasLength(1));
    expect(await extract(uri, password: 'pw'), isEmpty);
    expect(File(p.join(out.path, 'a.txt')).readAsStringSync(), 'hello');
  });

  test('an entry that overwrites the archive itself does not break the others', () async {
    final uri = await write(
      'a.zip',
      pkg.ZipEncoder().encode(archiveOf({'a.zip': utf8.encode('inner'), 'b.txt': utf8.encode('b')})),
    );
    final failures = await reader.extractAll(
      uri,
      destination: root.uri,
      onConflict: (_) async => ConflictAction.overwrite,
    );
    expect(failures, isEmpty);
    expect(File(p.join(root.path, 'b.txt')).readAsStringSync(), 'b');
    expect(File.fromUri(uri).readAsStringSync(), 'inner');
  });

  group('damaged archives', () {
    final noise = List<int>.generate(20000, (i) => (i * 7919 + (i >> 3) * 31) & 0xff);

    for (final name in ['a.zip', 'a.tar', 'a.tar.gz', 'a.bz2', 'a.xz', 'a.7z', 'a.rar']) {
      test('$name that is not an archive is an error', () async {
        final uri = await write(name, utf8.encode('just some text ' * 100));
        await expectLater(reader.listEntries(uri), throwsA(isA<DamagedArchiveException>()));
      });
    }

    test('an empty zip still opens', () async {
      final uri = await write('a.zip', pkg.ZipEncoder().encode(pkg.Archive()));
      expect(await reader.listEntries(uri), isEmpty);
    });

    test('an empty tar still opens', () async {
      final uri = await write('a.tar', Uint8List(1024));
      expect(await reader.listEntries(uri), isEmpty);
    });

    test('a tar without the end marker still opens', () async {
      final bytes = pkg.TarEncoder().encode(archiveOf({'a': [1, 2, 3]}));
      final uri = await write('a.tar', bytes.sublist(0, 1024));
      expect(await reader.listEntries(uri), hasLength(1));
    });

    test('a stored zip entry with a flipped byte is reported', () async {
      final bytes = _rawZip(utf8.encode('a'), noise);
      bytes[500] ^= 0xff;
      expect(await extract(await write('a.zip', bytes)), hasLength(1));
    });

    test('previewing a damaged zip entry fails', () async {
      final bytes = _rawZip(utf8.encode('a'), noise);
      bytes[500] ^= 0xff;
      final uri = await write('a.zip', bytes);
      await expectLater(reader.extractEntryToTemp(uri, 'a'), throwsFormatException);
    });

    test('a zip with one damaged local header still gives the other entries', () async {
      final bytes = Uint8List.fromList(
          pkg.ZipEncoder().encode(archiveOf({'bad.txt': noise, 'good.txt': utf8.encode('ok')})));
      bytes[0] = 0;
      final uri = await write('a.zip', bytes);
      expect(await reader.listEntries(uri), hasLength(2));
      final failures = await extract(uri);
      expect(failures.map((f) => f.entryPath), ['bad.txt']);
      expect(File(p.join(out.path, 'good.txt')).readAsStringSync(), 'ok');
    });

    test('a tar cut inside a later entry keeps the earlier ones', () async {
      final bytes = pkg.TarEncoder().encode(archiveOf({'ok.txt': [1], 'cut.bin': noise}));
      final uri = await write('a.tar', bytes.sublist(0, 5000));
      expect(await reader.listEntries(uri), hasLength(2));
      expect((await extract(uri)).map((f) => f.entryPath), ['cut.bin']);
      expect(File(p.join(out.path, 'ok.txt')).existsSync(), isTrue);
    });

    final tar = pkg.TarEncoder().encode(archiveOf({'a': noise}));

    for (final (name, bytes) in [
      ('a.zip', pkg.ZipEncoder().encode(archiveOf({'a': noise}))),
      ('a.tar', tar),
      ('a.tar.bz2', pkg.BZip2Encoder().encodeBytes(tar)),
      ('a.tar.xz', pkg.XZEncoder().encodeBytes(tar)),
    ]) {
      for (final (kind, tail) in [
        // 다른 데이터가 붙은 xz는 xz 도구도 거부한다.
        ('zeros', List.filled(512, 0)),
        if (name != 'a.tar.xz') ('other data', List.generate(100, (i) => i + 1)),
      ]) {
        test('$name followed by $kind still extracts', () async {
          final uri = await write(name, [...bytes, ...tail]);
          expect(await extract(uri), isEmpty);
          expect(File(p.join(out.path, 'a')).readAsBytesSync(), noise);
        });
      }
    }

    for (final (name, bytes) in [
      ('a.tar', tar),
      ('a.tar.gz', pkg.GZipEncoder().encodeBytes(tar)),
      ('a.tar.bz2', pkg.BZip2Encoder().encodeBytes(tar)),
      ('a.tar.xz', pkg.XZEncoder().encodeBytes(tar)),
      ('a.gz', pkg.GZipEncoder().encodeBytes(noise)),
      ('a.bz2', pkg.BZip2Encoder().encodeBytes(noise)),
      ('a.xz', pkg.XZEncoder().encodeBytes(noise)),
    ]) {
      test('a cut $name is an error', () async {
        final uri = await write(name, bytes.sublist(0, bytes.length ~/ 2));
        await expectLater(reader.listEntries(uri), throwsA(isA<DamagedArchiveException>()));
      });
    }
  });
}

/// 저장(무압축) 항목 하나짜리 zip. [name]은 UTF-8 플래그 없이 바이트 그대로 쓴다.
Uint8List _rawZip(List<int> name, List<int> data, {int date = 0x5821, int time = 0}) {
  final crc = pkg.getCrc32(data);
  List<int> u16(int v) => [v & 0xff, (v >> 8) & 0xff];
  List<int> u32(int v) => [...u16(v & 0xffff), ...u16(v >> 16)];
  final common = [
    ...u16(20), ...u16(0), ...u16(0), ...u16(time), ...u16(date), //
    ...u32(crc), ...u32(data.length), ...u32(data.length), ...u16(name.length), ...u16(0),
  ];
  final local = [...u32(0x04034b50), ...common, ...name, ...data];
  final central = [
    ...u32(0x02014b50), ...u16(20), ...common, ...u16(0), ...u16(0), ...u16(0), //
    ...u32(0), ...u32(0), ...name,
  ];
  return Uint8List.fromList([
    ...local, ...central, //
    ...u32(0x06054b50), ...u16(0), ...u16(0), ...u16(1), ...u16(1),
    ...u32(central.length), ...u32(local.length), ...u16(0),
  ]);
}

/// 항목 하나짜리 zip의 로컬 헤더에 확장 시각 필드(0x5455)를 앞에 끼워 넣는다 —
/// 다른 압축 프로그램은 AES 필드와 함께 이런 필드를 적는다.
Uint8List _prependLocalExtra(Uint8List zip) {
  const extra = [0x55, 0x54, 5, 0, 1, 0, 0, 0, 0x60];
  final view = ByteData.sublistView(zip);
  final at = 30 + view.getUint16(26, Endian.little);
  view.setUint16(28, view.getUint16(28, Endian.little) + extra.length, Endian.little);
  final eocd = zip.length - 22;
  view.setUint32(eocd + 16, view.getUint32(eocd + 16, Endian.little) + extra.length, Endian.little);
  return Uint8List.fromList([...zip.sublist(0, at), ...extra, ...zip.sublist(at)]);
}
