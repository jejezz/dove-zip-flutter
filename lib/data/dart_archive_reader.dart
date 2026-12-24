import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

// 패키지도 ArchiveFormat이라는 이름을 내보낸다 — 앱의 것을 쓴다.
import 'package:archive/archive.dart' hide ArchiveFormat;
import 'package:koni_archive_core/io.dart' as koni;
import 'package:koni_rar/koni_rar.dart' as koni_rar;
import 'package:koni_sevenz/koni_sevenz.dart' as koni_sevenz;
import 'package:path/path.dart' as p;

import '../core/encoding/filename_encoding.dart';

import '../core/cancel_token.dart';
import '../domain/entities/archive_entry.dart';
import '../domain/entities/extract_conflict.dart';
import '../domain/entities/extract_failure.dart';
import '../domain/entities/extract_progress.dart';
import '../domain/repositories/archive_reader.dart';
import 'external_sevenzip.dart';
import 'format_registry.dart';
import 'split_volume_locator.dart';

/// 스캐폴딩 단계의 임시 [ArchiveReader]. 두 백엔드를 함께 쓴다 —
/// zip/tar/tar.gz/tar.bz2/tar.xz/gzip/bzip2/xz는 `archive` 패키지의
/// [Archive]/[ArchiveFile] 모델로(ARCHITECTURE.md 4장 "구현 후 수정" 참고),
/// 7z/RAR는 [koni_sevenz]/[koni_rar](순수 Dart, MIT — PLAN.md 3장)로
/// 읽는다. 어느 쪽도 아직 진짜 libarchive/Rust는 아니지만, `ArchiveReader`
/// 인터페이스를 통해 접근하므로 상위 유스케이스는 나중에 실제 네이티브
/// 백엔드로 바뀌어도 영향받지 않는다. ZSTD는 koni 생태계가 아직 pub.dev에
/// 배포하지 않아(2026-09 기준 GitHub 메인 브랜치에만 있음) 이번에는
/// 제외했다 — PLAN.md 3장 참고.
///
/// tar 계열은 zip과 같은 [Archive]/[ArchiveFile] 모델을 그대로 쓰기 때문에,
/// 실제로 포맷마다 갈라지는 부분은 바이트를 [Archive]로 디코딩하는
/// [_decodeArchive] 하나뿐이다. 7z/RAR는 그 모델에 맞지 않아(엔트리 내용을
/// 지연 스트리밍하는 별도 API) [_openKoniReader]로 시작하는 완전히 다른
/// 경로를 탄다 — 대신 해제 루프의 충돌/진행률/취소 처리(둘 다 공통으로
/// 필요한 부분)는 [_extractEntries] 하나로 합쳐서 공유한다.
class DartArchiveReader implements ArchiveReader {
  const DartArchiveReader();

  static const _archivePackageFormats = {
    ArchiveFormat.zip,
    ArchiveFormat.tar,
    ArchiveFormat.tarGz,
    ArchiveFormat.tarBz2,
    ArchiveFormat.tarXz,
    ArchiveFormat.gzip,
    ArchiveFormat.bzip2,
    ArchiveFormat.xz,
  };

  static final _drivePrefix = RegExp('^[A-Za-z]:');

  static const _koniFormats = {ArchiveFormat.sevenZip, ArchiveFormat.rar};

  @override
  bool supports(ArchiveFormat format) =>
      _archivePackageFormats.contains(format) || _koniFormats.contains(format);

  @override
  Future<List<ArchiveEntry>> listEntries(
    Uri archiveLocation, {
    String? password,
    FilenameEncoding filenameEncoding = FilenameEncoding.auto,
  }) async {
    final fileName = p.basename(archiveLocation.toFilePath());
    final format = FormatRegistry.detectFromFileName(fileName);

    if (format != null && _koniFormats.contains(format)) {
      final (reader, close) = await _openKoniReader(format, archiveLocation, password: password);
      try {
        return [for (final entry in reader.entries) _toDomainEntry(entry)];
      } finally {
        await close();
      }
    }

    // zip 목록은 항목을 복호화하지 않아도 읽을 수 있어 password 없이도
    // 항상 동작한다 — 그래도 넘겨받으면 그대로 전달해 나중에 이 archive
    // 객체를 재사용할 여지를 남긴다.
    final (archive, decodedFormat, close) = await _decodeArchive(
      archiveLocation,
      password: password,
      filenameEncoding: filenameEncoding,
    );

    try {
      return [
        for (final file in archive)
          ArchiveEntry(
            pathInArchive: file.name,
            isDirectory: file.isDirectory,
            uncompressedSize: file.isDirectory ? null : file.size,
            // 항목별 압축 크기는 zip에서만 의미가 있다 — tar 계열은 압축이
            // (있다면) 파일 하나하나가 아니라 tar 스트림 전체에 걸리므로
            // 항목 단위 "압축 크기"라는 개념 자체가 없다.
            compressedSize: (decodedFormat == ArchiveFormat.zip && !file.isDirectory)
                ? file.rawContent?.length
                : null,
            modifiedAt: file.lastModDateTime,
            // NOTE: 이 패키지의 공개 API는 zip 항목별 암호화 여부(bit flag)를
            // 노출하지 않아 isEncrypted는 항상 false — 네이티브 백엔드
            // 도입 시 보완 (ARCHITECTURE.md 6.4).
          ),
      ];
    } finally {
      await close();
    }
  }

  @override
  Future<List<ExtractFailure>> extractAll(
    Uri archiveLocation, {
    required Uri destination,
    List<String>? entryPaths,
    String? password,
    FilenameEncoding filenameEncoding = FilenameEncoding.auto,
    required ConflictResolver onConflict,
    ExtractProgressCallback? onProgress,
    CancelToken? cancelToken,
  }) async {
    final fileName = p.basename(archiveLocation.toFilePath());
    final format = FormatRegistry.detectFromFileName(fileName);
    final wanted = entryPaths?.toSet();

    if (format != null && _koniFormats.contains(format)) {
      final (reader, close) = await _openKoniReader(format, archiveLocation, password: password);
      try {
        final targets = [
          for (final koniEntry in reader.entries)
            if (wanted == null || wanted.contains(koniEntry.path))
              (_toDomainEntry(koniEntry), () => _readKoniEntryContent(reader, koniEntry)),
        ];
        return await _extractEntries(
          archivePath: archiveLocation.toFilePath(),
          targets: targets,
          destinationDir: destination.toFilePath(),
          onConflict: onConflict,
          onProgress: onProgress,
          cancelToken: cancelToken,
          oversizedFallback: format == ArchiveFormat.sevenZip
              ? (entry, destPath) => _extractViaExternalSevenZip(
                    archiveLocation,
                    entry.pathInArchive,
                    destPath,
                    password,
                  )
              : null,
        );
      } finally {
        await close();
      }
    }

    final (archive, _, close) = await _decodeArchive(
      archiveLocation,
      password: password,
      filenameEncoding: filenameEncoding,
    );
    // NOTE: entryPaths는 지금은 정확히 일치하는 이름만 고른다. 폴더 하나를
    // 선택해서 그 안의 파일들까지 전부 해제하는 것은 아직 이 앱에 다중
    // 선택 UI가 없어 호출하는 곳이 없다 — 그 기능이 생기면 호출부에서
    // 하위 경로까지 미리 펼쳐서 넘기거나, 여기 prefix 매칭을 추가한다.
    try {
      final targets = [
        for (final file in archive)
          if (wanted == null || wanted.contains(file.name))
            (
              ArchiveEntry(
                pathInArchive: file.name,
                isDirectory: file.isDirectory,
                uncompressedSize: file.isDirectory ? null : file.size,
              ),
              () async {
                final content = _readContent(file);
                // [archive]가 풀린 내용을 해제가 끝날 때까지 붙들지 않게 한다.
                file.clear();
                return content;
              },
            ),
      ];
      return await _extractEntries(
        archivePath: archiveLocation.toFilePath(),
        targets: targets,
        destinationDir: destination.toFilePath(),
        onConflict: onConflict,
        onProgress: onProgress,
        cancelToken: cancelToken,
      );
    } finally {
      await close();
    }
  }

  /// 해제 루프의 공통부 — 어느 백엔드든 충돌 처리·진행률·취소는 이 하나의
  /// 로직을 공유한다. [targets]의 각 항목은 (엔트리, 그 엔트리의 실제
  /// 바이트를 가져오는 콜백) 쌍이다.
  ///
  /// [readContent]가 실패하면(손상된 데이터, 깨진 압축 스트림 등) 그 항목만
  /// [ExtractFailure]로 기록하고 나머지는 계속 해제한다 — 단, 비밀번호
  /// 문제([ArchivePasswordRequiredException])는 예외로, 이 항목 하나가 아니라
  /// 호출부의 재시도 흐름으로 곧장 넘겨야 하므로 그대로 다시 던진다.
  ///
  /// [destinationDir] 밖을 가리키는 항목(`..`, 드라이브 경로)은 쓰지 않고
  /// 실패로 남긴다. [archivePath] 자신을 덮어쓰는 항목은 맨 뒤로 미룬다 —
  /// 압축파일을 열어 둔 채 읽으므로 먼저 덮어쓰면 나머지를 읽을 수 없다.
  Future<List<ExtractFailure>> _extractEntries({
    required String archivePath,
    required List<(ArchiveEntry entry, Future<List<int>> Function() readContent)> targets,
    required String destinationDir,
    required ConflictResolver onConflict,
    ExtractProgressCallback? onProgress,
    CancelToken? cancelToken,
    Future<void> Function(ArchiveEntry entry, String destPath)? oversizedFallback,
  }) async {
    final total = targets.where((t) => !t.$1.isDirectory).length;
    var done = 0;
    ConflictAction? bulkAction;
    final failures = <ExtractFailure>[];

    String destPathOf(ArchiveEntry entry) =>
        p.joinAll([destinationDir, ..._segmentsOf(entry.pathInArchive)]);
    bool overwritesArchive(ArchiveEntry entry) => p.equals(destPathOf(entry), archivePath);

    for (final (entry, readContent) in [
      ...targets.where((t) => !overwritesArchive(t.$1)),
      ...targets.where((t) => overwritesArchive(t.$1)),
    ]) {
      cancelToken?.throwIfCancelled();

      final destPath = destPathOf(entry);

      // `C:/x`는 조각으로 이어 붙이면 폴더 안처럼 보이므로 따로 본다.
      if (!p.isWithin(destinationDir, destPath) ||
          (Platform.isWindows && _drivePrefix.hasMatch(entry.pathInArchive))) {
        if (entry.isDirectory) continue;
        final error = EntryOutsideDestinationException(entry.pathInArchive);
        failures.add(ExtractFailure(entryPath: entry.pathInArchive, message: '$error', error: error));
        done++;
        onProgress?.call(ExtractProgress(done: done, total: total, currentName: entry.pathInArchive));
        continue;
      }

      if (entry.isDirectory) {
        await Directory(destPath).create(recursive: true);
        continue;
      }

      await Directory(p.dirname(destPath)).create(recursive: true);

      var finalDestPath = destPath;
      final destFile = File(destPath);
      if (await destFile.exists()) {
        final action = bulkAction ??
            await onConflict(ExtractConflict(
              entryPath: entry.pathInArchive,
              destinationPath: destPath,
              sourceSizeBytes: entry.uncompressedSize ?? 0,
              destinationSizeBytes: await destFile.length(),
              destinationModifiedAt: (await destFile.stat()).modified,
            ));
        if (action == ConflictAction.overwriteAll) bulkAction = ConflictAction.overwrite;
        if (action == ConflictAction.skipAll) bulkAction = ConflictAction.skip;
        if (action == ConflictAction.cancel) {
          throw const OperationCancelledException();
        }

        final effective = bulkAction ?? action;
        if (effective == ConflictAction.skip) {
          done++;
          onProgress?.call(
              ExtractProgress(done: done, total: total, currentName: entry.pathInArchive));
          continue;
        } else if (effective == ConflictAction.rename) {
          finalDestPath = await _availableName(destPath);
        }
      }

      try {
        try {
          await File(finalDestPath).writeAsBytes(await readContent());
        } catch (e) {
          if (oversizedFallback == null || !_isOversizedFolder(e)) {
            rethrow;
          }
          await oversizedFallback(entry, finalDestPath);
        }
      } on ArchivePasswordRequiredException {
        rethrow;
      } catch (e) {
        failures.add(ExtractFailure(entryPath: entry.pathInArchive, message: '$e', error: e));
        done++;
        onProgress?.call(ExtractProgress(done: done, total: total, currentName: entry.pathInArchive));
        continue;
      }
      done++;
      onProgress?.call(ExtractProgress(done: done, total: total, currentName: entry.pathInArchive));
    }

    return failures;
  }

  @override
  Future<Uri> extractEntryToTemp(
    Uri archiveLocation,
    String entryPath, {
    String? password,
    FilenameEncoding filenameEncoding = FilenameEncoding.auto,
  }) async {
    final fileName = p.basename(archiveLocation.toFilePath());
    final format = FormatRegistry.detectFromFileName(fileName);

    if (format != null && _koniFormats.contains(format)) {
      final (reader, close) = await _openKoniReader(format, archiveLocation, password: password);
      try {
        final koniEntry = reader.entries.where((e) => e.path == entryPath).firstOrNull;
        if (koniEntry == null) {
          throw ArgumentError('No entry "$entryPath" in the archive');
        }
        if (format == ArchiveFormat.sevenZip) {
          try {
            return await _writeToTempFile(
                entryPath, await _readKoniEntryContent(reader, koniEntry));
          } catch (e) {
            if (!_isOversizedFolder(e)) rethrow;
            final tempDir = await Directory.systemTemp.createTemp('dove_zip_preview_');
            final tempFile = File(p.join(tempDir.path, p.basename(entryPath)));
            await _extractViaExternalSevenZip(archiveLocation, entryPath, tempFile.path, password);
            return tempFile.uri;
          }
        }
        final content = await _readKoniEntryContent(reader, koniEntry);
        return await _writeToTempFile(entryPath, content);
      } finally {
        await close();
      }
    }

    final (archive, _, close) = await _decodeArchive(
      archiveLocation,
      password: password,
      filenameEncoding: filenameEncoding,
    );
    try {
      final entry = archive.findFile(entryPath);
      if (entry == null) {
        throw ArgumentError('No entry "$entryPath" in the archive');
      }
      return await _writeToTempFile(entryPath, _readContent(entry));
    } finally {
      await close();
    }
  }

  /// 매번 새 임시 폴더를 쓰므로 이름 충돌이 날 수 없다 — [extractAll]과
  /// 달리 [ConflictResolver]가 필요 없는 이유(ARCHITECTURE.md 9장).
  Future<Uri> _writeToTempFile(String entryPath, List<int> content) async {
    final tempDir = await Directory.systemTemp.createTemp('dove_zip_preview_');
    final tempFile = File(p.join(tempDir.path, p.basename(entryPath)));
    await tempFile.writeAsBytes(content);
    return tempFile.uri;
  }

  /// koni_sevenz가 solid 블록 하나를 메모리에 풀 수 있는 한계(1GiB)를 넘어
  /// 던지는 오류인지. 파일 손상이 아니라 라이브러리의 크기 상한이다.
  static bool _isOversizedFolder(Object e) =>
      e is koni.CorruptArchiveException && e.message.contains('implausible unpacked size');

  /// 내장 해제기가 못 푸는 큰 7z 블록의 항목을 시스템 7-Zip으로 [destPath]에
  /// 스트리밍한다. 7-Zip이 없으면 [SevenZipBlockTooLargeException].
  Future<void> _extractViaExternalSevenZip(
    Uri archiveLocation,
    String entryPath,
    String destPath,
    String? password,
  ) async {
    final tool = await ExternalSevenZip.locate();
    if (tool == null) throw SevenZipBlockTooLargeException(entryPath);

    var archivePath = archiveLocation.toFilePath();
    if (FormatRegistry.isSplitVolumePart(p.basename(archivePath))) {
      final parts = await findSplitVolumeParts(archiveLocation);
      if (parts.isNotEmpty) archivePath = parts.first.path;
    }
    await tool.extractEntryTo(archivePath, entryPath, destPath, password: password);
  }

  /// [format]([ArchiveFormat.sevenZip]/[ArchiveFormat.rar])으로 koni 리더를
  /// 연다. 헤더 자체가 암호화돼 있어 비밀번호 없이는 목록조차 못 읽는
  /// 경우 [ArchivePasswordRequiredException]으로 바꿔 던진다(항목 하나를
  /// 열 때만 필요한 경우는 [_readKoniEntryContent]가 담당).
  ///
  /// 파일을 연 채로 필요한 구간만 읽는다 — 다 쓰면 함께 돌려준 `close`를
  /// 불러야 한다(리더의 `close`는 소스를 닫지 않는다).
  Future<(koni.ArchiveReader, Future<void> Function() close)> _openKoniReader(
    ArchiveFormat format,
    Uri archiveLocation, {
    String? password,
  }) async {
    final fileName = p.basename(archiveLocation.toFilePath());
    final koni.ByteSource source = FormatRegistry.isSplitVolumePart(fileName)
        ? koni.MemoryByteSource(await _readArchiveBytes(archiveLocation), name: fileName)
        : _ReadAheadSource(await koni.FileByteSource.open(archiveLocation.toFilePath()));
    final koniFormat = switch (format) {
      ArchiveFormat.sevenZip => const koni_sevenz.SevenZFormat(),
      ArchiveFormat.rar => const koni_rar.RarFormat(),
      _ => throw ArgumentError('Format not handled by the koni backend: $format'),
    };

    try {
      // koni_rar은 서명을 확인하지 않아 아무 파일이나 빈 압축파일로 연다.
      if (!await koniFormat.matches(source)) throw DamagedArchiveException(fileName);
      final reader =
          await koniFormat.openReader(source, koni.ArchiveReadOptions(password: password));
      return (
        reader,
        () async {
          await reader.close();
          await source.close();
        }
      );
    } catch (e) {
      await source.close();
      if (e is koni.EncryptedArchiveException) {
        throw ArchivePasswordRequiredException(e.entryPath ?? fileName);
      }
      if (e is koni.UnsupportedFormatException ||
          (e is koni.CorruptArchiveException && !_isOversizedFolder(e))) {
        throw DamagedArchiveException(fileName);
      }
      rethrow;
    }
  }

  ArchiveEntry _toDomainEntry(koni.ArchiveEntry entry) => ArchiveEntry(
        pathInArchive: entry.path,
        isDirectory: entry.isDirectory,
        // zstd 프레임처럼 크기를 모를 때는 -1을 쓴다는 koni_archive_core의
        // 관례(현재는 7z/RAR 둘 다 항상 안다) — 방어적으로 그대로 처리.
        uncompressedSize:
            entry.isDirectory || entry.uncompressedSize < 0 ? null : entry.uncompressedSize,
        compressedSize: entry.isDirectory ? null : entry.compressedSize,
        modifiedAt: entry.modified,
        isEncrypted: entry.isEncrypted,
      );

  /// [entry]의 실제 바이트를 읽는다. 비밀번호가 없거나 틀리면
  /// [ArchivePasswordRequiredException]으로 바꿔 던진다.
  ///
  /// 7z는 비밀번호 확인용 체크값이 아예 없어(koni_sevenz 문서 참고) 틀린
  /// 비밀번호가 [koni.InvalidPasswordException]이 아니라
  /// [koni.ChecksumMismatchException]으로 나타난다 — 그래서 암호화된
  /// 항목에서 체크섬이 안 맞으면 "틀린 비밀번호"로 취급한다(암호화 안 된
  /// 항목의 순수한 손상은 그대로 다시 던진다).
  Future<List<int>> _readKoniEntryContent(
    koni.ArchiveReader reader,
    koni.ArchiveEntry entry,
  ) async {
    try {
      final builder = BytesBuilder(copy: false);
      await for (final chunk in reader.openRead(entry)) {
        builder.add(chunk);
      }
      return builder.takeBytes();
    } on koni.InvalidPasswordException {
      throw ArchivePasswordRequiredException(entry.path);
    } on koni.EncryptedArchiveException {
      throw ArchivePasswordRequiredException(entry.path);
    } on koni.ChecksumMismatchException {
      if (entry.isEncrypted) throw ArchivePasswordRequiredException(entry.path);
      rethrow;
    }
  }

  /// 압축파일을 읽어 공통 [Archive] 모델로 디코딩한다. zip/tar 계열과
  /// zstd/tar.zst 전용 경로 — 7z/RAR는 [_openKoniReader]를 따로 쓴다(클래스
  /// 문서 참고). 실제로 포맷마다 갈라지는 부분은 이 메서드 하나뿐이고,
  /// 나머지 로직(엔트리 매핑, 해제, 충돌 처리)은 [Archive]/[ArchiveFile]
  /// 위에서 포맷과 무관하게 동작한다.
  ///
  /// 압축 확장자로 포맷을 다시 판별한다 — `ArchiveReader` 인터페이스가
  /// 포맷을 인자로 받지 않기 때문에(다른 구현체도 같은 시그니처를 써야
  /// 하므로 바꾸지 않았다), 파일명으로부터 재추정하는 쪽을 택했다.
  ///
  /// zip은 파일을 연 채로 필요한 구간만 읽는다 — 항목 내용까지 다 쓴 뒤 함께
  /// 돌려준 `close`를 불러야 한다. 압축파일이 아니거나 읽을 수 없게 손상된
  /// 파일은 [DamagedArchiveException].
  Future<(Archive, ArchiveFormat, Future<void> Function() close)> _decodeArchive(
    Uri archiveLocation, {
    String? password,
    FilenameEncoding filenameEncoding = FilenameEncoding.auto,
  }) async {
    final fileName = p.basename(archiveLocation.toFilePath());
    final format = FormatRegistry.detectFromFileName(fileName);
    if (format == null || !supports(format)) {
      throw ArgumentError('DartArchiveReader does not support: $fileName');
    }

    if (format == ArchiveFormat.zip) {
      final input = FormatRegistry.isSplitVolumePart(fileName)
          ? InputMemoryStream(await _readArchiveBytes(archiveLocation))
          : InputFileStream(archiveLocation.toFilePath());
      try {
        final archive = _decodeZip(input, password);
        return (_fixZipNames(archive, filenameEncoding), format, input.close);
      } catch (e) {
        await input.close();
        if (e is ArchivePasswordException) throw ArchivePasswordRequiredException(fileName);
        if (e is FormatException) throw DamagedArchiveException(fileName);
        rethrow;
      }
    }

    final bytes = await _readArchiveBytes(archiveLocation);
    try {
      // verify를 켜지 않으면 이 패키지는 잘린 데이터를 오류 없이 앞부분만 돌려준다.
      final archive = switch (format) {
        ArchiveFormat.tar => _decodeTar(bytes),
        ArchiveFormat.tarGz => _decodeTar(GZipDecoder().decodeBytes(bytes, verify: true)),
        ArchiveFormat.tarBz2 => _decodeTar(BZip2Decoder().decodeBytes(bytes, verify: true)),
        ArchiveFormat.tarXz => _decodeTar(XZDecoder().decodeBytes(bytes, verify: true)),
        ArchiveFormat.gzip =>
          _singleFileArchive(fileName, GZipDecoder().decodeBytes(bytes, verify: true)),
        ArchiveFormat.bzip2 =>
          _singleFileArchive(fileName, BZip2Decoder().decodeBytes(bytes, verify: true)),
        ArchiveFormat.xz =>
          _singleFileArchive(fileName, XZDecoder().decodeBytes(bytes, verify: true)),
        _ => throw ArgumentError('DartArchiveReader does not support: $format'),
      };
      return (archive, format, () async {});
    } on FormatException {
      throw DamagedArchiveException(fileName);
    }
  }

  /// 먼저 엄격하게 읽고, 조금 어긋난 zip이라 거부되면 너그럽게 다시 읽는다 —
  /// 항목 하나가 손상돼도 나머지는 꺼낼 수 있어야 한다. 손상된 항목은
  /// [_readContent]가 잡는다. 그래도 항목이 없으면 zip이 아닌 것으로 본다.
  static Archive _decodeZip(InputStream input, String? password) {
    // 디코더가 마지막 목록을 필드로 붙들고 있으므로 매번 새로 만든다.
    Archive decode({required bool strict}) =>
        ZipDecoder(filenameEncoding: const _ZipNameEncoding())
            .decodeStream(input, password: password, throwOnError: strict);
    try {
      return decode(strict: true);
    } on ArchivePasswordException {
      rethrow;
    } on ArchiveException {
      final lenient = decode(strict: false);
      if (lenient.isEmpty) rethrow;
      return lenient;
    }
  }

  /// zip은 UTF-8 플래그가 없는 이름이 흔하고(한국어 Windows는 CP949), 폴더
  /// 구분을 `\`로 적는 프로그램도 있다. Archive는 이름→항목 맵을 캐시하므로
  /// 이름을 제자리에서 바꾸지 않고 새로 담는다. CP949의 뒷바이트에는 `\`(0x5C)가
  /// 없지만, 구분자는 인코딩을 고친 뒤에 바꾼다.
  static Archive _fixZipNames(Archive archive, FilenameEncoding filenameEncoding) {
    final fixed = Archive();
    for (final file in archive) {
      file.name = fixFilenameEncoding(file.name, filenameEncoding).replaceAll(r'\', '/');
      fixed.add(file);
    }
    return fixed;
  }

  /// 중간에 손상되거나 잘린 tar는 그 앞의 온전한 항목까지 살린다. 손상 지점부터의
  /// 항목은 내용 없이 크기만 남겨 [_readContent]가 실패로 알리게 한다. 온전한
  /// 항목이 하나도 없으면 tar가 아닌 것으로 본다(tar에는 매직 바이트가 없다).
  static Archive _decodeTar(List<int> bytes) {
    final intact = <ArchiveFile>[];
    try {
      return TarDecoder().decodeBytes(bytes, throwOnError: true, callback: intact.add);
    } on ArchiveException {
      if (intact.isEmpty) rethrow;
      final all = <ArchiveFile>[];
      TarDecoder().decodeBytes(bytes, callback: all.add);
      final archive = Archive();
      intact.forEach(archive.add);
      for (final file in all.skip(intact.length)) {
        archive.add(ArchiveFile.noData(file.name)..size = math.max(1, file.size));
      }
      return archive;
    }
  }

  /// [archiveLocation]이 분할 압축 조각(`archive.zip.007` 등, PLAN.md 1.3)이면
  /// 같은 폴더의 모든 조각을 번호순으로 찾아 이어붙인 바이트를, 아니면
  /// 그 파일 하나를 그대로 읽는다. 사용자가 어떤 조각을 골랐든 상관없다 —
  /// [findSplitVolumeParts]는 항상 전체 조각 집합을 찾는다.
  Future<Uint8List> _readArchiveBytes(Uri archiveLocation) async {
    final fileName = p.basename(archiveLocation.toFilePath());
    if (!FormatRegistry.isSplitVolumePart(fileName)) {
      return File(archiveLocation.toFilePath()).readAsBytes();
    }

    final parts = await findSplitVolumeParts(archiveLocation);
    if (parts.isEmpty) {
      throw MissingSplitVolumeException(fileName);
    }
    assertContiguousSplitVolumes(fileName, parts);

    final builder = BytesBuilder(copy: false);
    for (final part in parts) {
      builder.add(await part.readAsBytes());
    }
    return builder.takeBytes();
  }

  /// gzip/bzip2/xz/zstd처럼 파일 하나만 감싸는 포맷을, 나머지 로직이 그대로
  /// 재사용할 수 있도록 항목 하나짜리 [Archive]로 감싼다. 내부 파일 이름은
  /// 압축 확장자를 뗀 원래 이름으로 추정한다(`photo.txt.gz` → `photo.txt`)
  /// — 이 포맷들은 원본 파일명을 별도로 저장하지 않는다.
  Archive _singleFileArchive(String archiveFileName, List<int> decompressedBytes) {
    final innerName = FormatRegistry.stripKnownExtension(archiveFileName);
    return Archive()..addFile(ArchiveFile.bytes(innerName, decompressedBytes));
  }

  /// [file]의 내용을 읽는다. 비밀번호가 없거나 틀리면
  /// [ArchivePasswordRequiredException], 적혀 있는 크기나 CRC와 다르면
  /// [ArchiveException]을 던진다 — 너그럽게 읽은 압축파일은 패키지가 손상을
  /// 알리지 않으므로 여기서 직접 확인한다.
  ///
  /// CRC 0은 머리말에 값을 채우지 않는 프로그램이 있어 "모름"으로 본다.
  List<int> _readContent(ArchiveFile file) {
    final Uint8List content;
    try {
      content = file.content;
    } on ArchivePasswordException {
      throw ArchivePasswordRequiredException(file.name);
    }
    if (content.length != file.size) {
      throw ArchiveException('Size mismatch: ${content.length} of ${file.size} bytes');
    }
    final crc = file.crc32 ?? 0;
    if (crc != 0 && getCrc32(content) != crc) {
      throw ArchiveChecksumException('CRC mismatch');
    }
    return content;
  }

  /// `"docs/a.txt"` → `["docs", "a.txt"]`. 디렉터리 엔트리에 붙은 트레일링
  /// 슬래시(`"docs/"`)는 빈 세그먼트를 만들지 않도록 먼저 제거한다.
  List<String> _segmentsOf(String pathInArchive) {
    final trimmed =
        pathInArchive.endsWith('/') ? pathInArchive.substring(0, pathInArchive.length - 1) : pathInArchive;
    return trimmed.split('/');
  }

  /// `photos.txt` → `photos (2).txt` → `photos (3).txt` ... 이미 존재하지
  /// 않는 이름을 찾을 때까지 증가시킨다 (daylight-commander-flutter의
  /// `FileOperationService._availableName`과 동일 로직).
  Future<String> _availableName(String path) async {
    final dir = p.dirname(path);
    final ext = p.extension(path);
    final base = p.basenameWithoutExtension(path);
    var i = 2;
    String candidate;
    do {
      candidate = p.join(dir, '$base ($i)$ext');
      i++;
    } while (await FileSystemEntity.type(candidate) != FileSystemEntityType.notFound);
    return candidate;
  }
}

/// zip 이름을 UTF-8로 읽고, 아니면 바이트를 그대로 문자로 바꾼다 —
/// [fixFilenameEncoding]이 바이트로 되돌려 CP949로 다시 읽을 수 있는 모양이다.
/// 패키지 기본값은 CP437로 바꿔 버려 되돌릴 수 없다.
class _ZipNameEncoding extends Encoding {
  const _ZipNameEncoding();

  @override
  String get name => 'utf-8-or-bytes';

  @override
  Converter<List<int>, String> get decoder => const _ZipNameDecoder();

  @override
  Converter<String, List<int>> get encoder => utf8.encoder;
}

class _ZipNameDecoder extends Converter<List<int>, String> {
  const _ZipNameDecoder();

  @override
  String convert(List<int> input) {
    try {
      return utf8.decode(input);
    } on FormatException {
      return latin1.decode(input);
    }
  }
}

/// koni 리더는 머리말을 수십 바이트씩, 내용을 64KB씩 읽는다. 파일에 그대로
/// 물리면 읽기 횟수가 너무 많아지므로 [_window]만큼 미리 읽어 잘라 준다.
/// 창을 더 키우면 큰 항목을 건너뛰며 목록만 읽을 때 버리는 양이 늘어난다.
class _ReadAheadSource implements koni.ByteSource {
  _ReadAheadSource(this._inner);

  static const _window = 1024 * 1024;

  final koni.ByteSource _inner;
  (int start, Uint8List bytes) _buffer = (0, Uint8List(0));

  @override
  String? get name => _inner.name;

  @override
  int get length => _inner.length;

  @override
  Future<Uint8List> read(int offset, int length) async {
    // 큰 읽기와 범위를 벗어난 읽기(오류는 안쪽이 던진다)는 그대로 넘긴다.
    if (length >= _window || offset < 0 || length < 0 || offset + length > this.length) {
      return _inner.read(offset, length);
    }
    // 겹쳐 읽어도 안전하도록 필드가 아니라 지역 변수에서 잘라 준다.
    var buffer = _buffer;
    if (offset < buffer.$1 || offset + length > buffer.$1 + buffer.$2.length) {
      buffer = (offset, await _inner.read(offset, math.min(_window, this.length - offset)));
      _buffer = buffer;
    }
    final start = offset - buffer.$1;
    return Uint8List.sublistView(buffer.$2, start, start + length);
  }

  @override
  Future<void> close() {
    _buffer = (0, Uint8List(0));
    return _inner.close();
  }
}
