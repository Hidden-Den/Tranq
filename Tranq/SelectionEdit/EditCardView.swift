import SwiftUI
import AppKit

enum EditCardMetrics {
    static let width: CGFloat = 420
    static let padding: CGFloat = OverlayMetrics.framePadding
    static let headerHeight: CGFloat = 34
    static let footerHeight: CGFloat = 40
    static let textInset = CGSize(width: 16, height: 14)
    static let textWidth: CGFloat = width - padding * 2 - textInset.width * 2
    static let lineHeight: CGFloat = 22
    static let maxTextHeight: CGFloat = lineHeight * 14

    static func textHeight(_ text: String) -> CGFloat {
        let box = CGSize(width: textWidth, height: .greatestFiniteMagnitude)
        // Последняя пустая строка тоже занимает место: на ней стоит курсор
        let measured = NSAttributedString(string: text.hasSuffix("\n") ? text + " " : text, attributes: EditTextStyle.attributes(isOriginal: false))
            .boundingRect(with: box, options: [.usesLineFragmentOrigin, .usesFontLeading]).height
        return min(max(measured.rounded(.up), lineHeight), maxTextHeight)
    }

    static func height(_ text: String) -> CGFloat {
        padding * 2 + headerHeight + textHeight(text) + textInset.height * 2 + footerHeight
    }
}

enum EditTextStyle {
    static func attributes(isOriginal: Bool) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = EditCardMetrics.lineHeight
        paragraph.maximumLineHeight = EditCardMetrics.lineHeight
        return [
            .font: NSFont(name: "Inter-Regular", size: 14) ?? .systemFont(ofSize: 14),
            .foregroundColor: NSColor(isOriginal ? Color.uiMidGray : Color.uiInk),
            .paragraphStyle: paragraph
        ]
    }
}

/// Окно с результатом правки: подпись и кнопки на рамке, на подложке только текст.
struct EditCardView: View {
    @ObservedObject var model: EditCardModel

    private var shownText: String { model.showsOriginal ? model.proposal.selection.text : model.text }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Text("Выделение")
                    .font(.ui(.footnote, weight: .medium))
                    .foregroundColor(.uiMidGray)
                Spacer(minLength: 0)
                Button(action: { model.showsOriginal.toggle() }) {
                    Text("Исходный")
                        .font(.ui(.footnote, weight: .medium))
                        .foregroundColor(model.showsOriginal ? .uiInk : .uiMidGray)
                        .padding(.horizontal, 9)
                        .frame(height: 26)
                        .background(shape(9).fill(model.showsOriginal ? Color.uiSelection : .clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(model.showsOriginal ? .isSelected : [])
            }
            .padding(.leading, 8)
            .padding(.trailing, 4)
            .frame(height: EditCardMetrics.headerHeight)

            EditCardText(text: $model.text, original: model.showsOriginal ? model.proposal.selection.text : nil, marks: model.marks)
                .frame(width: EditCardMetrics.textWidth, height: EditCardMetrics.textHeight(shownText))
                .padding(.horizontal, EditCardMetrics.textInset.width)
                .padding(.vertical, EditCardMetrics.textInset.height)
                .background(shape(OverlayMetrics.bodyRadius).fill(Color.uiPanel))
                .overlay(shape(OverlayMetrics.bodyRadius).strokeBorder(Color.uiHairline, lineWidth: 1))

            HStack(spacing: 4) {
                Button(action: model.cancel) {
                    HStack(spacing: 7) {
                        Text("Отмена")
                        Text(verbatim: "esc").font(.ui(.caption, weight: .medium)).opacity(0.6)
                    }
                    .font(.ui(.body, weight: .medium))
                    .foregroundColor(.uiMidGray)
                    .padding(.horizontal, 10)
                    .frame(height: 32)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Spacer(minLength: 0)
                if model.isNotReplaced {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle")
                            .foregroundColor(.dynamic(light: "#C26A00", dark: "#F59E0B"))
                            .accessibilityHidden(true)
                        Text("Не заменено").foregroundColor(.uiMidGray)
                    }
                    .font(.ui(.footnote))
                }
                Button(action: model.confirm) {
                    HStack(spacing: 7) {
                        if model.isNotReplaced { Text("Копировать") } else { Text("Заменить") }
                        Text(verbatim: "↩").font(.ui(.caption, weight: .medium)).opacity(0.6)
                    }
                    .font(.ui(.body, weight: .medium))
                    .foregroundColor(.uiPanel)
                    .padding(.horizontal, 14)
                    .frame(height: 32)
                    .background(shape(11).fill(Color.uiInk))
                }
                .buttonStyle(.plain)
                .padding(.leading, 8)
            }
            .padding(.top, 4)
            .padding(.trailing, 2)
            .frame(height: EditCardMetrics.footerHeight)
        }
        .padding(EditCardMetrics.padding)
        .frame(width: EditCardMetrics.width)
        .background(shape(OverlayMetrics.frameRadius).fill(Color.uiWindow))
        .overlay(shape(OverlayMetrics.frameRadius).strokeBorder(Color.uiHairline, lineWidth: 1))
    }

    private func shape(_ radius: CGFloat) -> RoundedRectangle {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
    }
}

/// Текст с серыми пометками изменённых слов. Правится щелчком или через `Tab`.
struct EditCardText: NSViewRepresentable {
    @Binding var text: String
    /// Исходный текст: показывается вместо нового и не правится.
    let original: String?
    let marks: [NSRange]

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        guard let view = scrollView.documentView as? NSTextView else { return scrollView }
        view.delegate = context.coordinator
        view.drawsBackground = false
        view.isRichText = false
        view.allowsUndo = true
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isContinuousSpellCheckingEnabled = false
        view.setAccessibilityLabel(String(localized: "Выделение"))
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let view = scrollView.documentView as? NSTextView, let storage = view.textStorage else { return }
        context.coordinator.text = $text
        let attributes = EditTextStyle.attributes(isOriginal: original != nil)
        let shown = original ?? text
        view.isEditable = original == nil
        view.typingAttributes = attributes
        // Во время набора с клавиатуры текст в поле уже новый: замена сбросила бы курсор и отмену
        if view.string != shown {
            view.undoManager?.removeAllActions(withTarget: storage)
            storage.setAttributedString(NSAttributedString(string: shown, attributes: attributes))
        }
        guard !view.hasMarkedText() else { return }
        let whole = NSRange(location: 0, length: storage.length)
        storage.beginEditing()
        storage.setAttributes(attributes, range: whole)
        if original == nil {
            for mark in marks where NSMaxRange(mark) <= whole.length {
                storage.addAttribute(.backgroundColor, value: NSColor(Color.uiSelection), range: mark)
            }
        }
        storage.endEditing()
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var text: Binding<String>?

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView, view.isEditable else { return }
            text?.wrappedValue = view.string
        }
    }
}
