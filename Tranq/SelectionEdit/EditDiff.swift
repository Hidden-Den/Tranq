import Foundation

/// Какие слова нового текста изменились. По ним окно подкладывает серый фон.
enum EditDiff {
    /// Места изменённых слов в `new`. Пусто, если изменилось больше половины: сплошные пометки не помогают.
    static func changedRanges(from old: String, to new: String) -> [NSRange] {
        let before = words(old).map(\.text)
        let after = words(new)
        guard !after.isEmpty else { return [] }

        // Наибольшая общая последовательность слов: порядок важен, поэтому сравнение множеств не годится
        var length = Array(repeating: Array(repeating: 0, count: after.count + 1), count: before.count + 1)
        for i in before.indices.reversed() {
            for j in after.indices.reversed() {
                length[i][j] = before[i] == after[j].text ? length[i + 1][j + 1] + 1 : max(length[i + 1][j], length[i][j + 1])
            }
        }
        var changed: [NSRange] = []
        var (i, j) = (0, 0)
        while j < after.count {
            if i < before.count, before[i] == after[j].text {
                i += 1; j += 1
            } else if i < before.count, length[i + 1][j] >= length[i][j + 1] {
                i += 1
            } else {
                changed.append(after[j].range)
                j += 1
            }
        }
        return changed.count * 2 > after.count ? [] : changed
    }

    private static func words(_ text: String) -> [(text: Substring, range: NSRange)] {
        text.split(whereSeparator: \.isWhitespace).map { ($0, NSRange($0.startIndex..<$0.endIndex, in: text)) }
    }
}
