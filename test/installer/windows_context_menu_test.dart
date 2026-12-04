import 'dart:io';

import 'package:dove_zip/application/launch_request.dart';
import 'package:dove_zip/domain/repositories/default_app_registrar.dart';
import 'package:flutter_test/flutter_test.dart';

/// Windows 탐색기 우클릭 메뉴 — 설치 프로그램의 등록이 앱 코드·리소스와 맞는지.
void main() {
  final iss = File('installer/windows/app.iss').readAsStringSync();
  final resourceH = File('windows/runner/resource.h').readAsStringSync();
  final rc = File('windows/runner/Runner.rc').readAsStringSync();

  int resourceId(String name) =>
      int.parse(RegExp('#define $name\\s+(\\d+)').firstMatch(resourceH)!.group(1)!);

  test('"알아서 풀기"는 기본 앱 목록과 같은 압축 형식에 붙는다', () {
    final extensions = RegExp(r'SystemFileAssociations\\\.([^\\"]+)\\shell\\DoveZip\.Extract"; ValueType: string; ValueName: "MUIVerb"')
        .allMatches(iss)
        .map((m) => m.group(1))
        .toList();
    expect(extensions, associatedExtensions);
  });

  test('"폴더 이름을 정해 풀기"도 같은 압축 형식에 붙는다', () {
    final extensions = RegExp(r'SystemFileAssociations\\\.([^\\"]+)\\shell\\DoveZip\.ExtractTo"; ValueType: string; ValueName: "MUIVerb"')
        .allMatches(iss)
        .map((m) => m.group(1))
        .toList();
    expect(extensions, associatedExtensions);
  });

  for (final verb in ['Compress', 'CompressAs']) {
    test('"$verb"는 그 압축 형식에서는 보이지 않는다', () {
      final appliesTo = RegExp('DoveZip\\.$verb"; ValueType: string; ValueName: "AppliesTo"; ValueData: "([^"]+)"')
          .firstMatch(iss)!
          .group(1)!;
      final excluded = RegExp(r'NOT System\.FileExtension:=\.(\w+)').allMatches(appliesTo).map((m) => m.group(1)).toList();
      expect(excluded, associatedExtensions);
    });
  }

  test('명령의 플래그는 LaunchRequest가 읽는 것과 같다', () {
    final commands = RegExp(r'\\(DoveZip\.\w+)\\command"; ValueType: string; ValueData: "([^\n]+)"$', multiLine: true)
        .allMatches(iss)
        .map((m) => (m.group(1)!, m.group(2)!))
        .toList();
    expect(commands, isNotEmpty);
    for (final (verb, command) in commands) {
      final flag = switch (verb) {
        'DoveZip.Compress' => LaunchRequest.compressHereFlag,
        'DoveZip.CompressAs' => LaunchRequest.compressAsFlag,
        'DoveZip.Extract' => LaunchRequest.extractHereFlag,
        'DoveZip.ExtractTo' => LaunchRequest.extractToFlag,
        _ => fail('모르는 메뉴: $verb'),
      };
      // 압축은 "%L" — "%1"은 바로 가기(.lnk)를 그 대상 파일로 풀어 넘긴다.
      final placeholder = verb.startsWith('DoveZip.Compress') ? '%L' : '%1';
      expect(command, contains(' $flag ""$placeholder""'), reason: verb);
    }
  });

  test('메뉴 이름 id는 Runner.rc의 영어·한국어 문자열 표에 있다', () {
    final compress = resourceId('IDS_VERB_COMPRESS');
    final extract = resourceId('IDS_VERB_SMART_EXTRACT');
    final compressAs = resourceId('IDS_VERB_COMPRESS_AS');
    final extractTo = resourceId('IDS_VERB_EXTRACT_TO');
    final ids = RegExp(r'MUIVerb"; ValueData: "@\{app\}\\\{#MyAppExeName\},-(\d+)"')
        .allMatches(iss)
        .map((m) => int.parse(m.group(1)!))
        .toSet();
    expect(ids, {compress, extract, compressAs, extractTo});
    expect(RegExp(r'^STRINGTABLE', multiLine: true).allMatches(rc).length, 2);
    expect(RegExp(r'IDS_VERB_COMPRESS\s+"').allMatches(rc).length, 2);
    expect(RegExp(r'IDS_VERB_SMART_EXTRACT\s+"').allMatches(rc).length, 2);
    expect(RegExp(r'IDS_VERB_COMPRESS_AS\s+"').allMatches(rc).length, 2);
    expect(RegExp(r'IDS_VERB_EXTRACT_TO\s+"').allMatches(rc).length, 2);
    expect(rc, contains('LANGUAGE LANG_KOREAN, SUBLANG_KOREAN'));
  });

  test('압축 파일 아이콘은 앱 아이콘이 아니라 Runner.rc의 IDI_ARCHIVE_ICON이다', () {
    final id = resourceId('IDI_ARCHIVE_ICON');
    expect(id, isNot(resourceId('IDI_APP_ICON')));
    expect(iss, contains(r'DoveZip.Archive\DefaultIcon"; ValueType: string; ValueData: "{app}\{#MyAppExeName},-' '$id"'));
    expect(RegExp(r'IDI_ARCHIVE_ICON\s+ICON\s+"resources\\\\archive_icon\.ico"').hasMatch(rc), isTrue);
    expect(File('windows/runner/resources/archive_icon.ico').existsSync(), isTrue);
  });

  test('macOS 압축 파일 아이콘은 Info.plist가 가리키고 번들에 들어간다', () {
    final plist = File('macos/Runner/Info.plist').readAsStringSync();
    final pbxproj = File('macos/Runner.xcodeproj/project.pbxproj').readAsStringSync();
    expect(RegExp(r'<key>CFBundleTypeIconFile</key>\s*<string>ArchiveIcon</string>').hasMatch(plist), isTrue);
    expect(File('macos/Runner/ArchiveIcon.icns').existsSync(), isTrue);
    expect(pbxproj, contains('/* ArchiveIcon.icns in Resources */,'));
  });

  test('resource.h는 ASCII만 쓴다 (MSVC가 949 코드 페이지에서 경고를 오류로 본다)', () {
    expect(resourceH.codeUnits.every((c) => c < 128), isTrue);
  });
}
