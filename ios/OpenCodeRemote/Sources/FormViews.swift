import SwiftUI

// MARK: - question 工具的表单弹层（实时事件 + 轮询共同驱动）

struct FormOverlay: View {
    @EnvironmentObject var app: AppState

    var body: some View {
        if let form = app.activeForms.first {
            ZStack {
                Color.black.opacity(0.18)
                    .ignoresSafeArea()
                FormSheet(form: form)
                    .id(form.id) // 轮询刷新同一表单时保留已填答案
                    .transition(.scale.combined(with: .opacity))
            }
            .zIndex(1000)
        }
    }
}

struct FormSheet: View {
    @EnvironmentObject var app: AppState
    let form: OCForm

    @State private var answers: [String: Any] = [:]
    @State private var showCancelConfirm = false

    private var isSubmitting: Bool {
        app.submittingForms.contains(form.id)
    }

    private var allRequiredAnswered: Bool {
        form.fields.filter { $0.required == true }.allSatisfy { field in
            guard let v = answers[field.key] else { return false }
            if let s = v as? String { return !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            if let arr = v as? [String] { return !arr.isEmpty }
            return true
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "questionmark.bubble.fill")
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text(form.title == "Questions" ? "opencode 想问你" : form.title)
                        .font(.headline)
                    Text("回答后 AI 会继续执行")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    showCancelConfirm = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
                .disabled(isSubmitting)
            }
            .padding(16)

            Divider()

            ScrollView {
                VStack(spacing: 20) {
                    ForEach(form.fields) { field in
                        FormFieldView(field: field, value: Binding(
                            get: { answers[field.key] },
                            set: { answers[field.key] = $0 }
                        ))
                    }
                }
                .padding(16)
            }
            .frame(maxHeight: 400)

            if let error = app.formError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
            }

            Divider()

            HStack(spacing: 12) {
                Button("取消") {
                    showCancelConfirm = true
                }
                .buttonStyle(.bordered)
                .disabled(isSubmitting)

                Button {
                    app.replyForm(form, answers: answers)
                } label: {
                    HStack {
                        if isSubmitting { ProgressView().scaleEffect(0.8) }
                        Text(isSubmitting ? "提交中…" : "提交回答")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!allRequiredAnswered || isSubmitting)
            }
            .padding(16)
        }
        .frame(maxWidth: 430)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .shadow(radius: 24)
        .padding(24)
        .confirmationDialog("取消这个问题？AI 会停止本次提问。", isPresented: $showCancelConfirm, titleVisibility: .visible) {
            Button("取消问题", role: .destructive) {
                app.cancelForm(form)
            }
        }
        .onAppear {
            for field in form.fields {
                if let def = field.`default` {
                    answers[field.key] = jsonValue(def)
                } else if field.type == "multiselect" {
                    answers[field.key] = [String]()
                } else if field.type == "boolean" {
                    answers[field.key] = false
                }
            }
        }
    }

    private func jsonValue(_ any: AnyCodable) -> Any {
        let v = any.value
        if let s = v as? String { return s }
        if let b = v as? Bool { return b }
        if let n = v as? Int { return n }
        if let d = v as? Double { return d }
        if let arr = v as? [Any] { return arr.compactMap { $0 as? String } }
        return ""
    }
}

// MARK: - 单个表单字段

struct FormFieldView: View {
    let field: FormField
    @Binding var value: Any?
    @State private var customText = ""

    private var options: [FormOption] { field.options ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                if let title = field.title, !title.isEmpty {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                }
                if field.required == true {
                    Text("*").foregroundStyle(.red)
                }
            }
            if let desc = field.description, !desc.isEmpty {
                Text(desc)
                    .font(.callout)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            switch field.type {
            case "multiselect":
                ForEach(options) { opt in
                    optionButton(opt, multiple: true)
                }
                if field.custom == true {
                    customMultiselectInput
                }

            case "boolean":
                Toggle(field.title ?? field.key, isOn: Binding(
                    get: { value as? Bool ?? false },
                    set: { value = $0 }
                ))

            case "integer", "number":
                TextField(field.placeholder ?? "输入数字", text: Binding(
                    get: {
                        if let n = value as? Int { return String(n) }
                        if let d = value as? Double { return String(d) }
                        return ""
                    },
                    set: { text in
                        if field.type == "integer" {
                            value = Int(text)
                        } else {
                            value = Double(text)
                        }
                    }
                ))
                .keyboardType(field.type == "integer" ? .numberPad : .decimalPad)
                .textFieldStyle(.roundedBorder)

            default: // string
                if !options.isEmpty {
                    ForEach(options) { opt in
                        optionButton(opt, multiple: false)
                    }
                    if field.custom == true {
                        customSingleInput
                    }
                } else {
                    TextField(field.placeholder ?? "输入回答", text: Binding(
                        get: { value as? String ?? "" },
                        set: { value = $0 }
                    ))
                    .textFieldStyle(.roundedBorder)
                }
            }
        }
    }

    private func optionButton(_ opt: FormOption, multiple: Bool) -> some View {
        let selected: Bool = {
            if multiple { return (value as? [String] ?? []).contains(opt.value) }
            return value as? String == opt.value
        }()
        return Button {
            if multiple {
                var arr = value as? [String] ?? []
                if selected { arr.removeAll { $0 == opt.value } } else { arr.append(opt.value) }
                value = arr
            } else {
                value = opt.value
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: selected ? (multiple ? "checkmark.square.fill" : "largecircle.fill.circle") : (multiple ? "square" : "circle"))
                    .foregroundStyle(selected ? Color.accentColor : .secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(opt.label)
                        .foregroundStyle(.primary)
                    if let d = opt.description, !d.isEmpty {
                        Text(d)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
            }
            .padding(10)
            .background(selected ? Color.accentColor.opacity(0.10) : Color(.tertiarySystemFill).opacity(0.45), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var customSingleInput: some View {
        HStack(spacing: 8) {
            Image(systemName: "pencil.line")
                .foregroundStyle(.secondary)
            TextField(field.placeholder ?? "自己输入回答…", text: Binding(
                get: { customText },
                set: { text in
                    customText = text
                    value = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : text
                }
            ))
        }
        .padding(10)
        .background(Color(.tertiarySystemFill).opacity(0.45), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onAppear {
            if let current = value as? String, !options.contains(where: { $0.value == current }) {
                customText = current
            }
        }
    }

    private var customMultiselectInput: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                TextField(field.placeholder ?? "添加自己的回答…", text: $customText)
                    .textFieldStyle(.roundedBorder)
                Button("添加") {
                    let text = customText.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty else { return }
                    var arr = value as? [String] ?? []
                    if !arr.contains(text) { arr.append(text) }
                    value = arr
                    customText = ""
                }
                .disabled(customText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            let customValues = (value as? [String] ?? []).filter { item in
                !options.contains(where: { $0.value == item })
            }
            ForEach(customValues, id: \.self) { item in
                HStack {
                    Text(item)
                    Spacer()
                    Button {
                        var arr = value as? [String] ?? []
                        arr.removeAll { $0 == item }
                        value = arr
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                }
                .font(.caption)
                .padding(.horizontal, 8)
            }
        }
    }
}
