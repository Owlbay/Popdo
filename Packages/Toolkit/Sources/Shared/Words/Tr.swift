// 取字的五个写法。翻译表放在调用者自己的目录里，由 #bundle 自动找；模块没有表时编译直接报错。
// 不要给 tr 加直接收 LocalizedStringResource 的无标签写法：字面量会选中它，插值就丢了。

/// 按当前语言取字，中文原文就是键。小数先格式化成字再放进来。
public func tr(_ value: String.LocalizationValue, in bundle: Bundle = #bundle) -> String {
    Words.shown(Words.text(value, in: bundle, language: Words.language))
}

/// 同一个中文、别的语言要写成两个词时另起键名。带插值的句子不走这里。
public func tr(key resource: LocalizedStringResource, in bundle: Bundle = #bundle) -> String {
    Words.shown(Words.text(key: resource, in: bundle, language: Words.language))
}

/// 动作、功能的名字：当前语言的用来显示，其他语言的只供搜索。
public func name(_ value: String.LocalizationValue, in bundle: Bundle = #bundle) -> Name {
    Name(text: tr(value, in: bundle)) { Words.others(than: Words.language) { Words.text(value, in: bundle, language: $0) } }
}

/// 别名，一句里用「、」隔开；英文用逗号也行。各语言个数可以不同。
public func synonyms(_ value: String.LocalizationValue, in bundle: Bundle = #bundle) -> Synonyms {
    Synonyms(words: Words.split(Words.text(value, in: bundle, language: Words.language)).map { Words.shown($0) }) {
        Words.others(than: Words.language) { Words.text(value, in: bundle, language: $0) }.flatMap(Words.split)
    }
}

/// 要用户拿去系统设置里找的名字，跟系统语言走。
public func systemName(_ value: String.LocalizationValue, in bundle: Bundle = #bundle) -> String {
    Words.shown(Words.systemText(value, in: bundle, system: Words.systemLanguages, interface: Words.language))
}

/// 同上，另带其他语言的：别的应用照它自己的语言写同一个名字，比对和查找时都要认。平时用收 `String` 的那个，要 `Name` 的地方才选到它。
@_disfavoredOverload public func systemName(_ value: String.LocalizationValue, in bundle: Bundle = #bundle) -> Name {
    Words.systemName(system: Words.systemLanguages, interface: Words.language) { Words.text(value, in: bundle, language: $0) }
}
/// 同上，同一个中文、别处的英文不一样时另起键名。
public func systemName(key resource: LocalizedStringResource, in bundle: Bundle = #bundle) -> Name {
    Words.systemName(system: Words.systemLanguages, interface: Words.language) { Words.text(key: resource, in: bundle, language: $0) }
}

public struct Name: Sendable {
    public let text: String
    private let read: @Sendable () -> [String]
    /// 其他语言的名字，用到时才读表。还没译的不在里面。
    public var others: [String] { read() }
    init(text: String, others: @escaping @Sendable () -> [String]) { self.text = text; read = others }
}

public struct Synonyms: Sendable {
    public let words: [String]
    private let read: @Sendable () -> [String]
    /// 同 `Name.others`。
    public var others: [String] { read() }
    init(words: [String], others: @escaping @Sendable () -> [String]) { self.words = words; read = others }
}
