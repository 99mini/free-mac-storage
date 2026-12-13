<p align="center">
  <img src="Resources/AppIcon-1024.png" width="128" alt="Free Mac Storage 아이콘">
</p>

# Free Mac Storage

맥 저장공간과 메모리를 **안전하게** 점검하고 정리하는 가벼운 macOS 앱입니다. SwiftUI로 만들었고 외부 의존성이 없으며, 앱 크기는 약 1MB입니다.

## 설치

```sh
curl -fsSL https://raw.githubusercontent.com/99mini/free-mac-storage/main/install.sh | bash
```

- [GitHub Releases](https://github.com/99mini/free-mac-storage/releases)에서 최신 버전을 받아 체크섬(SHA-256)을 확인한 뒤 `/Applications`에 설치합니다.
- 특정 버전을 설치하려면 `... | FMS_VERSION=v0.2.0 bash`처럼 실행합니다.
- 다시 실행하면 최신 버전으로 업데이트됩니다. 앱의 설정 > 일반 > 업데이트에서도 업데이트할 수 있습니다.
- macOS 14 (Sonoma) 이상이 필요하며, Apple Silicon과 Intel을 모두 지원합니다.
- 앱을 지우려면 `/Applications/Free Mac Storage.app`을 휴지통으로 옮기면 됩니다.

> 이 앱은 Apple 공증을 받지 않았습니다. 위 `curl` 설치로는 바로 실행됩니다. 하지만 브라우저로 zip을 받아 직접 열면 Gatekeeper가 막을 수 있습니다. 그럴 때는 Finder에서 앱을 우클릭해 "열기"를 누르세요.

## 기능

- **요약**: 2초마다 새로 고칩니다.
  - **메모리**: 활동 모니터의 "사용된 메모리"와 같은 기준입니다. 압력, 앱 메모리, 와이어드 메모리, 압축됨, 캐시된 파일을 보여줍니다.
  - **정크 파일**: 앱 캐시, 앱 로그, Chrome 코드 서명 복제본의 크기를 합산합니다. "정리" 버튼 하나로 지울 수 있습니다.
  - **CPU**: 시스템, 사용자, 대기 비율과 최근 2분 그래프를 보여줍니다.
  - **저장 공간**: 사용한 공간, 남은 공간, 전체 용량을 보여줍니다.
  - **배터리**: 충전량, 전원, 성능 최대치, 사이클 수, 온도를 보여줍니다. 배터리가 없는 Mac에서는 이 항목이 없다고 표시됩니다.
  - **네트워크**: 연결 종류(Wi-Fi 등), 로컬 IP, 업로드·다운로드 속도를 보여줍니다.
  - **메모리를 많이 쓰는 앱**: 상위 앱 목록을 보여주고, 정상 종료를 요청할 수 있습니다. 저장하지 않은 작업이 있으면 앱이 먼저 물어봅니다.
- **청소**: 항목별로 크기를 확인하고, 선택한 것만 정리합니다.
  - 정크 파일 (바로 삭제): 앱 캐시, 앱 로그, Chrome 코드 서명 복제본
  - 개발 도구 캐시 (바로 삭제): npm, pnpm, Yarn, Homebrew, Gradle, Xcode DerivedData
  - 검토 필요 (휴지통으로 이동): Android AVD와 SDK, iOS 시뮬레이터 기기, Haskell 도구
  - 휴지통 비우기 (되돌릴 수 없음): "전체 디스크 접근" 권한이 있으면 직접 비우고, 없으면 Finder에게 요청합니다.
  - 도구 명령으로 정리: `docker system prune -f`, 사용할 수 없는 iOS 시뮬레이터 삭제. 각 도구의 공식 명령을 실행합니다.
- **파일 점검**: 한 번 점검해서 두 보기로 나눠 보여줍니다. 고른 파일은 휴지통으로 옮깁니다.
  - **큰 파일**: 기준(100MB~5GB)보다 큰 파일. 날짜와 상관없이 크기만 봅니다.
  - **오래된 파일**: 문서, 동영상, 이미지, 오디오 등 모든 종류에서 오랫동안(3개월~2년) 열거나 고치지 않은 파일. 마지막으로 연 날짜(Spotlight 기록)와 수정일 중 최근 것을 기준으로 하고, 종류별로 거를 수 있습니다. 30일이 지난 설치 파일(.dmg, .pkg, .iso, .xip)도 함께 찾습니다.
  - 위치: 다운로드(기본), 홈 폴더, 연결된 **외장 디스크**, 또는 그 안의 다른 폴더. 외장 디스크에서는 파일만 옮기고, 볼륨의 시스템 폴더와 Time Machine 백업은 건드리지 않습니다. 외장 디스크의 휴지통을 비워야 그 디스크 공간이 확보됩니다.
  - 기본으로 코드 프로젝트 폴더(`.git`이 있는 폴더)와 `node_modules`는 점검하지 않습니다.
- **앱 제거**: 앱과 함께 `~/Library`에 남는 지원 파일, 캐시, 설정, 컨테이너 등을 찾아 휴지통으로 옮깁니다.
  - 번들 ID로 찾은 항목은 기본으로 선택하고, 이름으로만 찾은 항목은 확인할 수 있게 선택하지 않은 상태로 둡니다.
  - Apple 기본 앱은 목록에 나오지 않습니다.
- **홈 폴더 점검**: 홈 폴더 안 항목별 크기를 보여줍니다. 이 화면은 아무것도 지우지 않습니다.
- **메뉴 막대**: 설정(⌘,)에서 고른 정보를 표시합니다. 고를 수 있는 항목은 남은 공간, 디스크 사용률, CPU, 메모리, 배터리, 네트워크 속도, 정크 파일이고, 기본값은 남은 공간입니다. 누르면 CPU, 메모리, 저장 공간, 배터리, 네트워크 상태를 보여주는 패널이 열립니다. 창을 닫아도 메뉴 막대에 남아 있고, 패널에서 앱을 다시 열거나 종료할 수 있습니다.
- **설정 (⌘,)**
  - 로그인 시 자동 실행
  - Dock 아이콘 숨기기 (메뉴 막대 전용으로 사용)
  - 공간 부족 알림: 기준(기본 20GB) 아래로 내려가면 알림을 보내고, 메뉴 막대에 경고를 표시합니다.
  - 업데이트 자동 확인
  - 메뉴 막대 표시 항목

## 안전장치

1. 정리 대상 경로는 [`DefaultRules.swift`](Sources/FreeMacStorageCore/DefaultRules.swift)에 고정되어 있습니다. 앱은 그 밖의 경로를 지우지 않습니다.
2. 지우기 직전에 [`SafetyGuard`](Sources/FreeMacStorageCore/SafetyGuard.swift)가 경로를 다시 검사합니다.
   - 홈 폴더(또는 Chrome 복제본 폴더) 안에 있어야 합니다.
   - 홈, `~/Documents`, `~/Library`, `~/Library/Caches` 같은 주요 폴더 자체는 절대 지우지 않습니다.
   - 안을 비울 폴더가 심볼릭 링크면 거부합니다. 링크를 따라가 다른 곳을 지우는 것을 막기 위해서입니다.
3. 앱 캐시를 정리할 때 다음은 건너뜁니다.
   - **실행 중인 앱의 캐시**
   - **macOS 시스템(`com.apple.*`) 캐시**
4. 관련 앱이 실행 중이면 그 항목을 정리하지 않습니다. 예를 들어 Chrome이 켜져 있으면 Chrome 복제본을 건너뜁니다.
5. 정리하기 전에 확인 창에서 대상 항목을 보여줍니다.
6. 결과에는 폴더 크기 합계가 아니라 **정리 전후 실제 여유 공간의 차이**를 표시합니다.
7. 모든 정리 기록이 `~/Library/Logs/FreeMacStorage/cleanup.log`에 남습니다.

## 개발

macOS 14 이상과 Xcode가 필요합니다. universal 빌드에 Xcode가 쓰입니다.

```sh
swift test                      # 핵심 로직 테스트 (임시 폴더에서만 동작)
swift run FreeMacStorage        # 개발 중 바로 실행
FMS_SNAPSHOT=/tmp/o.png swift run FreeMacStorage   # 화면을 PNG로 저장 (디버그 빌드 전용, CLAUDE.md 참고)
./scripts/build-app.sh          # "build/Free Mac Storage.app" 생성
./scripts/install-local.sh      # 소스에서 빌드해 /Applications 에 설치
./scripts/make-icon.sh          # Resources/AppIcon.icns 다시 그리기
```

### 릴리스

GitHub Actions가 릴리스합니다. `VERSION`을 올려 커밋한 뒤 같은 이름의 태그를 푸시하세요.

```sh
echo "0.7.1" > VERSION && git commit -am "Bump version to 0.7.1"
git tag "v$(cat VERSION)" && git push origin main "v$(cat VERSION)"
```

`.github/workflows/release.yml`이 다음을 진행합니다.
1. 태그와 `VERSION`이 일치하는지 확인합니다.
2. 테스트를 돌립니다.
3. universal 앱을 빌드합니다.
4. `FreeMacStorage.zip`과 `.sha256`을 릴리스에 올립니다.

`main`에 푸시하거나 PR을 올리면 `ci.yml`이 빌드와 테스트를 돌립니다.

## 구조

```
Sources/FreeMacStorageCore/   규칙, 안전 검사, 크기 측정, 메모리, 정리 (UI 없음, 테스트 대상)
Sources/FreeMacStorage/       SwiftUI 앱
Tests/FreeMacStorageCoreTests/
Resources/                    앱 아이콘
scripts/                      빌드, 아이콘, 릴리스 스크립트
install.sh                    curl 설치 스크립트
```

## 규칙 추가하기

`DefaultRules.all(paths:)`에 `CleanupRule`을 추가한 뒤, 테스트 `everyDefaultTargetPassesSafetyGuard`가 통과하는지 확인하세요.
