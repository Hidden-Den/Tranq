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

    /// Всё окно целиком: каждый раздел в обычном и наименьшем размере, обе темы.
    @Test(.enabled(if: folder != nil)) func renderWindow() throws {
        let permissions = PermissionManager.shared, preferences = AppPreferences.shared, voice = VoiceIntelligenceSettings.shared
        let provider = AIProviderStore.shared, history = HistoryStore.shared, rules = DictationRuleStore.shared
        let before = (preferences.overlayPosition, voice.engine, history.items, provider.providerID, provider.baseURL, provider.model)
        defer {
            permissions.onboardingCompleted = false
            (preferences.overlayPosition, voice.engine, history.items, provider.providerID, provider.baseURL, provider.model) = before
            rules.rules.forEach { rules.remove(id: $0.id) }
        }
        permissions.onboardingCompleted = true
        rules.add(.init(id: UUID(), target: .app(bundleId: "ru.keepcoder.Telegram"), displayName: "Telegram", tone: .casual, isEnabled: true))
        rules.add(.init(id: UUID(), target: .app(bundleId: "com.apple.mail"), displayName: "Mail", tone: .business, isEnabled: true))
        rules.add(.init(id: UUID(), target: .site(domain: "notion.so"), displayName: "notion.so", tone: .custom("без восклицаний"), isEnabled: false))

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = TranscriptionItem.dateFormat
        func stamp(_ hours: Double) -> String { formatter.string(from: Date().addingTimeInterval(-hours * 3600)) }
        let notes = [
            TranscriptionItem(date: stamp(0), text: "Подними под в Kubernetes и проверь ingress.", duration: "7 сек", isUnread: true,
                              spokenText: "ну подними под в кубернетис и это проверь ингресс", sourceText: "Подними под в кубернетис и проверь ингресс.",
                              command: "исправь термины"),
            TranscriptionItem(date: stamp(0.2), text: "Скинь, пожалуйста, отчёт по найму до пятницы, а то мне его ещё смотреть.", duration: "6 сек",
                              spokenText: "скинь пожалуйста отчёт по найму до пятницы а то мне его ещё смотреть"),
            TranscriptionItem(date: stamp(26), text: "", duration: "3 сек"),
            TranscriptionItem(date: stamp(27), text: "Созвон переносим на четверг, на одиннадцать.", duration: "4 сек"),
            TranscriptionItem(date: stamp(400), text: Array(repeating: "Длинная заметка про план на неделю.", count: 40).joined(separator: " "), duration: "2 мин")
        ]
        let sizes: [(String, CGFloat, CGFloat)] = [("normal", 1080, 760), ("min", WindowMetrics.minWidth, WindowMetrics.minHeight)]
        for theme in [NSAppearance.Name.aqua, .darkAqua] {
            let suffix = theme == .aqua ? "light" : "dark"
            let locked = HistoryLockedView(state: .locked, onUnlock: {}, onErase: {}).padding(24)
            try save(locked.background(Color.uiPanel), 640, 540, theme, "panel-history-locked-\(suffix)")
            AppPreferences.setHistoryLockEnabled(true, in: AppEnvironment.defaults)
            defer { AppPreferences.setHistoryLockEnabled(false, in: AppEnvironment.defaults) }
            try save(PrivacySection(lockState: .unlocked).background(Color.uiPanel), 760, 540, theme, "panel-privacy-locked-\(suffix)")
            let agents = MCPAccess(defaults: try #require(UserDefaults(suiteName: "tranq-agents-snapshot")))
            agents.enabled = true
            try save(AgentsSection(access: agents).background(Color.uiPanel), 760, 620, theme, "panel-agents-\(suffix)")
            try save(OnboardingView(isPresented: .constant(true)), 990, 710, theme, "onboarding-\(suffix)")
            // Настоящее меню рисует macOS, здесь проверяется состав пунктов в каждом состоянии
            let states: [MenuBarContent] = [
                .resolve(isRecording: false, issue: nil, lock: .off, newest: notes[1]),
                .resolve(isRecording: true, issue: nil, lock: .off, newest: notes[1]),
                .resolve(isRecording: false, issue: .microphone, lock: .off, newest: notes[3]),
                .resolve(isRecording: false, issue: .accessibility, lock: .locked, newest: notes[1]),
                .resolve(isRecording: false, issue: nil, lock: .off, newest: nil)
            ]
            let menus = HStack(alignment: .top, spacing: 16) {
                ForEach(states.indices, id: \.self) { index in
                    VStack(alignment: .leading, spacing: 8) { MenuBarItems(content: states[index]) }
                        .buttonStyle(.plain).padding(12).frame(width: 250, alignment: .leading).background(Color.uiPanel)
                }
            }
            try save(menus.padding(16).background(Color.uiWindow), 1360, 260, theme, "menu-\(suffix)")
            for (size, width, height) in sizes {
                func window(_ name: String, _ section: AppSection, selected: UUID? = nil) throws {
                    let suite = "tranq-window-snapshots"
                    let scratch = try #require(UserDefaults(suiteName: suite))
                    scratch.removePersistentDomain(forName: suite)
                    scratch.set(section.rawValue, forKey: AppSection.storageKey)
                    let browser = HistoryBrowser(store: history)
                    browser.selectedID = selected
                    try save(ContentView(browser: browser).defaultAppStorage(scratch), width, height, theme, "window-\(name)-\(size)-\(suffix)") {
                        permissions.isMicGranted = true
                        permissions.isAccessibilityGranted = true
                    }
                }
                history.items = []
                try window("history-empty", .history)
                history.items = notes
                try window("history", .history)
                try window("history-edited", .history, selected: notes[0].id)
                try window("history-long", .history, selected: notes[4].id)
                try window("history-silent", .history, selected: notes[2].id)
                voice.engine = .airGapped
                for section in AppSection.allCases where section != .history { try window(section.rawValue, section) }
                voice.engine = .external
                try window("processing-service", .processing)
                provider.select("corporate")
                try window("processing-gateway", .processing)
                provider.select("openrouter")
            }
        }
    }

    private func save(_ view: some View, _ width: CGFloat, _ height: CGFloat, _ theme: NSAppearance.Name, _ name: String,
                      prepare: () -> Void = {}) throws {
        let host = NSHostingView(rootView: view.frame(width: width, height: height))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: width, height: height), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: theme)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        prepare()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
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
