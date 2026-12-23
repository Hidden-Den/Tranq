import Testing
import AppKit
import SwiftUI
@testable import Tranq

/// Настоящее окно карточки, без показа на экране.
@MainActor
struct EditCardLayoutTests {
    static let old = "ну вот смотри я тут подумал что нам наверное надо бы перенести встречу с командой найма на четверг потому что в среду у меня уже стоит созвон с подрядчиками и он скорее всего затянется часа на два а то и больше и еще надо чтобы Марина подготовила отчет по воронке за декабрь и скинула его всем заранее чтобы мы не тратили время на встрече"
    static let new = "Давайте перенесём встречу с командой найма на четверг: в среду у меня созвон с подрядчиками, он скорее всего затянется часа на два. Ещё надо, чтобы Марина подготовила отчёт по воронке за декабрь и скинула его всем заранее, чтобы мы не тратили время на встрече."

    static let typoOld = "привет скинь пожалуста отчет по найму до пятницы а то мне его еще смотреть и сводить с бюджетом. если не успеваеш то напиши я перенесу созвон с финансами на понедельник там ничего срочного нет"
    static let typoNew = "Привет, скинь, пожалуйста, отчёт по найму до пятницы, а то мне его ещё смотреть и сводить с бюджетом. Если не успеваешь, то напиши, я перенесу созвон с финансами на понедельник, там ничего срочного нет."

    /// Высота окна рассчитана верно: текст виден целиком, а длинный прокручивается, полосы прокрутки его не сдвигают.
    @Test(arguments: [1, 3, 6]) func textFitsTheCard(copies: Int) throws {
        let text = Array(repeating: Self.typoNew, count: copies).joined(separator: "\n\n")
        let model = EditCardModel(proposal: .init(selection: .init(text: Self.typoOld, target: .init(pid: 1, bundleIdentifier: nil, appName: "Т")), command: "к", result: text),
                                  replace: { _ in false }, onClose: { _ in })
        let panel = EditCardPresenter.shared.makePanel(model)
        for (isOriginal, shown) in [(false, text), (true, Self.typoOld), (false, text)] {
            model.showsOriginal = isOriginal
            panel.setFrame(CGRect(x: 0, y: 0, width: EditCardMetrics.width, height: EditCardMetrics.height(shown)), display: false)
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            let host = try #require(panel.contentView)
            host.layoutSubtreeIfNeeded()
            func find(_ view: NSView) -> EditTextView? { (view as? EditTextView) ?? view.subviews.lazy.compactMap(find).first }
            let view = try #require(find(host)), scroll = try #require(view.enclosingScrollView)
            let manager = try #require(view.layoutManager), container = try #require(view.textContainer)
            manager.ensureLayout(for: container)
            #expect(view.string == shown)
            #expect(scroll.frame.width == EditCardMetrics.width - EditCardMetrics.padding * 2)
            let needed = manager.usedRect(for: container).height + EditCardMetrics.textInset.height * 2
            #expect(scroll.contentView.bounds.origin == .zero)
            #expect(container.size.width == EditCardMetrics.textWidth)
            #expect(copies > 2 && !isOriginal ? needed > scroll.frame.height : needed <= scroll.frame.height + 1)
        }
    }
}
