import SearchCommon
import Testing

@Suite struct 名称 {
    private func level(_ name: String, _ needle: String) -> Int? { Names.level(Names.key(name), Names.fold(needle)) }

    @Test func 四级依次是全名_前缀_首字母_包含() {
        let table: [(String, String, Int?)] = [
            ("流水账", "流水账", 0), ("流水账", "流水", 1), ("流水账", "ls", 2), ("流水账", "lsz", 2),
            ("流水账", "水账", 3), ("流水账", "shuizhang", 3), ("流水账", "liushui", 3), ("流水账", "sz", 3), ("流水账", "账单", nil),
            ("Safari", "safari", 0), ("Safari", "SAF", 1), ("Safari", "far", 3), ("Safari", "sf", nil),
            ("报价单.pdf", "报价单", 0), ("报价单.pdf", "报价单.pdf", 0), ("报价单.pdf", "bjd", 2), ("报价单.pdf", "pdf", 3),
            ("报价 2.1", "报价 2", 1), ("报价 2.1", "baojia21", 3),
            ("Café", "cafe", 0), ("ＱＱ音乐", "qq音乐", 0), ("QQ音乐", "qqyl", 2), ("微信 Mac 版", "wxmacb", 2), ("微信 Mac 版", "weixinmac", 3),
        ]
        for (name, needle, expected) in table { #expect(level(name, needle) == expected, "\(name)：\(needle)") }
        #expect(level("流水账", "") == nil && level("流水账", "  ") == nil)
    }
    @Test func 多音字看前后的字() { #expect(Names.key("重庆").py == "chongqing" && Names.key("重庆").ini == "cq") }
    @Test func ü打成v或u都找得到() {
        for needle in ["lvxing", "luxing"] { #expect(level("旅行", needle) == 3) }
        #expect(level("女装", "nvz") == 3 && level("env配置", "envpei") == 3)
    }
    @Test func 不含汉字的名称不转写() {
        #expect(Names.key("Safari") == NameKey(fold: "safari", py: "", ini: ""))
        #expect(Names.key("カメラ").py.isEmpty)
    }
    @Test func 点开头的名称没有后缀() { #expect(level(".git", "git") == 3 && level(".git", ".git") == 0) }
}
