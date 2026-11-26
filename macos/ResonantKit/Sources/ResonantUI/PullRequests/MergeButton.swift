import ResonantCore
import SwiftUI

/// The split "Squash and merge" button. Merging asks twice: the first press swaps the row for an inline confirm.
/// `leading` sits before the split button while it rests and hides while the confirm shows.
public struct MergeButton<Leading: View>: View {
    private static var height: CGFloat { 28 }
    private static var menuLift: CGFloat { 19 }

    @Environment(\.chromeTheme) private var chrome
    @State private var phase: MergePhase
    private let settings: PullRequestMergeSettings
    private let onConfirm: (PullRequestMergeMethod) -> Void
    private let leading: Leading

    public init(
        settings: PullRequestMergeSettings,
        onConfirm: @escaping (PullRequestMergeMethod) -> Void,
        @ViewBuilder leading: () -> Leading
    ) {
        self.init(settings: settings, phase: .ready(.squash), onConfirm: onConfirm, leading: leading)
    }

    init(
        settings: PullRequestMergeSettings,
        phase: MergePhase,
        onConfirm: @escaping (PullRequestMergeMethod) -> Void,
        @ViewBuilder leading: () -> Leading
    ) {
        self.settings = settings
        self.onConfirm = onConfirm
        self.leading = leading()
        _phase = State(initialValue: phase)
    }

    public var body: some View {
        controls.onDisappear {
            phase = .ready(.squash)
        }
    }

    @ViewBuilder private var controls: some View {
        switch phase {
        case .ready(let method), .choosing(let method):
            HStack(spacing: 0) {
                leading
                splitButton(method)
            }
            .overlay(alignment: .bottomTrailing) {
                if phase == .choosing(method) {
                    MergeMethodMenu(settings: settings, selected: method) { choice in
                        phase = .ready(choice)
                    }
                    .fixedSize()
                    .offset(y: -(Self.height + Self.menuLift))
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

    private func splitButton(_ method: PullRequestMergeMethod) -> some View {
        let allowed = settings.allows(method)
        let ink = chrome.background.swiftUIColor
        return HStack(spacing: 0) {
            Button {
                phase = .confirming(method)
            } label: {
                HStack(spacing: 6) {
                    MergeGlyph()
                    Text(method.title)
                        .font(.system(size: 12, weight: .semibold))
                }
                .padding(.leading, 12)
                .padding(.trailing, 10)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!allowed)
            .opacity(allowed ? 1 : 0.5)
            .help(allowed ? method.title : method.disabledReason)
            .accessibilityHint(allowed ? "" : method.disabledReason)
            Rectangle()
                .fill(ink.opacity(0.35))
                .frame(width: 1, height: 16)
            Button {
                phase = phase == .choosing(method) ? .ready(method) : .choosing(method)
            } label: {
                Image(systemName: "arrowtriangle.down.fill")
                    .font(.system(size: 7))
                    .frame(width: 26)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Choose merge method")
        }
        .foregroundStyle(ink)
        .frame(height: Self.height)
        .background(chrome.accent.swiftUIColor, in: .rect(cornerRadius: 6))
        .fixedSize()
    }
}

enum MergePhase: Equatable {
    case ready(PullRequestMergeMethod)
    case choosing(PullRequestMergeMethod)
    case confirming(PullRequestMergeMethod)
}

public extension MergeButton where Leading == EmptyView {
    init(
        settings: PullRequestMergeSettings,
        onConfirm: @escaping (PullRequestMergeMethod) -> Void
    ) {
        self.init(settings: settings, onConfirm: onConfirm) { EmptyView() }
    }
}

struct MergeGlyph: View {
    var body: some View {
        IconLoader.image(named: "PullRequest/git-merge")?
            .resizable()
            .frame(width: 13, height: 13)
            .accessibilityHidden(true)
    }
}

struct MergeMethodMenu: View {
    @Environment(\.chromeTheme) private var chrome
    let settings: PullRequestMergeSettings
    let selected: PullRequestMergeMethod
    let onSelect: (PullRequestMergeMethod) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach([PullRequestMergeMethod.squash, .merge], id: \.self) { method in
                item(method)
            }
        }
        .padding(4)
        .frame(width: 200)
        .background(chrome.raised.swiftUIColor, in: .rect(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(chrome.border.swiftUIColor))
    }

    private func item(_ method: PullRequestMergeMethod) -> some View {
        let allowed = settings.allows(method)
        let isSelected = selected == method
        return Button {
            onSelect(method)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "checkmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(chrome.accent.swiftUIColor)
                    .frame(width: 12, height: 12)
                    .opacity(isSelected ? 1 : 0)
                    .accessibilityHidden(true)
                Text(method.title)
                    .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle((isSelected ? chrome.foreground : chrome.prViewerSecondary).swiftUIColor)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
            .background(isSelected ? chrome.selection.swiftUIColor : .clear, in: .rect(cornerRadius: 5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!allowed)
        .opacity(allowed ? 1 : 0.5)
        .help(allowed ? method.title : method.disabledReason)
        .accessibilityHint(allowed ? "" : method.disabledReason)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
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
