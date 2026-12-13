# Free Mac Storage

맥 저장공간을 **안전하게** 점검하고 정리하는 가벼운 macOS 앱 (SwiftUI, 외부 의존성 없음).

## 기능

- **내장 디스크 상태**: 전체, 사용, 남은 공간을 보여줍니다.
- **청소**: 미리 정해 둔 규칙에 맞는 항목의 크기를 점검하고, 선택한 것만 정리합니다.
  - 안전 항목 (바로 삭제): Chrome 코드 서명 복제본, npm, pnpm, Yarn, Homebrew, Gradle 캐시, Xcode DerivedData
  - 검토 항목 (휴지통으로 이동): Android AVD와 SDK, iOS 시뮬레이터 기기, Haskell 도구
- **홈 폴더 점검**: 홈 폴더 안 항목별 크기를 보여줍니다. 이 화면은 아무것도 지우지 않습니다.

## 안전장치

1. 정리 대상 경로는 [`DefaultRules.swift`](Sources/FreeMacStorageCore/DefaultRules.swift)에 고정되어 있습니다. 앱은 그 밖의 경로를 지우지 않습니다.
2. 지우기 직전에 [`SafetyGuard`](Sources/FreeMacStorageCore/SafetyGuard.swift)가 경로를 다시 검사합니다.
   - 홈 폴더(또는 Chrome 복제본 폴더) 안에 있어야 합니다.
   - 홈, `~/Documents`, `~/Library` 같은 주요 폴더 자체는 절대 지우지 않습니다.
   - 안을 비울 폴더가 심볼릭 링크면 거부합니다. 링크를 따라가 다른 곳을 지우는 것을 막기 위해서입니다.
3. 관련 앱이 실행 중이면 그 규칙은 건너뜁니다. 예를 들어 Chrome이 켜져 있으면 Chrome 복제본을 정리하지 않습니다.
4. 정리하기 전에 확인 창에서 대상 항목을 보여줍니다.
5. 결과에는 폴더 크기 합계가 아니라 **정리 전후 실제 여유 공간의 차이**를 표시합니다.
6. 모든 정리 기록이 `~/Library/Logs/FreeMacStorage/cleanup.log`에 남습니다.

## 빌드와 실행

macOS 14 이상, Swift 6 (Xcode 또는 Command Line Tools)이 필요합니다.

```sh
swift test                 # 핵심 로직 테스트 (임시 폴더에서만 동작)
swift run FreeMacStorage         # 개발 중 바로 실행
./scripts/build-app.sh     # "build/Free Mac Storage.app" 생성
open "build/Free Mac Storage.app"
```

## 구조

```
Sources/FreeMacStorageCore/   규칙, 안전 검사, 크기 측정, 정리 (UI 없음, 테스트 대상)
Sources/FreeMacStorage/       SwiftUI 앱
Tests/FreeMacStorageCoreTests/
scripts/build-app.sh    .app 번들 생성
```

## 규칙 추가하기

`DefaultRules.all(paths:)`에 `CleanupRule`을 추가하고, 테스트 `everyDefaultTargetPassesSafetyGuard`가 통과하는지 확인하세요.
