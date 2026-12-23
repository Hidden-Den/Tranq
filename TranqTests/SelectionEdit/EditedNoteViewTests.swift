import Testing
import SwiftUI
import AppKit
@testable import Tranq

/// Открытая заметка, в которой стоит курсор, показывает текст после правки голосом.
@MainActor
struct EditedNoteViewTests {
    private func textView(in view: NSView) -> NSTextView? {
        (view as? NSTextView) ?? view.subviews.lazy.compactMap { textView(in: $0) }.first
    }

    private func screen(_ item: TranscriptionItem) -> AnyView {
        AnyView(HistoryNoteView(item: item, onDelete: {}).id(HistoryNoteView.identity(of: item)))
    }

    @Test func voiceEditReachesFocusedEditor() async throws {
        let note = TranscriptionItem(date: "24.12.2026, 10:00", text: "в кубернетис", duration: "—", spokenText: "ну в кубернетис")
        let host = NSHostingView(rootView: screen(note))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        let editor = try #require(textView(in: host))
        #expect(editor.string == "в кубернетис")
        editor.delegate?.textDidBeginEditing?(Notification(name: NSText.didBeginEditingNotification, object: editor))
        host.rootView = screen(note.withEdit("в Kubernetes", command: "исправь"))
        for _ in 0..<100 where textView(in: host)?.string != "в Kubernetes" {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(textView(in: host)?.string == "в Kubernetes")
    }
}
