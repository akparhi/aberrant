import SwiftUI

public struct AddProjectPopover: View {
    private let onCancel: () -> Void

    public init(onAdd _: @escaping (URL) -> Void, onCancel: @escaping () -> Void) {
        self.onCancel = onCancel
    }

    public var body: some View {
        VStack(alignment: .leading) {
            Text("Add Project").font(.headline)
            Text("Project folder")
            Button("Cancel", action: onCancel)
        }
    }
}
