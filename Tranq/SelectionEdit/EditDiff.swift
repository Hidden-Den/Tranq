import Foundation

/// Что изменилось в тексте. По этому окно показывает правки цветом.
enum EditDiff {
    /// Места нового в `new` и убранного в `old`.
    struct Changes: Equatable {
        var added: [NSRange] = []
        var removed: [NSRange] = []
    }

    /// Предел таблицы сравнения. Обычный текст в 2500 знаков укладывается с запасом, а таблица CSV или код
    /// из одних знаков заняли бы главный поток надолго: такой текст показывается без пометок.
    static let maxCells = 1_000_000

    /// Пусто, если текст переписан почти целиком: сплошной цвет не помогает.
    static func changes(from old: String, to new: String) -> Changes {
        let before = tokens(old), after = tokens(new)
        // Одинаковые начало и конец в таблицу не входят
        var start = 0
        while start < min(before.count, after.count), before[start].text == after[start].text { start += 1 }
        var tail = 0
        while tail < min(before.count, after.count) - start,
              before[before.count - 1 - tail].text == after[after.count - 1 - tail].text { tail += 1 }
        let oldPart = Array(before[start..<(before.count - tail)]), newPart = Array(after[start..<(after.count - tail)])
        guard oldPart.count * newPart.count <= maxCells else { return Changes() }

        var result = Changes()
        var changedWords = 0
        let width = newPart.count + 1
        // Наибольшая общая последовательность: порядок важен, поэтому сравнение множеств не годится
        var length = [Int32](repeating: 0, count: (oldPart.count + 1) * width)
        for i in oldPart.indices.reversed() {
            for j in newPart.indices.reversed() {
                length[i * width + j] = oldPart[i].text == newPart[j].text
                    ? length[(i + 1) * width + j + 1] + 1
                    : max(length[(i + 1) * width + j], length[i * width + j + 1])
            }
        }
        var (i, j) = (0, 0)
        while i < oldPart.count || j < newPart.count {
            if i < oldPart.count, j < newPart.count, oldPart[i].text == newPart[j].text {
                i += 1; j += 1
            } else if i < oldPart.count, j == newPart.count || length[(i + 1) * width + j] >= length[i * width + j + 1] {
                result.removed.append(oldPart[i].range)
                i += 1
            } else {
                result.added.append(newPart[j].range)
                if newPart[j].isWord { changedWords += 1 }
                j += 1
            }
        }
        guard changedWords * 10 <= after.filter(\.isWord).count * 7 else { return Changes() }
        return Changes(added: joined(result.added, in: new), removed: joined(result.removed, in: old))
    }

    /// Соседние пометки через пробел читаются одной.
    private static func joined(_ ranges: [NSRange], in text: String) -> [NSRange] {
        let source = text as NSString
        return ranges.reduce(into: []) { result, range in
            guard let last = result.last else { return result.append(range) }
            let between = source.substring(with: NSRange(location: NSMaxRange(last), length: range.location - NSMaxRange(last)))
            if between.allSatisfy({ $0 == " " }) { result[result.count - 1] = NSUnionRange(last, range) } else { result.append(range) }
        }
    }

    private struct Token {
        let text: Substring
        let range: NSRange
        let isWord: Bool
    }

    /// Слова и знаки препинания по отдельности: из-за добавленной запятой слово не считается изменённым.
    private static func tokens(_ text: String) -> [Token] {
        var result: [Token] = []
        var index = text.startIndex
        while index < text.endIndex {
            let start = index
            let isMark = { (c: Character) in c.isPunctuation && c != "-" }
            if text[index].isWhitespace { index = text.index(after: index); continue }
            let isWord = !isMark(text[index])
            index = text.index(after: index)
            if isWord { while index < text.endIndex, !text[index].isWhitespace, !isMark(text[index]) { index = text.index(after: index) } }
            result.append(Token(text: text[start..<index], range: NSRange(start..<index, in: text), isWord: isWord))
        }
        return result
    }
}
