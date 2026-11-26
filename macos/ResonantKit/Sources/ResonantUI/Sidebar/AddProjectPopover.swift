import ResonantCore
import SwiftUI
import UniformTypeIdentifiers

public struct AddProjectPopover: View {
    private let projects: [Project]
    private let openProjects: Set<ProjectID>
    private let icons: [ProjectID: Image]
    private let onAdd: (URL) -> Void
    private let onCancel: () -> Void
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
        onAdd: @escaping (URL) -> Void, onCancel: @escaping () -> Void
    ) {
        self.init(projects: projects, openProjects: openProjects, icons: icons, highlighted: nil,
                  onAdd: onAdd, onCancel: onCancel)
    }

    init(
        projects: [Project], openProjects: Set<ProjectID>, icons: [ProjectID: Image] = [:], highlighted: ProjectID?,
        onAdd: @escaping (URL) -> Void, onCancel: @escaping () -> Void
    ) {
        self.projects = projects
        self.openProjects = openProjects
        self.icons = icons
        self._highlighted = State(initialValue: highlighted)
        self.onAdd = onAdd
        self.onCancel = onCancel
    }

    public var body: some View {
        let faint = chrome.mutedForeground.swiftUIColor
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(faint)
                    .frame(width: 14, height: 14)
                    .accessibilityHidden(true)
                TextField("Open project…", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .tint(chrome.accent.swiftUIColor)
                    .accessibilityLabel("Search projects")
                    .focused($searchFocused)
                    .onSubmit {
                        let pick = matches.first { $0.id == highlighted } ?? matches.first
                        if let pick { onAdd(pick.cwd) }
                    }
            }
            .padding(.horizontal, 14)
            .frame(height: 42)
            .overlay(alignment: .bottom) { hairline }
            Text("Configured projects")
                .font(.system(size: 11.5))
                .foregroundStyle(faint)
                .padding(.horizontal, 14)
                .frame(height: 24)
                .padding(.top, 6)
                .padding(.bottom, 1)
            if matches.isEmpty {
                Text(projects.isEmpty ? "No configured projects" : "No matching projects")
                    .font(.system(size: 13))
                    .foregroundStyle(faint)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
            } else {
                ScrollView {
                    VStack(spacing: 1) {
                        ForEach(matches, id: \.id, content: projectRow)
                    }
                    .padding(.horizontal, 6)
                }
                .frame(height: CGFloat(min(matches.count, 5)) * 45 - 1)
                .padding(.bottom, 6)
            }
            if projects.isEmpty {
                Button("Choose Folder…") { choosingFolder = true }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 12)
            }
            HStack(spacing: 8) {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 11, weight: .bold))
                    .frame(width: 13, height: 13)
                    .accessibilityHidden(true)
                Text("Edit list in ~/.config/resonant/resonant.json")
                    .font(.system(size: 11.5))
            }
            .foregroundStyle(faint)
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
            .background(chrome.surface.swiftUIColor)
            .overlay(alignment: .top) { hairline }
        }
        .frame(width: 340)
        .foregroundStyle(chrome.foreground.swiftUIColor)
        .background(chrome.raised.swiftUIColor)
        .clipShape(.rect(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(chrome.border.swiftUIColor) }
        .shadow(color: .black.opacity(0.6), radius: 20, y: 16)
        .shadow(color: .black.opacity(0.4), radius: 3, y: 2)
        .onAppear { searchFocused = true }
        .onExitCommand(perform: onCancel)
        .fileImporter(isPresented: $choosingFolder, allowedContentTypes: [.folder]) { result in
            if case let .success(folder) = result { onAdd(folder) }
        }
    }

    private var hairline: some View {
        Rectangle().fill(chrome.border.swiftUIColor).frame(height: 1)
    }

    private var matches: [Project] {
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !search.isEmpty else { return projects }
        return projects.filter {
            $0.name.localizedStandardContains(search) || $0.cwd.path.localizedStandardContains(search)
        }
    }

    private func projectRow(_ project: Project) -> some View {
        let isHighlighted = highlighted == project.id
        return Button {
            onAdd(project.cwd)
        } label: {
            HStack(alignment: .top, spacing: 10) {
                ProjectIconView(project: project, image: icons[project.id])
                VStack(alignment: .leading, spacing: 2) {
                    Text(project.name)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(chrome.foreground.swiftUIColor)
                        .frame(height: 16)
                    Text((project.cwd.path as NSString).abbreviatingWithTildeInPath)
                        .font(.system(size: 11.5))
                        .foregroundStyle(chrome.mutedForeground.swiftUIColor)
                        .truncationMode(.middle)
                        .frame(height: 14)
                }
                .lineLimit(1)
                Spacer(minLength: 4)
                if openProjects.contains(project.id) {
                    Text("open")
                        .font(.system(size: 11))
                        .foregroundStyle(chrome.mutedForeground.swiftUIColor)
                        .frame(maxHeight: .infinity)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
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
