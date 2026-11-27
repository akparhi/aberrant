import Foundation
import ProbeSupport

@main struct EmptyProbe {
    @MainActor static func main() {
        Probe("Empty", hasFindMenu: false) { _, _, _, _, _ in
            throw CocoaError(.featureUnsupported)
        }.run()
    }
}
