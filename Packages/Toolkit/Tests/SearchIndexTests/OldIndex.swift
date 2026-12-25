import Foundation
import SearchCommon

/// 升级测试用的旧版索引库：没有 `skipped` 表，也没记生效的规则。由内置规则接上之前的代码对着 `build` 建的目录扫出来。
enum OldIndex {
    static let work = "/资料/工作", inner = "/资料/工作/编译/build/里面/成品"
    static let roots = [RootRecord(id: UUID(uuidString: "11111111-1111-4111-8111-111111111111")!, title: "工作", path: work, volume: "主盘", relative: "资料/工作"),
                        RootRecord(id: UUID(uuidString: "22222222-2222-4222-8222-222222222222")!, title: "成品", path: inner, volume: "主盘", relative: "资料/工作/编译/build/里面/成品")]
    /// 编号与时间都按次序给，每次建出来的一样。
    static func build(in world: World) {
        for path in ["合同/甲.txt", "build/报告.pdf", "前端/package.json", "前端/src/主.js", "前端/dist/安装包.dmg", "前端/dist/里面/深.js", "引擎/Cargo.toml", "引擎/target/debug/库.rlib",
                     "缓存/ModuleCache.noindex/a.pcm", "缓存/产物.o", "编译/build/CMakeCache.txt", "编译/build/目标.o", "编译/build/里面/成品/图.png", "编译/build/里面/成品/更深/字.txt"] { world.make(work + "/" + path) }
    }
    /// LZFSE 压过的整个库文件。
    static func data() throws -> Data { try (Data(base64Encoded: packed, options: .ignoreUnknownCharacters)! as NSData).decompressed(using: .lzfse) as Data }
    private static let packed = """
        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
        9Y9f/0fWNOhCOaSP8ve+SGJ2eCQ=
        """
}
