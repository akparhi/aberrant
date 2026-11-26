import Foundation

/// Resolves each project's icon once and keeps the decoded-source bytes in memory under a byte cap.
/// Derived data: the cache is rebuilt from disk by `invalidate(_:)` followed by `icon(for:root:override:)`.
public actor ProjectIconStore {
    public enum Icon: Equatable, Sendable {
        case image(Data)
        case initialTile
    }

    public static let defaultByteLimit = 2 * 1024 * 1024

    private let byteLimit: Int
    private var icons: [ProjectID: Icon] = [:]
    private var order: [ProjectID] = []  // oldest first; eviction order
    private var cachedBytes = 0

    public init(byteLimit: Int = ProjectIconStore.defaultByteLimit) {
        self.byteLimit = byteLimit
    }

    public var totalBytes: Int { cachedBytes }

    /// The cached icon, resolving from disk only on the first call for `project`.
    public func icon(for project: ProjectID, root: URL, override: URL? = nil) -> Icon {
        if let cached = icons[project] { return cached }
        let icon = Self.load(root: root, override: override, limit: byteLimit)
        store(icon, for: project)
        return icon
    }

    public func invalidate(_ project: ProjectID) {
        guard let old = icons.removeValue(forKey: project) else { return }
        cachedBytes -= Self.size(of: old)
        order.removeAll { $0 == project }
    }

    private func store(_ icon: Icon, for project: ProjectID) {
        icons[project] = icon
        order.append(project)
        cachedBytes += Self.size(of: icon)
        while cachedBytes > byteLimit, let oldest = order.first, oldest != project {
            invalidate(oldest)
        }
    }

    private static func size(of icon: Icon) -> Int {
        if case .image(let data) = icon { return data.count }
        return 0
    }

    private static func load(root: URL, override: URL?, limit: Int) -> Icon {
        let file: URL
        if let override, override.isFileURL {
            file = override
        } else if case .file(let resolved) = FaviconResolver.resolve(
            projectRoot: root, declaredIconPath: declaredIcon(in: root)
        ) {
            file = resolved
        } else {
            return .initialTile
        }
        // The user chose an override, so it may live outside the project; it is still a plain file read.
        guard let size = try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int, size <= limit,
              let data = try? Data(contentsOf: file), !data.isEmpty else {
            return .initialTile
        }
        return .image(data)
    }

    /// The first icon a source file links that exists. The resolver still confines it to `root`.
    private static func declaredIcon(in root: URL) -> String? {
        for name in FaviconLinkParser.sourceFiles {
            guard let handle = try? FileHandle(forReadingFrom: root.appending(path: name)) else { continue }
            defer { try? handle.close() }
            // A cut at the scan limit can split a UTF-8 character; Latin-1 still reads the ASCII tags.
            guard let data = try? handle.read(upToCount: FaviconLinkParser.scanByteLimit),
                  let source = String(bytes: data, encoding: .utf8) ?? String(bytes: data, encoding: .isoLatin1)
            else { continue }
            let declared = FaviconLinkParser.candidatePaths(in: source).first {
                FileManager.default.fileExists(atPath: root.appending(path: $0).path)
            }
            if let declared { return declared }
        }
        return nil
    }
}
