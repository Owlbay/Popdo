import AppWords
import ExternalRequests
import Look
import Providers
import SwiftUI

/// 添加与编辑一份服务（画板 LangAddModel、LangAddForms）。照 `ProviderKind.fields` 摆，不为某个厂商另写。
struct ProviderFormSheet: View {
    @Bindable var form: ProviderFormModel
    @FocusState private var focus: ProviderField.ID?
    @State private var place = MenuAnchor.Place()

    var body: some View {
        FormSheet(form.title, width: max(form.kind.hasModels || form.kind.note != nil ? 440 : 350, Self.footerWidth)) {
            Group {
                ForEach(form.fields) { field in
                    if field.id == .model { model(field) } else { row(field) }
                }
                if form.kind.uses.count > 1, !form.isLocked {
                    FieldRow(tr("用于")) {
                        Picker(tr("用于"), selection: $form.purpose) { ForEach(form.kind.uses, id: \.self) { Text($0.title).tag($0) } }
                            .pickerStyle(.radioGroup).horizontalRadioGroupLayout().labelsHidden()
                    }
                }
            }.disabled(form.isSaving)
            if KindNote.isNeeded(for: form.kind) { FieldRow("") { KindNote(kind: form.kind) } }
            if let failure = form.failure { FieldRow("") { FieldFailure(failure) } }
        } footer: { footer }
        .background { MenuAnchor(place: place) }
        .onAppear {
            form.window = { [place] in place.view?.window }
            focus = form.focus ?? form.fields.first { $0.options.isEmpty }?.id
        }
        .onChange(of: focus) { old, _ in if let old { form.settle(old) } }
    }

    private func row(_ field: ProviderField) -> some View {
        let failure = form.failure(in: field.id), value = Binding(get: { form.text(field.id) }, set: { form.set($0, for: field.id) })
        // 有模型一栏的写在那一栏下面。
        let note = form.isSystemOnly && !form.kind.hasModels && field.id == form.fields.last?.id ? tr("已设为只用系统自带") : nil
        return FieldRow(field.title, failure: failure, note: note) {
            if field.options.isEmpty {
                let hint = Text(form.placeholder(field)).foregroundStyle(.quiet)   // 不写颜色是系统的占位色，不随主题变
                Group {
                    // 密钥不回显；没改过的只说「已保存」，不拿假的圆点充数。
                    if field.id == .secret { SecureField(field.title, text: value, prompt: hint) }
                    else { TextField(field.title, text: value, prompt: hint) }
                }
                .themedField().labelsHidden().focused($focus, equals: field.id).failedField(failure != nil)
                .accessibilityLabel(field.title)
                .task(id: value.wrappedValue) { if (try? await Task.sleep(for: .seconds(1))) != nil { form.settle(field.id) } }
            } else {
                HStack(spacing: 10) {
                    Picker(field.title, selection: value) { ForEach(field.options, id: \.value) { Text($0.title).tag($0.value) } }
                        .pickerStyle(.segmented).labelsHidden().fixedSize()
                    Text((try? ServiceEndpoint(value.wrappedValue).host) ?? "").font(.system(size: 12)).foregroundStyle(.quiet)
                }
            }
        }
    }
    private func model(_ field: ProviderField) -> some View {
        let failure = form.failure(in: .model), status = form.listStatus()
        return FieldRow(field.title, failure: failure ?? (status?.isFailure == true ? status?.text : nil), note: status?.text) {
            HStack(spacing: 8) {
                Group {
                    if form.showsModelMenu {
                        ChoiceMenu(field.title, form.models.map(item), selection: form.pickedModel, placeholder: tr("选择模型"),
                                   command: .init(tr("手动填写…")) { form.fillByHand(); focus = .model }) { form.set($0, for: .model) }
                            .frame(width: 250)
                    } else {
                        TextField(field.title, text: Binding(get: { form.text(.model) }, set: { form.set($0, for: .model) }), prompt: Text(""))
                            .themedField().labelsHidden().focused($focus, equals: .model).accessibilityLabel(field.title)
                    }
                }.failedField(failure != nil).disabled(form.isLocked)
                if form.isListing { ProgressView().controlSize(.small).frame(width: 30, height: 28).accessibilityLabel(tr("正在获取模型列表")) } else {
                    Button(action: form.refresh) { Image(systemName: "arrow.clockwise") }.disabled(!form.canRefresh).help(tr("获取模型列表")).accessibilityLabel(tr("获取模型列表"))
                }
            }
        }
    }
    /// 不兼容的不能选（SVC-04）。
    private func item(_ model: ModelOption) -> ChoiceItem<String> {
        switch model.state {
        case .verified: ChoiceItem(model.id, model.id, note: tr("已验证"))
        case .claimed: ChoiceItem(model.id, model.id, note: tr("厂商称支持"))
        case .untested: ChoiceItem(model.id, model.id, note: tr("未测试"))
        case .incompatible(let reason): ChoiceItem(model.id, model.id, note: reason.text, isEnabled: false)
        }
    }

    /// 编辑时底下那排按钮最多要多宽：四个按钮各留 28 的边，四道 8 的缝，加表单两边的 20。中文用不到，英文的几个字长。
    private static let footerWidth: CGFloat = {
        let test = max(textWidth(tr("重新测试…"), .systemFont(ofSize: 13)), textWidth(tr("测试连接…"), .systemFont(ofSize: 13)))
        return [tr("删除…"), tr("取消"), tr("保存")].reduce(test + 4 * 28 + 4 * 8 + 2 * 20) { $0 + textWidth($1, .systemFont(ofSize: 13)) }
    }()
    @ViewBuilder private var footer: some View {
        if form.isTesting {
            StatusMark(.busy, tr("测试中"))
            Button(tr("停止"), action: form.stopTest).keyboardShortcut(.cancelAction)
            Spacer(minLength: 0)
        } else {
            if form.isEditing {
                Button(role: .destructive, action: form.remove) { Text(tr("删除…")).foregroundStyle(.failure.opacity(form.isSaving ? 0.4 : 1)) }.disabled(form.isSaving)
            }
            if form.isVerified { VerifiedMark() } else { Button(form.wasRefused ? tr("重新测试…") : tr("测试连接…"), action: form.test).disabled(!form.canTest) }
            Spacer(minLength: 0)
            Button(tr("取消"), action: form.cancel).keyboardShortcut(.cancelAction).disabled(form.isSaving)
        }
        Button(form.isEditing ? tr("保存") : tr("添加"), action: form.save).keyboardShortcut(.defaultAction).disabled(!form.canSave)
    }
}

@MainActor func textWidth(_ text: String, _ font: NSFont) -> CGFloat { ceil((text as NSString).size(withAttributes: [.font: font]).width) }

/// 字段下面的说明、去哪里申请与查看密钥、条款要求能看到的声明（画板 LangAddForms）。
private struct KindNote: View {
    let kind: ProviderKind
    @State private var showsLegal = false
    @Environment(\.openURL) private var openURL
    /// 12 点的字行高 18，多出的 3 点上下各半；`lineSpacing` 只管行与行之间，首尾两行要自己补。
    private static let lead: CGFloat = 1.5
    static func isNeeded(for kind: ProviderKind) -> Bool { kind.note != nil || kind.signUp != nil || kind.keys != nil || kind.legal != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let note = kind.note { text(note) } else { links }
            if showsLegal, let legal = kind.legal {
                Text(legal).font(.system(size: 12)).lineSpacing(2 * Self.lead).foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 9 + Self.lead).padding(.horizontal, 12).background(.control, in: .rect(cornerRadius: 7))
            }
        }
    }
    /// 链接跟在说明末尾，几个算一组，整组放不下才一起换行：末尾留一块一样宽的空白随字折行，再把链接摆上去。
    private func text(_ note: String) -> some View {
        let gap = Text(" ").kerning(7), room = Image(nsImage: NSImage(size: CGSize(width: linksWidth, height: 1), flipped: false) { _ in true })
        return Text("\(note)\(gap)\(room)").font(.system(size: 12)).lineSpacing(2 * Self.lead).foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, Self.lead)
            .accessibilityLabel(note)
            .overlayPreferenceValue(Text.LayoutKey.self) { texts in
                GeometryReader { proxy in
                    if let text = texts.first, let line = text.layout.last, let room = line.last {
                        let origin = proxy[text.origin]
                        links.offset(x: origin.x + room.typographicBounds.rect.minX, y: origin.y + line.typographicBounds.rect.midY - 9)
                    }
                }
            }
    }
    private var signUp: String { kind.id == ProviderKind.libreTranslate.id ? tr(key: .init("service.install", defaultValue: "去申请", comment: "LibreTranslate 要自己装，点开的是安装说明")) : tr("去申请") }
    private var linksWidth: CGFloat {
        func width(_ text: String) -> CGFloat { textWidth(text, .systemFont(ofSize: 12, weight: .medium)) }
        let widths = [kind.signUp.map { _ in width(signUp) }, kind.keys.map { _ in width(tr("查看密钥")) }, kind.legal.map { _ in width(tr("免责声明")) + 14 }].compactMap(\.self)
        return max(widths.reduce(-14) { $0 + 14 + $1 }, 1)
    }
    private var links: some View {
        HStack(spacing: 14) {
            if let url = kind.signUp { Button(signUp) { openURL(url) } }
            if let url = kind.keys { Button(tr("查看密钥")) { openURL(url) } }
            if kind.legal != nil {
                Button { showsLegal.toggle() } label: {
                    HStack(spacing: 2) {
                        Text(tr("免责声明"))
                        Image(systemName: showsLegal ? "chevron.down" : "chevron.right").font(.system(size: 8, weight: .semibold)).frame(width: 12).accessibilityHidden(true)
                    }
                }.accessibilityValue(showsLegal ? tr("已展开") : tr("已收起"))
            }
        }
        .font(.system(size: 12, weight: .medium)).foregroundStyle(.tint).buttonStyle(.plain).frame(height: 18).fixedSize()
    }
}
