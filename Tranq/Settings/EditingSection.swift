import SwiftUI

/// Раздел «Правка»: исправление выделенного и новый текст по просьбе.
struct EditingSection: View {
    @ObservedObject var preferences = AppPreferences.shared
    @ObservedObject var hotKey = HotKeySettings.shared

    private var modifier: EditModifier { EditModifier.effective(preferences.editModifier, for: hotKey.trigger) }
    private var available: [EditModifier] { EditModifier.available(for: hotKey.trigger) }
    private var isOn: Bool { modifier != .off }

    var body: some View {
        SettingsPage(section: .editing) {
            SettingsGroup {
                SettingsToggle("Исправить или написать", subtitle: "Без выделения появится новый текст", isOn: Binding(
                    get: { isOn },
                    set: { preferences.setEditing(enabled: $0) }
                ))
                .disabled(available.isEmpty)
                SettingsDivider()
                SettingsRow("Вместе с клавишей диктовки") {
                    if hotKey.isConfigured {
                        UIKeycap(hotKey.hotKeyName)
                        Text(verbatim: "+").font(.ui(.body)).foregroundColor(.uiMute)
                    }
                    UIDropdownPicker(selection: Binding(
                        get: { isOn ? modifier : EditModifier.effective(preferences.lastEditModifier, for: hotKey.trigger) },
                        set: { preferences.editModifier = $0 }
                    ), options: available.map { .init($0.title, value: $0) }, width: 130)
                }
                .disabled(!isOn)
                .opacity(isOn ? 1 : 0.4)
            }
            SettingsGroup("Пример") { EditingExample() }
        }
    }
}

/// Пример с теми же пометками, что в окне правки: убранное зачёркнуто, новое подсвечено.
struct EditingExample: View {
    private let old = String(localized: "Подними под в кубернетис и проверь ингресс.")
    private let new = String(localized: "Подними под в Kubernetes и проверь ingress.")

    var body: some View {
        let changes = EditDiff.changes(from: old, to: new)
        VStack(alignment: .leading, spacing: 12) {
            Text("Выделено").font(.ui(.footnote)).foregroundColor(.uiMute)
            Text(Self.marked(old, changes.removed, isRemoved: true))
            Label("«исправь термины»", systemImage: "mic").font(.ui(.body)).foregroundColor(.uiMute)
            Text(Self.marked(new, changes.added, isRemoved: false))
        }
        .font(.ui(.body))
        .foregroundColor(.uiInk)
        .padding(.horizontal, SettingsMetrics.rowPadding)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    static func marked(_ text: String, _ ranges: [NSRange], isRemoved: Bool) -> AttributedString {
        var result = AttributedString(text)
        for range in ranges {
            guard let source = Range(range, in: text),
                  let lower = AttributedString.Index(source.lowerBound, within: result),
                  let upper = AttributedString.Index(source.upperBound, within: result) else { continue }
            if isRemoved {
                result[lower..<upper].foregroundColor = .editRemoved
                result[lower..<upper].strikethroughStyle = .single
            } else {
                result[lower..<upper].backgroundColor = .editAddedFill
            }
        }
        return result
    }
}
