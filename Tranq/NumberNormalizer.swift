import Foundation

public struct NumberNormalizer {

    private static let units: [String: Int] = [
        "ноль": 0, "нуль": 0,
        "один": 1, "одна": 1, "одно": 1, "одного": 1, "одному": 1, "одним": 1, "одном": 1,
        "два": 2, "две": 2, "двух": 2, "двум": 2, "двумя": 2,
        "три": 3, "трех": 3, "трёх": 3, "трем": 3, "трём": 3, "тремя": 3,
        "четыре": 4, "четырех": 4, "четырёх": 4, "четырем": 4, "четырём": 4, "четырьмя": 4,
        "пять": 5, "пяти": 5, "пятью": 5,
        "шесть": 6, "шести": 6, "шестью": 6,
        "семь": 7, "семи": 7, "семью": 7,
        "восемь": 8, "восьми": 8, "восемью": 8,
        "девять": 9, "девяти": 9, "девятью": 9
    ]

    private static let teens: [String: Int] = [
        "десять": 10, "десяти": 10, "десятью": 10,
        "одиннадцать": 11, "одиннадцати": 11,
        "двенадцать": 12, "двенадцати": 12,
        "тринадцать": 13, "тринадцати": 13,
        "четырнадцать": 14, "четырнадцати": 14,
        "пятнадцать": 15, "пятнадцати": 15,
        "шестнадцать": 16, "шестнадцати": 16,
        "семнадцать": 17, "семнадцати": 17,
        "восемнадцать": 18, "восемнадцати": 18,
        "девятнадцать": 19, "девятнадцати": 19
    ]

    private static let tens: [String: Int] = [
        "двадцать": 20, "двадцати": 20,
        "тридцать": 30, "тридцати": 30,
        "сорок": 40, "сорока": 40,
        "пятьдесят": 50, "пятидесяти": 50,
        "шестьдесят": 60, "шестидесяти": 60,
        "семьдесят": 70, "семидесяти": 70,
        "восемьдесят": 80, "восьмидесяти": 80,
        "девяносто": 90, "девяноста": 90
    ]

    private static let hundreds: [String: Int] = [
        "сто": 100, "ста": 100,
        "двести": 200, "двухсот": 200,
        "триста": 300, "трехсот": 300, "трёхсот": 300,
        "четыреста": 400, "четырехсот": 400, "четырёхсот": 400,
        "пятьсот": 500, "пятисот": 500,
        "шестьсот": 600, "шестисот": 600,
        "семьсот": 700, "семисот": 700,
        "восемьсот": 800, "восьмисот": 800,
        "девятьсот": 900, "девятисот": 900
    ]

    private static let scales: [String: Int] = [
        "тысяча": 1000, "тысячи": 1000, "тысяч": 1000,
        "миллион": 1_000_000, "миллиона": 1_000_000, "миллионов": 1_000_000,
        "миллиард": 1_000_000_000, "миллиарда": 1_000_000_000, "миллиардов": 1_000_000_000
    ]

    private static let ordinals: [String: Int] = [
        "первый": 1, "первого": 1, "первом": 1, "первая": 1, "первое": 1, "первую": 1,
        "второй": 2, "второго": 2, "втором": 2, "вторая": 2, "второе": 2, "вторую": 2,
        "третий": 3, "третьего": 3, "третьем": 3, "третья": 3, "третье": 3, "третью": 3,
        "четвертый": 4, "четвертого": 4, "четвертом": 4, "четвертая": 4, "четвертое": 4,
        "пятый": 5, "пятого": 5, "пятом": 5, "пятая": 5, "пятое": 5,
        "шестой": 6, "шестого": 6, "шестом": 6, "шестая": 6, "шестое": 6,
        "седьмой": 7, "седьмого": 7, "седьмом": 7, "седьмая": 7, "седьмое": 7,
        "восьмой": 8, "восьмого": 8, "восьмом": 8, "восьмая": 8, "восьмое": 8,
        "девятый": 9, "девятого": 9, "девятом": 9, "девятая": 9, "девятое": 9,
        "десятый": 10, "десятого": 10, "десятом": 10, "десятая": 10, "десятое": 10,
        "одиннадцатый": 11, "одиннадцатого": 11,
        "двенадцатый": 12, "двенадцатого": 12,
        "тринадцатый": 13, "тринадцатого": 13,
        "четырнадцатый": 14, "четырнадцатого": 14,
        "пятнадцатый": 15, "пятнадцатого": 15,
        "шестнадцатый": 16, "шестнадцатого": 16,
        "семнадцатый": 17, "семнадцатого": 17,
        "восемнадцатый": 18, "восемнадцатого": 18,
        "девятнадцатый": 19, "девятнадцатого": 19,
        "двадцатый": 20, "двадцатого": 20,
        "тридцатый": 30, "тридцатого": 30
    ]

    private static let fractionWords: Set<String> = ["полтора", "полторы", "пол"]

    private static let monthNames: Set<String> = [
        "января", "февраля", "марта", "апреля", "мая", "июня",
        "июля", "августа", "сентября", "октября", "ноября", "декабря"
    ]

    /// Значение порядкового числительного: «первая» даёт 1, иначе `nil`.
    public static func ordinalValue(_ word: String) -> Int? {
        ordinals[word.lowercased()]
    }

    /// Формы слова «один». Одно такое слово чаще значит «некий» или «тот же»: «одно и то же»,
    /// «один из», «ещё одна история». GigaAM v4 сам пишет счёт цифрами, а слова оставляет словами.
    private static let oneForms: Set<String> = ["один", "одна", "одно", "одного", "одному", "одним", "одном"]

    /// Преобразование словесных числительных в цифры.
    /// - Parameter keepLoneOne: одиночное «один» в любой форме остаётся словом. Так делает этап 1;
    ///   валидатор сравнивает числа без этого исключения, чтобы «одно» и «1» совпадали.
    public static func normalize(_ text: String, keepLoneOne: Bool = false) -> String {
        guard !text.isEmpty else { return text }

        // Токенизация с сохранением пунктуации
        let tokens = tokenize(text)
        var resultTokens: [String] = []
        // Разделитель перед каждым выходным токеном: перевод строки между абзацами
        // остаётся на месте, иначе этап 1 терял бы абзацы
        var separators: [String] = []
        func emit(_ text: String, from index: Int) {
            separators.append(tokens[index].separator)
            resultTokens.append(text)
        }
        var i = 0
        // Счёт подряд решает только этап 1: валидатор сравнивает числа, ему нужны цифры
        let counts = keepLoneOne ? countingRuns(tokens) : []

        while i < tokens.count {
            // 0. Счёт «раз, два, три» целиком словами: у «раз» нет цифры, и ряд вышел бы смешанным
            if let count = counts.first(where: { $0.range.lowerBound == i }) {
                for k in count.range {
                    let value = valueOfWord(tokens[k].word.lowercased())
                    emit(count.spelled ? tokens[k].raw : value.map { "\($0)\(tokens[k].trailingPunctuation)" } ?? tokens[k].raw, from: k)
                }
                i = count.range.upperBound
                continue
            }

            let token = tokens[i]
            let lower = token.word.lowercased()

            // 1. Проверяем, не является ли это датой перед месяцем (например: "двадцать шестого мая")
            if let dateRange = tryParseDate(tokens: tokens, startIndex: i) {
                emit(dateRange.formatted, from: i)
                i = dateRange.nextIndex
                continue
            }

            // 2. Проверяем время (например: "пятнадцать тридцать")
            if let timeRange = tryParseTime(tokens: tokens, startIndex: i) {
                emit(timeRange.formatted, from: i)
                i = timeRange.nextIndex
                continue
            }

            // 3. Проверяем составное число
            if let firstRank = getRank(lower) {
                var numberTokens: [(val: Int, scale: Bool)] = []
                var j = i
                var lastRank = firstRank

                while j < tokens.count {
                    let w = tokens[j].word.lowercased()
                    guard let rank = getRank(w) else { break }

                    if j > i && !canFollow(prev: lastRank, next: rank) {
                        break
                    }

                    if let s = scales[w] {
                        numberTokens.append((s, true))
                    } else if let v = valueOfWord(w) {
                        numberTokens.append((v, false))
                    }

                    lastRank = rank
                    let hasPunct = !tokens[j].trailingPunctuation.isEmpty
                    j += 1
                    if hasPunct {
                        break
                    }
                }

                // Порядковые вне дат остаются словами: «вторую кандидатку» не «2 кандидатку».
                // Иначе модель читает цифру как количество и пишет «двух кандидаток».
                let words = tokens[i..<j].map { $0.word.lowercased() }
                let hasOrdinal = words.contains { ordinals[$0] != nil }
                // «Полтора миллиона» — не «полтора 1000000»
                let previous = i > 0 ? tokens[i - 1].word.lowercased() : ""
                let loneScaleAfterFraction = words.allSatisfy { scales[$0] != nil } && fractionWords.contains(previous)
                let loneOne = keepLoneOne && words.count == 1 && oneForms.contains(words[0])
                if hasOrdinal || loneScaleAfterFraction || loneOne {
                    for k in i..<j { emit(tokens[k].raw, from: k) }
                    i = j
                    continue
                }

                if !numberTokens.isEmpty {
                    let total = calculateCompoundValue(numberTokens)
                    let trailingPunct = tokens[j - 1].trailingPunctuation
                    emit("\(total)\(trailingPunct)", from: i)
                    i = j
                    continue
                }
            }

            // 4. Обычное слово
            emit(token.raw, from: i)
            i += 1
        }

        return zip(separators, resultTokens).enumerated()
            .map { index, pair in index == 0 ? pair.1 : pair.0 + pair.1 }
            .joined()
    }

    // MARK: - Счёт подряд

    /// Ряды счёта вслух от единицы: числа идут по одному и растут на один. С «раз» ряд остаётся
    /// словами, с «один» весь пишется цифрами. Ряд короче трёх слов это обычная речь:
    /// «ещё раз, два файла», «остался один, два ушли». «Раз, два» считается, только если это вся фраза.
    private static func countingRuns(_ tokens: [Token]) -> [(range: Range<Int>, spelled: Bool)] {
        var runs: [(range: Range<Int>, spelled: Bool)] = []
        var start = 0
        while start < tokens.count {
            let first = tokens[start].word.lowercased()
            guard first == "раз" || first == "один" else { start += 1; continue }
            var end = start + 1
            while end < tokens.count, units[tokens[end].word.lowercased()] ?? teens[tokens[end].word.lowercased()] == end - start + 1,
                  !tokens[end].separator.contains(where: \.isNewline),
                  !tokens[end - 1].trailingPunctuation.contains(where: ".?!…".contains) {
                end += 1
            }
            let isWhole = start == 0 && end == tokens.count && end - start == 2
            if end - start >= 3 || (isWhole && first == "раз") {
                runs.append((start..<end, first == "раз"))
                start = end
            } else {
                start += 1
            }
        }
        return runs
    }

    // MARK: - Вспомогательные методы парсинга

    private struct Token {
        let raw: String
        let word: String
        let trailingPunctuation: String
        /// Пробелы перед словом: один пробел, либо переводы строк как в исходном тексте
        let separator: String
    }

    private static func tokenize(_ text: String) -> [Token] {
        var tokens: [Token] = []
        var gap = ""
        var raw = ""
        func flush() {
            guard !raw.isEmpty else { return }
            var cleanWord = raw
            var punct = ""
            while let last = cleanWord.last, last.isPunctuation {
                punct.insert(cleanWord.removeLast(), at: punct.startIndex)
            }
            // Пробелы схлопываются в один, переводы строк остаются как были
            let separator = gap.contains(where: \.isNewline) ? gap.filter(\.isNewline) : " "
            tokens.append(Token(raw: raw, word: cleanWord, trailingPunctuation: punct, separator: separator))
            raw = ""
            gap = ""
        }
        for char in text {
            if char.isWhitespace {
                flush()
                gap.append(char)
            } else {
                raw.append(char)
            }
        }
        flush()
        return tokens
    }

    private enum NumRank: Int {
        case unit = 1
        case teen = 2
        case ten = 3
        case hundred = 4
        case scale = 5
    }

    private static func getRank(_ word: String) -> NumRank? {
        if scales[word] != nil { return .scale }
        if hundreds[word] != nil { return .hundred }
        if tens[word] != nil { return .ten }
        if teens[word] != nil { return .teen }
        if units[word] != nil || ordinals[word] != nil { return .unit }
        return nil
    }

    private static func canFollow(prev: NumRank, next: NumRank) -> Bool {
        if next == .scale { return true }
        if prev == .scale { return true }
        if prev == .hundred && (next == .ten || next == .teen || next == .unit) { return true }
        if prev == .ten && next == .unit { return true }
        return false
    }

    private static func valueOfWord(_ word: String) -> Int? {
        units[word] ?? teens[word] ?? tens[word] ?? hundreds[word] ?? ordinals[word]
    }

    private static func calculateCompoundValue(_ tokens: [(val: Int, scale: Bool)]) -> Int {
        var total = 0
        var current = 0

        for t in tokens {
            if t.scale {
                if current == 0 { current = 1 }
                total += current * t.val
                current = 0
            } else {
                current += t.val
            }
        }
        total += current
        return total
    }

    private static func tryParseDate(tokens: [Token], startIndex: Int) -> (formatted: String, nextIndex: Int)? {
        guard startIndex < tokens.count else { return nil }

        // Ищем паттерны:
        // [число_слово] [порядковое_число] [месяц] -> "26 мая"
        // или [порядковое_число] [месяц] -> "5 мая"
        var candidateNumbers: [Int] = []
        var j = startIndex

        while j < tokens.count && j < startIndex + 3 {
            let lower = tokens[j].word.lowercased()
            if monthNames.contains(lower) {
                // Если перед месяцем были числа
                if !candidateNumbers.isEmpty {
                    let day = candidateNumbers.reduce(0, +)
                    if day >= 1 && day <= 31 {
                        let punct = tokens[j].trailingPunctuation
                        return ("\(day) \(tokens[j].word)\(punct)", j + 1)
                    }
                }
                return nil
            } else if let v = tens[lower] ?? units[lower] ?? teens[lower] ?? ordinals[lower] {
                candidateNumbers.append(v)
                j += 1
            } else {
                break
            }
        }
        return nil
    }

    private static func tryParseTime(tokens: [Token], startIndex: Int) -> (formatted: String, nextIndex: Int)? {
        guard startIndex + 1 < tokens.count else { return nil }
        let hWord = tokens[startIndex].word.lowercased()
        let mWord = tokens[startIndex + 1].word.lowercased()

        // Числа вида tens + units (например "двадцать пять") — это число 25, а не время 20:05!
        if tens[hWord] != nil && units[mWord] != nil {
            return nil
        }

        let hourVal = tens[hWord] ?? teens[hWord] ?? units[hWord]
        let minVal = tens[mWord] ?? teens[mWord]

        if let h = hourVal, let m = minVal, h >= 0 && h <= 23 && m >= 10 && m <= 59 {
            let punct = tokens[startIndex + 1].trailingPunctuation
            return ("\(h):\(m)\(punct)", startIndex + 2)
        }
        return nil
    }
}
