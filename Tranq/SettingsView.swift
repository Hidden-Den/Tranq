import SwiftUI

/// Содержимое окна справа от меню, кроме «Истории» и «Словаря»: один раздел настроек.
struct SettingsView: View {
    let section: AppSection
    @ObservedObject private var historyLock = HistoryLockCoordinator.shared

    var body: some View {
        switch section {
        case .history, .dictionary: EmptyView()
        case .recording: RecordingSection()
        case .editing: EditingSection()
        case .tone: ToneSection()
        case .recognition: RecognitionSection()
        case .processing: ProcessingSection()
        case .privacy:
            // Закрытия зовут долгоживущую службу: модель настроек захватывает их один раз.
            PrivacySection(lockState: historyLock.state,
                           presence: historyLock.presence,
                           launchNotice: historyLock.launchNotice,
                           eraseFailed: historyLock.lastEraseFailed,
                           onNoticeSeen: { historyLock.launchNotice = nil },
                           onEnable: { try await HistoryLockMigrator.shared.enable() },
                           onDisable: { try await HistoryLockMigrator.shared.disable() },
                           onExport: { try await HistoryExportAction.run() },
                           onErase: { historyLock.eraseHistory() })
        case .agents: AgentsSection()
        case .general: GeneralSection()
        }
    }
}
