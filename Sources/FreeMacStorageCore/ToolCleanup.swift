import Foundation

// MARK: - 명령 실행

public struct CommandResult: Sendable {
    public let status: Int32
    /// 표준 출력과 표준 오류를 합친 출력
    public let output: String

    public var succeeded: Bool { status == 0 }
}

public enum CommandRunner {
    /// GUI 앱은 셸의 PATH를 물려받지 않으므로 흔한 도구 위치를 넣어 준다.
    static let searchPath = [
        "/usr/local/bin", "/opt/homebrew/bin", "/Applications/Docker.app/Contents/Resources/bin",
        "/usr/bin", "/bin", "/usr/sbin", "/sbin",
    ].joined(separator: ":")

    /// 셸을 거치지 않고 실행 파일을 직접 실행한다. 끝날 때까지 기다린다.
    public static func run(_ executable: String, _ arguments: [String]) -> CommandResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = searchPath
        process.environment = environment
        // 표준 출력과 오류를 한 파이프로 받아야 버퍼가 차서 멈추는 일이 없다.
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return CommandResult(status: -1, output: error.localizedDescription)
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return CommandResult(status: process.terminationStatus, output: String(decoding: data, as: UTF8.self))
    }
}

// MARK: - 도구 정리 항목

public enum ToolMeasurement: Sendable, Equatable {
    /// 정리하면 확보될 것으로 보이는 크기
    case size(Int64)
    /// 도구가 없거나 지금 쓸 수 없음 (사유)
    case unavailable(String)
}

public struct ToolCleanup: Identifiable, Sendable {
    public enum Kind: String, Sendable {
        case docker
        case simulators
    }

    public let kind: Kind
    public let title: String
    public let summary: String
    public let note: String?
    public var id: String { kind.rawValue }

    /// 확인 창에 보여줄 명령
    public var commandDescription: String {
        switch kind {
        case .docker: "docker system prune -f"
        case .simulators: "xcrun simctl delete unavailable"
        }
    }

    public static let all: [ToolCleanup] = [
        ToolCleanup(
            kind: .docker,
            title: "Docker 사용하지 않는 데이터",
            summary: "멈춘 컨테이너, 이름 없는 이미지, 쓰지 않는 네트워크, 빌드 캐시를 Docker 명령으로 정리합니다. 사용 중인 이미지와 볼륨은 지우지 않습니다.",
            note: "Docker Desktop이 실행 중이어야 합니다. Docker 디스크 이미지가 실제로 줄어드는 데 시간이 걸릴 수 있습니다."
        ),
        ToolCleanup(
            kind: .simulators,
            title: "사용할 수 없는 iOS 시뮬레이터",
            summary: "설치된 Xcode가 더 이상 지원하지 않는 시뮬레이터 기기를 Xcode 명령으로 지웁니다.",
            note: nil
        ),
    ]

    // MARK: 실행 파일 찾기

    static let dockerCandidates = [
        "/usr/local/bin/docker", "/opt/homebrew/bin/docker",
        "/Applications/Docker.app/Contents/Resources/bin/docker",
    ]

    static func dockerPath() -> String? {
        dockerCandidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// xcrun은 Xcode가 없으면 설치 안내 창을 띄우므로, Xcode 안의 simctl을 직접 찾는다.
    static func simctlPath() -> String? {
        let selected = CommandRunner.run("/usr/bin/xcode-select", ["-p"])
        var developerDirs = ["/Applications/Xcode.app/Contents/Developer"]
        if selected.succeeded {
            developerDirs.insert(selected.output.trimmingCharacters(in: .whitespacesAndNewlines), at: 0)
        }
        return developerDirs
            .map { "\($0)/usr/bin/simctl" }
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    // MARK: 측정과 실행

    /// 아무것도 지우지 않고 정리 가능한 크기를 잰다.
    public func measure() -> ToolMeasurement {
        switch kind {
        case .docker:
            guard let docker = Self.dockerPath() else { return .unavailable("Docker가 설치되어 있지 않습니다.") }
            let result = CommandRunner.run(docker, ["system", "df", "--format", "{{json .}}"])
            guard result.succeeded else { return .unavailable("Docker Desktop이 실행 중이 아닙니다.") }
            return .size(Self.parseDockerReclaimable(result.output))
        case .simulators:
            guard let simctl = Self.simctlPath() else { return .unavailable("Xcode가 설치되어 있지 않습니다.") }
            let result = CommandRunner.run(simctl, ["list", "devices", "unavailable", "-j"])
            guard result.succeeded else { return .unavailable("시뮬레이터 목록을 읽지 못했습니다.") }
            let total = Self.parseUnavailableSimulatorDataPaths(result.output)
                .reduce(Int64(0)) { $0 + DirectorySizer.allocatedSize(of: URL(fileURLWithPath: $1)) }
            return .size(total)
        }
    }

    public func run() -> CommandResult {
        switch kind {
        case .docker:
            guard let docker = Self.dockerPath() else {
                return CommandResult(status: -1, output: "Docker가 설치되어 있지 않습니다.")
            }
            return CommandRunner.run(docker, ["system", "prune", "-f"])
        case .simulators:
            guard let simctl = Self.simctlPath() else {
                return CommandResult(status: -1, output: "Xcode가 설치되어 있지 않습니다.")
            }
            return CommandRunner.run(simctl, ["delete", "unavailable"])
        }
    }

    // MARK: 출력 해석

    /// `docker system df --format '{{json .}}'` 의 각 줄 "Reclaimable" 값을 더한다.
    /// 예: {"Type":"Images","Reclaimable":"1.53GB (71%)", ...}
    public static func parseDockerReclaimable(_ output: String) -> Int64 {
        output.split(whereSeparator: \.isNewline).reduce(Int64(0)) { total, line in
            guard let data = line.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let reclaimable = object["Reclaimable"] as? String
            else { return total }
            let sizeText = reclaimable.split(separator: " ").first.map(String.init) ?? reclaimable
            return total + (parseDockerSize(sizeText) ?? 0)
        }
    }

    /// Docker 크기 표기("1.53GB", "512kB", "0B")를 바이트로 바꾼다 (10진 단위).
    public static func parseDockerSize(_ text: String) -> Int64? {
        let units: [(String, Double)] = [
            ("TB", 1e12), ("GB", 1e9), ("MB", 1e6), ("kB", 1e3), ("KB", 1e3), ("B", 1),
        ]
        for (unit, multiplier) in units where text.hasSuffix(unit) {
            guard let value = Double(text.dropLast(unit.count)) else { return nil }
            return Int64(value * multiplier)
        }
        return nil
    }

    /// `simctl list devices unavailable -j` 에서 사용할 수 없는 기기의 데이터 폴더 경로를 꺼낸다.
    public static func parseUnavailableSimulatorDataPaths(_ output: String) -> [String] {
        guard let data = output.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let devices = object["devices"] as? [String: [[String: Any]]]
        else { return [] }
        return devices.values.flatMap { $0 }.compactMap { device in
            guard (device["isAvailable"] as? Bool) == false else { return nil }
            return device["dataPath"] as? String
        }
    }
}
