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
        FormSheet(form.title, width: form.kind.hasModels ? 440 : 350) {
            Group {
                ForEach(form.fields) { field in
                    if field.id == .model { model(field) } else { row(field) }
                }
                if form.kind.uses.count > 1, !form.isLocked {
                    FieldRow("用于") {
                        Picker("用于", selection: $form.purpose) { ForEach(form.kind.uses, id: \.self) { Text($0.title).tag($0) } }
                            .pickerStyle(.radioGroup).horizontalRadioGroupLayout().labelsHidden()
                    }
                }
            }.disabled(form.isSaving)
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
        let note = form.isSystemOnly && !form.kind.hasModels && field.id == form.fields.last?.id ? "已设为只用系统自带" : nil
        return FieldRow(field.title, failure: failure, note: note) {
            if field.options.isEmpty {
                let hint = Text(form.placeholder(field)).foregroundStyle(.quiet)   // 不写颜色是系统的占位色，不随主题变
                Group {
                    // 密钥不回显；没改过的只说「已保存」，不拿假的圆点充数。
                    if field.id == .secret { SecureField(field.title, text: value, prompt: hint) }
                    else { TextField(field.title, text: value, prompt: hint) }
                }
                .textFieldStyle(.roundedBorder).labelsHidden().focused($focus, equals: field.id).failedField(failure != nil)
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
                        ChoiceMenu(field.title, form.models.map(item), selection: form.pickedModel, placeholder: "选择模型",
                                   command: .init("手动填写…") { form.fillByHand(); focus = .model }) { form.set($0, for: .model) }
                            .frame(width: 250)
                    } else {
                        TextField(field.title, text: Binding(get: { form.text(.model) }, set: { form.set($0, for: .model) }), prompt: Text(""))
                            .textFieldStyle(.roundedBorder).labelsHidden().focused($focus, equals: .model).accessibilityLabel(field.title)
                    }
                }.failedField(failure != nil).disabled(form.isLocked)
                if form.isListing { ProgressView().controlSize(.small).frame(width: 30, height: 28).accessibilityLabel("正在获取模型列表") } else {
                    Button(action: form.refresh) { Image(systemName: "arrow.clockwise") }.disabled(!form.canRefresh).help("获取模型列表").accessibilityLabel("获取模型列表")
                }
            }
        }
    }
    /// 不兼容的不能选（SVC-04）。
    private func item(_ model: ModelOption) -> ChoiceItem<String> {
        switch model.state {
        case .verified: ChoiceItem(model.id, model.id, note: "已验证")
        case .claimed: ChoiceItem(model.id, model.id, note: "厂商称支持")
        case .untested: ChoiceItem(model.id, model.id, note: "未测试")
        case .incompatible(let reason): ChoiceItem(model.id, model.id, note: reason, isEnabled: false)
        }
    }

    @ViewBuilder private var footer: some View {
        if form.isTesting {
            StatusMark(.busy, "测试中")
            Button("停止", action: form.stopTest).keyboardShortcut(.cancelAction)
            Spacer(minLength: 0)
        } else {
            if form.isEditing {
                Button(role: .destructive, action: form.remove) { Text("删除…").foregroundStyle(.failure.opacity(form.isSaving ? 0.4 : 1)) }.disabled(form.isSaving)
            }
            if form.isVerified { VerifiedMark() } else { Button(form.wasRefused ? "重新测试…" : "测试连接…", action: form.test).disabled(!form.canTest) }
            Spacer(minLength: 0)
            Button("取消", action: form.cancel).keyboardShortcut(.cancelAction).disabled(form.isSaving)
        }
        Button(form.isEditing ? "保存" : "添加", action: form.save).keyboardShortcut(.defaultAction).disabled(!form.canSave)
    }
}
