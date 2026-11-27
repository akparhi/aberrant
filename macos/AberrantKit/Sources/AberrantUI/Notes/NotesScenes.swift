import SwiftUI

extension GalleryScene {
    static let notesScenes: [GalleryScene] = [
        notesScene("notes", state: .saved),
        notesScene("notes-unsaved", state: .unsaved),
        notesScene("notes-conflict", state: .conflict),
    ]

    private static func notesScene(_ name: String, state: NotesView.SaveState) -> GalleryScene {
        GalleryScene(name, size: CGSize(width: 320, height: 365)) { _ in
            NotesView(content: .constant("""
                # Aberrant panel

                Code on top, work below. The divider is draggable.

                ## Next

                - Persist the divider position per window
                - Ask Claude to wire the PR chip into the row

                ## Checklist

                - [x] Draw the PR list
                - [ ] Draw the Notes area
                Run `gh pr checks` before merge
                """), saveState: state)
        }
    }
}
