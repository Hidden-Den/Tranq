import Foundation

/// Что изменилось в тексте. По этому окно показывает правки цветом.
enum EditDiff {
    /// Места нового в `new`. Пусто, если текст переписан почти целиком: сплошной цвет не помогает.
    static func changedRanges(from old: String, to new: String) -> [NSRange] {
        compare(old, new).map { joined($0.added, in: new) } ?? []
    }

    /// Места убранного в `old`.
    static func removedRanges(from old: String, to new: String) -> [NSRange] {
        compare(old, new).map { joined($0.removed, in: old) } ?? []
    }

    // MARK: - Сравнение

    private struct Comparison {
        var added: [NSRange] = []
        var removed: [NSRange] = []
    }

    private static func compare(_ old: String, _ new: String) -> Comparison? {
        let before = tokens(old), after = tokens(new)
        guard !after.isEmpty else { return nil }
        // Наибольшая общая последовательность: порядок важен, поэтому сравнение множеств не годится
        var length = Array(repeating: Array(repeating: 0, count: after.count + 1), count: before.count + 1)
        for i in before.indices.reversed() {
            for j in after.indices.reversed() {
                length[i][j] = before[i].text == after[j].text ? length[i + 1][j + 1] + 1 : max(length[i + 1][j], length[i][j + 1])
            }
        }
        var result = Comparison()
        var (i, j, changedWords) = (0, 0, 0)
        while i < before.count || j < after.count {
            if i < before.count, j < after.count, before[i].text == after[j].text {
                i += 1; j += 1
            } else if i < before.count, j == after.count || length[i + 1][j] >= length[i][j + 1] {
                result.removed.append(before[i].range)
                i += 1
            } else {
                result.added.append(after[j].range)
                if after[j].isWord { changedWords += 1 }
                j += 1
            }
        }
        let words = after.filter(\.isWord).count
        return changedWords * 10 > words * 7 ? nil : result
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
