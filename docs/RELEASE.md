# 릴리스

예전 README의 "릴리스" 절을 conventions-v1 기준으로 옮긴 문서입니다. 데스크톱
릴리스는 로컬 방식(`scripts/package.sh`, `workflow.md`의 "로컬 방식")입니다. 규칙
전체는 [application-release-templates/conventions](https://github.com/jejezz/application-release-templates/tree/main/conventions)
(`versioning.md`, `tagging.md`, `workflow.md`, `packaging.md`)에 있습니다.

## 절차

1. 릴리스 브랜치에서 버전을 올립니다. build number는 자동으로 1 오릅니다.
   ```bash
   git switch -c release/v0.2.0
   scripts/bump-version.sh minor      # 또는 patch / major, 커밋까지 함
   ```
2. PR로 `main`에 병합합니다.
3. 병합된 `main`에 태그를 달고 푸시합니다. 태그를 푸시하는 것만으로는 아무것도
   게시되지 않습니다.
   ```bash
   git switch main && git pull --ff-only
   git tag -a v0.2.0 -m "Dove Zip 0.2.0"
   git push origin v0.2.0
   ```
4. macOS·Windows·Linux 컴퓨터마다 태그와 같은 커밋에서 실행합니다 (Windows는
   Git Bash). 빌드해서 **초안** GitHub Release에 올리고, `SHA256SUMS.txt`에서
   그 OS의 줄만 갱신합니다. 태그와 `pubspec.yaml` 버전이 다르거나 체크아웃이
   태그와 다르면 빌드 전에 멈춥니다.
   ```bash
   git fetch --tags && git switch --detach v0.2.0
   scripts/package.sh --upload v0.2.0
   ```
5. 세 OS를 모두 올린 뒤 게시합니다. 그 전에는 초안이라 사용자에게 보이지
   않습니다.
   ```bash
   gh release edit v0.2.0 --draft=false
   ```

| 플랫폼 | 산출물 | 비고 |
|---|---|---|
| macOS | `DoveZip-<버전>-macos-universal.dmg` | Developer ID 서명 + 공증 |
| Windows | `DoveZip-<버전>-windows-x64-setup.exe` | Inno Setup, 서명 없음 (SmartScreen 경고) |
| Linux | `DoveZip-<버전>-linux-x64.tar.gz` | 번들 + 아이콘 + `.desktop` + `install.sh` |
| 공통 | `SHA256SUMS.txt` | 체크섬 |

태그 전에 빌드만 확인하려면 `--upload` 없이 실행합니다. 그 OS의 패키지를
`dist/`에 만들고 릴리스는 건드리지 않습니다. 컴퓨터에 빠진 도구는 `--check`가
설치 명령과 함께 알려 줍니다.

```bash
scripts/package.sh
scripts/package.sh --check
```

## 바꾸면 안 되는 것

- Windows 설치 프로그램의 `AppId`(`installer/windows/app.iss`)는 업그레이드와
  제거가 같은 앱으로 인식되는 기준입니다. **한 번 릴리스한 뒤에는 절대
  바꾸지 않습니다.**
- 식별자 `com.ptype.doveZip`(macOS), `com.ptype.dove_zip`(Linux)도 이미
  릴리스됐으므로 그대로 둡니다.

## 서명

릴리스는 로컬에서 만들므로 GitHub 시크릿을 쓰지 않습니다. macOS는 그 Mac의
키체인에 있는 "Developer ID Application" 인증서로 서명하고, 한 번 저장해 둔
공증 프로필로 공증합니다.

```bash
xcrun notarytool store-credentials daylight-notary --apple-id <Apple ID> --team-id <Team ID>
```

Windows·Linux는 서명하지 않습니다. 이 앱에 맞춘 설정(Flutter 버전, 플랫폼,
DMG 아키텍처 등)은 `scripts/package.sh` 맨 위 "this app" 부분에만 있습니다.
