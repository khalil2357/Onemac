import Foundation

public struct ProjectFileNode: Identifiable, Equatable, Sendable {
    public var id: String { url.path }
    public let name: String
    public let url: URL
    public let relativePath: String
    public let isDirectory: Bool
    public let sizeBytes: Int64

    public init(name: String, url: URL, relativePath: String, isDirectory: Bool, sizeBytes: Int64) {
        self.name = name
        self.url = url
        self.relativePath = relativePath
        self.isDirectory = isDirectory
        self.sizeBytes = sizeBytes
    }
}

public enum ProjectFilesService {
    private static let ignoredFolders: Set<String> = [
        "node_modules", "vendor", ".git", ".next", ".nuxt", "dist", "build", ".build"
    ]

    public static func validateFileInsideProject(
        _ fileURL: URL,
        projectRoot: URL,
        baseProjectsRoot: URL = ProjectManagerService.defaultProjectsRoot
    ) throws -> URL {
        let validProj = try ProjectManagerService.validatePathInsideProjects(projectRoot, baseRoot: baseProjectsRoot)
        return try ProjectManagerService.validatePathInsideProjects(fileURL, baseRoot: validProj)
    }

    public static func listDirectory(
        _ dirURL: URL,
        projectRoot: URL,
        baseProjectsRoot: URL = ProjectManagerService.defaultProjectsRoot,
        showIgnored: Bool = false
    ) throws -> [ProjectFileNode] {
        let validDir = try validateFileInsideProject(dirURL, projectRoot: projectRoot, baseProjectsRoot: baseProjectsRoot)
        let validRoot = try ProjectManagerService.validatePathInsideProjects(projectRoot, baseRoot: baseProjectsRoot)

        let fm = FileManager.default
        let items = try fm.contentsOfDirectory(
            at: validDir,
            includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey],
            options: []
        )

        var nodes: [ProjectFileNode] = []
        for url in items {
            let name = url.lastPathComponent
            if name == ".DS_Store" { continue }
            if !showIgnored && ignoredFolders.contains(name) { continue }

            let vals = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
            let isDir = vals?.isDirectory ?? false
            let size = Int64(vals?.fileSize ?? 0)
            let rel: String
            let rootPath = validRoot.path
            let itemPath = url.resolvingSymlinksInPath().standardizedFileURL.path
            if itemPath.hasPrefix(rootPath + "/") {
                rel = String(itemPath.dropFirst(rootPath.count + 1))
            } else {
                rel = name
            }
            nodes.append(ProjectFileNode(name: name, url: url, relativePath: rel, isDirectory: isDir, sizeBytes: size))
        }

        return nodes.sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory {
                return lhs.isDirectory && !rhs.isDirectory
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    public static func readTextFile(
        _ fileURL: URL,
        projectRoot: URL,
        baseProjectsRoot: URL = ProjectManagerService.defaultProjectsRoot
    ) throws -> String {
        let validURL = try validateFileInsideProject(fileURL, projectRoot: projectRoot, baseProjectsRoot: baseProjectsRoot)
        let attrs = try FileManager.default.attributesOfItem(atPath: validURL.path)
        let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        guard size <= 1_500_000 else {
            throw ProjectError.commandFailed("File '\(validURL.lastPathComponent)' is larger than 1.5 MB and cannot be edited inline.")
        }
        let data = try Data(contentsOf: validURL)
        if data.contains(0) {
            throw ProjectError.commandFailed("'\(validURL.lastPathComponent)' is a binary file and cannot be edited as text.")
        }
        guard let text = String(data: data, encoding: .utf8) else {
            throw ProjectError.commandFailed("Could not decode '\(validURL.lastPathComponent)' as UTF-8.")
        }
        return text
    }

    public static func writeTextFile(
        _ content: String,
        to fileURL: URL,
        projectRoot: URL,
        baseProjectsRoot: URL = ProjectManagerService.defaultProjectsRoot
    ) throws {
        let validURL = try validateFileInsideProject(fileURL, projectRoot: projectRoot, baseProjectsRoot: baseProjectsRoot)
        try content.write(to: validURL, atomically: true, encoding: .utf8)
    }

    public static func createNewFile(
        named rawName: String,
        inDirectory dirURL: URL,
        projectRoot: URL,
        baseProjectsRoot: URL = ProjectManagerService.defaultProjectsRoot
    ) throws -> URL {
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("/"), !trimmed.contains("\\"), trimmed != "..", trimmed != "." else {
            throw ProjectError.invalidProjectName(rawName)
        }
        let validDir = try validateFileInsideProject(dirURL, projectRoot: projectRoot, baseProjectsRoot: baseProjectsRoot)
        let dest = validDir.appendingPathComponent(trimmed)
        let verifiedDest = try validateFileInsideProject(dest, projectRoot: projectRoot, baseProjectsRoot: baseProjectsRoot)
        guard !FileManager.default.fileExists(atPath: verifiedDest.path) else {
            throw ProjectError.commandFailed("File '\(trimmed)' already exists.")
        }
        try "".write(to: verifiedDest, atomically: true, encoding: .utf8)
        return verifiedDest
    }

    /// Recursively indexes files within `projectRoot` for VS Code-style quick file search inside Files & Editor.
    public static func listProjectTreeFiles(
        projectRoot: URL,
        baseProjectsRoot: URL = ProjectManagerService.defaultProjectsRoot,
        showIgnored: Bool = false,
        searchQuery: String = "",
        limit: Int = 250
    ) throws -> [ProjectFileNode] {
        let validRoot = try ProjectManagerService.validatePathInsideProjects(projectRoot, baseRoot: baseProjectsRoot)
        let fm = FileManager.default
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        guard let enumerator = fm.enumerator(
            at: validRoot,
            includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey, .isSymbolicLinkKey],
            options: [],
            errorHandler: { _, _ in true }
        ) else {
            return []
        }

        var collected: [ProjectFileNode] = []
        let rootPath = validRoot.path

        while let obj = enumerator.nextObject() as? URL {
            let name = obj.lastPathComponent
            if name == ".DS_Store" { continue }
            let vals = try? obj.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .isSymbolicLinkKey])
            if vals?.isSymbolicLink == true {
                enumerator.skipDescendants()
                continue
            }
            let isDir = vals?.isDirectory ?? false
            if isDir && !showIgnored && ignoredFolders.contains(name) {
                enumerator.skipDescendants()
                continue
            }

            let resolvedItem = obj.resolvingSymlinksInPath().standardizedFileURL
            guard resolvedItem.path.hasPrefix(rootPath + "/") || resolvedItem.path == rootPath else {
                if isDir { enumerator.skipDescendants() }
                continue
            }

            let rel = resolvedItem.path.hasPrefix(rootPath + "/")
                ? String(resolvedItem.path.dropFirst(rootPath.count + 1))
                : name

            if !isDir {
                if !query.isEmpty && !rel.lowercased().contains(query) && !name.lowercased().contains(query) {
                    continue
                }
                let size = Int64(vals?.fileSize ?? 0)
                collected.append(ProjectFileNode(
                    name: name,
                    url: obj,
                    relativePath: rel,
                    isDirectory: false,
                    sizeBytes: size
                ))
                if collected.count >= limit { break }
            } else if !query.isEmpty && rel.lowercased().contains(query) {
                collected.append(ProjectFileNode(
                    name: name,
                    url: obj,
                    relativePath: rel,
                    isDirectory: true,
                    sizeBytes: 0
                ))
                if collected.count >= limit { break }
            }
        }

        return collected.sorted {
            if $0.isDirectory != $1.isDirectory { return $0.isDirectory && !$1.isDirectory }
            return $0.relativePath.localizedCaseInsensitiveCompare($1.relativePath) == .orderedAscending
        }
    }
}
