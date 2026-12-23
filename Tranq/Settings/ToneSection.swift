import SwiftUI

/// Раздел «Тон»: каким тоном писать в приложении или на сайте.
struct ToneSection: View {
    @ObservedObject var store = DictationRuleStore.shared
    @State private var showingEditor = false

    var body: some View {
        SettingsPage(section: .tone) {
            UIPrimaryButton(title: "Добавить", icon: "plus") { showingEditor = true }
        } content: {
            SettingsGroup {
                ForEach(store.rules) { rule in
                    ToneRow(rule: rule, store: store)
                    SettingsDivider()
                }
                SettingsRow(store.rules.isEmpty ? "Все приложения" : "Остальные", subtitle: "Чистый текст без изменения тона") {}
            }
        }
        .sheet(isPresented: $showingEditor) { RuleEditorSheet() }
    }
}

private struct ToneRow: View {
    let rule: DictationRule
    let store: DictationRuleStore

    var body: some View {
        SettingsRow(title: Text(verbatim: rule.displayName), subtitle: toneText) {
            Toggle(rule.displayName, isOn: Binding(
                get: { rule.isEnabled },
                set: { newValue in
                    var changed = rule
                    changed.isEnabled = newValue
                    store.update(changed)
                }
            ))
            .labelsHidden()
            .toggleStyle(.ink)
            Button { store.remove(id: rule.id) } label: {
                Image(systemName: "trash")
                    .font(.ui(.body))
                    .foregroundColor(.uiMute)
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(Text("Удалить"))
            .accessibilityLabel(Text("Удалить"))
        }
    }

    private var toneText: Text {
        switch rule.tone {
        case .business: return Text("Деловой")
        case .casual: return Text("Живой")
        case .custom(let text): return Text(verbatim: text)
        }
    }
}
