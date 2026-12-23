import SwiftUI

/// Раздел «Приватность»: замок, выгрузка и стирание истории, доступы macOS.
struct PrivacySection: View {
    @State private var showingClearHistoryAlert = false
    @StateObject private var lockModel: HistoryLockSettingsModel
    @ObservedObject private var preferences = AppPreferences.shared
    @ObservedObject private var permissions = PermissionManager.shared
    /// Состояние замка: выгрузка доступна только при открытой истории.
    private let lockState: HistoryLockState
    /// Находка уборки при запуске: строка в карточке замка до ухода из раздела.
    private let launchNotice: HistoryMigration.LaunchNotice?
    private let onNoticeSeen: () -> Void
    private let onErase: () -> Void
    /// Последнее стирание убрало не всё.
    private let eraseFailed: Bool

    /// `onEnable` и `onDisable` делают миграцию и пишут флаг, `onExport` — выгрузку,
    /// `onErase` стирает историю и при включённом замке заводит новый ключ.
    init(lockState: HistoryLockState = .off,
         presence: PresenceAuthorizing = LocalAuthPresenceGate(),
         launchNotice: HistoryMigration.LaunchNotice? = nil,
         eraseFailed: Bool = false,
         onNoticeSeen: @escaping () -> Void = {},
         onEnable: @escaping HistoryLockSettingsModel.Action = {},
         onDisable: @escaping HistoryLockSettingsModel.Action = {},
         onExport: @escaping HistoryLockSettingsModel.Action = {},
         onErase: @escaping () -> Void = {}) {
        self.lockState = lockState
        self.launchNotice = launchNotice
        self.onNoticeSeen = onNoticeSeen
        self.onErase = onErase
        self.eraseFailed = eraseFailed
        _lockModel = StateObject(wrappedValue: HistoryLockSettingsModel(
            isOn: AppPreferences.historyLockEnabled(in: AppEnvironment.defaults),
            presence: presence, onEnable: onEnable, onDisable: onDisable, onExport: onExport))
    }

    var body: some View {
        SettingsPage(section: .privacy) {
            SettingsGroup("История") {
                lockRow
                    .onDisappear { if launchNotice != nil { onNoticeSeen() } }
                if lockModel.isOn {
                    SettingsDivider()
                    SettingsRow("Копия", subtitle: "Сохранить историю в папку") {
                        UIOutlineButton(title: "Выгрузить") { Task { await lockModel.export() } }
                            .disabled(!lockModel.canExport(in: lockState))
                            .opacity(lockModel.canExport(in: lockState) ? 1 : 0.4)
                    }
                }
                SettingsDivider()
                SettingsRow("Стереть историю", subtitle: eraseFailed ? "Не всё удалось стереть" : "Вернуть будет нельзя",
                            subtitleColor: eraseFailed ? .uiEmber : .uiMute) {
                    UIDestructiveButton(title: "Стереть") { showingClearHistoryAlert = true }
                }
            }
            SettingsGroup("Доступы macOS") {
                PermissionRow(title: "Микрофон", subtitle: nil, isGranted: permissions.isMicGranted) {
                    permissions.resolveMicPermission()
                }
                SettingsDivider()
                PermissionRow(title: "Универсальный доступ", subtitle: "Вставка и чтение выделенного",
                              isGranted: permissions.isAccessibilityGranted) {
                    permissions.requestAccessibilityPermission()
                }
            }
        }
        .onAppear { permissions.refreshPermissions() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            permissions.refreshPermissions()
        }
        .onChange(of: preferences.historyLockEnabled) { stored in
            lockModel.sync(to: stored)
        }
        .sheet(item: $lockModel.sheet) { HistoryLockSheet(model: lockModel, sheet: $0) }
        .alert("Стереть всю историю?", isPresented: $showingClearHistoryAlert) {
            Button("Отмена", role: .cancel) { }
            Button("Стереть", role: .destructive) {
                PlaybackController.shared.stopSyncedPlayback()
                onErase()
            }
        } message: { Text("Все сохраненные транскрипции будут удалены безвозвратно. Это действие нельзя отменить.") }
    }

    private var lockRow: some View {
        SettingsRow(title: Text("Замок"), subtitle: lockNote.text, subtitleColor: lockNote.isProblem ? .uiEmber : .uiMute) {
            Toggle("Замок", isOn: Binding(
                get: { lockModel.isOn },
                set: { lockModel.requestToggle(to: $0) }))
                .labelsHidden()
                .toggleStyle(.ink)
                .disabled(lockModel.isWorking)
        }
    }

    /// Под замком сначала то, что требует внимания: сбой действия, потом находка при запуске.
    private var lockNote: (text: Text, isProblem: Bool) {
        if lockModel.sheet == nil, let message = lockModel.errorMessage { return (Text(message), true) }
        if let launchNotice { return (Text(launchNotice.text), true) }
        return (lockModel.isOn ? Text("Ключ хранится на этом Mac") : Text("Открывать по Touch ID"), false)
    }
}

/// Доступ macOS: выдан или кнопка, которая его просит.
private struct PermissionRow: View {
    let title: LocalizedStringKey
    let subtitle: LocalizedStringKey?
    let isGranted: Bool
    let onAllow: () -> Void

    var body: some View {
        SettingsRow(title, subtitle: subtitle) {
            if isGranted {
                SettingsStatus(title: "Разрешён")
            } else {
                SettingsStatus(title: "Нет доступа", isGood: false)
                UIOutlineButton(title: "Разрешить", action: onAllow)
            }
        }
    }
}

/// Лист подтверждения включения или выключения замка.
private struct HistoryLockSheet: View {
    @ObservedObject var model: HistoryLockSettingsModel
    let sheet: HistoryLockSettingsModel.Sheet

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            switch sheet {
            case .enable:
                Text("Включить замок")
                    .font(.ui(.headline, weight: .bold))
                    .foregroundColor(.uiInk)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Ключ привязан к этому Mac.")
                    Text("На другом Mac история не прочитается.")
                    Text("Копию можно сохранить заранее.")
                    Text("Вернуть её в Tranq пока нельзя.")
                    Text("Логи приложения будут очищены.")
                }
                .font(.ui(.body))
                .foregroundColor(.uiMidGray)
            case .disable:
                Text("Выключить замок")
                    .font(.ui(.headline, weight: .bold))
                    .foregroundColor(.uiInk)
                Text("История снова будет доступна без подтверждения")
                    .font(.ui(.body))
                    .foregroundColor(.uiMidGray)
            }

            if let message = model.errorMessage {
                Text(message)
                    .font(.ui(.caption))
                    .foregroundColor(.uiEmber)
            }

            HStack {
                Spacer()
                UIOutlineButton(title: "Отмена") { model.cancel() }
                    .disabled(model.isWorking)
                UIPrimaryButton(title: sheet == .enable ? "Включить" : "Выключить") {
                    Task { await model.confirm() }
                }
                .disabled(model.isWorking)
            }
        }
        .padding(24)
        .frame(width: 380)
    }
}
