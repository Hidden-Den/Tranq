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

    /// Высота по более длинному из двух текстов: при переключении на исходный окно не двигается.
    static func bodyHeight(_ text: String, _ original: String) -> CGFloat {
        max(textHeight(text), textHeight(original)) + textInset.height * 2
    }

    static func height(_ text: String, _ original: String) -> CGFloat {
        padding * 2 + headerHeight + bodyHeight(text, original) + footerHeight
    }
}

enum EditTextStyle {
    /// Новое: зелёная подложка по размеру букв.
    static var added: [NSAttributedString.Key: Any] { [EditTextView.fill: NSColor(Color.editAddedFill)] }

    /// Убранное: красное и зачёркнутое, видно в исходном тексте.
    static var removed: [NSAttributedString.Key: Any] {
        [.foregroundColor: NSColor(Color.editRemoved), .strikethroughColor: NSColor(Color.editRemoved),
         .strikethroughStyle: NSUnderlineStyle.single.rawValue]
    }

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
    /// Новый текст: сравнивать не с чем, поэтому вкладок и пометок нет.
    private var isNew: Bool { model.proposal.selection.isCursor }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Text(isNew ? "Новый текст" : "Выделение")
                    .font(.ui(.footnote, weight: .medium))
                    .foregroundColor(.uiMidGray)
                Spacer(minLength: 0)
                if !isNew {
                    tab("Итог", isOriginal: false)
                    tab("Исходный", isOriginal: true)
                }
            }
            .padding(.leading, 8)
            .padding(.trailing, 4)
            .frame(height: EditCardMetrics.headerHeight)

            EditCardText(model: model)
                .frame(width: EditCardMetrics.width - EditCardMetrics.padding * 2,
                       height: EditCardMetrics.bodyHeight(model.text, model.proposal.selection.text))
                .clipShape(shape(OverlayMetrics.bodyRadius))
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
                        Text(isNew ? "Не вставлено" : "Не заменено").foregroundColor(.uiMidGray)
                    }
                    .font(.ui(.footnote))
                }
                Button(action: model.confirm) {
                    HStack(spacing: 7) {
                        if model.isNotReplaced { Text("Копировать") } else { Text(isNew ? "Вставить" : "Заменить") }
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

    /// Повторное нажатие оставляет выбранное: двойной щелчок не возвращает назад.
    private func tab(_ title: LocalizedStringKey, isOriginal: Bool) -> some View {
        let isSelected = model.showsOriginal == isOriginal
        return Button(action: { model.showsOriginal = isOriginal }) {
            Text(title)
                .font(.ui(.footnote, weight: .medium))
                .foregroundColor(isSelected ? .uiInk : .uiMidGray)
                .padding(.horizontal, 9)
                .frame(height: 26)
                .background(shape(9).fill(isSelected ? Color.uiSelection : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func shape(_ radius: CGFloat) -> RoundedRectangle {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
    }
}

extension Color {
    static let editAddedFill = dynamic(light: "#CFF3DB", dark: "#14442A")
    static let editRemoved = dynamic(light: "#C62828", dark: "#F87171")
}

/// Рисует подложку по размеру букв. Обычный цвет фона заливает строку целиком, и на нескольких строках пометки слипаются.
final class EditTextView: NSTextView {
    static let fill = NSAttributedString.Key("tranq.editFill")

    static func make() -> EditTextView {
        // Рисование подложки держится на NSLayoutManager, поэтому TextKit 1 выбран явно
        let storage = NSTextStorage(), manager = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        storage.addLayoutManager(manager)
        manager.addTextContainer(container)
        container.widthTracksTextView = true
        let view = EditTextView(frame: .zero, textContainer: container)
        view.isVerticallyResizable = true
        view.autoresizingMask = [.width]
        view.maxSize = CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        return view
    }

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard let storage = textStorage, let manager = layoutManager, let container = textContainer else { return }
        storage.enumerateAttribute(Self.fill, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            guard let color = value as? NSColor else { return }
            let glyphs = manager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            manager.enumerateLineFragments(forGlyphRange: glyphs) { _, _, _, line, _ in
                let part = NSIntersectionRange(glyphs, line)
                guard part.length > 0 else { return }
                let box = manager.boundingRect(forGlyphRange: part, in: container)
                let font = storage.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont ?? .systemFont(ofSize: 14)
                let baseline = manager.lineFragmentRect(forGlyphAt: part.location, effectiveRange: nil).minY + manager.location(forGlyphAt: part.location).y
                let pill = CGRect(x: box.minX - 2, y: baseline - font.ascender + 0.5, width: box.width + 4, height: font.ascender - font.descender)
                    .offsetBy(dx: self.textContainerOrigin.x, dy: self.textContainerOrigin.y)
                color.setFill()
                NSBezierPath(roundedRect: pill, xRadius: 4, yRadius: 4).fill()
            }
        }
    }
}

/// Полоса прокрутки всегда поверх текста. С мышью macOS показывает постоянную полосу: она забирает ширину,
/// текст переносится на лишнюю строку и перестаёт помещаться в рассчитанную высоту.
final class EditScrollView: NSScrollView {
    /// Новый текст показывается с начала, но только когда размеры уже известны.
    var opensAtTop = false { didSet { if opensAtTop { needsLayout = true } } }

    override var scrollerStyle: NSScroller.Style {
        get { .overlay }
        set { super.scrollerStyle = .overlay }
    }

    override func layout() {
        super.layout()
        guard opensAtTop, bounds.height > 0 else { return }
        opensAtTop = false
        contentView.scroll(to: .zero)
        reflectScrolledClipView(contentView)
        if let documentView, documentView.frame.height > bounds.height { flashScrollers() }
    }
}

/// Текст результата с цветными правками. Правится щелчком или через `Tab`.
struct EditCardText: NSViewRepresentable {
    @ObservedObject var model: EditCardModel

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = EditScrollView()
        scrollView.scrollerStyle = .overlay
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        let view = EditTextView.make()
        scrollView.documentView = view
        view.delegate = context.coordinator
        view.drawsBackground = false
        view.isRichText = false
        view.allowsUndo = true
        // Отступ прокручивается вместе с текстом: длинный текст доходит до края подложки, и видно, что он продолжается
        view.textContainerInset = EditCardMetrics.textInset
        view.textContainer?.lineFragmentPadding = 0
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isContinuousSpellCheckingEnabled = false
        view.setAccessibilityLabel(model.proposal.selection.isCursor ? String(localized: "Новый текст") : String(localized: "Выделение"))
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let view = scrollView.documentView as? EditTextView, let storage = view.textStorage else { return }
        context.coordinator.text = $model.text
        let isOriginal = model.showsOriginal
        let plain = EditTextStyle.attributes(isOriginal: isOriginal)
        view.isEditable = !isOriginal
        view.typingAttributes = plain
        guard !view.hasMarkedText() else { return }

        let shown = isOriginal ? model.proposal.selection.text : model.text
        // Во время набора текст в поле уже новый: замена сбросила бы курсор и отмену
        let isReplaced = view.string != shown
        if isReplaced {
            view.undoManager?.removeAllActions(withTarget: storage)
            storage.setAttributedString(NSAttributedString(string: shown, attributes: plain))
        }
        storage.beginEditing()
        storage.setAttributes(plain, range: NSRange(location: 0, length: storage.length))
        for range in isOriginal ? model.removedMarks : model.marks where NSMaxRange(range) <= storage.length {
            storage.addAttributes(isOriginal ? EditTextStyle.removed : EditTextStyle.added, range: range)
        }
        storage.endEditing()
        if isReplaced { (scrollView as? EditScrollView)?.opensAtTop = true }
        view.needsDisplay = true
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var text: Binding<String>?

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView, view.isEditable else { return }
            text?.wrappedValue = view.string
        }
    }
}
