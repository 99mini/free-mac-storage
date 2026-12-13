import Foundation
import Testing
@testable import FreeMacStorageCore

/// 테스트마다 임시 폴더를 가짜 홈으로 쓴다. 실제 홈 폴더는 건드리지 않는다.
final class Sandbox {
    let root: URL
    let home: URL
    let outside: URL
    let paths: SystemPaths

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("FreeMacStorageTests-\(UUID().uuidString)", isDirectory: true)
        home = root.appendingPathComponent("home", isDirectory: true)
        outside = root.appendingPathComponent("outside", isDirectory: true)
        // darwinUserTemp: <root>/vf/T  → 복제본 폴더: <root>/vf/X/com.google.Chrome.code_sign_clone
        let temp = root.appendingPathComponent("vf/T", isDirectory: true)
        for dir in [home, outside, temp] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        paths = SystemPaths(home: home, darwinUserTemp: temp)
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    @discardableResult
    func file(_ url: URL, bytes: Int = 4096) throws -> URL {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 7, count: bytes).write(to: url)
        return url
    }

    func exists(_ url: URL) -> Bool { Cleaner.itemExists(url) }
}

@Suite struct SafetyGuardTests {
    @Test func allowsItemsInsideHome() throws {
        let box = try Sandbox()
        let guard_ = SafetyGuard(paths: box.paths)
        try guard_.validateRemovable(box.home.appendingPathComponent(".npm/_cacache"))
    }

    @Test func rejectsProtectedFolders() throws {
        let box = try Sandbox()
        let guard_ = SafetyGuard(paths: box.paths)
        for rel in ["Documents", "Library", "Library/Caches", "Desktop", ".ssh"] {
            #expect(throws: SafetyError.self) {
                try guard_.validateRemovable(box.home.appendingPathComponent(rel))
            }
        }
        #expect(throws: SafetyError.self) { try guard_.validateContainer(box.home) }
    }

    @Test func rejectsPathsOutsideAllowedRoots() throws {
        let box = try Sandbox()
        let guard_ = SafetyGuard(paths: box.paths)
        #expect(throws: SafetyError.self) {
            try guard_.validateRemovable(box.outside.appendingPathComponent("data"))
        }
        // ".."로 홈 밖으로 나가는 경로
        #expect(throws: SafetyError.self) {
            try guard_.validateRemovable(box.home.appendingPathComponent("../outside/data"))
        }
    }

    @Test func rejectsSymlinkedContainer() throws {
        let box = try Sandbox()
        let guard_ = SafetyGuard(paths: box.paths)
        let link = box.home.appendingPathComponent("Library/Caches/Homebrew")
        try FileManager.default.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: box.outside)
        #expect(throws: SafetyError.symbolicLinkContainer(link.path)) { try guard_.validateContainer(link) }
    }

    @Test func allowsChromeCloneChildrenButNotItsParent() throws {
        let box = try Sandbox()
        let guard_ = SafetyGuard(paths: box.paths)
        let clones = try #require(box.paths.chromeCodeSignClones)
        try guard_.validateContainer(clones)
        try guard_.validateRemovable(clones.appendingPathComponent("code_sign_clone.abc"))
        #expect(throws: SafetyError.self) {
            try guard_.validateRemovable(clones.deletingLastPathComponent().appendingPathComponent("other"))
        }
    }
}

@Suite struct CleanerTests {
    @Test func deletesWholeItemTargets() throws {
        let box = try Sandbox()
        let cache = box.home.appendingPathComponent(".npm/_cacache")
        try box.file(cache.appendingPathComponent("index/a"))
        let keep = try box.file(box.home.appendingPathComponent(".npm/.npmrc-keep"))

        let rule = try #require(DefaultRules.all(paths: box.paths).first { $0.id == "npm-cache" })
        let report = Cleaner(paths: box.paths).run(rules: [rule], runningBundleIDs: [])

        #expect(report.deletedCount == 1)
        #expect(report.failures.isEmpty)
        #expect(!box.exists(cache))
        #expect(box.exists(keep))
    }

    @Test func contentsScopeKeepsFolderAndDoesNotFollowSymlinks() throws {
        let box = try Sandbox()
        let clones = try #require(box.paths.chromeCodeSignClones)
        try box.file(clones.appendingPathComponent("code_sign_clone.1/Google Chrome.app/bin"))
        try box.file(clones.appendingPathComponent("code_sign_clone.2/bin"))
        // 복제본 폴더 안의 링크가 바깥 데이터를 가리켜도 링크만 지워져야 한다.
        let precious = try box.file(box.outside.appendingPathComponent("precious"))
        try FileManager.default.createSymbolicLink(
            at: clones.appendingPathComponent("link"), withDestinationURL: box.outside)

        let rule = try #require(DefaultRules.all(paths: box.paths).first { $0.id == "chrome-code-sign-clone" })
        let report = Cleaner(paths: box.paths).run(rules: [rule], runningBundleIDs: [])

        #expect(report.deletedCount == 3)
        #expect(box.exists(clones))
        #expect(try FileManager.default.contentsOfDirectory(atPath: clones.path).isEmpty)
        #expect(box.exists(precious))
    }

    @Test func skipsRuleWhenBlockingAppIsRunning() throws {
        let box = try Sandbox()
        let clones = try #require(box.paths.chromeCodeSignClones)
        let clone = try box.file(clones.appendingPathComponent("code_sign_clone.1/bin"))

        let rule = try #require(DefaultRules.all(paths: box.paths).first { $0.id == "chrome-code-sign-clone" })
        let report = Cleaner(paths: box.paths).run(rules: [rule], runningBundleIDs: ["com.google.Chrome"])

        #expect(report.skipped.count == 1)
        #expect(report.deletedCount == 0)
        #expect(box.exists(clone))
    }

    @Test func planDoesNotModifyAnything() throws {
        let box = try Sandbox()
        let cache = try box.file(box.home.appendingPathComponent("Library/Caches/Homebrew/downloads/x.tar.gz"))
        let rule = try #require(DefaultRules.all(paths: box.paths).first { $0.id == "homebrew-cache" })

        let items = try Cleaner(paths: box.paths).plan(for: rule)

        #expect(items.map(\.lastPathComponent) == ["downloads"])
        #expect(box.exists(cache))
    }

    @Test func missingTargetsAreIgnored() throws {
        let box = try Sandbox()
        let rules = DefaultRules.all(paths: box.paths)
        let report = Cleaner(paths: box.paths).run(rules: rules.filter { $0.risk == .safe }, runningBundleIDs: [])
        #expect(report.failures.isEmpty)
        #expect(report.skipped.isEmpty)
        #expect(report.deletedCount == 0)
    }

    @Test func everyDefaultTargetPassesSafetyGuard() throws {
        let box = try Sandbox()
        let guard_ = SafetyGuard(paths: box.paths)
        for rule in DefaultRules.all(paths: box.paths) {
            for target in rule.targets {
                switch target.scope {
                case .wholeItem: try guard_.validateRemovable(target.url)
                case .contents: try guard_.validateContainer(target.url)
                }
            }
        }
    }
}

@Suite struct DirectorySizerTests {
    @Test func sumsFilesAndIgnoresSymlinks() throws {
        let box = try Sandbox()
        let dir = box.home.appendingPathComponent("data")
        try box.file(dir.appendingPathComponent("a"), bytes: 100_000)
        try box.file(dir.appendingPathComponent("sub/b"), bytes: 100_000)
        try box.file(box.outside.appendingPathComponent("big"), bytes: 1_000_000)
        try FileManager.default.createSymbolicLink(
            at: dir.appendingPathComponent("link"), withDestinationURL: box.outside)

        let size = DirectorySizer.allocatedSize(of: dir)
        #expect(size >= 200_000)
        #expect(size < 1_000_000)
    }
}

@Suite struct JunkRuleTests {
    @Test func filterSkipsExcludedPrefixesNamesAndRunningApps() {
        let filter = ChildFilter(
            excludedNames: ["Homebrew"],
            excludedPrefixes: ["com.apple."],
            skipRunningApps: true,
            appAliases: ["Google": "com.google.Chrome"]
        )
        let running: Set<String> = ["com.tinyspeck.slackmacgap", "com.google.chrome"]
        #expect(filter.includes("com.spotify.client", running: running))
        #expect(!filter.includes("com.apple.Safari", running: running))
        #expect(!filter.includes("homebrew", running: running))
        #expect(!filter.includes("com.tinyspeck.slackmacgap", running: running))
        #expect(!filter.includes("Google", running: running))
        #expect(filter.includes("Google", running: []))
    }

    @Test func cachesAndLogsCanBeEmptiedButNotRemoved() throws {
        let box = try Sandbox()
        let guard_ = SafetyGuard(paths: box.paths)
        for rel in ["Library/Caches", "Library/Logs"] {
            let dir = box.home.appendingPathComponent(rel)
            try guard_.validateContainer(dir)
            #expect(throws: SafetyError.self) { try guard_.validateRemovable(dir) }
        }
        #expect(throws: SafetyError.self) {
            try guard_.validateContainer(box.home.appendingPathComponent("Documents"))
        }
    }

    @Test func userCachesRuleSkipsAppleAndRunningAppCaches() throws {
        let box = try Sandbox()
        let caches = box.home.appendingPathComponent("Library/Caches")
        try box.file(caches.appendingPathComponent("com.spotify.client/data"), bytes: 50_000)
        let apple = try box.file(caches.appendingPathComponent("com.apple.Safari/data"))
        let slack = try box.file(caches.appendingPathComponent("com.tinyspeck.slackmacgap/data"))
        let brew = try box.file(caches.appendingPathComponent("Homebrew/downloads/x"))

        let rule = try #require(DefaultRules.all(paths: box.paths).first { $0.id == "user-caches" })
        let cleaner = Cleaner(paths: box.paths)
        let running: Set<String> = ["com.tinyspeck.slackmacgap"]

        let planned = try cleaner.plan(for: rule, runningApps: running)
        #expect(planned.map(\.lastPathComponent) == ["com.spotify.client"])
        #expect(cleaner.measure(rule, runningApps: running) >= 50_000)

        let report = cleaner.run(rules: [rule], runningBundleIDs: running)
        #expect(report.deletedCount == 1)
        #expect(box.exists(caches))
        #expect(box.exists(apple) && box.exists(slack) && box.exists(brew))
    }

    @Test func trashRuleEmptiesTrashButKeepsTheFolder() throws {
        let box = try Sandbox()
        let trash = box.home.appendingPathComponent(".Trash")
        try box.file(trash.appendingPathComponent("old.zip"), bytes: 10_000)
        try box.file(trash.appendingPathComponent("folder/inner"))

        let rule = try #require(DefaultRules.all(paths: box.paths).first { $0.id == "trash" })
        #expect(rule.requiresFullDiskAccess)
        #expect(rule.method == .delete && rule.category == .trash)

        let report = Cleaner(paths: box.paths).run(rules: [rule], runningBundleIDs: [])
        #expect(report.deletedCount == 2)
        #expect(box.exists(trash))
        #expect(try FileManager.default.contentsOfDirectory(atPath: trash.path).isEmpty)
        #expect(throws: SafetyError.self) { try SafetyGuard(paths: box.paths).validateRemovable(trash) }
    }

    @Test func junkRulesAreSafeDeletes() {
        let rules = DefaultRules.all(paths: SystemPaths.current).filter { $0.category == .junk }
        #expect(Set(rules.map(\.id)) == ["user-caches", "user-logs", "chrome-code-sign-clone"])
        #expect(rules.allSatisfy { $0.risk == .safe && $0.method == .delete })
    }
}

@Suite struct MemoryTests {
    @Test func readsPlausibleSystemMemory() throws {
        let memory = try #require(MemoryStatus.read())
        #expect(memory.total == Int64(ProcessInfo.processInfo.physicalMemory))
        #expect(memory.used > 0)
        #expect(memory.used <= memory.total)
    }

    @Test func readsOwnProcessFootprint() throws {
        let footprint = try #require(MemoryStatus.footprint(of: getpid()))
        #expect(footprint > 0)
    }

    @Test func pressureIsAFraction() throws {
        let pressure = try #require(MemoryStatus.pressure())
        #expect((0...1).contains(pressure))
    }
}

@Suite struct LargeFileFinderTests {
    @Test func findsLargeFilesAndOldInstallersOnly() throws {
        let box = try Sandbox()
        let downloads = box.home.appendingPathComponent("Downloads")
        let big = try box.file(downloads.appendingPathComponent("movie.mov"), bytes: 2_000_000)
        let oldDMG = try box.file(downloads.appendingPathComponent("Setup.dmg"), bytes: 10_000)
        try box.file(downloads.appendingPathComponent("New.pkg"), bytes: 10_000)
        try box.file(downloads.appendingPathComponent("note.txt"), bytes: 10_000)
        try box.file(downloads.appendingPathComponent(".hidden.iso"), bytes: 2_000_000)
        try box.file(downloads.appendingPathComponent("Tool.app/Contents/MacOS/big"), bytes: 2_000_000)
        let now = Date()
        try FileManager.default.setAttributes(
            [.modificationDate: now.addingTimeInterval(-60 * 24 * 3600)], ofItemAtPath: oldDMG.path)

        let found = LargeFileFinder.scan(
            root: downloads, home: box.home, criteria: LargeFileCriteria(minimumSize: 1_000_000), now: now)

        #expect(found.map(\.url.lastPathComponent) == ["movie.mov", "Setup.dmg"])
        #expect(found.first { $0.url.lastPathComponent == big.lastPathComponent }?.reasons == [.large])
        #expect(found.first { $0.url.lastPathComponent == "Setup.dmg" }?.reasons == [.oldInstaller])
    }

    @Test func skipsLibraryWhenScanningHome() throws {
        let box = try Sandbox()
        try box.file(box.home.appendingPathComponent("Library/Caches/huge.bin"), bytes: 2_000_000)
        try box.file(box.home.appendingPathComponent("Documents/huge.bin"), bytes: 2_000_000)
        let found = LargeFileFinder.scan(
            root: box.home, home: box.home, criteria: LargeFileCriteria(minimumSize: 1_000_000))
        #expect(found.map { $0.url.deletingLastPathComponent().lastPathComponent } == ["Documents"])
    }

    @Test func findsOldFilesOfAnyKindUsingLastUsedDate() throws {
        let box = try Sandbox()
        let docs = box.home.appendingPathComponent("Documents")
        let now = Date()
        let day: TimeInterval = 24 * 3600
        func make(_ name: String, bytes: Int, modifiedDaysAgo: Double) throws -> URL {
            let url = try box.file(docs.appendingPathComponent(name), bytes: bytes)
            try FileManager.default.setAttributes(
                [.modificationDate: now.addingTimeInterval(-modifiedDaysAgo * day)], ofItemAtPath: url.path)
            return url
        }
        try make("report.pdf", bytes: 20_000, modifiedDaysAgo: 400)      // 오래됨
        try make("trip.mov", bytes: 20_000, modifiedDaysAgo: 400)        // 수정은 오래됐지만 최근에 열어 봄
        try make("photo.jpg", bytes: 20_000, modifiedDaysAgo: 10)        // 최근 수정
        try make("tiny.txt", bytes: 100, modifiedDaysAgo: 400)           // 기준보다 작음
        let opened = docs.appendingPathComponent("trip.mov").lastPathComponent

        var lookups: [String] = []
        let found = LargeFileFinder.scan(
            root: docs, home: box.home,
            criteria: LargeFileCriteria(
                minimumSize: nil,
                oldFiles: OldFileCriteria(minimumAge: 180 * day, minimumSize: 10_000)),
            now: now,
            lastUsed: { url in
                lookups.append(url.lastPathComponent)
                return url.lastPathComponent == opened ? now.addingTimeInterval(-5 * day) : nil
            }
        )

        #expect(found.map(\.url.lastPathComponent) == ["report.pdf"])
        #expect(found.first?.reasons == [.old])
        #expect(found.first?.kind == .document)
        // 최근 수정한 파일과 작은 파일은 Spotlight를 조회하지 않는다.
        #expect(Set(lookups) == ["report.pdf", "trip.mov"])
    }

    @Test func skipsCodeProjectsUnlessAsked() throws {
        let box = try Sandbox()
        let dev = box.home.appendingPathComponent("dev")
        try box.file(dev.appendingPathComponent("app/.git/HEAD"), bytes: 10)
        try box.file(dev.appendingPathComponent("app/build/lib.a"), bytes: 2_000_000)
        try box.file(dev.appendingPathComponent("web/node_modules/pkg/big.node"), bytes: 2_000_000)
        try box.file(dev.appendingPathComponent("video.mov"), bytes: 2_000_000)

        let skipped = LargeFileFinder.scan(root: dev, home: box.home, criteria: LargeFileCriteria(minimumSize: 1_000_000))
        #expect(skipped.map(\.url.lastPathComponent) == ["video.mov"])

        let all = LargeFileFinder.scan(
            root: dev, home: box.home, criteria: LargeFileCriteria(minimumSize: 1_000_000, skipsCodeProjects: false))
        #expect(Set(all.map(\.url.lastPathComponent)) == ["video.mov", "lib.a", "big.node"])
    }

    @Test func classifiesFileKinds() {
        #expect(FileKind(pathExtension: "MOV") == .video)
        #expect(FileKind(pathExtension: "mp4") == .video)
        #expect(FileKind(pathExtension: "heic") == .image)
        #expect(FileKind(pathExtension: "png") == .image)
        #expect(FileKind(pathExtension: "mp3") == .audio)
        #expect(FileKind(pathExtension: "zip") == .archive)
        #expect(FileKind(pathExtension: "dmg") == .installer)
        #expect(FileKind(pathExtension: "pdf") == .document)
        #expect(FileKind(pathExtension: "docx") == .document)
        #expect(FileKind(pathExtension: "hwp") == .document)
        #expect(FileKind(pathExtension: "") == .other)
    }

    @Test func externalVolumeFilesAreAllowedOnlyAsPlainFiles() throws {
        let box = try Sandbox()
        let volumes = box.root.appendingPathComponent("Volumes")
        let paths = SystemPaths(home: box.home, darwinUserTemp: nil, volumesRoot: volumes)
        let guard_ = SafetyGuard(paths: paths)
        let disk = volumes.appendingPathComponent("ssd")
        let movie = try box.file(disk.appendingPathComponent("Movies/a.mov"))
        let top = try box.file(disk.appendingPathComponent("b.zip"))
        let system = try box.file(disk.appendingPathComponent("Library/c.bin"))
        let backup = try box.file(disk.appendingPathComponent("Backups.backupdb/mac/d.bin"))

        #expect(throws: Never.self) { try guard_.validateUserPicked(movie) }
        #expect(throws: Never.self) { try guard_.validateUserPicked(top) }
        #expect(throws: SafetyError.protectedPath(disk.path)) { try guard_.validateUserPicked(disk) }
        #expect(throws: SafetyError.notAFile(disk.appendingPathComponent("Movies").path)) {
            try guard_.validateUserPicked(disk.appendingPathComponent("Movies"))
        }
        #expect(throws: SafetyError.protectedPath(system.path)) { try guard_.validateUserPicked(system) }
        #expect(throws: SafetyError.protectedPath(backup.path)) { try guard_.validateUserPicked(backup) }
        // 외장 볼륨도 홈도 아닌 곳은 거부
        let outside = try box.file(box.outside.appendingPathComponent("e.bin"))
        #expect(throws: SafetyError.outsideAllowedRoots(outside.path)) { try guard_.validateUserPicked(outside) }
        // 일반 정리 규칙의 검사는 외장 볼륨을 허용하지 않는다.
        #expect(throws: SafetyError.self) { try guard_.validateRemovable(movie) }
    }

    @Test func trashOnExternalVolumeAddsEmptyTrashNote() throws {
        let box = try Sandbox()
        let volumes = box.root.appendingPathComponent("Volumes")
        let paths = SystemPaths(home: box.home, darwinUserTemp: nil, volumesRoot: volumes)
        let movie = try box.file(volumes.appendingPathComponent("ssd/a.mov"))
        var moved: [URL] = []
        let report = Cleaner(paths: paths).trash([movie]) { moved.append($0) }
        #expect(moved == [movie])
        #expect(report.trashedCount == 1)
        #expect(report.notes.count == 1)
    }

    @Test func trashValidatesEachItem() throws {
        let box = try Sandbox()
        let inside = try box.file(box.home.appendingPathComponent("Downloads/a.dmg"))
        let outside = try box.file(box.outside.appendingPathComponent("b.dmg"))
        var moved: [URL] = []
        let report = Cleaner(paths: box.paths).trash([inside, outside, box.home.appendingPathComponent("Documents")]) {
            moved.append($0)
        }
        #expect(moved == [inside])
        #expect(report.trashedCount == 1)
        #expect(report.failures.count == 2)
    }
}

@Suite struct AppUninstallerTests {
    func makeApp(_ box: Sandbox, root: URL, name: String, bundleID: String) throws -> URL {
        let app = root.appendingPathComponent("\(name).app")
        let plist: [String: Any] = ["CFBundleIdentifier": bundleID, "CFBundleName": name, "CFBundleShortVersionString": "1.0"]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        try data.write(to: app.appendingPathComponent("Contents/Info.plist"))
        return app
    }

    @Test func listsAppsExceptAppleAndExcluded() throws {
        let box = try Sandbox()
        let apps = box.root.appendingPathComponent("Applications")
        _ = try makeApp(box, root: apps, name: "Slack", bundleID: "com.tinyspeck.slackmacgap")
        _ = try makeApp(box, root: apps, name: "Safari", bundleID: "com.apple.Safari")
        _ = try makeApp(box, root: apps, name: "Free Mac Storage", bundleID: "dev.freemacstorage.FreeMacStorage")
        try box.file(apps.appendingPathComponent("readme.txt"))

        let found = AppUninstaller.installedApps(in: [apps], excludedBundleIDs: ["dev.freemacstorage.FreeMacStorage"])
        #expect(found.map(\.name) == ["Slack"])
        #expect(found.first?.version == "1.0")
    }

    @Test func findsLeftoversByBundleIDAndName() throws {
        let box = try Sandbox()
        let lib = box.home.appendingPathComponent("Library")
        let apps = box.root.appendingPathComponent("Applications")
        let url = try makeApp(box, root: apps, name: "Slack", bundleID: "com.tinyspeck.slackmacgap")
        let app = try #require(AppUninstaller.app(at: url))
        try box.file(lib.appendingPathComponent("Caches/com.tinyspeck.slackmacgap/x"))
        try box.file(lib.appendingPathComponent("Preferences/com.tinyspeck.slackmacgap.plist"))
        try box.file(lib.appendingPathComponent("Application Support/Slack/x"))
        try box.file(lib.appendingPathComponent("Group Containers/ABCDE12345.com.tinyspeck.slackmacgap/x"))
        try box.file(lib.appendingPathComponent("Caches/com.other.app/x"))

        let leftovers = AppUninstaller.leftovers(for: app, home: box.home)
        let names = Dictionary(uniqueKeysWithValues: leftovers.map { ($0.url.lastPathComponent, $0.matchedByName) })
        #expect(names == [
            "com.tinyspeck.slackmacgap": false,
            "com.tinyspeck.slackmacgap.plist": false,
            "Slack": true,
            "ABCDE12345.com.tinyspeck.slackmacgap": false,
        ])
    }

    @Test func uninstallOnlyAcceptsBundlesDirectlyInApplicationRoots() throws {
        let box = try Sandbox()
        let apps = box.root.appendingPathComponent("Applications")
        let paths = SystemPaths(home: box.home, darwinUserTemp: nil, applicationRoots: [apps])
        let appURL = try makeApp(box, root: apps, name: "Slack", bundleID: "com.tinyspeck.slackmacgap")
        let nested = try makeApp(box, root: apps.appendingPathComponent("Sub"), name: "Nested", bundleID: "x.nested")
        let cache = try box.file(box.home.appendingPathComponent("Library/Caches/com.tinyspeck.slackmacgap/x"))
            .deletingLastPathComponent()
        let app = try #require(AppUninstaller.app(at: appURL))
        let leftover = AppLeftover(url: cache, kind: "캐시", matchedByName: false)

        var moved: [String] = []
        let report = Cleaner(paths: paths).uninstall(app: app, leftovers: [leftover]) { moved.append($0.lastPathComponent) }
        #expect(moved == ["Slack.app", "com.tinyspeck.slackmacgap"])
        #expect(report.trashedCount == 2)

        let guard_ = SafetyGuard(paths: paths)
        #expect(throws: SafetyError.self) { try guard_.validateApplicationBundle(nested) }
        #expect(throws: SafetyError.self) { try guard_.validateApplicationBundle(apps) }
        #expect(throws: SafetyError.self) { try guard_.validateApplicationBundle(cache) }
    }
}

@Suite struct ToolCleanupTests {
    @Test func parsesDockerSizes() {
        #expect(ToolCleanup.parseDockerSize("1.53GB") == 1_530_000_000)
        #expect(ToolCleanup.parseDockerSize("512kB") == 512_000)
        #expect(ToolCleanup.parseDockerSize("0B") == 0)
        #expect(ToolCleanup.parseDockerSize("12.5MB") == 12_500_000)
        #expect(ToolCleanup.parseDockerSize("abc") == nil)
    }

    @Test func sumsDockerReclaimable() {
        let output = """
        {"Active":"2","Reclaimable":"1.5GB (71%)","Size":"2.1GB","TotalCount":"5","Type":"Images"}
        {"Active":"0","Reclaimable":"20MB (100%)","Size":"20MB","TotalCount":"3","Type":"Containers"}
        {"Active":"1","Reclaimable":"0B (0%)","Size":"300MB","TotalCount":"1","Type":"Local Volumes"}
        """
        #expect(ToolCleanup.parseDockerReclaimable(output) == 1_520_000_000)
    }

    @Test func extractsUnavailableSimulatorDataPaths() {
        let json = """
        {"devices": {
          "com.apple.CoreSimulator.SimRuntime.iOS-16-0": [
            {"udid": "A", "isAvailable": false, "dataPath": "/sim/A/data", "name": "iPhone 14"},
            {"udid": "B", "isAvailable": true, "dataPath": "/sim/B/data", "name": "iPhone 14 Pro"}
          ],
          "com.apple.CoreSimulator.SimRuntime.iOS-15-0": [
            {"udid": "C", "isAvailable": false, "dataPath": "/sim/C/data", "name": "iPhone 13"}
          ]
        }}
        """
        #expect(Set(ToolCleanup.parseUnavailableSimulatorDataPaths(json)) == ["/sim/A/data", "/sim/C/data"])
        #expect(ToolCleanup.parseUnavailableSimulatorDataPaths("not json").isEmpty)
    }

    @Test func commandRunnerCapturesOutputAndStatus() {
        let ok = CommandRunner.run("/bin/echo", ["hello"])
        #expect(ok.succeeded && ok.output == "hello\n")
        let failed = CommandRunner.run("/bin/ls", ["/definitely/not/here"])
        #expect(!failed.succeeded && !failed.output.isEmpty)
        #expect(!CommandRunner.run("/no/such/binary", []).succeeded)
    }
}

@Suite struct UpdateCheckerTests {
    @Test func comparesVersions() throws {
        let v = { (text: String) throws -> AppVersion in try #require(AppVersion(text)) }
        #expect(try v("v0.6.0") < v("0.7.0"))
        #expect(try v("0.10.0") > v("0.9.9"))
        #expect(try v("1.0") == v("1.0.0"))
        #expect(try !(v("0.6.0") < v("v0.6.0")))
        #expect(AppVersion("v1.x") == nil)
        #expect(AppVersion("") == nil)
    }

    @Test func parsesGitHubLatestRelease() throws {
        let json = #"{"tag_name": "v0.7.0", "html_url": "https://github.com/99mini/free-mac-storage/releases/tag/v0.7.0", "draft": false}"#
        let release = try UpdateChecker.parseLatestRelease(Data(json.utf8))
        #expect(release.version.description == "0.7.0")
        #expect(release.tag == "v0.7.0")
        #expect(release.pageURL.absoluteString.hasSuffix("/v0.7.0"))
    }
}

@Suite struct LowSpaceMonitorTests {
    let gb: Int64 = 1_000_000_000

    @Test func notifiesOnceUntilRecovered() {
        var monitor = LowSpaceMonitor(recoveryMargin: 2 * gb)
        let threshold = 20 * gb
        // 남은 공간(GB) → 알림 여부
        func step(_ available: Int64) -> Bool {
            monitor.update(available: available * gb, threshold: threshold)
        }
        let notified = [30, 19, 18, 21, 19, 23, 19].map { step(Int64($0)) }
        // 19에서 처음 알리고, 기준 근처에서 오르내리는 동안(18, 21, 19)은 조용하다가,
        // 기준 + 여유분(22) 위로 회복(23)한 뒤 다시 내려가면(19) 알린다.
        #expect(notified == [false, true, false, false, false, false, true])
        #expect(monitor.isLow)
    }
}

@Suite struct SystemStatsTests {
    @Test func cpuLoadSumsToOne() throws {
        var sampler = CPUSampler()
        let sampled = sampler.sample()
        let load = try #require(sampled)
        #expect(abs(load.user + load.system + load.idle - 1) < 0.001)
        #expect((0...1).contains(load.usage))
    }

    @Test func networkRatesAppearOnSecondSample() throws {
        var sampler = NetworkSampler()
        // 네트워크가 없는 환경(CI 등)에서는 nil이 정상이다.
        guard let first = sampler.sample(now: 100) else { return }
        #expect(first.uploadPerSecond == nil)
        let sampled = sampler.sample(now: 101)
        let second = try #require(sampled)
        #expect((second.downloadPerSecond ?? -1) >= 0)
        #expect((second.uploadPerSecond ?? -1) >= 0)
    }

    @Test func batteryValuesAreInRangeWhenPresent() {
        // 데스크톱 Mac에는 배터리가 없다.
        guard let battery = BatteryInfo.read() else { return }
        #expect((0...1).contains(battery.level))
        if let health = battery.health { #expect((0...1).contains(health)) }
        if let temperature = battery.temperatureCelsius { #expect((0...80).contains(temperature)) }
    }
}
