import SwiftUI
import AppKit
import Combine

/// Поиск и выбор в истории. Живёт в окне, а не в экране: при переходе в другой раздел выбранная запись не теряется.
@MainActor
final class HistoryBrowser: ObservableObject {
    @Published var query = "" { didSet { if query != oldValue { scheduleSearch() } } }
    @Published var selectedID: UUID?
    @Published private(set) var isSearching = false
    /// Найденное хранится номерами: удалённая или исправленная запись сама уходит или меняется в списке.
    @Published private var found: Set<UUID> = []

    private let store: HistoryStore
    private let delay: TimeInterval
    private var debounce: DispatchWorkItem?
    /// Растёт с каждым поиском: запоздавший ответ прежнего не затирает новый.
    private var generation = 0
    private var bag: Set<AnyCancellable> = []

    init(store: HistoryStore, delay: TimeInterval = 0.22) {
        self.store = store
        self.delay = delay
        // Список смотрит на этот объект, а не на хранилище: без пересылки новая запись в нём не появится
        store.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &bag)
        store.$items.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] _ in
            // Отложенный поиск и так возьмёт свежий список, а уже начатый нужно повторить
            guard let self, !self.query.isEmpty, self.debounce == nil else { return }
            self.search()
        }.store(in: &bag)
    }

    var visibleItems: [TranscriptionItem] {
        query.isEmpty ? store.items : store.items.filter { found.contains($0.id) }
    }

    var selected: TranscriptionItem? { store.items.first { $0.id == selectedID } }

    func select(_ id: UUID) {
        selectedID = id
        // Гасим точку непрочитанного
        store.markAsRead(id: id)
    }

    /// Запирание сбрасывает поиск и выбор: расшифрованного на экране не остаётся.
    func reset() {
        query = ""
        selectedID = nil
    }

    private func scheduleSearch() {
        debounce?.cancel()
        debounce = nil
        generation += 1
        guard !query.isEmpty else {
            isSearching = false
            found = []
            return
        }
        isSearching = true
        let item = DispatchWorkItem { [weak self] in self?.search() }
        debounce = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func search() {
        debounce = nil
        generation += 1
        let query = query, items = store.items, current = generation
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let ids = Set(items.filter {
                $0.text.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
            }.map(\.id))
            DispatchQueue.main.async {
                guard let self, self.generation == current else { return }
                self.found = ids
                self.isSearching = false
            }
        }
    }
}

/// Раздел «История»: список записей с поиском и выбранная запись рядом.
struct HistoryView: View {
    @ObservedObject var browser: HistoryBrowser
    @ObservedObject private var store = HistoryStore.shared
    @ObservedObject private var lock = HistoryLockCoordinator.shared
    @State private var itemToDelete: UUID?
    @State private var showingDeleteAlert = false

    /// Ширина списка. В наименьшем окне список уже, чтобы записи хватило места на кнопки.
    static func listWidth(in total: CGFloat) -> CGFloat { total < 720 ? 220 : 260 }

    var body: some View {
        Group {
            if lock.state.hidesHistory {
                HistoryLockedView(
                    state: lock.state,
                    keyExists: lock.state == .keyUnavailable && lock.key.exists,
                    eraseFailed: lock.lastEraseFailed,
                    onUnlock: { Task { await lock.unlock() } },
                    onErase: { lock.eraseHistory() }
                )
                .padding(24)
            } else {
                GeometryReader { area in
                    HStack(spacing: 0) {
                        HistoryList(browser: browser, isReading: store.isReadingNotes)
                            .frame(width: Self.listWidth(in: area.size.width))
                        Rectangle().fill(Color.uiHairline).frame(width: 1)
                        note
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
        }
        .onChange(of: browser.selectedID) { _ in PlaybackController.shared.stopSyncedPlayback() }
        .onDisappear { PlaybackController.shared.stopSyncedPlayback() }
        .alert("Удалить запись?", isPresented: $showingDeleteAlert) {
            Button("Отмена", role: .cancel) { }
            Button("Удалить", role: .destructive) {
                if let id = itemToDelete, let idx = store.items.firstIndex(where: { $0.id == id }) {
                    SoundEffect.playDelete()
                    PlaybackController.shared.stopSyncedPlayback()
                    store.deleteItem(at: idx)
                    if browser.selectedID == id { browser.selectedID = nil }
                }
            }
        } message: { Text("Это действие нельзя отменить.") }
    }

    @ViewBuilder private var note: some View {
        if let selected = browser.selected {
            HistoryNoteView(item: selected) {
                itemToDelete = selected.id
                showingDeleteAlert = true
            }
            .id(HistoryNoteView.identity(of: selected))
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
        } else {
            HistoryEmptyView()
        }
    }
}

/// Вторая колонка: поиск и записи.
struct HistoryList: View {
    @ObservedObject var browser: HistoryBrowser
    let isReading: Bool

    var body: some View {
        let items = browser.visibleItems
        VStack(spacing: 8) {
            searchField
            ScrollView {
                LazyVStack(spacing: 2) {
                    switch HistoryListContent.resolve(isReading: isReading, isSearching: browser.isSearching,
                                                      isEmpty: items.isEmpty, hasQuery: !browser.query.isEmpty) {
                    case .loading:
                        ForEach(0..<4, id: \.self) { _ in HistorySkeletonCard() }
                    case .empty:
                        Text("История пуста").font(.ui(.body)).foregroundColor(.uiMute).padding(.vertical, 20)
                    case .nothingFound:
                        Text("Ничего не найдено").font(.ui(.body)).foregroundColor(.uiMute).padding(.vertical, 20)
                    case .notes:
                        ForEach(items) { item in
                            Button { browser.select(item.id) } label: {
                                HistoryCard(item: item, isSelected: browser.selectedID == item.id)
                            }
                            .buttonStyle(TactileButtonStyle())
                            .accessibilityAddTraits(browser.selectedID == item.id ? .isSelected : [])
                        }
                    }
                }
                .padding(.bottom, 8)
            }
        }
        .padding(.horizontal, 8)
        .padding(.top, 12)
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Group {
                if browser.isSearching {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "magnifyingglass").foregroundColor(.uiMute)
                }
            }
            .frame(width: 16)
            TextField("Поиск", text: $browser.query)
                .textFieldStyle(.plain)
                .foregroundColor(.uiInk)
            if !browser.query.isEmpty {
                Button { browser.query = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundColor(.uiMute)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Очистить"))
            }
        }
        .font(.ui(.body))
        .padding(.horizontal, 10)
        .frame(height: 32)
        .controlOutline()
        .padding(.horizontal, 4)
    }
}

/// Запись не выбрана: название и кнопка диктовки прямо на подложке, без своей карточки.
struct HistoryEmptyView: View {
    var body: some View {
        VStack(spacing: 24) {
            VStack(spacing: 6) {
                Text("Tranq")
                    .font(.brand(30))
                    .foregroundColor(.uiInk)
                Text("Чистый текст голосом в любом приложении")
                    .font(.ui(.body))
                    .foregroundColor(.uiMidGray)
                    .multilineTextAlignment(.center)
            }
            HeroActionRow(
                icon: "mic.fill",
                badge: NativeHotKeyManager.shared.displayName(),
                title: "Надиктовать",
                subtitle: "Текст сразу появится под курсором"
            ) {
                AudioCapture.shared.toggleRecording()
            }
            .frame(maxWidth: 420)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct HeroActionRow: View {
    let icon: String
    let badge: String
    let title: LocalizedStringKey
    let subtitle: LocalizedStringKey
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: UIRadius.md, style: .continuous).fill(Color.uiCanvas)
                        .frame(width: 40, height: 40)
                    Image(systemName: icon).font(.ui(.headline, weight: .semibold)).foregroundColor(.uiInk)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.ui(.callout, weight: .semibold)).foregroundColor(.uiInk)
                    Text(subtitle).font(.ui(.footnote)).foregroundColor(.uiMidGray)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Text(badge).font(.ui(.micro, weight: .semibold)).tracking(0.5).foregroundColor(.uiMidGray)
                Image(systemName: "chevron.right").font(.ui(.micro, weight: .bold)).foregroundColor(.uiMidGray)
            }
            .padding(14)
            .background(Color.uiSidebar)
            .cornerRadius(UIRadius.lg)
            .overlay(RoundedRectangle(cornerRadius: UIRadius.lg).stroke(Color.uiHairline, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(TactileButtonStyle())
    }
}

// СКЕЛЕТОН КАРТОЧКИ ПРИ ПОИСКЕ
struct HistorySkeletonCard: View {
    private var bar: Color { Color.uiMidGray.opacity(0.16) }

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: UIRadius.xs).fill(bar).frame(width: 56, height: 8)
                    RoundedRectangle(cornerRadius: UIRadius.xs).fill(bar).frame(width: 30, height: 8)
                    Spacer()
                    RoundedRectangle(cornerRadius: UIRadius.xs).fill(bar).frame(width: 40, height: 8)
                }
                RoundedRectangle(cornerRadius: UIRadius.xs).fill(bar).frame(height: 9)
                RoundedRectangle(cornerRadius: UIRadius.xs).fill(bar).frame(width: 180, height: 9)
            }
            .shimmer()
        }
        .padding(12)
    }
}

/// Что показывает список истории.
enum HistoryListContent: Equatable {
    case loading, empty, nothingFound, notes

    /// Пока после разблокировки читаются конверты, список пуст, но история не пустая.
    static func resolve(isReading: Bool, isSearching: Bool, isEmpty: Bool, hasQuery: Bool) -> HistoryListContent {
        if isReading || isSearching { return .loading }
        guard isEmpty else { return .notes }
        return hasQuery ? .nothingFound : .empty
    }
}

struct HistoryCard: View {
    let item: TranscriptionItem
    let isSelected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Group {
                if item.isUnrecognized {
                    Text("Речь не распознана").foregroundColor(.uiMute)
                } else {
                    Text(item.text).foregroundColor(.uiInk)
                }
            }
            .font(.ui(.body, weight: .medium))
            .lineLimit(2)
            .multilineTextAlignment(.leading)
            HStack(spacing: 6) {
                // Синяя точка непрочитанного
                if item.isUnread == true {
                    Circle().fill(Color.blue).frame(width: 6, height: 6)
                        .accessibilityLabel(Text("Не прочитано"))
                }
                Text(HistoryDate.listLabel(item.date))
                if item.command != nil {
                    Text(item.sourceText == nil ? "· новый текст" : "· исправлено")
                }
            }
            .font(.ui(.footnote))
            .foregroundColor(.uiMute)
            .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: UIRadius.sm, style: .continuous).fill(isSelected ? Color.uiSelection : .clear))
        .contentShape(Rectangle())
    }
}

/// Дата заметки хранится строкой `dd.MM.yyyy, HH:mm`. В списке она короткая: сегодня только время, вчера словом.
enum HistoryDate {
    private static let parser: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = TranscriptionItem.dateFormat
        return formatter
    }()

    static func listLabel(_ stored: String, now: Date = Date(), calendar: Calendar = .current) -> String {
        guard let date = parser.date(from: stored) else { return stored }
        let time = time(of: stored)
        if calendar.isDate(date, inSameDayAs: now) { return time }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return String(format: String(localized: "вчера, %@"), time)
        }
        return "\(day(date, now: now, calendar: calendar)), \(time)"
    }

    /// Заголовок записи: день и месяц, год только у прошлых лет.
    static func title(_ stored: String, now: Date = Date(), calendar: Calendar = .current) -> String {
        parser.date(from: stored).map { day($0, now: now, calendar: calendar) } ?? stored
    }

    static func time(of stored: String) -> String {
        let parts = stored.components(separatedBy: ", ")
        return parts.count > 1 ? parts[1] : ""
    }

    private static func day(_ date: Date, now: Date, calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: Bundle.main.preferredLocalizations.first ?? "ru")
        let isThisYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        formatter.setLocalizedDateFormatFromTemplate(isThisYear ? "dMMMM" : "dMMMMyyyy")
        return formatter.string(from: date)
    }
}
