import Foundation

/// 都不带短语内容，写进日志也不泄露。
enum PhraseError: Error {
    /// 文件坏了或没权限读。
    case unreadable
    /// 是更新版本的 Popdo 存的。
    case tooNew
    case tooMany, tooLong
    /// 这一条已经不在了。
    case gone
    /// 磁盘满。
    case full
    case failed
}

/// 读写短语文件的唯一一处。读过就留在内存，`forget()` 丢掉。
///
/// 每次写之前都重新读一遍盘上的：内存里那份读进来以后，文件可能坏了，或被新版写过，不能拿旧的盖上去。
actor PhraseStore {
    static let limit = 500
    private struct Version: Decodable { var version: Int }
    private struct Sheet: Codable {
        static let version = 1
        var version = Self.version
        var phrases: [Phrase]
    }
    private let folder: URL, file: URL
    private let write: @Sendable (Data, URL) throws -> Void
    private var kept: [Phrase]?

    /// - Parameter folder: `.content` 的目录，已经建好。
    /// - Parameter write: 只给测试换：装作磁盘满。
    init(folder: URL, write: @escaping @Sendable (Data, URL) throws -> Void = { try $0.write(to: $1, options: .atomic) }) {   // 先写临时文件再改名
        self.folder = folder; self.write = write
        file = folder.appending(path: "phrases.json")
    }

    /// 照文件里的先后，没有文件是零条。读不出来的不记住，下次再读。
    func all() throws(PhraseError) -> [Phrase] {
        if let kept { return kept }
        let phrases = try read()
        kept = phrases
        return phrases
    }
    /// 编号已有就替换，没有就新增；存盘成功才改内存里的那份。
    func save(_ phrase: Phrase) throws(PhraseError) {
        var phrase = phrase
        if let title = phrase.title, title.allSatisfy(\.isWhitespace) { phrase.title = nil }
        if phrase.title?.count ?? 0 > Phrase.titleLimit || phrase.text.count > Phrase.textLimit { throw .tooLong }
        var phrases = try read()
        if let place = phrases.firstIndex(where: { $0.id == phrase.id }) {
            phrases[place] = phrase
        } else {
            if phrases.count >= Self.limit { throw .tooMany }
            phrases.append(phrase)
        }
        try store(phrases)
    }
    /// 已经不在的抛 `.gone`，不动文件。
    func delete(_ id: UUID) throws(PhraseError) {
        var phrases = try read()
        guard let place = phrases.firstIndex(where: { $0.id == id }) else { throw .gone }
        phrases.remove(at: place)
        try store(phrases)
    }
    func forget() { kept = nil }

    /// 「重新开始」：坏文件改名留在原处，再从零条开始。改名不成就不动，抛 `.failed`。
    /// 只对读不出来的做：新版存的抛 `.tooNew`；已经读得出来的照常用，不改名。
    func startOver(at date: Date = Date()) throws(PhraseError) {
        do { kept = try read(); return } catch { if error != .unreadable { throw error } }
        let time = date.formatted(Date.VerbatimFormatStyle(
            format: "\(year: .padded(4))\(month: .twoDigits)\(day: .twoDigits)-\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased))\(minute: .twoDigits)\(second: .twoDigits)",
            locale: Locale(identifier: "en_US_POSIX"), timeZone: .current, calendar: Calendar(identifier: .gregorian)))
        // 已有同名的会失败，不会盖掉上一份。
        do { try FileManager.default.moveItem(at: file, to: folder.appending(path: "phrases-damaged-\(time).json")) } catch { throw Self.explain(error) }
        kept = []
    }

    // MARK: 读写

    private func read() throws(PhraseError) -> [Phrase] {
        let data: Data
        do { data = try Data(contentsOf: file) } catch CocoaError.fileReadNoSuchFile { return [] } catch { throw .unreadable }
        return try Self.decode(data)
    }
    private static func decode(_ data: Data) throws(PhraseError) -> [Phrase] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        // 先只看版本：新版的写法可能整个读不懂，那不是坏了。
        guard let version = try? decoder.decode(Version.self, from: data).version else { throw .unreadable }
        if version > Sheet.version { throw .tooNew }
        guard version == Sheet.version, let sheet = try? decoder.decode(Sheet.self, from: data) else { throw .unreadable }
        return sheet.phrases
    }
    private func store(_ phrases: [Phrase]) throws(PhraseError) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]   // 坏了用户也能打开看
        guard let data = try? encoder.encode(Sheet(phrases: phrases)) else { throw .failed }
        // 内存里留从这份数据读回来的：日期只存到秒，两边才一致。读不回来的也不该落盘。
        let stored = try Self.decode(data)
        do { try write(data, file) } catch { throw Self.explain(error) }
        kept = stored
    }
    private static func explain(_ error: any Error) -> PhraseError {
        var next: NSError? = error as NSError
        while let error = next {
            switch (error.domain, error.code) {
            case (NSCocoaErrorDomain, CocoaError.fileWriteOutOfSpace.rawValue), (NSPOSIXErrorDomain, Int(ENOSPC)), (NSPOSIXErrorDomain, Int(EDQUOT)): return .full
            default: next = error.userInfo[NSUnderlyingErrorKey] as? NSError
            }
        }
        return .failed
    }
}
