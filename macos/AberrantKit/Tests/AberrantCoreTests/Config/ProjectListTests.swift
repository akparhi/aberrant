import Foundation
import AberrantCore
import Testing

struct ProjectListTests {
    @Test func addedFolderLoadsAsTheProjectTheCandidateShowed() throws {
        try withHome { config, projects in
            let folder = projects.appendingPathComponent("live-trade")
            let candidate = ProjectList.candidate(at: folder)
            let id = try ProjectList.add(candidate, to: config)
            #expect(id == ProjectID(rawValue: "live-trade"))
            #expect(try ConfigLoader.load(from: config).projects == [candidate])
        }
    }

    @Test func addKeepsOtherKeysAndEarlierProjects() throws {
        try withHome(projects: "{projects: [{name: 'alpha', cwd: './alpha'},], note: 'kept'}") { config, projects in
            try ProjectList.add(ProjectList.candidate(at: projects.appendingPathComponent("beta")), to: config)
            #expect(try ConfigLoader.load(from: config).projects.map(\.name) == ["alpha", "beta"])
            let text = try String(contentsOf: config.appendingPathComponent(ConfigLoader.projectsFileName), encoding: .utf8)
            #expect(text.contains("\"note\" : \"kept\""))
        }
    }

    @Test func addingAListedFolderAgainWritesNothing() throws {
        try withHome { config, projects in
            let candidate = ProjectList.candidate(at: projects.appendingPathComponent("alpha"))
            try ProjectList.add(candidate, to: config)
            let file = config.appendingPathComponent(ConfigLoader.projectsFileName)
            let before = try Data(contentsOf: file)
            #expect(try ProjectList.add(candidate, to: config) == candidate.id)
            #expect(try Data(contentsOf: file) == before)
        }
    }

    @Test func sameFolderNameElsewhereGetsANumberedName() throws {
        try withHome { config, projects in
            try ProjectList.add(ProjectList.candidate(at: projects.appendingPathComponent("api")), to: config)
            let other = projects.appendingPathComponent("work/api")
            let id = try ProjectList.add(ProjectList.candidate(at: other), to: config)
            #expect(id == ProjectID(rawValue: "api-2"))
            #expect(try ConfigLoader.load(from: config).projects.map(\.name) == ["api", "api 2"])
        }
    }

    @Test func candidatesAreUnlistedFoldersBesideListedProjects() throws {
        try withHome { _, projects in
            for name in ["alpha", "beta", "Gamma", ".hidden"] {
                try FileManager.default.createDirectory(at: projects.appendingPathComponent(name),
                                                        withIntermediateDirectories: true)
            }
            try Data().write(to: projects.appendingPathComponent("notes.txt"))
            let alpha = ProjectList.candidate(at: projects.appendingPathComponent("alpha"))
            let candidates = ProjectList.candidates(near: [alpha])
            #expect(candidates.map(\.name) == ["beta", "Gamma"])
            #expect(candidates.map(\.cwd.lastPathComponent) == ["beta", "Gamma"])
        }
    }

    private func withHome(projects text: String? = nil, _ body: (URL, URL) throws -> Void) throws {
        let files = FileManager.default
        let home = try files.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                 appropriateFor: files.temporaryDirectory, create: true)
        defer { try? files.removeItem(at: home) }
        let config = home.appendingPathComponent("config")
        let projects = home.appendingPathComponent("projects")
        try files.createDirectory(at: config, withIntermediateDirectories: true)
        try files.createDirectory(at: projects, withIntermediateDirectories: true)
        if let text { try Data(text.utf8).write(to: config.appendingPathComponent(ConfigLoader.projectsFileName)) }
        try body(config, projects)
    }
}
