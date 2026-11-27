import AberrantCore
import SwiftUI
import UniformTypeIdentifiers

public struct AddProjectPopover: View {
    private let projects: [Project]
    private let openProjects: Set<ProjectID>
    private let icons: [ProjectID: Image]
    private let onAdd: (URL) -> Void
    private let onCancel: () -> Void
    private let projectsFile: URL?
    private let onEditProjectsFile: (URL) -> Void
    @Environment(\.chromeTheme) private var chrome
    @FocusState private var searchFocused: Bool
    @State private var query = ""
    @State private var highlighted: ProjectID?
    @State private var choosingFolder = false

    public init(onAdd: @escaping (URL) -> Void, onCancel: @escaping () -> Void) {
        self.init(projects: [], openProjects: [], onAdd: onAdd, onCancel: onCancel)
    }

    public init(
        projects: [Project], openProjects: Set<ProjectID>, icons: [ProjectID: Image] = [:],
        projectsFile: URL? = nil, onEditProjectsFile: @escaping (URL) -> Void = { _ in },
        onAdd: @escaping (URL) -> Void, onCancel: @escaping () -> Void
    ) {
        self.init(projects: projects, openProjects: openProjects, icons: icons, highlighted: nil,
                  projectsFile: projectsFile, onEditProjectsFile: onEditProjectsFile,
                  onAdd: onAdd, onCancel: onCancel)
    }

    init(
        projects: [Project], openProjects: Set<ProjectID>, icons: [ProjectID: Image] = [:], highlighted: ProjectID?,
        projectsFile: URL? = nil, onEditProjectsFile: @escaping (URL) -> Void = { _ in },
        onAdd: @escaping (URL) -> Void, onCancel: @escaping () -> Void
    ) {
        self.projects = projects
        self.openProjects = openProjects
        self.icons = icons
        self._highlighted = State(initialValue: highlighted)
        self.onAdd = onAdd
        self.onCancel = onCancel
        self.projectsFile = projectsFile
        self.onEditProjectsFile = onEditProjectsFile
    }

    public var body: some View {
        let faint = chrome.faintForeground.swiftUIColor
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                ChromeGlyph(.magnifyingGlass)
                    .foregroundStyle(faint)
                    .frame(width: 14, height: 14)
                TextField("", text: $query)
                    .textFieldStyle(.plain)
                    .tint(chrome.accent.swiftUIColor)
                    // AppKit draws a TextField prompt in system grey whatever colour it is given.
                    .overlay(alignment: .leading) {
                        if query.isEmpty {
                            Text("Open project…").foregroundStyle(faint).allowsHitTesting(false)
                        }
                    }
                    .textStyle(.input)
                    .accessibilityLabel("Search projects")
                    .focused($searchFocused)
                    .onSubmit {
                        let pick = matches.first { $0.id == highlighted } ?? matches.first
                        if let pick { onAdd(pick.cwd) }
                    }
                Button { choosingFolder = true } label: {
                    // yagni: SF Symbol stands in for Phosphor's folder-simple-plus until that asset is bundled.
                    Image(systemName: "folder.badge.plus")
                        .font(.system(size: 15))
                        .foregroundStyle(chrome.mutedForeground.swiftUIColor)
                        .frame(width: 26, height: 26)
                        .background(chrome.hover.swiftUIColor, in: .rect(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .help("Add project folder")
                .accessibilityLabel("Add project folder")
            }
            .padding(.leading, 14)
            .padding(.trailing, 8)
            .frame(height: 42)
            if !projects.isEmpty {
                hairline
                projectList
                footer
            }
        }
        .frame(width: 354)
        .foregroundStyle(chrome.foreground.swiftUIColor)
        .background(chrome.raised.swiftUIColor)
        .clipShape(.rect(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(chrome.border.swiftUIColor) }
        .shadow(color: .black.opacity(0.6), radius: 20, y: 16)
        .shadow(color: .black.opacity(0.4), radius: 3, y: 2)
        // Requested in onAppear the focus is lost: the field's AppKit view does not exist yet.
        .onAppear { DispatchQueue.main.async { searchFocused = true } }
        .onExitCommand(perform: onCancel)
        .fileImporter(isPresented: $choosingFolder, allowedContentTypes: [.folder]) { result in
            if case let .success(folder) = result { onAdd(folder) }
        }
    }

    private var projectList: some View {
        let faint = chrome.faintForeground.swiftUIColor
        return VStack(alignment: .leading, spacing: 1) {
            Text("Configured projects")
                .textStyle(.secondary)
                .foregroundStyle(faint)
                .frame(height: 17)
                .padding(EdgeInsets(top: 6, leading: 8, bottom: 4, trailing: 8))
            if matches.isEmpty {
                Text("No matching projects")
                    .textStyle(.input)
                    .foregroundStyle(faint)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
            } else {
                ScrollView {
                    VStack(spacing: 1) {
                        ForEach(matches, id: \.cwd, content: projectRow)
                    }
                }
                .scrollIndicators(.never)
                .frame(height: CGFloat(min(matches.count, 5)) * 45 - 1)
            }
        }
        .padding(6)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            ChromeGlyph(.sliders)
                .frame(width: 13, height: 13)
                .foregroundStyle(chrome.faintForeground.swiftUIColor)
            if let projectsFile {
                Button { onEditProjectsFile(projectsFile) } label: {
                    Text("Edit \((projectsFile.path as NSString).abbreviatingWithTildeInPath)")
                        .underline()
                        .textStyle(.secondary)
                        .foregroundStyle(chrome.accent.swiftUIColor)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
        .background(chrome.surface.swiftUIColor)
        .overlay(alignment: .top) { hairline }
    }

    private var hairline: some View {
        Rectangle().fill(chrome.border.swiftUIColor).frame(height: 1)
    }

    private var matches: [Project] {
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !search.isEmpty else { return projects }
        let found = projects.filter {
            $0.name.localizedStandardContains(search) || $0.cwd.path.localizedStandardContains(search)
        }
        return typedFolder(search).map { [$0] + found } ?? found
    }

    /// A folder typed as a path, offered first when it exists and is not already in the list.
    private func typedFolder(_ search: String) -> Project? {
        guard search.hasPrefix("/") || search.hasPrefix("~") else { return nil }
        let folder = URL(fileURLWithPath: (search as NSString).expandingTildeInPath).standardizedFileURL
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue,
              !projects.contains(where: { $0.cwd.standardizedFileURL == folder }) else { return nil }
        return ProjectList.candidate(at: folder, taken: Set(projects.map(\.id)))
    }

    private func projectRow(_ project: Project) -> some View {
        let isHighlighted = highlighted == project.id
        return Button {
            onAdd(project.cwd)
        } label: {
            HStack(spacing: 10) {
                ProjectIconView(project: project, image: icons[project.id])
                    .frame(height: 32, alignment: .top)
                VStack(alignment: .leading, spacing: 2) {
                    Text(project.name)
                        .textStyle(.projectName)
                        .foregroundStyle((isHighlighted ? chrome.strongForeground : chrome.foreground).swiftUIColor)
                        .frame(height: 19)
                    Text((project.cwd.path as NSString).abbreviatingWithTildeInPath)
                        .textStyle(.secondary)
                        .foregroundStyle(chrome.faintForeground.swiftUIColor)
                        .truncationMode(.middle)
                        .frame(height: 17)
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                if openProjects.contains(project.id) {
                    Text("open")
                        .textStyle(.detail)
                        .foregroundStyle(chrome.faintForeground.swiftUIColor)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 44)
            .background {
                if isHighlighted { RoundedRectangle(cornerRadius: 7).fill(chrome.selection.swiftUIColor) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside { highlighted = project.id } else if isHighlighted { highlighted = nil }
        }
        .help(project.cwd.path)
    }
}

/// The add-project button's bounds. The popover hangs from its bottom-right corner, wherever the sidebar puts it.
struct AddProjectAnchor: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }

    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = value ?? nextValue()
    }
}

extension View {
    /// Marks the add-project button: the popover's anchor, filled while the popover is open.
    func addProjectAnchor(open: Bool, cornerRadius: CGFloat) -> some View {
        modifier(AddProjectButtonState(open: open, cornerRadius: cornerRadius))
    }
}

private struct AddProjectButtonState: ViewModifier {
    let open: Bool
    let cornerRadius: CGFloat
    @Environment(\.chromeTheme) private var chrome

    func body(content: Content) -> some View {
        content
            .background {
                if open { RoundedRectangle(cornerRadius: cornerRadius).fill(chrome.selection.swiftUIColor) }
            }
            .anchorPreference(key: AddProjectAnchor.self, value: .bounds) { $0 }
    }
}
