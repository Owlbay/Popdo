import Contracts
import Foundation
import SearchCommon
@testable import SearchFiles
import Testing
import ToolkitTestSupport

/// 只写条件、不写词时，最近改的在前。
@MainActor @Suite(.serialized, .timeLimit(.minutes(1))) final class 只写条件时最近的在前 {
    private let bench = FilesBench()
    private static let home = FilesBench.home, work = FilesBench.work
    /// 名称最长，改得最晚。
    private static let newest = "\(FilesBench.home)/很久以前就起好的一个特别特别长的图片名称.png"

    /// 分批给，最新的在最后一批。
    private func giveMany(_ count: Int = 2500, holds: Bool = false) {
        let all = (0..<count - 1).map { file("\(Self.home)/图片\($0).png", day: Double($0 % 997) / 10) } + [file(Self.newest, day: 200)]
        bench.spotlight.set { $0.holdsNames = holds; $0.names = stride(from: 0, to: count, by: 500).map { Array(all[$0..<min($0 + 500, count)]) } }
    }

    @Test func 系统搜索给两千五百张_最新的在最后一批_仍排第一() async throws {
        giveMany()
        let answer = try await bench.search("种类:图片")
        #expect(answer.isDone && answer.items.count == 200 && answer.items.first?.id == Self.newest)
        #expect(answer.last?.counts[.files] == SearchCount(value: 200, isExact: false))
        #expect(answer.items.map(\.id) == expected(bench.spotlight.get(\.names).flatMap(\.self)))
        // 排除词、上级线索不是要找的字，加上它们仍照时间。
        #expect(try await bench.search("种类:图片 -草稿").items.first?.id == Self.newest)
    }
    /// 名额照同一个次序给。
    private func expected(_ files: [SpotlightFile]) -> [String] {
        func name(_ file: SpotlightFile) -> String { (file.path as NSString).lastPathComponent }
        return Array(files.sorted { a, b in a.modified != b.modified ? a.modified! > b.modified! : name(a).count != name(b).count ? name(a).count < name(b).count : name(a) < name(b) }.map(\.path).prefix(200))
    }
    @Test func 写了词的照旧收满两千条就停() async throws {
        giveMany(holds: true)
        let answer = try await bench.search("图片 种类:图片")
        #expect(answer.isDone && answer.items.count == 200 && bench.spotlight.get(\.ended) == 1 && !answer.items.contains { $0.id == Self.newest } && answer.titles.first == "图片9.png")
        // 只写条件的一直等到系统给完。
        let filtered = try await bench.start("", FilesComponent.lift("files", "种类:图片 ")!.tokens)
        #expect(await eventually { bench.spotlight.get(\.held).count == 2 && !filtered.items.isEmpty })
        #expect(!filtered.isDone)
        bench.spotlight.release([file("\(Self.home)/刚存的.png", day: 300)]); await filtered.task?.value
        #expect(filtered.isDone && filtered.items.prefix(2).map(\.id) == ["\(Self.home)/刚存的.png", Self.newest])
    }
    @Test func 比留着的最后一条还旧的不去看盘_看过的只有够格的() async throws {
        let new = (0..<200).map { "\(Self.home)/新\($0).png" }, old = (0..<1000).map { "\(Self.home)/旧\($0).png" }
        // 同一批里混着给，与分两批给，都一样。
        for batches in [[(new + old).shuffled()], [new, old]] {
            let bench = FilesBench()
            bench.spotlight.set { $0.names = batches.map { $0.map { file($0, day: $0.contains("新") ? 9 : 1) } } }
            let answer = try await bench.search("种类:图片")
            #expect(Set(answer.items.map(\.id)) == Set(new) && answer.last?.counts[.files] == SearchCount(value: 200, isExact: false))
            #expect(bench.disk.looked.contains(new[0]) && !bench.disk.looked.contains { $0.contains("旧") })
        }
    }
    @Test func 被不查找挡下的不占名额_正好两百条时数得准() async throws {
        let good = (0..<200).map { file("\(Self.home)/图\($0).png", day: 1) }
        bench.spotlight.set { $0.names = [(0..<2500).map { file("\(Self.home)/p/node_modules/\($0).png", day: 9) }, good] }
        let answer = try await bench.search("种类:图片")
        #expect(answer.isDone && answer.items.count == 200 && answer.last?.counts[.files] == SearchCount(value: 200, isExact: true))
    }
    @Test func 系统没说时间的看了盘再排_都不知道的在最后() async throws {
        for index in 0..<200 { bench.disk.put("\(Self.home)/图\(index).png") }
        bench.disk.put("\(Self.home)/盘上最新.png", .found(FileFacts(kind: .file, modified: Date(timeIntervalSince1970: 1_800_000_000))))
        bench.spotlight.set { $0.names = [(0..<200).map { file("\(Self.home)/图\($0).png", day: 1) }, ["盘上最新", "不知道"].map { SpotlightFile(path: "\(Self.home)/\($0).png") }] }
        let answer = try await bench.search("种类:图片")
        #expect(answer.titles.first == "盘上最新.png" && !answer.titles.contains("不知道.png") && answer.items.count == 200)
        #expect(FileMerge([FileHit(path: "/甲", kind: .file, level: 3), FileHit(path: "/很旧的", kind: .file, level: 3, modified: Date(timeIntervalSince1970: 0))], isByTime: true).sorted().map(\.path) == ["/很旧的", "/甲"])
    }
    @Test func 链接也只留最新的_指向文件夹的归文件夹() async throws {
        let links = (0..<300).map { "\(Self.home)/链接\($0)" }, now = Date.now
        bench.disk.lead(links[299], links[0])
        bench.spotlight.set { $0.names = [links.enumerated().map { SpotlightFile(path: $1, kind: .link, modified: now - 300 + Double($0)) }] }
        let answer = try await bench.search("改于:今年")
        #expect(answer.items.first { $0.category == .folders }?.id == links[299] && answer.items.count == 200 && !answer.items.contains { $0.id == links[0] })
        #expect(answer.last?.counts.values.allSatisfy { !$0.isExact } == true)
    }

    // MARK: 合起来的次序

    @Test func 索引与系统搜索合起来照时间_常用的不越过_次序与谁先到无关() async throws {
        try bench.addRoots()
        let id = bench.workID, names = ["甲.png", "很长的一张新图.png", "常用.png", "旧.png"], days = [2.0, 9, 1, 0], paths = names.map { "\(Self.work)/\($0)" }
        for path in paths { bench.disk.put(path) }
        for _ in 0..<5 { bench.settings.opens.add(paths[2], id: "file") }
        let found = zip(paths, days).map { file($0, day: $1) }
        bench.index.answer = { _ in IndexAnswer(hits: found.prefix(3).map { FileHit(path: $0.path, kind: .file, level: 3, modified: $0.modified, root: id, inode: 1) }) }
        bench.spotlight.set { $0.names = [Array(found.suffix(2))] }
        #expect(try await bench.search("种类:图片").titles == [names[1], names[0], names[2], names[3]])
        // 几路记的时间不一样，取晚的。
        let late = FileHit(path: "/a.png", kind: .file, level: 3, modified: Date(timeIntervalSince1970: 9)), early = FileHit(path: "/a.png", kind: .file, level: 3, modified: Date(timeIntervalSince1970: 1)), other = FileHit(path: "/b.png", kind: .file, level: 3, modified: Date(timeIntervalSince1970: 5))
        for hits in [[late, early, other], [early, other, late]] { #expect(FileMerge(hits, isByTime: true).sorted().map(\.path) == ["/a.png", "/b.png"]) }
    }
    @Test func 同时改的比名称_短的在前() {
        let same = Date(timeIntervalSince1970: 1), hits = ["/乙/图10.png", "/乙/图9.png", "/甲/图10.png", "/丙/图片.png"].map { FileHit(path: $0, kind: .file, level: 3, modified: same) }
        for _ in 0..<10 { #expect(FileMerge(hits.shuffled(), isByTime: true).sorted().map(\.path) == ["/乙/图9.png", "/丙/图片.png", "/乙/图10.png", "/甲/图10.png"]) }
    }
    @Test func 只写上级线索的照旧比名称_在文件夹里的也不受影响() async throws {
        let folder = "\(Self.home)/合同", hits = [file("\(folder)/短.png", day: 1), file("\(folder)/长长的.png", day: 9)]
        try bench.addRoots()
        let id = bench.workID
        bench.index.answer = { _ in IndexAnswer(hits: hits.map { FileHit(path: $0.path, kind: .file, level: 3, modified: $0.modified, root: id, inode: 1) }) }
        #expect(try await bench.search("合同/", only: .files).titles == ["短.png", "长长的.png"])
        bench.index.answer = { _ in IndexAnswer() }; bench.spotlight.set { $0.names = [hits] }
        #expect(try await bench.search("合同/种类:图片").titles == ["长长的.png", "短.png"])
        let place = FileToken.place(.init(root: nil, path: Self.home)).token
        bench.disk.folder(Self.home); bench.disk.put("\(Self.home)/甲.png", .found(FileFacts(kind: .file, modified: Date(timeIntervalSince1970: 1)))); bench.disk.put("\(Self.home)/乙.png", .found(FileFacts(kind: .file, modified: Date(timeIntervalSince1970: 2))))
        let filter = FilesComponent.lift("files", "种类:图片 ")!.tokens
        for isByTime in [false, true] {
            bench.settings.sort(Self.home, byTime: isByTime)
            let answer = try await bench.start("", [place] + filter); await answer.task?.value
            #expect(answer.titles == (isByTime ? ["乙.png", "甲.png"] : ["甲.png", "乙.png"]) + ["短.png", "长长的.png"])
        }
    }
}
