@_exported import Foundation
// 逐个再导出，不整个导出：App 里直接写 tr 只能是下面这几个，免得选中 Words 的，跑去主程序包里找表。
@_exported import enum Words.Language
@_exported import enum Words.Words
@_exported import struct Words.Name
@_exported import struct Words.Synonyms
import Words

// App 自己的字放在这个模块的表里，不放 App 目录：App 目录里一有英文表，系统就当应用支持英文了（规格第 2 节）。
// 用法与 Words 里的同名写法相同。

public func tr(_ value: String.LocalizationValue) -> String { tr(value, in: .module) }
public func tr(key resource: LocalizedStringResource) -> String { tr(key: resource, in: .module) }
public func name(_ value: String.LocalizationValue) -> Name { name(value, in: .module) }
public func synonyms(_ value: String.LocalizationValue) -> Synonyms { synonyms(value, in: .module) }
public func systemName(_ value: String.LocalizationValue) -> String { systemName(value, in: .module) }
