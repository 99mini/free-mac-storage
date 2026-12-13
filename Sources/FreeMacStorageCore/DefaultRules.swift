import Foundation

/// 기본 정리 규칙. 정리 대상 경로는 모두 여기에 고정되어 있고,
/// 앱은 이 목록 밖의 경로를 지우지 않는다.
public enum DefaultRules {
    static let chrome = BlockingApp(bundleID: "com.google.Chrome", name: "Google Chrome")
    static let androidStudio = BlockingApp(bundleID: "com.google.android.studio", name: "Android Studio")
    static let xcode = BlockingApp(bundleID: "com.apple.dt.Xcode", name: "Xcode")
    static let simulator = BlockingApp(bundleID: "com.apple.iphonesimulator", name: "Simulator")

    public static func all(paths: SystemPaths) -> [CleanupRule] {
        var rules: [CleanupRule] = []

        // MARK: 정크 파일

        rules.append(CleanupRule(
            id: "user-caches",
            title: "앱 캐시",
            summary: "앱들이 임시로 저장해 둔 캐시입니다. 지우면 앱이 필요할 때 다시 만듭니다.",
            category: .junk,
            risk: .safe,
            method: .delete,
            targets: [CleanupTarget(
                paths.homePath("Library/Caches"),
                scope: .contents,
                filter: ChildFilter(
                    // 다른 규칙이 따로 다루는 캐시와 이 앱 자신의 캐시
                    excludedNames: ["Homebrew", "Yarn", "dev.freemacstorage.FreeMacStorage"],
                    // macOS 시스템 구성요소의 캐시는 건드리지 않는다.
                    excludedPrefixes: ["com.apple."],
                    skipRunningApps: true,
                    appAliases: [
                        "Google": "com.google.Chrome",
                        "Firefox": "org.mozilla.firefox",
                        "Mozilla": "org.mozilla.firefox",
                        "JetBrains": "com.jetbrains.intellij",
                        "Microsoft Edge": "com.microsoft.edgemac",
                        "BraveSoftware": "com.brave.Browser",
                    ]
                )
            )],
            note: "실행 중인 앱의 캐시와 macOS 시스템(com.apple.*) 캐시는 건너뜁니다."
        ))

        rules.append(CleanupRule(
            id: "user-logs",
            title: "앱 로그",
            summary: "앱들이 남긴 기록 파일과 진단 보고서입니다.",
            category: .junk,
            risk: .safe,
            method: .delete,
            targets: [CleanupTarget(
                paths.homePath("Library/Logs"),
                scope: .contents,
                filter: ChildFilter(excludedNames: ["FreeMacStorage"])
            )]
        ))

        if let clones = paths.chromeCodeSignClones {
            rules.append(CleanupRule(
                id: "chrome-code-sign-clone",
                title: "Chrome 코드 서명 복제본",
                summary: "Chrome이 실행할 때마다 남기는 임시 복제본입니다. 정상적으로는 자동으로 지워져야 합니다.",
                category: .junk,
                risk: .safe,
                method: .delete,
                targets: [CleanupTarget(clones, scope: .contents)],
                blockingApps: [chrome],
                note: "APFS 복제본이라 표시 용량이 실제보다 훨씬 크게 나옵니다. 정리 후 실제로 확보된 양을 따로 보여드립니다."
            ))
        }

        // MARK: 휴지통

        rules.append(CleanupRule(
            id: "trash",
            title: "휴지통",
            summary: "휴지통에 있는 항목을 완전히 삭제합니다. 삭제한 뒤에는 되돌릴 수 없습니다.",
            category: .trash,
            risk: .review,
            method: .delete,
            targets: [CleanupTarget(paths.homePath(".Trash"), scope: .contents)],
            note: "내장 디스크의 휴지통만 비웁니다.",
            requiresFullDiskAccess: true
        ))

        // MARK: 개발 도구

        rules += [
            CleanupRule(
                id: "npm-cache",
                title: "npm 캐시",
                summary: "npm이 내려받은 패키지 캐시입니다. `npm cache clean --force`와 같은 효과입니다.",
                risk: .safe,
                method: .delete,
                targets: [
                    CleanupTarget(paths.homePath(".npm/_cacache")),
                    CleanupTarget(paths.homePath(".npm/_npx")),
                ]
            ),
            CleanupRule(
                id: "pnpm-store",
                title: "pnpm 저장소",
                summary: "pnpm 패키지 저장소입니다. 다음 설치 때 다시 내려받습니다.",
                risk: .safe,
                method: .delete,
                targets: [CleanupTarget(paths.homePath("Library/pnpm/store"))],
                note: "프로젝트의 node_modules와 하드링크로 공유되는 파일은 프로젝트 쪽이 남아 있는 한 공간이 확보되지 않습니다."
            ),
            CleanupRule(
                id: "yarn-cache",
                title: "Yarn 캐시",
                summary: "Yarn이 내려받은 패키지 캐시입니다.",
                risk: .safe,
                method: .delete,
                targets: [
                    CleanupTarget(paths.homePath("Library/Caches/Yarn")),
                    CleanupTarget(paths.homePath(".yarn/berry/cache")),
                ]
            ),
            CleanupRule(
                id: "homebrew-cache",
                title: "Homebrew 다운로드 캐시",
                summary: "brew가 설치용으로 내려받아 둔 파일입니다. `brew cleanup`의 다운로드 정리와 같습니다.",
                risk: .safe,
                method: .delete,
                targets: [CleanupTarget(paths.homePath("Library/Caches/Homebrew"), scope: .contents)]
            ),
            CleanupRule(
                id: "gradle-cache",
                title: "Gradle 캐시",
                summary: "Gradle 의존성과 빌드 캐시입니다. 다음 빌드 때 다시 내려받습니다.",
                risk: .safe,
                method: .delete,
                targets: [CleanupTarget(paths.homePath(".gradle/caches"))],
                blockingApps: [androidStudio]
            ),
            CleanupRule(
                id: "xcode-derived-data",
                title: "Xcode DerivedData",
                summary: "Xcode 빌드 중간 산출물입니다. 다음 빌드 때 다시 만들어집니다.",
                risk: .safe,
                method: .delete,
                targets: [CleanupTarget(paths.homePath("Library/Developer/Xcode/DerivedData"), scope: .contents)],
                blockingApps: [xcode]
            ),
            CleanupRule(
                id: "android-avd",
                title: "Android 에뮬레이터 (AVD)",
                summary: "Android 에뮬레이터 이미지입니다. 다시 쓰려면 Android Studio에서 새로 만들어야 합니다.",
                risk: .review,
                method: .trash,
                targets: [CleanupTarget(paths.homePath(".android/avd"), scope: .contents)],
                blockingApps: [androidStudio]
            ),
            CleanupRule(
                id: "android-sdk",
                title: "Android SDK",
                summary: "Android 개발을 하지 않는다면 지워도 됩니다. 다시 쓰려면 Android Studio에서 다시 설치합니다.",
                risk: .review,
                method: .trash,
                targets: [CleanupTarget(paths.homePath("Library/Android/sdk"))],
                blockingApps: [androidStudio]
            ),
            CleanupRule(
                id: "ios-simulators",
                title: "iOS 시뮬레이터 기기",
                summary: "시뮬레이터 기기와 그 안의 데이터입니다. Xcode가 필요할 때 다시 만듭니다.",
                risk: .review,
                method: .trash,
                targets: [CleanupTarget(paths.homePath("Library/Developer/CoreSimulator/Devices"), scope: .contents)],
                blockingApps: [xcode, simulator]
            ),
            CleanupRule(
                id: "haskell-toolchain",
                title: "Haskell 도구 (ghcup, cabal)",
                summary: "Haskell을 쓰지 않는다면 지워도 됩니다. 셸 설정에 남은 ghcup 경로는 직접 정리해야 합니다.",
                risk: .review,
                method: .trash,
                targets: [
                    CleanupTarget(paths.homePath(".ghcup")),
                    CleanupTarget(paths.homePath(".cabal")),
                ]
            ),
        ]

        return rules
    }
}
