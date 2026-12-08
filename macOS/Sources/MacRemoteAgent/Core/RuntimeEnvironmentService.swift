import Foundation

public struct ToolchainToolStatus: Identifiable, Sendable {
    public var id: String { name }
    public let name: String
    public let executablePath: String?
    public let versionText: String?

    public var isInstalled: Bool { executablePath != nil }

    public init(name: String, executablePath: String?, versionText: String?) {
        self.name = name
        self.executablePath = executablePath
        self.versionText = versionText
    }
}

public struct DetectedToolchain: Sendable {
    public let tools: [String: ToolchainToolStatus]

    public func status(for key: String) -> ToolchainToolStatus {
        tools[key] ?? ToolchainToolStatus(name: key, executablePath: nil, versionText: nil)
    }

    public init(tools: [String: ToolchainToolStatus]) {
        self.tools = tools
    }
}

public enum RuntimeEnvironmentService {
    public static func enrichedSearchPaths() -> [String] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        var paths: [String] = [
            "/opt/homebrew/bin",
            "/opt/homebrew/sbin",
            "/usr/local/bin",
            "/usr/local/sbin",
            "\(home)/.composer/vendor/bin",
            "\(home)/.config/composer/vendor/bin",
            "\(home)/Library/Application Support/Herd/bin",
            "/Applications/Visual Studio Code.app/Contents/Resources/app/bin",
            "/opt/homebrew/opt/mysql/bin",
            "/opt/homebrew/opt/mysql-client/bin",
            "/opt/homebrew/opt/mariadb/bin",
            "/opt/homebrew/opt/postgresql@18/bin",
            "/opt/homebrew/opt/postgresql@17/bin",
            "/opt/homebrew/opt/postgresql@16/bin",
            "/opt/homebrew/opt/postgresql@15/bin",
            "/opt/homebrew/opt/postgresql/bin",
            "/opt/homebrew/opt/php/bin",
            "/opt/homebrew/opt/node/bin",
            "/Applications/Postgres.app/Contents/Versions/latest/bin",
            "/Applications/XAMPP/xamppfiles/bin",
            "/usr/bin",
            "/bin",
            "/usr/sbin",
            "/sbin"
        ]

        // Include newest NVM node binaries if installed
        let nvmRoot = "\(home)/.nvm/versions/node"
        if let versions = try? fm.contentsOfDirectory(atPath: nvmRoot) {
            for ver in versions.sorted().reversed() {
                paths.append("\(nvmRoot)/\(ver)/bin")
            }
        }

        if let existing = ProcessInfo.processInfo.environment["PATH"] {
            for item in existing.split(separator: ":").map(String.init) where !item.isEmpty {
                paths.append(item)
            }
        }

        let pathsExtra: [String] = [
            "/Applications/Gemini.app/Contents/Helpers"
        ]
        var mergedPaths = paths
        for p in pathsExtra { mergedPaths.append(p) }
        var seen = Set<String>()
        return mergedPaths.filter { path in
            guard seen.insert(path).inserted else { return false }
            return fm.fileExists(atPath: path)
        }
    }

    public static func enrichedEnvironment(extra: [String: String] = [:]) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = enrichedSearchPaths().joined(separator: ":")
        if env["HOME"] == nil {
            env["HOME"] = FileManager.default.homeDirectoryForCurrentUser.path
        }
        if env["LANG"] == nil {
            env["LANG"] = "en_US.UTF-8"
        }
        for (k, v) in extra {
            env[k] = v
        }
        return env
    }

    public static func resolveExecutable(_ name: String, extraCandidates: [String] = []) -> String? {
        let fm = FileManager.default
        if name.hasPrefix("/") && fm.isExecutableFile(atPath: name) {
            return name
        }
        for explicit in extraCandidates where fm.isExecutableFile(atPath: explicit) {
            return explicit
        }
        for dir in enrichedSearchPaths() {
            let full = (dir as NSString).appendingPathComponent(name)
            if fm.isExecutableFile(atPath: full) {
                return full
            }
        }
        return nil
    }

    public static func runCommand(
        executablePath: String,
        arguments: [String],
        currentDirectory: URL? = nil,
        extraEnvironment: [String: String] = [:],
        timeoutSeconds: TimeInterval? = nil
    ) -> (exitCode: Int32, stdout: String, stderr: String) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executablePath)
        proc.arguments = arguments
        if let currentDirectory {
            proc.currentDirectoryURL = currentDirectory
        }
        proc.environment = enrichedEnvironment(extra: extraEnvironment)

        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        // Drain pipes concurrently on background queues to prevent 64KB pipe buffer deadlock
        final class PipeBuffer: @unchecked Sendable {
            let lock = NSLock()
            var data = Data()
        }
        let outBuffer = PipeBuffer()
        let errBuffer = PipeBuffer()

        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global(qos: .utility).async {
            let d = outPipe.fileHandleForReading.readDataToEndOfFile()
            outBuffer.lock.withLock { outBuffer.data = d }
            group.leave()
        }
        group.enter()
        DispatchQueue.global(qos: .utility).async {
            let d = errPipe.fileHandleForReading.readDataToEndOfFile()
            errBuffer.lock.withLock { errBuffer.data = d }
            group.leave()
        }

        do {
            try proc.run()
        } catch {
            return (-1, "", error.localizedDescription)
        }

        var timedOut = false
        if let timeoutSeconds {
            let deadline = Date().addingTimeInterval(timeoutSeconds)
            while proc.isRunning && Date() < deadline {
                Thread.sleep(forTimeInterval: 0.05)
            }
            if proc.isRunning {
                timedOut = true
                proc.terminate()
                Thread.sleep(forTimeInterval: 0.2)
                if proc.isRunning {
                    kill(proc.processIdentifier, SIGKILL)
                }
            }
        } else {
            proc.waitUntilExit()
        }

        _ = group.wait(timeout: .now() + 2.0)

        let stdout = outBuffer.lock.withLock { String(data: outBuffer.data, encoding: .utf8) ?? "" }
        var stderr = errBuffer.lock.withLock { String(data: errBuffer.data, encoding: .utf8) ?? "" }
        if timedOut {
            stderr = (stderr.isEmpty ? "" : stderr + "\n") + "Command timed out."
        }
        return (proc.terminationStatus, stdout, stderr)
    }

    public static func runShellCommand(
        _ command: String,
        currentDirectory: URL? = nil,
        extraEnvironment: [String: String] = [:],
        timeoutSeconds: TimeInterval? = 60
    ) -> (exitCode: Int32, stdout: String, stderr: String) {
        runCommand(
            executablePath: "/bin/zsh",
            arguments: ["-c", command],
            currentDirectory: currentDirectory,
            extraEnvironment: extraEnvironment,
            timeoutSeconds: timeoutSeconds
        )
    }

    public static func detectToolchain() -> DetectedToolchain {
        let specs: [(key: String, bin: String, versionArgs: [String])] = [
            ("node", "node", ["-v"]),
            ("npm", "npm", ["-v"]),
            ("npx", "npx", ["-v"]),
            ("php", "php", ["-v"]),
            ("composer", "composer", ["--version"]),
            ("laravel", "laravel", ["--version"]),
            ("python3", "python3", ["--version"]),
            ("git", "git", ["--version"]),
            ("brew", "brew", ["--version"]),
            ("mysql", "mysql", ["--version"]),
            ("mariadb", "mariadb", ["--version"]),
            ("psql", "psql", ["--version"]),
            ("code", "code", ["--version"]),
            ("agy", "agy", ["--version"])
        ]

        var result: [String: ToolchainToolStatus] = [:]
        for spec in specs {
            if let path = resolveExecutable(spec.bin) {
                let res = runCommand(executablePath: path, arguments: spec.versionArgs, timeoutSeconds: 4)
                let raw = (res.stdout.isEmpty ? res.stderr : res.stdout)
                    .split(whereSeparator: \.isNewline)
                    .first
                    .map(String.init)
                result[spec.key] = ToolchainToolStatus(
                    name: spec.key,
                    executablePath: path,
                    versionText: raw
                )
            } else {
                // VS Code / Gemini .app fallbacks
                if spec.key == "code" && FileManager.default.fileExists(atPath: "/Applications/Visual Studio Code.app") {
                    result[spec.key] = ToolchainToolStatus(
                        name: "code",
                        executablePath: "/Applications/Visual Studio Code.app",
                        versionText: "Visual Studio Code.app"
                    )
                } else {
                    result[spec.key] = ToolchainToolStatus(name: spec.key, executablePath: nil, versionText: nil)
                }
            }
        }
        if FileManager.default.fileExists(atPath: "/Applications/Gemini.app") {
            let agyVer = result["agy"]?.versionText ?? "Gemini.app"
            result["gemini"] = ToolchainToolStatus(
                name: "gemini",
                executablePath: "/Applications/Gemini.app",
                versionText: agyVer
            )
        }
        return DetectedToolchain(tools: result)
    }
}
