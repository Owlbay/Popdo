import ActivityLedger
import Contracts
import Testing
import ToolkitTestSupport

@Suite struct 占用空间的行 {
    static func component(_ id: ComponentID, _ title: String, actions: [ActionID] = [], entries: Set<EntryID> = [.settings],
                          data: [DataDeclaration] = [], stored: [String] = []) -> ComponentManifest {
        ComponentManifest(id: id, title: title, enabledByDefault: false, actions: actions.map { ActionDescriptor(id: $0, title: "动作", entries: entries) },
                          storedData: stored, data: data)
    }
    static func catalog(_ components: ComponentManifest..., host: ComponentManifest = FakeHostComponent.manifest) -> Catalog {
        Catalog(host: host, plugins: [PluginManifest(id: "p", title: "插件", components: components)])
    }
    let catalog = Catalog(host: FakeHostComponent.manifest, plugins: [
        PluginManifest(id: "p", title: "插件", symbol: "tray", components: [
            component("clip", "历史", actions: ["clip.clear"], data: [.init(kind: .content, title: "剪贴板历史", clear: "clip.clear"), .init(kind: .cache, title: "缩略图缓存")]),
            component("index", "文件", data: [.init(kind: .cache, title: "目录索引")]),
            component("rec", "视频", actions: ["rec.clear", "rec.recover"], data: [.init(kind: .recovery, title: "没录完的视频", clear: "rec.clear", recover: "rec.recover")]),
            component("old", "旧组件", stored: ["记录"]),
            component("none", "不存数据"),
        ]),
    ])
    private func rows(_ usage: [ComponentID: [DataClass: Int]], on: Set<ComponentID> = []) -> [StorageRow] {
        StorageSnapshot.rows(usage: usage, enabled: on, catalog: catalog)
    }

    @Test func 一类数据一行_照目录次序_没有数据的不列() {
        let all = rows(["rec": [.recovery: 318], "index": [.cache: 18, .content: 0], "clip": [.content: 42, .cache: 9], "old": [.content: 7]], on: ["clip", "rec"])
        #expect(all.map(\.title) == ["剪贴板历史", "缩略图缓存", "目录索引", "没录完的视频", "旧组件"])
        #expect(all.map(\.bytes) == [42, 9, 18, 318, 7])
        #expect(all.map(\.label) == ["清除…", "清除", "清除", "恢复…", "清除…"])
        #expect(all.map(\.isDestructive) == [true, false, false, false, true])                    // 红不红看删的是什么，不看字
        #expect(all.map(\.button) == [.action("clip.clear"), .clearCache("clip"), .clearCache("index"), .action("rec.recover"), .eraseContent("old")])
        #expect(Set(all.map(\.id)).count == 5 && all.allSatisfy { $0.symbol == "tray" })
        #expect(rows([:]).isEmpty && rows(["clip": [.content: 0]]).isEmpty && rows(["none": [.content: 5]]).isEmpty)
    }

    @Test func 组件关着时_由宿主清除() {
        #expect(rows(["clip": [.content: 42]]).map(\.button) == [.eraseContent("clip")])
    }

    /// 片段哪怕误写了清除动作，也只有恢复一条路；没写恢复动作就没有按钮。
    @Test func 待恢复的片段永远不给清除_关着时先开启再恢复() {
        let usage: [ComponentID: [DataClass: Int]] = ["rec": [.recovery: 1, .content: 2, .cache: 3]]
        #expect(rows(usage, on: ["rec"]).map(\.button) == [.action("rec.recover")])
        #expect(rows(usage).map(\.button) == [.enableThenAction("rec", "rec.recover")] && rows(usage).map(\.label) == ["恢复…"])
        let bare = Self.catalog(Self.component("rec", "视频", actions: ["rec.clear"], data: [.init(kind: .recovery, title: "片段", clear: "rec.clear")]))
        for on in [Set<ComponentID>(), ["rec"]] {
            let row = StorageSnapshot.rows(usage: ["rec": [.recovery: 1]], enabled: on, catalog: bare).first
            #expect(row?.bytes == 1 && row?.button == nil && row?.label == nil)
        }
    }

    /// 声明的动作因重名被隔离、撞上宿主的编号，或不收设置入口：发起只会失败，清除退回宿主的，恢复不给按钮。
    @Test func 声明的动作用不了时_清除退回宿主_恢复没有按钮() {
        func data(_ action: ActionID) -> [DataDeclaration] {
            [.init(kind: .content, title: "内容", clear: action), .init(kind: .cache, title: "缓存", clear: action), .init(kind: .recovery, title: "片段", recover: action)]
        }
        let catalogs = [
            Self.catalog(Self.component("a", "甲", actions: ["same"], data: data("same")), Self.component("b", "乙", actions: ["same"])),
            Self.catalog(Self.component("a", "甲", actions: ["host.go"], data: data("host.go")), host: Self.component(.host, "宿主", actions: ["host.go"])),
            Self.catalog(Self.component("a", "甲", actions: ["a.go"], entries: [.menu, .search], data: data("a.go"))),
            Self.catalog(Self.component("a", "甲", data: data("b.go")), Self.component("b", "乙", actions: ["b.go"])),
        ]
        for catalog in catalogs {
            for on in [Set<ComponentID>(), ["a", "b"]] {
                let all = StorageSnapshot.rows(usage: ["a": [.content: 1, .cache: 1, .recovery: 1]], enabled: on, catalog: catalog)
                #expect(all.map(\.button) == [.eraseContent("a"), .clearCache("a"), nil] && all.map(\.label) == ["清除…", "清除", nil])
            }
        }
        let fine = StorageSnapshot.rows(usage: ["a": [.content: 1, .cache: 1, .recovery: 1]], enabled: ["a"],
                                        catalog: Self.catalog(Self.component("a", "甲", actions: ["a.go"], data: data("a.go"))))
        #expect(fine.map(\.button) == [.action("a.go"), .action("a.go"), .action("a.go")] && fine.map(\.isDestructive) == [true, true, false])   // 自己清缓存的也先问
    }

    @Test func 同一类声明两次_大小只算一遍() {
        let twice = Self.catalog(Self.component("a", "甲", data: [.init(kind: .cache, title: "分块"), .init(kind: .cache, title: "缩略图")]))
        #expect(StorageSnapshot.rows(usage: ["a": [.cache: 9]], enabled: [], catalog: twice).map(\.title) == ["分块"])
    }
}
