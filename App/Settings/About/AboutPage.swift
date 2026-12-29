import AppKit
import AppWords
import struct Contracts.SearchNames
import Look
import SwiftUI
import Updates

/// 设置里的「关于」页（规格 about-update 第 1、7 节，画板 AboutSet、AboutStates、AboutErrors）。
/// 走到哪一步、放哪个按钮都由 `UpdateModel` 给，这里只把它们翻成文字。
struct AboutPage: View {
    private enum Mark { case version, automatic }
    /// 没有就只有版本和两个链接。
    let model: UpdateModel?
    /// 没有模型时用主程序包里写的。
    var version: String?, build: String?
    /// 用默认浏览器打开、在访达里指出来。测试换成记账的。
    let open: (URL) -> Void, reveal: (URL) -> Void
    var now: () -> Date = { .now }
    var say: (String) -> Void = { AccessibilityNotification.Announcement($0).post() }
    /// 最窄的窗里一行放不下，按钮挪到版本下面。只看宽度，换状态不换排法。
    @State private var isNarrow = false

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(tr("关于"))
            ScrollView {
                VStack(spacing: cardGroupSpacing) {
                    header.searchMark(Mark.version)
                    if let model { automatic(model).searchMark(Mark.automatic) }
                    CardGroup {
                        link(tr("更新记录"), repository.releases)
                        link(tr("反馈问题"), repository.issues)
                    }
                }
                .padding(EdgeInsets(top: 4, leading: 24, bottom: 24, trailing: 24))
                .onGeometryChange(for: Bool.self) { $0.size.width < 560 } action: { isNarrow = $0 }
            }
        }
        .onChange(of: spoken) { _, text in if let text { say(text) } }
    }
    private var repository: UpdateRepository { model?.repository ?? .popdo }

    // MARK: 页顶

    /// 高度固定、从上往下排：换状态时名称、版本和下面的卡片都不动。
    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 16) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 76, height: 76).padding(-6).accessibilityHidden(true)
                    .frame(maxHeight: .infinity)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: "Popdo").font(.system(size: 20, weight: .semibold))
                    if let version = model?.current.description ?? version { versionText(version) }
                    status.frame(maxWidth: .infinity, minHeight: 34, maxHeight: 34, alignment: .topLeading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if !isNarrow, model != nil {
                    VStack(alignment: .trailing, spacing: 6) { button; note.multilineTextAlignment(.trailing) }
                        .frame(width: 200, alignment: .trailing)
                        .padding(.top, 6)
                }
            }
            .frame(height: 80)
            if isNarrow, model != nil {
                HStack(spacing: 10) { button; note }
                    .frame(maxWidth: .infinity, minHeight: 46, maxHeight: 46, alignment: .leading)
                    .padding(.leading, 80)
            }
        }
    }
    @ViewBuilder private func versionText(_ version: String) -> some View {
        let text = Text(version).font(.system(size: 13)).monospacedDigit().foregroundStyle(.quiet).textSelection(.enabled)
            .accessibilityElement(children: .ignore).accessibilityLabel(tr("版本 \(version)"))
        if let build = model.map({ String($0.build) }) ?? build { text.help(tr("构建号 \(build)")) } else { text }
    }
    /// 版本下面那行。
    @ViewBuilder private var status: some View {
        if let model {
            switch model.state {
            case .idle: EmptyView()
            case .checking: busy(tr("正在检查…"))
            case .upToDate: line(latest(model)).foregroundStyle(.quiet)
            case .available(let release):
                let text = line(available(release)), notes = whatsNew(release.page)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { text.fixedSize(); notes }
                    VStack(alignment: .leading, spacing: 2) { text; notes }
                }
            case .downloading(_, let percent):
                HStack(spacing: 8) {
                    ProgressView(value: Double(percent), total: 100).frame(width: 180).accessibilityLabel(tr("下载进度"))
                    line(Self.percent(percent)).monospacedDigit().foregroundStyle(.quiet).accessibilityHidden(true)
                }
            case .downloaded(let version): line(downloaded(version))
            case .installing: busy(tr("正在更新…"))
            case .failed(let failure):
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Image(systemName: "exclamationmark.triangle").accessibilityHidden(true)
                    line(Self.text(failure, current: model.current.description))
                }
                .font(.system(size: 12, weight: .medium)).foregroundStyle(.warning)
            }
        }
    }
    private func line(_ text: String) -> some View { Text(text).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true) }
    private func busy(_ text: String) -> some View {
        HStack(spacing: 6) {
            ProgressView().controlSize(.small).accessibilityHidden(true)
            line(text)
        }
        .foregroundStyle(.quiet)
    }
    private func whatsNew(_ page: URL) -> some View {
        Button { open(page) } label: {
            HStack(spacing: 3) {
                Text(tr("更新内容"))
                Image(systemName: "arrow.up.right").accessibilityHidden(true)
            }
            .font(.system(size: 12)).fixedSize().contentShape(.rect)
        }
        .buttonStyle(.plain).foregroundStyle(.tint)
    }

    // MARK: 按钮

    @ViewBuilder private var button: some View {
        if let model {
            Group {
                switch model.state {
                case .idle, .upToDate: Button(tr("检查更新"), action: model.check)
                case .checking: Button(tr("检查更新"), action: model.check).disabled(true)
                case .available:
                    if model.canInstall { prominent(tr("更新"), model.update) } else { prominent(tr("打开下载页")) { open(model.page) } }
                case .downloading: Button(tr("取消"), action: model.cancel)
                case .downloaded: prominent(tr("重新打开并更新"), model.install)
                case .installing: prominent(tr("更新"), model.update).disabled(true)
                case .failed(let failure):
                    switch failure.remedy {
                    case .retry: Button(tr("再试一次"), action: model.retry)
                    // 点的时候再看一次：页面开着时文件可能被清掉了。
                    case .reveal where model.stagedApp != nil: Button(tr("在访达中显示新版本")) { if let app = model.stagedApp { reveal(app) } else { open(model.page) } }
                    case .openPage, .reveal: Button(tr("打开下载页")) { open(model.page) }
                    case nil: EmptyView()
                    }
                }
            }
            .controlSize(.large).fixedSize()
        }
    }
    private func prominent(_ title: String, _ action: @escaping () -> Void) -> some View { Button(title, action: action).buttonStyle(.borderedProminent) }
    /// 装之前先说一声（规格第 6 节）。
    @ViewBuilder private var note: some View {
        switch model?.state {
        case .available, .downloaded:
            Text(tr("更新后可能要重新允许权限")).font(.system(size: 12)).foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true)
        default: EmptyView()
        }
    }

    // MARK: 下面两组

    private func automatic(_ model: UpdateModel) -> some View {
        CardGroup {
            SettingsRow(.item, tr("自动检查更新")) {
                Toggle(tr("自动检查更新"), isOn: Binding(get: { model.isAutomatic }, set: { model.isAutomatic = $0 }))
                    .labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
        }
    }
    private func link(_ title: String, _ url: URL) -> some View {
        Button { open(url) } label: {
            SettingsRow(.item, title) { Image(systemName: "arrow.up.right").foregroundStyle(.quiet).accessibilityHidden(true) }.contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    // MARK: 文字

    private func latest(_ model: UpdateModel) -> String {
        let when = model.memory.lastSuccess.map { last in
            guard Calendar.current.isDate(last, inSameDayAs: now()) else { return Words.date(last, .init(date: .abbreviated, time: .omitted)) }
            return tr("今天 \(Words.date(last, .init(date: .omitted, time: .shortened)))")
        }
        return [tr("已是最新"), when].compactMap(\.self).joined(separator: " · ")
    }
    private func available(_ release: UpdateRelease) -> String {
        [tr("有新版本 \(release.version.description)"), release.files.map { Words.size($0.size) }].compactMap(\.self).joined(separator: " · ")
    }
    private func downloaded(_ version: AppVersion) -> String { tr("\(version.description) 已下载") }
    private static func percent(_ value: Int) -> String { (Double(value) / 100).formatted(.percent.precision(.fractionLength(0)).locale(Words.locale)) }

    private static func text(_ failure: UpdateFailure, current: String) -> String {
        switch failure {
        case .offline: tr("没有网络")
        case .rateLimited: tr("GitHub 限制了检查次数，1 小时后再试")
        case .unreadable: tr("读不到版本信息")
        case .rejected(let version): tr("\(version.description) 没有通过核对，没有安装")
        // 往上凑到整 10 MB：说少了，照着腾出来还是不够。
        case .diskFull(let needs): tr("磁盘空间不够，要留出 \(Words.size((needs + 9_999_999) / 10_000_000 * 10_000_000))")
        case .systemTooOld(let version, let needs): tr("\(version.description) 需要 macOS \(needs.description.replacing(/\.0$/, with: ""))")
        case .replaceDenied: tr("系统不让 Popdo 替换自己")
        case .rolledBack(let version): tr("\(version.description) 打不开，已退回 \(current)")
        }
    }
    /// 状态变了旁白念的一句。下载进度每过四分之一念一次。
    private var spoken: String? {
        guard let model else { return nil }
        return switch model.state {
        case .idle: nil
        case .checking: tr("正在检查…")
        case .upToDate: latest(model)
        case .available(let release): available(release)
        case .downloading(_, let percent): "\(tr("下载进度")) \(Self.percent(percent / 25 * 25))"
        case .downloaded(let version): downloaded(version)
        case .installing: tr("正在更新…")
        case .failed(let failure): Self.text(failure, current: model.current.description)
        }
    }

    // MARK: 侧栏

    static func entry(updates: UpdateModel?, version: String?, build: String?, open: @escaping (URL) -> Void, reveal: @escaping (URL) -> Void) -> SidebarEntry {
        let page = name("关于"), number = name("版本"), other = synonyms("更新、检查更新")
        var items: [SidebarEntry.Component] = [.init(title: number.text, aliases: other.words, searchNames: SearchNames(number, other), mark: Mark.version)]
        if updates != nil {
            let automatic = name("自动检查更新")
            items.append(.init(title: automatic.text, searchNames: SearchNames(automatic), mark: Mark.automatic))
        }
        return SidebarEntry("about", page.text, symbol: "info.circle", section: .general, searchNames: SearchNames(page), components: items) {
            AboutPage(model: updates, version: version, build: build, open: open, reveal: reveal)
        }
    }
}
