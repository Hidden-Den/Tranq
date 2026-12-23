import Testing
import SwiftUI
@testable import Tranq

/// Снимки окошка, рамки и настроек для сверки с макетом. Нужны переменные
/// `TEST_RUNNER_TRANQ_SNAPSHOTS=<папка>` и, для английского, `-testLanguage en`.
@MainActor
struct OverlaySnapshotTests {
    private static let folder = ProcessInfo.processInfo.environment["TRANQ_SNAPSHOTS"]

    @Test(.enabled(if: folder != nil)) func renderEverything() throws {
        let meter = RecordingMeter.shared
        meter.reset()
        for i in 0..<RecordingMeter.barCount {
            meter.push(averagePowerDb: Float(-38 + 34 * abs(sin(Double(i) * 1.7) * cos(Double(i) * 0.55))), elapsed: 7)
        }
        let notices = ["Шлюз недоступен", "Ошибка шлюза", "ИИ недоступен", "Ошибка ИИ", "ИИ не ответил", "ИИ не настроен"]
            .map { NSLocalizedString($0, comment: "") }
        let results: [OverlayResult] = [
            .insertion(.pasted, appName: "Telegram", notice: nil),
            .insertion(.pasted, appName: "Очень длинное название приложения", notice: nil),
            .insertion(.copied, appName: nil, notice: nil),
            .insertion(.secureInput(appName: ""), appName: nil, notice: nil),
            .insertion(.accessibilityDenied, appName: nil, notice: nil)
        ] + notices.map { .insertion(.pasted, appName: nil, notice: $0) } + [
            .insertion(.copied, appName: nil, notice: notices[0]),
            .cancelled(keptInHistory: false), .cancelled(keptInHistory: true),
            .notRecognized(keptInHistory: false), .notRecognized(keptInHistory: true), .unreadable, .microphoneDenied, .recordingFailed
        ]
        let contents = [
            OverlayContent(phase: .recording), OverlayContent(phase: .recording, rule: "Telegram"),
            OverlayContent(phase: .recording, rule: "mail.very-long-company.ru"),
            OverlayContent(phase: .recognizing), OverlayContent(phase: .cleaning), OverlayContent(phase: .cleaning, rule: "Telegram")
        ] + results.map { OverlayContent(phase: .result($0)) }

        for theme in [NSAppearance.Name.aqua, .darkAqua] {
            let name = theme == .aqua ? "light" : "dark"
            let grid = LazyVGrid(columns: Array(repeating: GridItem(.fixed(390)), count: 3), spacing: 22) {
                ForEach(contents.indices, id: \.self) { OverlayView(content: contents[$0]) }
            }
            try save(grid.padding(24).background(theme == .aqua ? Color(hex: "#D3D9DE") : Color(hex: "#23292F")), 1240, 660, theme, "overlay-\(name)")
            let frames = LazyVGrid(columns: Array(repeating: GridItem(.fixed(300)), count: 3), spacing: 8) {
                ForEach(HighlightColor.allCases) { color in
                    ZStack {
                        RoundedRectangle(cornerRadius: 10).fill(theme == .aqua ? .white : Color(hex: "#1B1B1E")).padding(WindowHighlightGeometry.glowOutset)
                        WindowHighlightView(color: color)
                        Text(color.title).font(.ui(.body)).foregroundColor(.uiInk)
                    }
                    .frame(width: 290, height: 190)
                }
            }
            try save(frames.padding(16).background(theme == .aqua ? Color(hex: "#D3D9DE") : Color(hex: "#23292F")), 960, 440, theme, "highlight-\(name)")
            let cards = VStack(spacing: 8) {
                HistoryCard(item: TranscriptionItem(date: "23.12.2026, 12:00", text: "", duration: "30 сек", isUnread: true), isSelected: false)
                HistoryCard(item: TranscriptionItem(date: "23.12.2026, 11:58", text: "Обычная заметка", duration: "4 сек"), isSelected: true)
            }
            try save(cards.padding(16).frame(width: 300).background(Color.uiSidebar), 300, 200, theme, "history-\(name)")
            let label = String(localized: "Выделение")
            let edits = [
                OverlayContent(phase: .recording, rule: label), OverlayContent(phase: .editing, rule: label),
                OverlayContent(phase: .result(.replaced), rule: label), OverlayContent(phase: .result(.editFailed)),
                OverlayContent(phase: .result(.commandNotRecognized))
            ] + [EditRefusal.nothingSelected, .secureInput, .noAccess, .tooLong, .notConfigured, .unreadable].map { OverlayContent(phase: .result(.editRefused($0))) }
            let backdrop = theme == .aqua ? Color(hex: "#D3D9DE") : Color(hex: "#23292F")
            let editGrid = LazyVGrid(columns: Array(repeating: GridItem(.fixed(390)), count: 3), spacing: 22) {
                ForEach(edits.indices, id: \.self) { OverlayView(content: edits[$0]) }
            }
            try save(editGrid.padding(24).background(backdrop), 1240, 340, theme, "edit-states-\(name)")
            let edited = TranscriptionItem(date: "23.12.2026, 23:56", text: "Подними под в Kubernetes и проверь ingress.", duration: "7 сек",
                                           spokenText: "ну подними под в кубернетис и это проверь ингресс", sourceText: "Подними под в кубернетис и проверь ингресс.",
                                           command: "исправь термины")
            try save(HistoryNoteView(item: edited, onDelete: {}).padding(20).background(Color.uiPanel), 720, 260, theme, "note-edited-\(name)")
            try save(EditCardSamples().padding(24).background(backdrop), 920, 620, theme, "edit-card-\(name)")
            try save(DictationSettingsSection().background(Color.uiPanel), 760, 820, theme, "settings-\(name)")
        }
    }

    /// Настоящая панель на настоящем экране: сверху и снизу. Пока она видна, её снимают снаружи по `panel-<место>.txt`.
    @Test(.enabled(if: folder != nil)) func showPanelOnScreen() async throws {
        let preferences = AppPreferences.shared
        let before = preferences.overlayPosition
        defer { preferences.overlayPosition = before }
        let folder = URL(fileURLWithPath: try #require(Self.folder))
        for position in OverlayPosition.allCases {
            preferences.overlayPosition = position
            let session = DictationOverlay.shared.begin()
            DictationOverlay.shared.finish(.insertion(.pasted, appName: "Telegram", notice: nil), for: session)
            // Повторный показ сразу после скрытия: запоздавшее скрытие не должно убрать окошко
            DictationOverlay.shared.close(for: session)
            let next = DictationOverlay.shared.begin()
            try await Task.sleep(for: .milliseconds(700))
            let panel = try #require(NSApp.windows.first { $0.frame.size == OverlayMetrics.panelSize && $0.isVisible })
            #expect(panel.alphaValue == 1)
            let top = try #require(NSScreen.screens.first).frame.maxY - panel.frame.maxY
            try "\(Int(panel.frame.minX)),\(Int(top)),\(Int(panel.frame.width)),\(Int(panel.frame.height))"
                .write(to: folder.appendingPathComponent("panel-\(position.rawValue).txt"), atomically: true, encoding: .utf8)
            try await Task.sleep(for: .seconds(2))
            DictationOverlay.shared.close(for: next)
            try await Task.sleep(for: .milliseconds(500))
            #expect(!panel.isVisible)
        }
    }

    private func save(_ view: some View, _ width: CGFloat, _ height: CGFloat, _ theme: NSAppearance.Name, _ name: String) throws {
        let host = NSHostingView(rootView: view.frame(width: width, height: height))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: width, height: height), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: theme)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let language = Bundle.main.preferredLocalizations.first ?? "?"
        let folder = URL(fileURLWithPath: try #require(Self.folder))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try #require(bitmap.representation(using: .png, properties: [:])).write(to: folder.appendingPathComponent("\(name)-\(language).png"))
    }
}

/// Окно с результатом: обычное, исходный текст, после неудачи и длинный текст.
private struct EditCardSamples: View {
    @MainActor static func card(_ old: String, _ new: String, original: Bool = false, failed: Bool = false) -> EditCardModel {
        let target = FocusSnapshot(pid: 1, bundleIdentifier: nil, appName: "Telegram")
        let model = EditCardModel(proposal: .init(selection: .init(text: old, target: target), command: "исправь ошибки", result: new), isNotReplaced: failed,
                                  replace: { _ in false }, onClose: { _ in })
        model.showsOriginal = original
        return model
    }

    private static let old = "привет скинь пожалуста отчет по найму до пятницы а то мне его еще смотреть"
    private static let new = "Привет, скинь пожалуйста отчёт по найму до пятницы а то мне его еще смотреть"
    private let normal = card(old, new)
    private let original = card(old, new, original: true)
    private let failed = card(old, new, failed: true)
    private let long = card(old, Array(repeating: new, count: 9).joined(separator: "\n\n"))

    var body: some View {
        HStack(alignment: .top, spacing: 20) {
            VStack(spacing: 20) { EditCardView(model: normal); EditCardView(model: original); EditCardView(model: failed) }
            EditCardView(model: long)
        }
    }
}
