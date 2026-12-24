import Foundation

/// Правки ответа модели на уровне очистки: возвращает потерянные слова со смыслом и снимает
/// то, чего говорящий не произносил. Разбор диктовок 24.12.2026: Gemma изредка выкидывает «уже»
/// и «разве», теряет хвост «и нет?» и вместо «типа» пишет «например».
///
/// Правится кодом, а не промптом: добавки к промпту ухудшают удаление паразитов. Каждая правка
/// срабатывает, только если соседние слова ответа остались на своих местах. Где модель
/// перестроила фразу, её текст не трогается.
enum MeaningRestorer {
    static func restore(_ output: String, input: String, level: CleanupLevel) -> String {
        guard level == .clean else { return output }
        let withTail = restoringQuestionTail(output, input: input)
        return removingInventions(restoringDroppedWords(withTail, input: input), input: input)
    }

    // MARK: - Потерянные слова

    /// Слова, которые меняют смысл и паразитами не бывают. «Сейчас», «наверное» и «никак»
    /// сюда не входят: в замере 302 кусков модель убирала их по делу, как повтор или заминку.
    private static let meaningWords: Set<String> = ["уже", "еще", "разве", "тоже", "также", "даже", "только"]

    /// Паразиты, которые могли стоять рядом с потерянным словом: «я бы ещё, ну, поменял».
    private static let neighbourFillers: Set<String> = ["ну", "вот", "там", "короче", "типа"]

    /// На сколько слов вокруг ищется то же слово: рядом с оставшимся потерянное было повтором.
    private static let repeatWindow = 6

    /// Возвращает одиночное слово со смыслом, если слова до и после него в ответе стоят подряд.
    static func restoringDroppedWords(_ output: String, input: String) -> String {
        let spoken = words(input), written = words(output)
        guard !spoken.isEmpty, !written.isEmpty else { return output }
        let matches = matched(spoken, written)
        var insertions: [(at: String.Index, text: String)] = []

        for index in spoken.indices.dropFirst() where matches[index] == nil && meaningWords.contains(spoken[index].key) {
            // Слово идёт сразу за сохранённым, без знака между ними: иначе это начало другой мысли
            guard let before = matches[index - 1],
                  input[spoken[index - 1].range.upperBound..<spoken[index].range.lowerBound].allSatisfy(\.isWhitespace)
            else { continue }
            var next = index + 1
            while next < spoken.count, matches[next] == nil, neighbourFillers.contains(spoken[next].key) { next += 1 }
            let after = next < spoken.count ? matches[next] : written.count
            guard after == before + 1 else { continue }
            let near = written[max(0, before - repeatWindow)..<min(written.count, before + repeatWindow + 1)]
            guard !near.contains(where: { $0.key == spoken[index].key }) else { continue }
            let word = input[spoken[index].range]
            let end = written[before].range.upperBound
            if before + 1 < written.count, output[end..<written[before + 1].range.lowerBound].contains(where: \.isPunctuation),
               input[spoken[index].range.upperBound..<spoken[next].range.lowerBound].allSatisfy(\.isWhitespace) {
                // Знак поставила модель: «сделал ещё осталось» это «сделал, ещё осталось».
                // После точки пришлось бы менять и регистр, такой ответ не трогается
                guard output[written[before + 1].range.lowerBound].isLowercase else { continue }
                insertions.append((written[before + 1].range.lowerBound, word + " "))
            } else {
                insertions.append((end, " " + word))
            }
        }

        var result = output
        for insertion in insertions.reversed() { result.insert(contentsOf: insertion.text, at: insertion.at) }
        return result
    }

    // MARK: - Хвост вопроса

    /// Возвращает «и нет?» и «или нет?» в конец вопроса: без него «меняется, когда экран тёмный
    /// и нет?» спрашивает другое. С частицей «ли» модель уже задала тот же вопрос.
    static func restoringQuestionTail(_ output: String, input: String) -> String {
        let spoken = words(input), written = words(output)
        guard spoken.count >= 3, !written.isEmpty else { return output }
        let matches = matched(spoken, written)

        for index in spoken.indices.dropFirst(2).reversed()
        where spoken[index].key == "нет" && ["и", "или"].contains(spoken[index - 1].key) {
            guard input[spoken[index].range.upperBound...].hasPrefix("?"),
                  matches[index] == nil, let before = matches[index - 2] else { continue }
            // Дальше в ответе идёт то же, что в речи. Иначе слова переставлены, и хвост разорвал бы предложение
            guard continues(after: before, tail: index, spoken: spoken, matches: matches, count: written.count) else { continue }
            // Модель могла поставить хвост сама, но в другом месте предложения
            let near = written[max(0, before - 8)..<min(written.count, before + 3)]
            guard !near.contains(where: { $0.key == "ли" || $0.key == "нет" }) else { continue }

            var result = output
            let start = written[before].range.upperBound
            let rest = output[start...].drop { ",.?!…".contains($0) }
            var tail = String(rest)
            // Хвост закончил предложение: следующее слово начинает новое
            if let letter = tail.firstIndex(where: { !$0.isWhitespace }) {
                tail.replaceSubrange(letter...letter, with: tail[letter].uppercased())
            }
            let phrase = input[spoken[index - 1].range.lowerBound..<spoken[index].range.upperBound].lowercased()
            result.replaceSubrange(start..., with: " \(phrase)?" + tail)
            return result
        }
        return output
    }

    /// Идёт ли в ответе сразу за словом `before` то, что в речи шло за хвостом с «нет» на месте `tail`.
    private static func continues(after before: Int, tail: Int, spoken: [Word], matches: [Int?], count: Int) -> Bool {
        var next = tail + 1, expected = before + 1
        if let joint = matches[tail - 1] {
            // «экран и нет? И вообще» стало «экран, и вообще»: уцелевшее «и» от следующего предложения
            guard joint == expected, next < spoken.count, spoken[next].key == spoken[tail - 1].key, matches[next] == nil else { return false }
            next += 1
            expected += 1
        }
        return (matches[next...].lazy.compactMap { $0 }.first ?? count) == expected
    }

    // MARK: - Вставки модели

    /// Слова говорящего, вместо которых «например» сохраняет смысл.
    private static let exampleSynonyms = ["например", "пример", "допустим", "скажем", "предположим"]

    /// Снимает «например» и кавычки, которых в речи не было.
    static func removingInventions(_ output: String, input: String) -> String {
        var result = input.contains(where: quotes.contains) ? output : removingQuotes(output)
        let spoken = input.lowercased()
        if !exampleSynonyms.contains(where: spoken.contains) {
            // Внутри фразы от пары запятых остаётся одна: «ему, например, накидай»
            result = result.replacingOccurrences(of: #",\s*например\s*(?=,)"#, with: "", options: .regularExpression)
            result = result.replacingOccurrences(of: #"(?<=\s)например,?\s+"#, with: "", options: .regularExpression)
            result = removingLeadingExample(result)
        }
        return result
    }

    private static let quotes: Set<Character> = ["\"", "«", "»", "“", "”", "„"]

    /// Прямая кавычка сразу после цифры это дюймы, если она не закрывает цитату. Непарный знак тоже
    /// не цитата, такой ответ не трогается.
    private static func removingQuotes(_ text: String) -> String {
        var found: [String.Index] = []
        var isOpen = false
        for index in text.indices where quotes.contains(text[index]) {
            if text[index] == "\"" {
                let isInch = !isOpen && index > text.startIndex && text[text.index(before: index)].isNumber
                if isInch { continue }
                isOpen.toggle()
            }
            found.append(index)
        }
        guard found.count.isMultiple(of: 2) else { return text }
        var result = text
        for index in found.reversed() { result.remove(at: index) }
        return result
    }

    /// «Например, выбрать» в начале предложения: слово снимается, следующее получает заглавную.
    private static func removingLeadingExample(_ text: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: #"(?<![\p{L}\p{N}])Например,?\s+(\p{L})"#) else { return text }
        let source = text as NSString
        let result = NSMutableString(string: text)
        for match in regex.matches(in: text, range: NSRange(location: 0, length: source.length)).reversed() {
            result.replaceCharacters(in: match.range, with: source.substring(with: match.range(at: 1)).uppercased())
        }
        return result as String
    }

    // MARK: - Сверка слов

    private struct Word {
        /// Нижний регистр, «ё» как «е».
        let key: String
        let range: Range<String.Index>
    }

    /// Слова текста по порядку. Дефис внутри слова его не рвёт: «кто-то», «Excel-файл».
    private static func words(_ text: String) -> [Word] {
        var result: [Word] = []
        var index = text.startIndex
        while index < text.endIndex {
            guard isWordCharacter(text[index]) else { index = text.index(after: index); continue }
            let start = index
            while index < text.endIndex {
                if isWordCharacter(text[index]) { index = text.index(after: index); continue }
                let next = text.index(after: index)
                guard text[index] == "-", next < text.endIndex, isWordCharacter(text[next]) else { break }
                index = next
            }
            let key = text[start..<index].lowercased().replacingOccurrences(of: "ё", with: "е")
            result.append(Word(key: key, range: start..<index))
        }
        return result
    }

    private static func isWordCharacter(_ character: Character) -> Bool {
        character.isLetter || character.isNumber
    }

    /// Номер слова ответа для каждого слова речи, `nil` у пропавших. Порядок слов сохраняется.
    private static func matched(_ spoken: [Word], _ written: [Word]) -> [Int?] {
        let difference = written.map(\.key).difference(from: spoken.map(\.key))
        var removed = Set<Int>(), inserted = Set<Int>()
        for change in difference {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): inserted.insert(offset)
            }
        }
        var kept = written.indices.filter { !inserted.contains($0) }.makeIterator()
        return spoken.indices.map { removed.contains($0) ? nil : kept.next() }
    }
}
