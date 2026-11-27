import Foundation

/// The project list in `aberrant.json`, as the add-project popover reads and extends it.
public enum ProjectList {
    private static let colors = ["purple", "green", "navy", "amber", "teal", "rose", "orange", "blue"]

    /// The project a folder becomes when added: named after the folder, in a colour fixed by that name. The name
    /// gains " 2", " 3" and so on while its slug is in `taken`.
    public static func candidate(at folder: URL, taken: Set<ProjectID> = []) -> Project {
        let cwd = folder.standardizedFileURL
        let base = cwd.lastPathComponent
        var name = base
        var suffix = 1
        while let slug = try? ConfigLoader.slug(name), taken.contains(ProjectID(rawValue: slug)) {
            suffix += 1
            name = "\(base) \(suffix)"
        }
        let id = ProjectID(rawValue: (try? ConfigLoader.slug(name)) ?? "project-\(suffix)")
        let hash = base.unicodeScalars.reduce(0) { $0 &+ Int($1.value) }
        return Project(id: id, name: name, cwd: cwd, color: .named(colors[hash % colors.count]))
    }

    /// The folders beside the configured projects that are not projects yet, sorted by name. Hidden folders and
    /// unreadable parents are skipped.
    public static func candidates(near projects: [Project], fileManager: FileManager = .default) -> [Project] {
        let configured = Set(projects.map(\.cwd.standardizedFileURL.path))
        var taken = Set(projects.map(\.id))
        var seen: Set<String> = []
        let parents = projects.map { $0.cwd.standardizedFileURL.deletingLastPathComponent() }
        let folders = parents.filter { seen.insert($0.path).inserted }.flatMap { parent in
            let children = (try? fileManager.contentsOfDirectory(
                at: parent, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles
            )) ?? []
            return children.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
        }
        return folders
            .filter { !configured.contains($0.standardizedFileURL.path) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            .map { folder in
                let project = candidate(at: folder, taken: taken)
                taken.insert(project.id)
                return project
            }
    }

    /// Appends `project` to `aberrant.json` in `directory`, creating the file if needed, and returns the id it loads
    /// under. A folder already listed returns that project's id and writes nothing, so a repeated add is harmless.
    @discardableResult
    public static func add(_ project: Project, to directory: URL) throws -> ProjectID {
        let listed = try ConfigLoader.projects(in: directory)
        let cwd = project.cwd.standardizedFileURL
        if let existing = listed.first(where: { $0.cwd.standardizedFileURL.path == cwd.path }) { return existing.id }
        let added = candidate(at: cwd, taken: Set(listed.map(\.id)))
        let name = listed.contains { $0.id == project.id } ? added.name : project.name
        let color: String = switch project.color {
        case .named(let name), .hex(let name): name
        }

        let file = directory.appendingPathComponent(ConfigLoader.projectsFileName)
        // yagni: rewriting drops JSON5 comments the user wrote; splice the text if people comment this file.
        var root: [String: Any] = [:]
        if let data = FileManager.default.contents(atPath: file.path) {
            root = try JSONSerialization.jsonObject(with: data, options: .json5Allowed) as? [String: Any] ?? [:]
        }
        var entries = root["projects"] as? [Any] ?? []
        entries.append(["name": name, "cwd": (cwd.path as NSString).abbreviatingWithTildeInPath, "color": color])
        root["projects"] = entries
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try JSONSerialization.data(
            withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        )
        try (data + Data("\n".utf8)).write(to: file, options: .atomic)
        return ProjectID(rawValue: try ConfigLoader.slug(name))
    }

    /// Deletes every entry whose cwd is `folder` from `aberrant.json` in `directory`. A missing file or entry writes nothing.
    public static func remove(_ folder: URL, from directory: URL) throws {
        let file = directory.appendingPathComponent(ConfigLoader.projectsFileName)
        guard let data = FileManager.default.contents(atPath: file.path),
              var root = try JSONSerialization.jsonObject(with: data, options: .json5Allowed) as? [String: Any],
              let entries = root["projects"] as? [Any] else { return }
        let target = folder.standardizedFileURL.path
        let kept = entries.filter { entry in
            guard let cwd = (entry as? [String: Any])?["cwd"] as? String else { return true }
            return URL(fileURLWithPath: (cwd as NSString).expandingTildeInPath).standardizedFileURL.path != target
        }
        guard kept.count != entries.count else { return }
        root["projects"] = kept
        let out = try JSONSerialization.data(
            withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        )
        try (out + Data("\n".utf8)).write(to: file, options: .atomic)
    }
}
