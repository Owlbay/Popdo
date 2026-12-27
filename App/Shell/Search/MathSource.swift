import AppKit
import AppWords
import Contracts

/// 算数来源：输入是算式就当场给出结果。全在本机，不联网。
@MainActor final class MathSource: SearchSource {
    nonisolated static let id = "math"
    /// 没有名称：不写进占位文字，也不归哪一类，只在「全部」里有。
    let descriptor = SearchSourceDescriptor(id: MathSource.id, title: "", order: -10)
    private let board: () -> NSPasteboard
    /// - Parameter board: 复制到哪里。
    init(board: @escaping () -> NSPasteboard) { self.board = board }

    func search(_ request: SearchRequest, target: ScreenTarget?, update: @escaping @MainActor (SearchBatch) -> Void) -> Task<Void, Never>? {
        update(SearchBatch(items: Arithmetic.evaluate(request.text).map { [item(for: request.text, $0)] } ?? [], isFinal: true))
        return nil
    }
    private func item(for text: String, _ value: Decimal) -> SearchResult {
        var written = text.trimmingCharacters(in: .whitespaces)
        if written.last.map(WholeInput.plain) == "=" { written = written.dropLast().trimmingCharacters(in: .whitespaces) }
        return SearchResult(id: "result", title: Arithmetic.grouped(value), icon: .symbol("equal"), origin: tr("算数"), level: 0,
                            actions: [copy("copy", tr("复制"), "\(value)"), copy("copyAll", tr("复制算式和结果"), "\(written) = \(value)")])
    }
    private func copy(_ id: String, _ title: String, _ text: String) -> SearchResult.Action {
        .init(id: id, title: title, symbol: "doc.on.doc", failureTitle: tr("没有复制"), effect: .run { [board] () throws(ActionError) in
            let board = board()
            board.clearContents()
            guard board.setString(text, forType: .string) else { throw .failed(.clipboard, tr("没能写入剪贴板，再试一次")) }
        })
    }
}

/// 加减乘除、乘方、百分号与括号，十进制算。不认、没写完、除以零、溢出都没有结果。
enum Arithmetic {
    /// 整个算式的值。只有一个数的不算；像日期、编号的要写明了才算。
    static func evaluate(_ text: String) -> Decimal? {
        guard text.index(text.startIndex, offsetBy: maxLength + 1, limitedBy: text.endIndex) == nil else { return nil }
        var characters = text.map(WholeInput.plain)
        while characters.last == " " { characters.removeLast() }
        let isAsked = characters.last == "="
        if isAsked { characters.removeLast() }
        var parser = Parser(characters)
        guard let result = parser.whole(), parser.hasPercent || !parser.operators.isEmpty else { return nil }
        // 没有人用 ÷ 写日期；它换成斜杠以后就分不出来了，要看原来写的。
        if !isAsked, !text.contains("÷"), !parser.hasPercent, !parser.operators.allSatisfy(\.isSpaced), isLikeNumbering(characters, parser.operators.map(\.symbol)) { return nil }
        return result.rounded
    }
    /// `1088` 写成 `1,088`。
    static func grouped(_ value: Decimal) -> String {
        let parts = "\(value)".split(separator: ".", maxSplits: 1), digits = parts[0].drop { $0 == "-" }
        let whole = digits.enumerated().map { ($0 > 0 && (digits.count - $0) % 3 == 0 ? "," : "") + String($1) }.joined()
        return (value < 0 ? "-" : "") + whole + (parts.count > 1 ? ".\(parts[1])" : "")
    }

    fileprivate static let maxLength = 200, maxDepth = 32
    /// 只有减号的像 `2026-12-25`、`010-1234`；只有斜杠的像 `3/4`、`2026/12`、`12/25/2026`。
    private static func isLikeNumbering(_ characters: [Character], _ operators: [Character]) -> Bool {
        if operators.allSatisfy({ $0 == "-" }) { return true }
        guard operators.allSatisfy({ $0 == "/" }) else { return false }
        let parts = String(characters.filter { $0 != " " }).split(separator: "/")
        guard parts.allSatisfy({ $0.allSatisfy(\.isNumber) }) else { return false }
        func isYear(_ part: Substring) -> Bool { part.count == 4 && (part.hasPrefix("19") || part.hasPrefix("20")) }
        return isYear(parts[0]) || (parts.count == 3 && isYear(parts[2]) ? parts.dropLast() : parts).allSatisfy { $0.count <= 2 }
    }

    /// 一个数，连同它是不是分毫不差。`Decimal` 只记 38 位，除不尽和太长时系统不报，要自己看。
    fileprivate struct Number {
        var value: Decimal, isExact = true
        /// 刚写了百分号，前面是加减时按左边的数算。
        var isPercent = false
        static let places = 38

        /// 记着几位；最高位在小数点左边第几位。
        private static func digits(_ value: Decimal) -> Int { "\(value.significand)".count }
        private static func top(_ value: Decimal) -> Int { value.exponent + digits(value) }
        /// 整数部分都记不全的不能当结果。
        private static func made(_ value: Decimal, isExact: Bool) -> Number? { value.isNaN || !isExact && top(value) > places ? nil : Number(value: value, isExact: isExact) }

        func adding(_ other: Number) -> Number? {
            if value.isZero || other.value.isZero { return Number(value: value + other.value, isExact: isExact && other.isExact) }
            let sum = value + other.value, top = max(Self.top(value), Self.top(other.value))
            let isExact = isExact && other.isExact && top + 1 - min(value.exponent, other.value.exponent) <= Self.places
            // 1 减去除不尽的三个三分之一，剩下的只是末位的误差。
            if !isExact, !sum.isNaN, !sum.isZero, Self.top(sum) < top - 33 { return Number(value: 0, isExact: false) }
            return Self.made(sum, isExact: isExact)
        }
        func times(_ other: Number) -> Number? {
            let isExact = isExact && other.isExact
            if value.isZero || other.value.isZero { return Number(value: 0, isExact: isExact) }
            // 小到记不下时系统给的是一个很大的数，不是错误：位数对不上就是。
            let product = value * other.value, top = Self.top(value) + Self.top(other.value)
            guard !product.isNaN, !product.isZero, (top - 1...top).contains(Self.top(product)) else { return nil }
            return Self.made(product, isExact: isExact && Self.digits(value) + Self.digits(other.value) <= Self.places)
        }
        func divided(by other: Number) -> Number? {
            guard !other.value.isZero else { return nil }
            if value.isZero { return Number(value: 0, isExact: isExact && other.isExact) }
            // 商很小时系统只给到小数点后三十几位，剩不下几位有效数字。两边都先移到个位再除，除完移回去。
            func leading(_ value: Decimal) -> Decimal { Decimal(sign: value.sign, exponent: 1 - Self.digits(value), significand: value.significand) }
            let ratio = leading(value) / leading(other.value), exponent = ratio.exponent + Self.top(value) - Self.top(other.value)
            guard !ratio.isNaN, (-127...127).contains(exponent) else { return nil }
            let quotient = Decimal(sign: ratio.sign, exponent: exponent, significand: ratio.significand)
            return Self.made(quotient, isExact: isExact && other.isExact && Self.digits(quotient) + Self.digits(other.value) <= Self.places && quotient * other.value == value)
        }
        /// 只认整数次方。
        func raised(to other: Number) -> Number? {
            guard abs(other.value) <= 1_000_000_000 else { return nil }
            var left = NSDecimalNumber(decimal: abs(other.value)).intValue, square = self, result = Number(value: 1)
            guard Decimal(left) == abs(other.value) else { return nil }
            square.isPercent = false
            while left > 0 {
                if left % 2 == 1 { guard let next = result.times(square) else { return nil }; result = next }
                left /= 2
                if left > 0 { guard let next = square.times(square) else { return nil }; square = next }
            }
            return other.value < 0 ? Number(value: 1).divided(by: result) : result
        }
        /// 算得尽的原样给；算不尽的留 15 位，整数部分总是完整的。
        var rounded: Decimal? {
            if value.isZero { return 0 }
            let top = Self.top(value)
            guard top <= Self.places else { return nil }
            if isExact { return value }
            var value = value, result = Decimal()
            NSDecimalRound(&result, &value, max(0, 15 - top), .plain)
            return result
        }
    }

    private struct Parser {
        private let characters: [Character]
        private var index = 0, depth = 0
        /// 两个数之间的运算符，与它两边是不是都有空格。
        private(set) var operators: [(symbol: Character, isSpaced: Bool)] = []
        private(set) var hasPercent = false
        init(_ characters: [Character]) { self.characters = characters }

        mutating func whole() -> Number? {
            guard let result = sum(), peek() == nil else { return nil }
            return result
        }
        private mutating func peek() -> Character? {
            while index < characters.count, characters[index] == " " { index += 1 }
            return index < characters.count ? characters[index] : nil
        }
        private mutating func take(_ symbols: String) -> Character? {
            guard let next = peek(), symbols.contains(next) else { return nil }
            index += 1
            return next
        }
        private mutating func takeOperator(_ symbols: String) -> Character? {
            guard let symbol = take(symbols) else { return nil }
            operators.append((symbol, index > 1 && characters[index - 2] == " " && index < characters.count && characters[index] == " "))
            return symbol
        }

        private mutating func sum() -> Number? {
            guard var left = product() else { return nil }
            while let symbol = takeOperator("+-") {
                guard var right = product() else { return nil }
                if right.isPercent { guard let part = left.times(right) else { return nil }; right = part }   // 200+10% 是 220
                if symbol == "-" { right.value.negate() }
                guard let next = left.adding(right) else { return nil }
                left = next
            }
            return left
        }
        private mutating func product() -> Number? {
            guard var left = signed() else { return nil }
            while let symbol = takeOperator("*/") {
                guard let right = signed(), let next = symbol == "*" ? left.times(right) : left.divided(by: right) else { return nil }
                left = next
            }
            return left
        }
        private mutating func signed() -> Number? {
            var isNegative = false
            while let sign = take("+-") { if sign == "-" { isNegative.toggle() } }
            guard var number = power() else { return nil }
            if isNegative { number.value.negate() }   // -2^2 是 -4
            return number
        }
        private mutating func power() -> Number? {
            guard let base = percent() else { return nil }
            guard takeOperator("^") != nil else { return base }
            return signed().flatMap(base.raised)
        }
        private mutating func percent() -> Number? {
            guard var number = primary() else { return nil }
            while take("%") != nil {
                guard let part = number.times(Number(value: Decimal(sign: .plus, exponent: -2, significand: 1))) else { return nil }
                number = part; number.isPercent = true; hasPercent = true
            }
            return number
        }
        private mutating func primary() -> Number? {
            guard take("(") != nil else { return literal() }
            depth += 1
            guard depth <= maxDepth, var number = sum(), take(")") != nil else { return nil }
            depth -= 1
            number.isPercent = false
            return number
        }
        /// 逗号只认千分位：`1,280` 是一个数，`12,5` 不是。
        private mutating func literal() -> Number? {
            _ = peek()
            let text = String(characters[index...].prefix { "0123456789.,".contains($0) })
            index += text.count
            let parts = text.split(separator: ".", omittingEmptySubsequences: false), groups = parts[0].split(separator: ",", omittingEmptySubsequences: false)
            guard parts.count <= 2, parts.count == 1 ? !text.isEmpty : !parts[1].isEmpty && !parts[1].contains(","),
                  groups.count == 1 || (1...3).contains(groups[0].count) && groups.dropFirst().allSatisfy({ $0.count == 3 }) else { return nil }
            let digits = text.filter { $0 != "," }
            // 再长就记不下，算出来的不是写的那个数。
            guard digits.filter({ $0 != "." }).drop(while: { $0 == "0" }).count <= Number.places, let value = Decimal(string: digits.hasPrefix(".") ? "0\(digits)" : digits, locale: Locale(identifier: "en_US_POSIX")) else { return nil }
            return Number(value: value)
        }
    }
}
