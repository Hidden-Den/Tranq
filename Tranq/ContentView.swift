import SwiftUI
import AppKit

/// Наименьший размер главного окна. Одно значение на окно и на содержимое:
/// раньше они расходились, и окно упиралось в больший из двух пределов.
enum WindowMetrics {
    static let minWidth: CGFloat = 860
    static let minHeight: CGFloat = 560
}

struct ContentView: View {
    @ObservedObject var preferences = AppPreferences.shared
    @ObservedObject var permissions = PermissionManager.shared
    @ObservedObject var updates = UpdateService.shared
    @ObservedObject var historyLock = HistoryLockCoordinator.shared
    @StateObject private var browser: HistoryBrowser

    @AppStorage("isSidebarVisible") private var isSidebarVisible: Bool = true
    @AppStorage("sidebarWidth") private var storedSidebarWidth: Double = Self.sidebarDefaultWidth
    /// Открытый раздел. Значение прежних версий переводит `AppSection.from`.
    @AppStorage(AppSection.storageKey) private var sectionRaw: String = AppSection.history.rawValue

    private var section: AppSection { AppSection.from(raw: sectionRaw) }

    @MainActor init(browser: @autoclosure @escaping @MainActor () -> HistoryBrowser = HistoryBrowser(store: .shared)) {
        _browser = StateObject(wrappedValue: browser())
    }

    /// Границы ширины меню. До 3.10 в нём лежал список записей, и сохранённая ширина бывает больше.
    static let sidebarDefaultWidth: Double = 208
    static let sidebarMinWidth: Double = 184
    static let sidebarMaxWidth: Double = 240

    static func clampedSidebarWidth(_ width: Double) -> Double {
        min(sidebarMaxWidth, max(sidebarMinWidth, width))
    }

    private var sidebarWidth: Double { Self.clampedSidebarWidth(storedSidebarWidth) }

    @State private var dragStartSidebarWidth: Double?
    @State private var isOverSidebarEdge = false
    /// Высота курсора над границей в координатах подложки: отсюда расходится подсветка.
    @State private var edgeGlowY: CGFloat = 0

    @State private var showOnboarding = false
    @State private var showAboutSheet = false

    private func toggleSidebar() {
        withAnimation(.timingCurve(0.16, 1.0, 0.3, 1.0, duration: 0.52)) {
            isSidebarVisible.toggle()
        }
    }

    private func open(_ section: AppSection) {
        // Повторное нажатие на «Историю» возвращает к пустому экрану с кнопкой диктовки
        if section == .history, self.section == .history { browser.selectedID = nil }
        sectionRaw = section.rawValue
    }

    var body: some View {
        ZStack {
            if !permissions.onboardingCompleted {
                OnboardingView(isPresented: $showOnboarding)
            } else {
                mainInterface
            }
        }
        .transition(.opacity)
        .onAppear { permissions.checkPermissions() }
        .ignoresSafeArea()
        // Автоматическое открытие заметки
        .onReceive(NotificationCenter.default.publisher(for: NSNotification.Name("AutoSelectNote"))) { notification in
            // Открытое окно не трогаем: новая запись остаётся непрочитанной, на неё указывает точка в истории
            if AutoOpenPolicy.shouldSwitchToHistory(
                autoOpenEnabled: preferences.autoOpenNoteEnabled,
                isWindowVisible: MainWindowController.shared.isMainWindowOnScreen,
                lockState: historyLock.state
            ), let newId = notification.object as? UUID {
                withAnimation {
                    sectionRaw = AppSection.history.rawValue
                    browser.query = ""
                    browser.select(newId)
                }
            }
        }
        .sheet(isPresented: $showAboutSheet) {
            AboutView()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSNotification.Name("OpenAboutModal"))) { _ in
            showAboutSheet = true
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            // Права могли выдать в системных настройках: строка проблемы в сайдбаре должна исчезнуть
            permissions.refreshPermissions()
            UpdateService.shared.checkUpdates()
        }
        .onChange(of: historyLock.state) { state in
            if state.hidesHistory { browser.reset() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .openAppSection)) { notification in
            guard let section = notification.object as? AppSection else { return }
            // Со свёрнутым меню список разделов недоступен, поэтому раскрываем его вместе с переходом
            isSidebarVisible = true
            sectionRaw = section.rawValue
        }
        .onReceive(NotificationCenter.default.publisher(for: NSNotification.Name("ToggleSidebar"))) { _ in
            toggleSidebar()
        }
        .background(WindowAccessor())
    }

    var mainInterface: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                // Полоса под светофор macOS: красная, жёлтая, зелёная кнопки занимают x = 18..66
                Color.clear.frame(height: Self.titleBarHeight)
                sidebarColumn
            }
            .frame(width: sidebarWidth)
            .offset(x: isSidebarVisible ? 0 : -40)
            .opacity(isSidebarVisible ? 1.0 : 0.0)
            .frame(width: isSidebarVisible ? sidebarWidth : 0, alignment: .leading)
            .clipped()

            contentPanel
                .padding(.top, isSidebarVisible ? Self.panelInset : Self.titleBarHeight)
                .padding(.leading, isSidebarVisible ? 0 : Self.panelInset)
                .padding([.trailing, .bottom], Self.panelInset)
        }
        .coordinateSpace(name: Self.mainAreaSpace)
        // У «Истории» своего заголовка нет: при скрытом меню название раздела встаёт рядом со светофором
        .overlay(alignment: .topLeading) {
            if !isSidebarVisible && section == .history {
                Text(section.title)
                    .font(.ui(.body, weight: .semibold))
                    .foregroundColor(.uiInk)
                    .frame(height: Self.titleBarHeight)
                    .padding(.leading, 82)
                    .transition(.opacity)
            }
        }
        .frame(minWidth: WindowMetrics.minWidth, minHeight: WindowMetrics.minHeight)
        .background(Color.uiWindow)
        .ignoresSafeArea()
    }

    static let titleBarHeight: CGFloat = 32.5
    /// Отступ подложки от краёв окна, как у Linear.
    static let panelInset: CGFloat = 8
    static let panelRadius: CGFloat = UIRadius.md
    static let mainAreaSpace = "mainArea"
    /// Длина светящегося отрезка на границе: гаснет к концам от точки курсора.
    static let edgeGlowLength: CGFloat = 280

    /// Подложка содержимого другого цвета. Её левый край и есть граница, за которую тянут меню.
    private var contentPanel: some View {
        let shape = RoundedRectangle(cornerRadius: Self.panelRadius, style: .continuous)
        return Group {
            switch section {
            case .history: HistoryView(browser: browser)
            case .dictionary: DictionaryView()
            default: SettingsView(section: section)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.uiPanel)
        .clipShape(shape)
        .overlay(shape.stroke(Color.uiHairline, lineWidth: 1))
        .overlay(alignment: .topLeading) { edgeGlow.clipShape(shape) }
        .overlay(alignment: .leading) {
            if isSidebarVisible { sidebarResizeHandle }
        }
    }

    private var isEdgeActive: Bool { isOverSidebarEdge || dragStartSidebarWidth != nil }

    /// Подсветка границы: ярче всего там, где курсор взялся за край, и гаснет вверх и вниз.
    private var edgeGlow: some View {
        Color.clear.overlay(alignment: .topLeading) {
            LinearGradient(
                stops: [
                    .init(color: Color.uiInk.opacity(0), location: 0),
                    .init(color: Color.uiInk.opacity(0.6), location: 0.5),
                    .init(color: Color.uiInk.opacity(0), location: 1),
                ],
                startPoint: .top, endPoint: .bottom
            )
            .frame(width: 1.5, height: Self.edgeGlowLength)
            .offset(y: edgeGlowY - Self.edgeGlowLength / 2)
        }
        .opacity(isEdgeActive ? 1 : 0)
        .animation(.easeOut(duration: 0.15), value: isEdgeActive)
        .allowsHitTesting(false)
    }

    private var sidebarColumn: some View {
        VStack(alignment: .leading, spacing: 8) {
            sidebarHeader
            // В наименьшем окне со строками внизу разделы могут не поместиться: тогда список прокручивается
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(AppSectionGroup.allCases) { group in
                        if let title = group.title {
                            Text(title)
                                .font(.ui(.caption, weight: .semibold))
                                .foregroundColor(.uiMute)
                                .padding(.horizontal, 10)
                                .padding(.top, 12)
                                .padding(.bottom, 2)
                                .accessibilityAddTraits(.isHeader)
                        }
                        ForEach(group.sections) { item in
                            SidebarTabButton(title: item.title, icon: item.icon, isActive: item == section) { open(item) }
                        }
                    }
                }
                .padding(.horizontal, 8)
            }
            sidebarFooter
        }
        .padding(.top, 4)
        .frame(width: sidebarWidth)
        .background(Color.uiWindow)
    }

    /// Невидимая полоса захвата поверх левого края подложки.
    private var sidebarResizeHandle: some View {
        Color.clear
            .frame(width: 11)
            .contentShape(Rectangle())
            .offset(x: -5.5)
            .onContinuousHover { phase in
                // Курсор-стрелка подсказывает, что за край можно взяться.
                // Флаг держит push и pop в паре: лишний pop ломает курсор всего приложения.
                switch phase {
                case .active(let location):
                    if dragStartSidebarWidth == nil { edgeGlowY = location.y }
                    guard !isOverSidebarEdge else { return }
                    isOverSidebarEdge = true
                    NSCursor.resizeLeftRight.push()
                case .ended:
                    guard isOverSidebarEdge else { return }
                    isOverSidebarEdge = false
                    NSCursor.pop()
                }
            }
            // Сайдбар скрыли клавишей над ручкой: onHover не придёт, а курсор должен вернуться
            .onDisappear {
                guard isOverSidebarEdge else { return }
                isOverSidebarEdge = false
                NSCursor.pop()
            }
            .gesture(
                // Неподвижная система координат окна: ручка едет за мышью, и в её собственной сдвиг считался бы от уехавшей точки
                DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.mainAreaSpace))
                    .onChanged { value in
                        let start = dragStartSidebarWidth ?? sidebarWidth
                        if dragStartSidebarWidth == nil { dragStartSidebarWidth = start }
                        storedSidebarWidth = Self.clampedSidebarWidth(start + value.translation.width)
                        edgeGlowY = value.location.y - Self.panelInset
                    }
                    .onEnded { _ in dragStartSidebarWidth = nil }
            )
    }
    
    /// Только название. Версия живёт в «О программе»: в рабочем экране она
    /// ничего не решает и спорит со знаком бренда за внимание.
    private var sidebarHeader: some View {
        HStack(spacing: 8) {
            Text("Tranq")
                .font(.brand(28))
                .foregroundColor(.uiInk)
                .padding(.bottom, 2)
            Spacer()
        }.padding(.horizontal, 18)
    }
    
    private var sidebarFooter: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let update = updates.updateInfo {
                Button { NSWorkspace.shared.open(update.url) } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.down.circle.fill").font(.ui(.footnote))
                        Text(String(format: String(localized: "Доступна %@"), update.version)).font(.ui(.footnote, weight: .medium))
                    }
                    .foregroundColor(.uiInk)
                }
                .buttonStyle(.plain)
            }
            if let issue = permissionIssue {
                Button { issue.resolve() } label: {
                    HStack(spacing: 6) {
                        Circle().fill(Color.uiAmber).frame(width: 8, height: 8)
                        Text(issue.title).font(.ui(.footnote, weight: .medium))
                    }
                    .foregroundColor(.uiInk)
                }
                .buttonStyle(.plain)
                .help(Text("Открыть настройки macOS"))
            }
        }.padding(.horizontal, 18).padding(.bottom, 14)
    }

    private var permissionIssue: PermissionIssue? {
        PermissionIssue.current(isMicGranted: permissions.isMicGranted,
                                isAccessibilityGranted: permissions.isAccessibilityGranted,
                                autoPaste: preferences.autoPasteEnabled)
    }
}

// MARK: - ВСПОМОГАТЕЛЬНЫЕ КОМПОНЕНТЫ

struct CopyFeedbackButton: View {
    let textToCopy: String
    /// Без подписи, когда на неё нет места.
    var isIconOnly = false
    @State private var isCopied = false
    @Environment(\.controlShape) private var shape
    var body: some View {
        Button(action: {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(textToCopy, forType: .string)
            SoundEffect.playCopy()
            withAnimation(.spring()) { isCopied = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { withAnimation(.spring()) { isCopied = false } }
        }) {
            HStack(spacing: 6) {
                Image(systemName: isCopied ? "checkmark" : "doc.on.doc").font(.ui(.caption, weight: .medium))
                if !isIconOnly { Text(isCopied ? LocalizedStringKey("Готово!") : LocalizedStringKey("Скопировать")) }
            }
            .lineLimit(1)
            .font(.ui(.body, weight: .medium))
            .foregroundColor(isCopied ? Color.uiSuccess : .uiInk)
            .frame(minHeight: 16)
            .padding(.vertical, shape.verticalPadding).padding(.horizontal, isIconOnly ? 9 : 12)
            .background(Color.uiPaper).cornerRadius(shape.radius)
            .overlay(RoundedRectangle(cornerRadius: shape.radius).stroke(isCopied ? Color.uiSuccess.opacity(0.5) : Color.uiHairline, lineWidth: 1))
        }
        .buttonStyle(TactileButtonStyle())
        .accessibilityLabel(Text("Скопировать"))
        .fixedSize(horizontal: true, vertical: false)
    }
}

struct SidebarTabButton: View {
    let title: String
    let icon: String
    let isActive: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.ui(.body)).frame(width: 18)
                Text(title).font(.ui(.body, weight: .medium)).lineLimit(1)
                Spacer(minLength: 0)
            }
            .foregroundColor(.uiInk)
            .padding(.horizontal, 10)
            .frame(height: 30)
            // Выбранный пункт отмечен мягкой плашкой, как у Linear, а не залитой инверсией
            .background(RoundedRectangle(cornerRadius: UIRadius.sm, style: .continuous).fill(isActive ? Color.uiSelection : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(TactileButtonStyle())
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}

extension Notification.Name {
    /// Открыть раздел окна, `object` — `AppSection`.
    static let openAppSection = Notification.Name("OpenAppSection")
}
