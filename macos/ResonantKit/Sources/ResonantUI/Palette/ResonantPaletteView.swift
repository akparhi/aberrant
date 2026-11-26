import ResonantCore
import SwiftUI

public struct ResonantPaletteView: View {
    private let config: ResonantConfig
    private let onCommand: (ResonantCommand) -> Void

    public init(config: ResonantConfig, onCommand: @escaping (ResonantCommand) -> Void) {
        self.config = config
        self.onCommand = onCommand
    }

    public var body: some View {
        VStack(alignment: .leading) {
            Text("Command Palette").font(.headline)
            ScrollView {
                VStack(alignment: .leading) {
                    ForEach(ResonantCommand.all(in: config), id: \.self) { command in
                        Button(command.id) { onCommand(command) }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}
