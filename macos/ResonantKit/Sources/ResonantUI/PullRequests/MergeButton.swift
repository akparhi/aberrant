import ResonantCore
import SwiftUI

public struct MergeButton: View {
    private enum Phase: Equatable {
        case ready(PullRequestMergeMethod)
        case confirming(PullRequestMergeMethod)
    }

    @Environment(\.chromeTheme) private var chrome
    @State private var phase: Phase = .ready(.squash)
    @State private var showsMethods = false
    private let settings: PullRequestMergeSettings
    private let onConfirm: (PullRequestMergeMethod) -> Void

    public init(
        settings: PullRequestMergeSettings,
        onConfirm: @escaping (PullRequestMergeMethod) -> Void
    ) {
        self.settings = settings
        self.onConfirm = onConfirm
    }

    public var body: some View {
        controls.onDisappear {
            showsMethods = false
            phase = .ready(.squash)
        }
    }

    @ViewBuilder private var controls: some View {
        switch phase {
        case .ready(let method):
            HStack(spacing: 2) {
                MergeMethodButton(method: method, settings: settings, prominent: true) {
                    phase = .confirming(method)
                }
                Button {
                    showsMethods.toggle()
                } label: {
                    Image(systemName: "chevron.down")
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("Choose merge method")
                .popover(isPresented: $showsMethods, arrowEdge: .top) {
                    MergeMethodMenu(settings: settings, selected: method) { choice in
                        phase = .ready(choice)
                        showsMethods = false
                    }
                    .environment(\.chromeTheme, chrome)
                }
            }
        case .confirming(let method):
            InlineConfirm(title: method.confirmationTitle) {
                guard phase == .confirming(method) else { return }
                phase = .ready(method)
                guard settings.allows(method) else { return }
                onConfirm(method)
            } onCancel: {
                phase = .ready(method)
            }
        }
    }
}

struct MergeMethodMenu: View {
    let settings: PullRequestMergeSettings
    let selected: PullRequestMergeMethod
    let onSelect: (PullRequestMergeMethod) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach([PullRequestMergeMethod.squash, .merge], id: \.self) { method in
                MergeMethodButton(method: method, settings: settings, selected: selected == method) {
                    onSelect(method)
                }
            }
        }
        .padding(8)
    }
}

private struct MergeMethodButton: View {
    @Environment(\.chromeTheme) private var chrome
    let method: PullRequestMergeMethod
    let settings: PullRequestMergeSettings
    var prominent = false
    var selected = false
    let action: () -> Void

    var body: some View {
        let allowed = settings.allows(method)
        HStack {
            if prominent {
                button.buttonStyle(.borderedProminent)
                    .tint(chrome.accent.swiftUIColor)
            } else {
                button.buttonStyle(.plain)
            }
        }
        .help(allowed ? method.title : method.disabledReason)
        .accessibilityHint(allowed ? "" : method.disabledReason)
    }

    private var button: some View {
        Button(action: action) {
            if prominent {
                Text(method.title)
            } else {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark").opacity(selected ? 1 : 0)
                        .accessibilityHidden(true)
                    Text(method.title)
                    Spacer(minLength: 0)
                }
                .padding(4)
                .contentShape(Rectangle())
            }
        }
        .disabled(!settings.allows(method))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

extension PullRequestMergeMethod {
    fileprivate var title: String {
        switch self {
        case .squash: "Squash and merge"
        case .merge: "Create merge commit"
        }
    }

    var confirmationTitle: String {
        switch self {
        case .squash: "Confirm squash?"
        case .merge: "Confirm merge?"
        }
    }

    fileprivate var disabledReason: String {
        switch self {
        case .squash: "This repository does not allow squash merges."
        case .merge: "This repository does not allow merge commits."
        }
    }
}

private extension PullRequestMergeSettings {
    func allows(_ method: PullRequestMergeMethod) -> Bool {
        switch method {
        case .squash: squashMergeAllowed
        case .merge: mergeCommitAllowed
        }
    }
}
