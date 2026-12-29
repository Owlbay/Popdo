import Contracts
import Foundation
@testable import PhrasesList
import SwiftUI
import Testing
import ToolkitTestSupport
import Words

private let phrases = "Packages/Toolkit/Sources/Plugins/Phrases/List"

/// 设置页的几种样子与表单。588 是设置窗平时的宽度。写法见 `scripts/languages/README.md`。
@MainActor @Suite(.serialized, .enabled(if: Gallery.canDraw, "用 shots.sh 出图时才跑，拉长版还要传还没搬的目录")) struct 各语言出图 {
    private static func said(_ chinese: String, _ english: String) -> String { Words.language == .en ? english : chinese }
    private static let company = said("公司地址", "Office address"), address = said("虚构市样例路 88 号 3 栋 1201", "Suite 1201, 88 Sample Road, Testville")
    private static let reply = said("客服回复", "Support reply"), thanks = said("您好，已经收到您的反馈，我们会尽快处理，处理完再告诉您。", "Hello, we got your feedback and will get back to you as soon as it is sorted out.")
    private static let made = [company, address, reply, thanks, "Popdo", "Esc"]

    private func draw(_ name: String, _ view: () -> some View) throws {
        #expect(try Gallery.draw("PhrasesListTests-\(name)", from: [phrases], made: Self.made) { Offscreen.host(view(), width: name.hasPrefix("表单") ? nil : 588) } == [], "\(name)")
    }
    private func model(_ file: String?, isEnabled: Bool = true) async throws -> (Bench, PhrasesSettingsModel) {
        let bench = Bench(plugin: "phrases", PhrasesComponent.self)
        bench.addHostServices()
        let folder = try bench.fakes.folders.make(.content, for: "phrases.list")
        if let file { try Data(file.utf8).write(to: folder.appending(path: "phrases.json")) }
        if !isEnabled { try await bench.runtime.disable(["phrases.list"]) }
        let model = PhrasesSettingsModel(context: bench.settingsContext(for: "phrases.list"))
        model.start()
        await model.settled()
        return (bench, model)
    }
    private func file(_ items: [(String, String)]) -> String {
        let date = "2026-12-28T10:00:00Z"
        let rows = items.map { #"{"id":"\#(UUID().uuidString)","title":"\#($0.0)","text":"\#($0.1)","created":"\#(date)","modified":"\#(date)"}"# }
        return #"{"version":1,"phrases":[\#(rows.joined(separator: ","))]}"#
    }

    @Test func 设置页() async throws {
        let full = file([(Self.company, Self.address), (Self.reply, Self.thanks)])
        for (name, contents, isEnabled) in [("有内容", full, true), ("空", nil, true), ("关着", full, false), ("读不出来", "{", true), ("新版存的", #"{"version":2}"#, true)] as [(String, String?, Bool)] {
            let (bench, model) = try await model(contents, isEnabled: isEnabled)
            try draw(name) { PhrasesSection(model: model).padding(16).background(.page) }
            _ = bench
        }
    }
    @Test func 表单() async throws {
        let (bench, model) = try await model(file([(Self.company, Self.address)]))
        model.openNew()
        let new = try #require(model.draft)
        try draw("表单-新建") { PhraseSheet(model: model, draft: new) }
        model.edit(try #require(model.rows.first).id)
        let edit = try #require(model.draft)
        try draw("表单-编辑") { PhraseSheet(model: model, draft: edit) }
        edit.title = String(repeating: Self.company, count: 18); edit.failure = tr("没有保存：磁盘已满")
        try draw("表单-超出与没存成") { PhraseSheet(model: model, draft: edit) }
        _ = bench
    }
}
