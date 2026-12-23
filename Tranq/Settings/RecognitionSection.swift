import SwiftUI

/// Раздел «Распознавание»: модель речи и её файл.
struct RecognitionSection: View {
    @ObservedObject var models = ModelStore.shared

    var body: some View {
        SettingsPage(section: .recognition) {
            SettingsGroup {
                SettingsRow("Язык и модель") {
                    UIDropdownPicker(selection: Binding(
                        get: { models.activeModelID },
                        set: { models.activeModelID = $0 }
                    ), options: ModelStore.catalog.map { .init(LocalizedStringKey($0.name), value: $0.id) }, width: 260)
                }
                if let model = models.model(named: models.activeModelID) {
                    SettingsDivider()
                    ModelFileRow(sizeMB: model.sizeMB, subtitle: "Работает без сети", state: state(of: model),
                                 onDownload: { models.download(model.id) },
                                 onCancel: { models.cancel() },
                                 onDelete: { models.remove(model.id) })
                }
            }
        }
    }

    /// Встроенная модель идёт вместе с приложением: удалить её нельзя.
    private func state(of model: RecognitionModel) -> ModelFileRow.FileState {
        if models.downloadingID == model.id {
            return .downloading(progress: models.downloadProgress, status: models.downloadStatus)
        }
        return model.isBundled || models.isDownloaded(model.id) ? .installed(canDelete: !model.isBundled) : .missing
    }
}
