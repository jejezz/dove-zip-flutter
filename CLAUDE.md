# Dove Zip

광고·팝업 없는 압축/해제 데스크톱 유틸리티 (Windows/macOS/Linux, Flutter).
구조는 [ARCHITECTURE.md](ARCHITECTURE.md), 화면 규칙은 [UI_UX.md](UI_UX.md),
진행 계획은 [PLAN.md](PLAN.md)를 본다.

## 공통 규약

릴리스·버전·패키징·정보 창·아이콘·라이선스·UI/UX·글꼴·언어·테마는
https://github.com/jejezz/application-release-templates/tree/main/conventions
규약을 따른다. 이 앱에 적용된 규약 버전: conventions-v1 (전 영역 적용)

- 식별자 `com.ptype.doveZip`(macOS) / `com.ptype.dove_zip`(Linux)과 Windows
  `AppId`는 이미 릴리스됐으므로 바꾸지 않는다 (identity.md §5).
- 버전은 `scripts/bump-version.sh`로 올리고, 병합된 `main`에 태그를 단다.
- `lib/about/`·`lib/settings/`의 공통 파일은 템플릿과 같게 둔다. 앱 고유
  정보 창 문구는 `lib/about/dove_zip_about.dart`, 테마 색은
  `lib/presentation/theme/app_theme.dart`(dove-zip 고유)에 둔다.
- 테마·언어는 `AppSettings`(키 `theme_mode`, `app_locale`)로 다룬다.
- 사용자에게 보이는 오류는 data/domain에서 데이터를 담은 전용 예외로 던지고,
  문구는 `lib/presentation/widgets/error_message.dart`의 `describeError`가
  ARB에서 고른다. 코드에 한국어 문자열을 두지 않는다 — 내부 오류(UI가 막는
  입력, 불변식 위반)는 영어 개발자 메시지로 쓴다.
- README는 `README.md`(영어)와 `README.ko.md`(한국어)를 같은 내용으로
  유지하고 `python3 tool/readme/check_readme.py`로 검사한다. 스크린샷은
  `tool/readme/capture.sh`로 찍는다. 릴리스 절차는 `docs/RELEASE.md`.
- 아이콘은 방식 2(대표 모양 + 발자국 도장)다. 압축 파일을 맡는 앱이라 앱 아이콘과
  압축 파일 아이콘(탐색기·Finder가 연결된 압축 파일에 보여 주는 것)이 같은 그림을 쓴다.
  `python3 tool/icon/make_dove_zip_icon.py`가 둘 다 만든다. 손으로 고치지 않는다.
  비둘기 원본은 `assets/icon/source_prop.png`이고 `source_glyph.png`는 결과물이다.
  공통 파일 `generate_icons.py`는 직접 실행하지 않는다(옛 보라색 판 아이콘으로 덮어쓴다).

## 앱 간 연동 (Daylight 앱끼리)

- 실행할 때 공용 등록 파일(Windows `%APPDATA%\Daylight\apps.json`)에 이 앱의 실행 파일
  경로와 능력(`compress`, `extract`)을 적는다 — `lib/interop/app_registry.dart`. 이 파일은
  다른 Daylight 앱과 똑같이 둔다. 등록은 Windows 에서만 한다(명령줄 처리가 Windows 전용).
- 다른 앱은 탐색기 우클릭 메뉴와 같은 명령줄(`--compress-here`, `--extract-here`)로 이 앱을 부른다.
  이 플래그를 바꾸면 daylight-commander 의 `dove_zip_bridge.dart` 도 같이 고친다.

## 제목 표시줄과 앱 바

- 공통 규약 `conventions/title-bar.md` 적용(2026-12-30). OS가 그리는 제목 표시줄을 바로 아래 앱 바와 같은 색으로 잇고, 창 테두리는 구분선 색을 그 위에 섞어 그린다(`lib/window/title_bar_style.dart`, `windows/runner/title_bar.*`, `MainFlutterWindow.swift`의 `TitleBarStyle`). 제목은 숨기고 첫 화면 앱 바에 아이콘과 앱 이름을 둔다(`lib/window/app_bar_title.dart`). 압축 목록 화면의 앱 바에는 압축 파일 이름이 있고, 창 제목도 `파일 이름 - Dove Zip`으로 바뀐다(`lib/window/window_title.dart`). macOS는 **미확인**. `FocusTint`는 다시 넣지 않는다.
