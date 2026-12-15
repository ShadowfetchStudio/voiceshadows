import Foundation

/// One target per editor. Never replace the whole reference during undo, since
/// the name and transcript can change independently while the editor is open.
@MainActor
final class TrimHistory {
    func apply(_ selection: VoiceReference.Selection, to id: UUID, store: WorkspaceStore, undo: UndoManager?) {
        guard var current = store.selectedReference, current.id == id, current.selection != selection,
              selection.start >= 0, selection.end <= current.duration, selection.start < selection.end else { return }
        let previous = current.selection
        undo?.registerUndo(withTarget: self) { [weak store, weak undo] target in
            guard let store else { return }
            target.apply(previous, to: id, store: store, undo: undo)
        }
        undo?.setActionName("Trim")
        current.trimStart = selection.start
        current.trimEnd = selection.end == current.duration ? 0 : selection.end
        store.selectedReference = current
    }
}
