import Contracts
import Foundation
import MicrophoneAccess
import Observation
import SpeechCommon

/// 设置页里的行，「更换…」「选麦克风…」打开设置时停在它们上面。
enum DictationAnchor { static let language = "language", microphone = "microphone" }

/// 菜单里的一项。
struct MenuChoice {
    var title: String
    var detail: String?
    var isOn = false
    var run: @MainActor () -> Void
    @MainActor static let line = MenuChoice(title: "-") {}
}

/// 设置区读写的全部东西。只碰偏好与共享服务，不创建组件实例。
@MainActor @Observable final class DictationSettingsModel {
    private(set) var settings: DictationSettings
    /// 转写的首选、授权不是可观察的，变了靠它重画。
    private var turn = 0
    @ObservationIgnored private let context: SettingsContext
    @ObservationIgnored private let engine: any SpeechEngine
    @ObservationIgnored private let microphone: (any MicrophoneService)?
    @ObservationIgnored private let transcription: (any ClipTranscription)?
    let hasInsertion: Bool
    @ObservationIgnored private var watches: [Subscription] = []

    init(_ context: SettingsContext, engine: any SpeechEngine) {
        self.context = context; self.engine = engine
        microphone = try? context.service(.microphone); transcription = try? context.service(.clipTranscription)
        hasInsertion = (try? context.service(.textInsertion)) != nil
        settings = DictationSettings.load(context.preferences)
        watches = [context.changes.observe { [weak self] in self?.reload() }, context.permissions.changes.observe { [weak self] in self?.turn += 1 }]
        if let transcription { watches.append(transcription.changes.observe { [weak self] in self?.turn += 1 }) }
    }
    private func reload() { settings = DictationSettings.load(context.preferences) }
    /// 存不进去就照旧，界面不假装改了。
    private func change(_ edit: (inout DictationSettings) -> Void) {
        var next = DictationSettings.load(context.preferences)
        edit(&next)
        do throws(ActionError) { try context.preferences.save(next); settings = next } catch { reload() }
    }

    // MARK: 识别

    var hasServices: Bool { transcription != nil }
    var recognition: String {
        _ = turn
        guard case .service(let id) = transcription?.choice else { return "系统" }
        return transcription?.services.first { $0.id == id }?.title ?? Tip.noService.text
    }
    var recognitions: [MenuChoice] {
        guard let transcription else { return [] }
        let choice = transcription.choice
        return [MenuChoice(title: "系统", detail: "不联网", isOn: choice == .system) { transcription.choice = .system }]
            + transcription.services.map { service in MenuChoice(title: service.title, detail: service.detail, isOn: choice == .service(service.id)) { transcription.choice = .service(service.id) } }
            + [.line, MenuChoice(title: "服务设置…") { [context] in context.reveal.reveal(.services(purpose: "transcribe")) }]
    }

    // MARK: 语言与麦克风

    static let standard = "跟随系统"
    static func name(_ language: String) -> String { Locale(identifier: "zh-Hans").localizedString(forIdentifier: language) ?? language }
    var language: String { settings.language.map(Self.name) ?? Self.standard }
    /// 菜单打开时才查：要给每个语言建一个识别器。用外接服务时系统识别得了什么不相干，全部列出，也不建识别器。
    var languages: [MenuChoice] {
        let isSystem = transcription.map { $0.choice == .system } ?? true, chosen = settings.language
        var ids = engine.languages.filter { !isSystem || $0 == chosen || engine.support($0) != .unsupported }
        if let chosen, !ids.contains(chosen) { ids.append(chosen) }
        return [MenuChoice(title: Self.standard, isOn: chosen == nil) { [weak self] in self?.change { $0.language = nil } }]
            + ids.map { ($0, Self.name($0)) }.sorted { $0.1.localizedStandardCompare($1.1) == .orderedAscending }.map { id, name in
                MenuChoice(title: name, isOn: id == chosen) { [weak self] in self?.change { $0.language = id } }
            }
    }
    var input: String { settings.microphone?.name ?? Self.standard }
    var inputs: [MenuChoice] {
        let chosen = settings.microphone
        var devices = (microphone?.devices ?? []).map { DictationSettings.Microphone(id: $0.id, name: $0.name) }
        if let chosen, !devices.contains(where: { $0.id == chosen.id }) { devices.append(chosen) }
        return [MenuChoice(title: Self.standard, isOn: chosen == nil) { [weak self] in self?.change { $0.microphone = nil } }]
            + devices.map { device in MenuChoice(title: device.name, isOn: device.id == chosen?.id) { [weak self] in self?.change { $0.microphone = device } } }
    }

    // MARK: 插入

    var inserts: Bool { settings.insertsIntoOtherApps }
    var lacksAccessibility: Bool { _ = turn; return inserts && !context.permissions.isGranted(.accessibility) }
    /// 打开的那一下没问过就问一次；之前不问，问过也不再弹。
    func setInserts(_ isOn: Bool) {
        change { $0.insertsIntoOtherApps = isOn }
        guard inserts, !context.permissions.isGranted(.accessibility), !context.permissions.wasAsked(.accessibility) else { return }
        Task { [weak self, context] in _ = try? await context.permissions.request(.accessibility); self?.turn += 1 }
    }
    func allow() { context.reveal.reveal(.permission(.accessibility)) }
}
