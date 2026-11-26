import ResonantCore
import SwiftUI
import UniformTypeIdentifiers

public struct AddProjectPopover: View {
    private let projects: [Project]
    private let openProjects: Set<ProjectID>
    private let onAdd: (URL) -> Void
    private let onCancel: () -> Void
    @Environment(\.chromeTheme) private var chrome
    @FocusState private var searchFocused: Bool
    @State private var query = ""
    @State private var choosingFolder = false

    public init(onAdd: @escaping (URL) -> Void, onCancel: @escaping () -> Void) {
        self.init(projects: [], openProjects: [], onAdd: onAdd, onCancel: onCancel)
    }

    public init(
        projects: [Project], openProjects: Set<ProjectID>,
        onAdd: @escaping (URL) -> Void, onCancel: @escaping () -> Void
    ) {
        self.projects = projects
        self.openProjects = openProjects
        self.onAdd = onAdd
        self.onCancel = onCancel
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(chrome.mutedForeground.swiftUIColor)
                    .accessibilityHidden(true)
                TextField("Open project…", text: $query)
                    .textFieldStyle(.plain)
                    .accessibilityLabel("Search projects")
                    .focused($searchFocused)
                    .onSubmit {
                        if let project = matches.first { onAdd(project.cwd) }
                    }
            }
            .padding(12)
            Divider().overlay(chrome.border.swiftUIColor)
            Text("Configured projects")
                .font(.system(size: 11))
                .foregroundStyle(chrome.mutedForeground.swiftUIColor)
                .padding(.horizontal, 12)
                .padding(.top, 10)
                .padding(.bottom, 4)
            if matches.isEmpty {
                Text(projects.isEmpty ? "No configured projects" : "No matching projects")
                    .font(.system(size: 12))
                    .foregroundStyle(chrome.mutedForeground.swiftUIColor)
                    .padding(12)
            } else {
                ScrollView {
                    VStack(spacing: 1) {
                        ForEach(matches, id: \.id, content: projectRow)
                    }
                    .padding(.horizontal, 5)
                }
                .frame(height: CGFloat(min(matches.count, 5)) * 44)
            }
            if projects.isEmpty {
                Divider().overlay(chrome.border.swiftUIColor)
                Button("Choose Folder…") { choosingFolder = true }
                    .padding(12)
            }
        }
        .padding(.bottom, 6)
        .frame(width: 340)
        .foregroundStyle(chrome.foreground.swiftUIColor)
        .background(chrome.raised.swiftUIColor)
        .onAppear { searchFocused = true }
        .onExitCommand(perform: onCancel)
        .fileImporter(isPresented: $choosingFolder, allowedContentTypes: [.folder]) { result in
            if case let .success(folder) = result { onAdd(folder) }
        }
    }

    private var matches: [Project] {
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !search.isEmpty else { return projects }
        return projects.filter {
            $0.name.localizedStandardContains(search) || $0.cwd.path.localizedStandardContains(search)
        }
    }

    private func projectRow(_ project: Project) -> some View {
        let isOpen = openProjects.contains(project.id)
        return Button {
            onAdd(project.cwd)
        } label: {
            HStack(alignment: .top, spacing: 9) {
                ProjectIconView(project: project)
                VStack(alignment: .leading, spacing: 2) {
                    Text(project.name).font(.system(size: 13)).lineLimit(1)
                    Text((project.cwd.path as NSString).abbreviatingWithTildeInPath)
                        .font(.system(size: 11))
                        .foregroundStyle(chrome.mutedForeground.swiftUIColor)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 4)
                if isOpen {
                    Text("open")
                        .font(.system(size: 11))
                        .foregroundStyle(chrome.mutedForeground.swiftUIColor)
                }
            }
            .padding(.horizontal, 9)
            .frame(height: 43)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(project.cwd.path)
    }
}
