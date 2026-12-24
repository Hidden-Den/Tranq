import SwiftUI
import AppKit

/// Какой из текстов заметки показан. У диктовки с 24.12.2026 их всегда три: распознанный, обработанный и итог.
/// Набор у новых не зависит от того, совпали ли они: иначе непонятно, почему у одной заметки три текста, а у другой один.
enum NoteText: Hashable {
    case result, processed, spoken

    static func available(for item: TranscriptionItem) -> [NoteText] {
        if item.keepsThreeTexts { return [.result, .processed, .spoken] }
        var texts: [NoteText] = [.result]
        if item.sourceText != nil { texts.append(.processed) }
        // У правки распознанный текст показывается всегда: по нему видно, где ошиблось распознавание
        if item.isDictation && item.sourceText != nil || item.showsSpokenToggle { texts.append(.spoken) }
        return texts
    }

    func title(for item: TranscriptionItem) -> LocalizedStringKey {
        switch self {
        case .result: return "Итог"
        case .processed: return item.isDictation ? "Обработано" : "Исходный"
        case .spoken: return "Сказано"
        }
    }

    func text(of item: TranscriptionItem) -> String {
        switch self {
        case .result: return item.text
        case .processed: return item.sourceText ?? item.text
        case .spoken: return item.spokenText ?? ""
        }
    }
}

/// Экран выбранной заметки: одна строка управления, текст с правкой по клику и строка плеера.
///
/// Создаётся заново для каждой заметки и после её правки голосом через `.id(HistoryNoteView.identity(of:))`,
/// поэтому черновик правки живёт в собственном состоянии, а запись правки ведёт `HistoryStore`.
/// Без пересоздания редактор с курсором показывал бы текст до правки голосом.
struct HistoryNoteView: View {
    static func identity(of item: TranscriptionItem) -> String { item.id.uuidString + (item.command ?? "") }

    let item: TranscriptionItem
    let onDelete: () -> Void

    @ObservedObject private var playback = PlaybackController.shared
    @State private var draft: String
    @State private var shown = NoteText.result

    init(item: TranscriptionItem, onDelete: @escaping () -> Void) {
        self.item = item
        self.onDelete = onDelete
        _draft = State(initialValue: item.text)
    }

    private var visibleText: String {
        shown == .result ? draft : shown.text(of: item)
    }

    var body: some View {
        // Запись лежит прямо на подложке: вторая карточка внутри неё дала бы двойную рамку
        VStack(alignment: .leading, spacing: 12) {
            header
            details
            textArea
            if playback.hasAudio(for: item.id) {
                playerRow
            }
        }
        .onAppear { playback.prepare(for: item.id) }
        .onDisappear { saveNow() }
        .onChange(of: shown) { _ in saveNow() }
    }

    // MARK: - Строка управления

    private var header: some View {
        let meta = [HistoryDate.time(of: item.date), item.duration == "—" ? "" : item.duration]
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
        return HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(HistoryDate.title(item.date))
                    .font(.ui(.headline, weight: .semibold))
                    .foregroundColor(.uiInk)
                    .accessibilityAddTraits(.isHeader)
                if !meta.isEmpty {
                    Text(meta)
                        .font(.ui(.footnote))
                        .foregroundColor(.uiMute)
                }
            }
            .lineLimit(1)
            Spacer(minLength: 8)
            // В узком окне подпись кнопки уступает место дате
            ViewThatFits(in: .horizontal) {
                CopyFeedbackButton(textToCopy: visibleText)
                CopyFeedbackButton(textToCopy: visibleText, isIconOnly: true)
            }
            .layoutPriority(-1)
            UIDropdownMenu(items: [
                .action("Вставить ещё раз", icon: "arrow.uturn.forward") { pasteAgain() },
                .divider,
                .action("Удалить", icon: "trash") { onDelete() }
            ], minWidth: 200) {
                Image(systemName: "ellipsis")
                    .font(.ui(.body, weight: .semibold))
                    .foregroundColor(.uiInk)
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .fixedSize()
            .help(String(localized: "Ещё"))
            .accessibilityLabel(Text("Ещё"))
        }
    }

    /// Переключатель текстов и команда. В узкой колонке команда встаёт под ним.
    @ViewBuilder
    private var details: some View {
        if NoteText.available(for: item).count > 1 || item.command != nil {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { textPicker; commandLabel.fixedSize() }
                VStack(alignment: .leading, spacing: 8) { textPicker; commandLabel }
            }
        }
    }

    @ViewBuilder
    private var commandLabel: some View {
        if let command = item.command {
            Label(command, systemImage: "pencil")
                .font(.ui(.footnote))
                .foregroundColor(.uiMute)
                .lineLimit(2)
        }
    }

    @ViewBuilder
    private var textPicker: some View {
        let texts = NoteText.available(for: item)
        if texts.count > 1 {
            UISegmented(selection: $shown, expands: false, segments: texts.map {
                UISegment(text: Text($0.title(for: item)), value: $0)
            })
        }
    }

    // MARK: - Текст

    @ViewBuilder
    private var textArea: some View {
        if shown != .result {
            EditableTextView(text: .constant(visibleText), isEditable: false, autoFocus: false)
        } else {
            ZStack(alignment: .topLeading) {
                EditableTextView(text: $draft, autoFocus: false) { HistoryStore.shared.scheduleEdit(id: item.id, text: $0) }
                if draft.isEmpty {
                    Text("Начните вводить текст…")
                        .font(.ui(.callout))
                        .foregroundColor(.uiMidGray.opacity(0.55))
                        .padding(.top, 10)
                        .padding(.leading, 5)
                        .allowsHitTesting(false)
                }
            }
        }
    }

    // MARK: - Плеер

    private var playerRow: some View {
        let isCurrent = playback.playingItemId == item.id
        let duration = playback.durations[item.id] ?? 0
        let playhead = isCurrent ? playback.playheadTime : 0
        return HStack(spacing: 10) {
            Button(action: { playback.toggleSyncedPlayback(for: item.id) }) {
                Image(systemName: isCurrent && playback.isPlayerPlaying ? "pause.fill" : "play.fill")
                    .font(.ui(.caption, weight: .bold))
                    .foregroundColor(.uiInkSoft)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(isCurrent && playback.isPlayerPlaying ? String(localized: "Пауза") : String(localized: "Слушать"))
            UISeekSlider(value: Binding(
                get: { playhead },
                set: { playback.seekSynced(to: $0, for: item.id) }
            ), range: 0...max(duration, 0.01))
            Text(Self.formatTime(isCurrent ? playhead : duration))
                .font(.ui(.caption, weight: .medium, design: .monospaced))
                .foregroundColor(.uiMute)
                .monospacedDigit()
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 44)
        .dictionarySectionBox()
    }

    static func formatTime(_ seconds: Double) -> String {
        let total = Int(max(0, seconds).rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    // MARK: - Действия

    private func saveNow() {
        HistoryStore.shared.commitEdit(id: item.id)
    }

    private func pasteAgain() {
        saveNow()
        RepeatInsertion.paste(visibleText)
    }
}
