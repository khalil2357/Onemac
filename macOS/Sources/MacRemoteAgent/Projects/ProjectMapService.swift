import Foundation

public enum ProjectMapNodeKind: String, Sendable {
    case entryPoint
    case config
    case env
    case directory
    case source
}

public struct ProjectMapNode: Identifiable, Equatable, Sendable {
    public var id: String { url.path + "::" + roleLabel }
    public let title: String
    public let relativePath: String
    public let roleLabel: String
    public let kind: ProjectMapNodeKind
    public let isDirectory: Bool
    public let url: URL

    public init(
        title: String,
        relativePath: String,
        roleLabel: String,
        kind: ProjectMapNodeKind,
        isDirectory: Bool,
        url: URL
    ) {
        self.title = title
        self.relativePath = relativePath
        self.roleLabel = roleLabel
        self.kind = kind
        self.isDirectory = isDirectory
        self.url = url
    }
}

public struct ProjectMapModule: Identifiable, Equatable, Sendable {
    public var id: String { "\(roleLabel)::\(directoryURL.path)" }
    public let roleLabel: String
    public let frameworkName: String
    public let relativePath: String
    public let directoryURL: URL
    public let portText: String?
    public let runState: ProjectRunState
    public let devCommand: String
    public let keyFiles: [ProjectMapNode]
    public let subDirectories: [ProjectMapNode]
}

public struct ProjectMapSnapshot: Equatable, Sendable {
    public let projectId: String
    public let projectName: String
    public let rootURL: URL
    public let gitBranch: String?
    public let modules: [ProjectMapModule]
    public let rootFiles: [ProjectMapNode]
    public let rootDirectories: [ProjectMapNode]
    public let totalIndexedFiles: Int
}

public enum ProjectMapService {
    private static let ignoredDirs: Set<String> = [
        "node_modules", "vendor", ".git", ".next", ".nuxt", "dist", "build", ".build", "__pycache__", ".venv", "venv"
    ]

    private static let notableFileNames: [String: ProjectMapNodeKind] = [
        "package.json": .config,
        "tsconfig.json": .config,
        "vite.config.ts": .config,
        "vite.config.js": .config,
        "next.config.js": .config,
        "next.config.mjs": .config,
        "next.config.ts": .config,
        "composer.json": .config,
        "artisan": .entryPoint,
        "Package.swift": .config,
        "pom.xml": .config,
        "build.gradle": .config,
        "build.gradle.kts": .config,
        "requirements.txt": .config,
        "pyproject.toml": .config,
        "Dockerfile": .config,
        "docker-compose.yml": .config,
        "docker-compose.yaml": .config,
        ".env": .env,
        ".env.example": .env,
        ".env.local": .env,
        "server.js": .entryPoint,
        "server.ts": .entryPoint,
        "index.js": .entryPoint,
        "index.ts": .entryPoint,
        "main.ts": .entryPoint,
        "main.js": .entryPoint,
        "app.ts": .entryPoint,
        "app.js": .entryPoint,
        "main.py": .entryPoint,
        "app.py": .entryPoint,
        "index.php": .entryPoint,
        "README.md": .config
    ]

    public static func buildMap(
        for project: ManagedProject,
        baseProjectsRoot: URL = ProjectManagerService.defaultProjectsRoot
    ) -> ProjectMapSnapshot {
        let validRoot = (try? ProjectManagerService.validatePathInsideProjects(project.rootURL, baseRoot: baseProjectsRoot)) ?? project.rootURL
        let fm = FileManager.default

        var modules: [ProjectMapModule] = []
        if !project.components.isEmpty {
            for comp in project.components {
                let role = comp.role.displayName
                let scan = scanModuleDirectory(comp.directoryURL, projectRoot: validRoot, roleLabel: role)
                modules.append(ProjectMapModule(
                    roleLabel: role,
                    frameworkName: comp.framework.displayName,
                    relativePath: comp.relativePath,
                    directoryURL: comp.directoryURL,
                    portText: ":\(comp.detectedPort ?? comp.preferredPort)",
                    runState: comp.runState,
                    devCommand: comp.devCommand,
                    keyFiles: scan.files,
                    subDirectories: scan.dirs
                ))
            }
        }

        let rootScan = scanModuleDirectory(validRoot, projectRoot: validRoot, roleLabel: "Root")
        var totalFiles = rootScan.files.count
        for m in modules {
            totalFiles += m.keyFiles.count
        }
        if let tree = try? ProjectFilesService.listProjectTreeFiles(
            projectRoot: validRoot,
            baseProjectsRoot: baseProjectsRoot,
            limit: 400
        ) {
            totalFiles = tree.filter { !$0.isDirectory }.count
        }

        // Filter root directories that already appear as a top-level BE/FE module folder
        let modulePaths = Set(modules.map { $0.directoryURL.resolvingSymlinksInPath().standardizedFileURL.path })
        let filteredRootDirs = rootScan.dirs.filter { dirNode in
            !modulePaths.contains(dirNode.url.resolvingSymlinksInPath().standardizedFileURL.path)
        }

        _ = fm
        return ProjectMapSnapshot(
            projectId: project.id,
            projectName: project.name,
            rootURL: validRoot,
            gitBranch: project.gitBranch,
            modules: modules,
            rootFiles: rootScan.files,
            rootDirectories: filteredRootDirs,
            totalIndexedFiles: totalFiles
        )
    }

    private static func scanModuleDirectory(
        _ dirURL: URL,
        projectRoot: URL,
        roleLabel: String
    ) -> (files: [ProjectMapNode], dirs: [ProjectMapNode]) {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: dirURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: []
        ) else {
            return ([], [])
        }

        let rootPath = projectRoot.resolvingSymlinksInPath().standardizedFileURL.path
        var files: [ProjectMapNode] = []
        var dirs: [ProjectMapNode] = []

        for item in entries {
            let name = item.lastPathComponent
            if name == ".DS_Store" { continue }
            let isDir = (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if isDir && ignoredDirs.contains(name) { continue }
            if name.hasPrefix(".") && name != ".env" && name != ".env.example" && name != ".env.local" && name != ".github" {
                continue
            }

            let canonical = item.resolvingSymlinksInPath().standardizedFileURL.path
            let rel = canonical.hasPrefix(rootPath + "/")
                ? String(canonical.dropFirst(rootPath.count + 1))
                : name

            if isDir {
                dirs.append(ProjectMapNode(
                    title: name,
                    relativePath: rel,
                    roleLabel: roleLabel,
                    kind: .directory,
                    isDirectory: true,
                    url: item
                ))
                // Inspect 1 level inside key source folders (src, app, routes, pages, components, lib, prisma, Sources)
                if ["src", "app", "routes", "pages", "components", "lib", "prisma", "Sources", "database", "config"].contains(name) {
                    if let subItems = try? fm.contentsOfDirectory(at: item, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
                        for sub in subItems.prefix(6) {
                            let subIsDir = (try? sub.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                            if subIsDir { continue }
                            let subCanon = sub.resolvingSymlinksInPath().standardizedFileURL.path
                            let subRel = subCanon.hasPrefix(rootPath + "/")
                                ? String(subCanon.dropFirst(rootPath.count + 1))
                                : "\(rel)/\(sub.lastPathComponent)"
                            files.append(ProjectMapNode(
                                title: "\(name)/\(sub.lastPathComponent)",
                                relativePath: subRel,
                                roleLabel: roleLabel,
                                kind: notableFileNames[sub.lastPathComponent] ?? .source,
                                isDirectory: false,
                                url: sub
                            ))
                        }
                    }
                }
            } else {
                let kind = notableFileNames[name] ?? .source
                if notableFileNames[name] != nil || ["ts", "tsx", "js", "jsx", "swift", "php", "py", "json", "md", "sql", "yaml", "yml"].contains(item.pathExtension.lowercased()) {
                    files.append(ProjectMapNode(
                        title: name,
                        relativePath: rel,
                        roleLabel: roleLabel,
                        kind: kind,
                        isDirectory: false,
                        url: item
                    ))
                }
            }
        }

        let sortPriority: (ProjectMapNodeKind) -> Int = { kind in
            switch kind {
            case .entryPoint: return 0
            case .env: return 1
            case .config: return 2
            case .source: return 3
            case .directory: return 4
            }
        }

        let sortedFiles = files.sorted { lhs, rhs in
            let p1 = sortPriority(lhs.kind)
            let p2 = sortPriority(rhs.kind)
            if p1 != p2 { return p1 < p2 }
            return lhs.relativePath.localizedCaseInsensitiveCompare(rhs.relativePath) == .orderedAscending
        }

        let sortedDirs = dirs.sorted {
            $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
        }

        return (Array(sortedFiles.prefix(24)), Array(sortedDirs.prefix(16)))
    }
}
