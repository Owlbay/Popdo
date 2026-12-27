import Words

/// 权限的名字只写在这里。用户要拿全名和路径去系统设置里找，所以它们跟系统的语言和版本走，不跟界面语言（多语言规格决策 13、14）。
extension Permission {
    /// 系统设置里的全名：`录屏与系统录音`、`无障碍`。
    public var nameInSettings: String { nameInSettings(isRenamed: Self.isRenamed) { systemName($0) } }
    /// 界面里的叫法。只有「录屏」与全名不同，它是我们自己的叫法，跟界面语言。
    public var shortName: String {
        self == .screenCapture ? tr(key: .init("permission.screen", defaultValue: "录屏", comment: "权限的短名")) : nameInSettings
    }
    /// 去哪里开权限：`系统设置 › 隐私与安全`。
    public static var settingsPath: String { settingsPath(isRenamed: isRenamed) { systemName($0) } }

    /// 打字查找时认的名字，新旧两个叫法、两种语言都在里面，不管现在显示哪个。只供查找，不显示。
    public var searchNames: [String] {
        switch self {
        case .screenCapture: ["录屏", "Screen Recording"] + Self.words(name("录屏与系统录音"))   // 不译：两种语言的短名都要认
        case .microphone: Self.words(name("麦克风"))
        case .speechRecognition: Self.words(name("语音识别"))
        case .accessibility: Self.words(name("无障碍"), name("辅助功能"))
        }
    }
    /// 同上，找的是「隐私与安全性」这一页。
    public static var settingsSearchNames: [String] { words(name("隐私与安全"), name("隐私与安全性")) }

    // MARK: 以下可以换掉系统版本与语言来测

    /// macOS 27 把两个中文名改了，英文没变。版本只在这里判断。
    private static var isRenamed: Bool { if #available(macOS 27, *) { true } else { false } }
    func nameInSettings(isRenamed: Bool, systemName: (String.LocalizationValue) -> String) -> String {
        switch self {
        case .screenCapture: systemName("录屏与系统录音")
        case .microphone: systemName("麦克风")
        case .speechRecognition: systemName("语音识别")
        case .accessibility: isRenamed ? systemName("无障碍") : systemName("辅助功能")
        }
    }
    static func settingsPath(isRenamed: Bool, systemName: (String.LocalizationValue) -> String) -> String {
        isRenamed ? systemName("系统设置 › 隐私与安全") : systemName("系统设置 › 隐私与安全性")
    }
    /// 两个中文名的英文是同一个，只留一份。
    private static func words(_ names: Name...) -> [String] {
        var found: [String] = []
        for word in names.flatMap({ [$0.text] + $0.others }) where !found.contains(word) { found.append(word) }
        return found
    }
}
