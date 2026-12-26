import AppKit
import Contracts
import Look
import OCRCommon
@testable import OCRVision
import Testing
import Words

@Suite struct 文案 {
    @Test func 与设计逐条相同() {
        #expect([Wording.recognizing, Wording.empty, Wording.failed, Wording.changed, Wording.unsent] == ["识别中", "没有文字", "识别失败", "图片改过了", "还没发送"])
        #expect([Wording.columns, Wording.seam, Wording.cut, Wording.doubtful] == ["多栏，顺序可能不对", "有几行可能断开了", "没有认完，后面还有文字", "可能认错"])
        #expect([Wording.noPicture, Wording.pickFile] == ["剪贴板里没有图片", "选文件…"])
        #expect([Wording.recognize, Wording.retry, Wording.send, Wording.stop, Wording.narrow, Wording.useSystem] == ["识别", "重试", "发送…", "停止", "缩小范围", "用系统识别"])
        #expect([Wording.copy, Wording.copied, Wording.translate, Wording.copyStyle] == ["复制", "已复制", "翻译", "复制时"])
        #expect([Wording.again, Wording.copyText, Wording.review, Wording.reviewInWindow] == ["重新选", "复制文字", "校对", "在窗口中校对"])
        #expect(OcrPreferences.CopyStyle.allCases.map(Wording.style) == ["保留换行", "合并段落"])
    }
    @Test func 带数字的() {
        #expect(Wording.progress(3, 8) == "3 / 8" && Wording.parts(3, 8) == "3 / 8 段" && Wording.count(2, of: 6) == "2 / 6 行")
        #expect(Wording.button("复制", 0) == "复制" && Wording.button("翻译", 2) == "翻译 2 行")
        #expect(Wording.tooLarge(12 << 20, limit: 10 << 20) == "12 MB，服务上限 10 MB")
        #expect(Wording.tooLarge(10 << 20 + 1, limit: 10 << 20) != "10 MB，服务上限 10 MB")
        #expect(Wording.tooLarge(12 << 20, limit: nil) == "12 MB，超过服务上限")
        #expect(Wording.unavailable("视觉模型") == "「视觉模型」用不了")
    }
    /// 同一句里的两个数写法要一样，过千时才看得出。
    @Test func 过千的两个数() {
        let thousands = { (n: Int) in n.formatted(.number.locale(Words.locale)) }
        #expect(Wording.count(1200, of: 1500) == "\(thousands(1200)) / \(thousands(1500)) 行")
        #expect(Wording.parts(1200, 1500) == "\(thousands(1200)) / \(thousands(1500)) 段")
    }
    /// 界面语言一个进程只定一次，所以另起一个英文的。
    @Test func 英文的窗口标题用破折号连接() async {
        await #expect(processExitsWith: .success) {
            setenv("POPDO_LANGUAGE", "en", 1)
            #expect([OcrOrigin.pin, .file("a.png"), .other].map(Wording.windowTitle) == ["Text Recognition — Pin", "Text Recognition — a.png", "Text Recognition"])
        }
    }
    @Test func 来源与原因() {
        #expect([OcrOrigin.screenshot, .clipboard, .file("a.png"), .pin, .editor, .other].map(Wording.origin) == ["截图", "剪贴板", "a.png", "贴图", "编辑", nil])
        #expect([OcrOrigin.pin, .file("a.png"), .other].map(Wording.windowTitle) == ["识字 贴图", "识字 a.png", "识字"])
        #expect(Wording.text(for: .cancelled) == nil && Wording.text(for: .failed(.clipboard, "原因")) == "原因")
    }
}

@MainActor @Suite struct 最窄的来源 {
    /// 剩下的地方写不出几个字时整个不显示，不留一个「…」；悬停照旧说得全。
    @Test func 剩不下几个字就不显示() {
        let label = OriginLabel(labelWithString: "Screenshot"), whole = label.intrinsicContentSize.width
        for (width, isShown) in [(whole, true), (whole - 1, true), (40, true), (30, false), (8, false)] {
            label.setFrameSize(NSSize(width: width, height: 16))
            #expect((label.textColor == .quiet) == isShown && (label.textColor == .clear) != isShown, "\(width)")
        }
        let short = OriginLabel(labelWithString: "Pin")
        short.setFrameSize(short.intrinsicContentSize)
        #expect(short.textColor == .quiet)
    }
    @Test func 英文里服务一项用单数() async {
        await #expect(processExitsWith: .success) {
            setenv("POPDO_LANGUAGE", "en", 1)
            #expect(Wording.service == "Service")
        }
    }
}
