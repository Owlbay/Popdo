import Contracts
import Foundation
import SearchCommon
@testable import SearchFiles
import Testing
import ToolkitTestSupport

@MainActor @Suite struct 文件相关性 {
    private let bench = FilesBench()
    private func supply(_ names: [String]) {
        let hits = names.map { file(FilesBench.home + "/" + $0) }
        bench.spotlight.set { $0.names = [hits] }
    }

    @Test func 短词有更强匹配才收起词中命中_可以原词展开() async throws {
        supply(["capital.pdf", "mapindex.txt", "Client API Guide.pdf", "api-notes.md", "api.md"])
        let session = UUID()
        let found = try await bench.search("api", session: session, scope: [.files, .folders])
        #expect(found.titles == ["api.md", "api-notes.md", "Client API Guide.pdf"])
        #expect(found.last?.counts[.files] == SearchCount(value: 3, isExact: true))
        let more = try #require(found.last?.controls.first { $0.id == "fragments" })
        more.toggle()
        let all = try await bench.search("api", session: session, scope: [.files, .folders])
        #expect(all.items.count == 5 && all.last?.controls.first { $0.id == "fragments" }?.isOn == true)
        #expect(try await bench.search("api").items.count == 3)
        #expect(try await bench.search("\"api\"").items.count == 5)
        supply(["capital.pdf"])
        #expect(try await bench.search("api").titles == ["capital.pdf"])
    }

    @Test func 词界与驼峰在词中命中前_保留拼音与中文() async throws {
        supply(["rebuild.md", "HowToBuild.md", "prebuild.txt", "build-tool.md", "building.pdf"])
        #expect(try await bench.search("build").titles.prefix(3) == ["build-tool.md", "building.pdf", "HowToBuild.md"])
        supply(["api.md", "网络API.md", "HTTPApi.swift", "API2.swift", "capital.md"])
        #expect(Set(try await bench.search("api").titles) == ["api.md", "网络API.md", "HTTPApi.swift", "API2.swift"])
        supply(["art.pdf", "cart-art.pdf", "新合同.md", "合同.pdf"])
        #expect(try await bench.search("art").titles == ["art.pdf", "cart-art.pdf"])
        #expect(try await bench.search("合同").titles == ["合同.pdf", "新合同.md"])
        supply(["ht.md", "合同.pdf", "新合同.md"])
        #expect(try await bench.search("ht").titles == ["ht.md", "合同.pdf", "新合同.md"])
    }

    @Test func 目录优先级不覆盖用户的常用顺序_网盘不是系统缓存() async throws {
        try bench.addRoots()
        let library = "Library/Application Support/Tool/Plan.pdf", cloud = "Library/CloudStorage/Drive/Plan.pdf"
        supply([library, cloud, "Work/Plan.pdf", "Other/Plan.md"])
        let result = try await bench.search("plan")
        #expect(result.items.first?.id == FilesBench.work + "/Plan.pdf")
        #expect(result.items.last?.id == FilesBench.home + "/" + library)
        bench.settings.opens.add(FilesBench.home + "/" + cloud, id: "file")
        #expect(try await bench.search("plan").items.first?.id == FilesBench.home + "/" + cloud)
    }

    @Test func 隐藏编译产物在截断之前_可指定后缀或关闭() async throws {
        supply((0..<230).map { "Build-\($0)/Draft.o" } + ["Draft.log", "Draft.tmp", "Draft.swiftmodule", "Draft-1.swift"])
        #expect(try await bench.search("draft").titles == ["Draft-1.swift"])
        #expect(try await bench.search("Draft.LOG").titles == ["Draft.log"])
        #expect(try await bench.search("draft ext:log").titles == ["Draft.log"])
        bench.settings.hidesGenerated = false
        #expect(try await bench.search("draft").items.count == 200)
    }

    @Test func 正文命中的日志照样列出_排在名称命中后面_别的产物仍隐藏() async throws {
        let names = ["timeout.log", "timeout.md"], texts = ["timeout.log", "server.log", "notes.md", "cache.tmp"]
        bench.spotlight.set {
            $0.names = [names.map { file(FilesBench.home + "/" + $0) }]
            $0.contents = [texts.map { file(FilesBench.home + "/" + $0) }]
        }
        #expect(try await bench.search("timeout").titles == ["timeout.md"])
        bench.settings.searchesContent = true
        let found = try await bench.search("timeout")
        #expect(found.titles.first == "timeout.md" && Set(found.titles) == ["timeout.md", "timeout.log", "server.log", "notes.md"])
        #expect(found.items.dropFirst().allSatisfy { $0.level == 4 && $0.accessories.last == .tag("正文") })
    }

    @Test func 固定的与从这里打开过的日志不隐藏() async throws {
        let pinned = FilesBench.home + "/build.log", opened = FilesBench.home + "/build-old.log"
        for path in [pinned, opened] { bench.disk.put(path) }
        supply(["build.log", "build-old.log", "build-other.log", "build.md"])
        #expect(try await bench.search("build").titles == ["build.md"])
        bench.settings.pins = [PinnedFile(place: SavedPlace(VolumeSpot(volume: "boot", relative: String(pinned.dropFirst())), path: pinned), isFolder: false)]
        bench.settings.opens.add(opened, id: "file")
        #expect(try await bench.search("build").titles == ["build.log", "build.md", "build-old.log"])
    }

    @Test func 收起的词中命中超过名额时也不算进条数() async throws {
        try bench.addRoots()
        let hits = (0..<150).map { FileHit(path: "\(FilesBench.work)/capital-\($0).md", kind: .file, level: 3, root: bench.workID) }
        bench.index.answer = { _ in IndexAnswer(hits: hits) }
        supply(["api.md"] + (0..<150).map { "Other/capital-\($0).md" })
        let found = try await bench.search("api", scope: [.files, .folders])
        #expect(found.titles == ["api.md"])
        #expect(found.last?.counts[.files] == SearchCount(value: 1, isExact: true))
    }
}
