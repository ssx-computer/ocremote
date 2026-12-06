import SwiftUI

// MARK: - question 工具的表单弹层（支持 string / multiselect / boolean / number）

struct FormOverlay: View {
    @EnvironmentObject var app: AppState

    var body: some View {
        if let form = app.activeForms.first {
            FormSheet(form: form)
                .transition(.scale.combined(with: .opacity))
        }
    }
}

struct FormSheet: View {
    @EnvironmentObject var app: AppState
    let form: OCForm

    @State private var answers: [String: Any] = [:]
    @State private var showCancelConfirm = false

    private var allRequiredAnswered: Bool {
        form.fields.filter { $0.required == true }.allSatisfy { field in
            guard let v = answers[field.key] else { return false }
            if let s = v as? String { return !s.isEmpty }
            if let arr = v as? [String] { return !arr.isEmpty }
            return true
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // 标题栏
            HStack {
                Image(systemName: "questionmark.bubble.fill")
                    .foregroundStyle(.tint)
                Text(form.title)
                    .font(.headline)
                    .lineLimit(2)
                Spacer()
                Button {
                    showCancelConfirm = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
            }
            .padding(16)

            Divider()

            ScrollView {
                VStack(spacing: 16) {
                    ForEach(form.fields) { field in
                        FormFieldView(field: field, value: Binding(
                            get: { answers[field.key] },
                            set: { answers[field.key] = $0 }
                        ))
                    }
                }
                .padding(16)
            }
            .frame(maxHeight: 340)

            Divider()

            HStack(spacing: 12) {
                Button("取消") {
                    showCancelConfirm = true
                }
                .buttonStyle(.bordered)

                Button("提交") {
                    app.replyForm(form, answers: answers)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!allRequiredAnswered)
            }
            .padding(16)
        }
        .frame(maxWidth: 420)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .shadow(radius: 24)
        .padding(24)
        .confirmationDialog("取消这个问题？opencode 会继续其他工作。", isPresented: $showCancelConfirm, titleVisibility: .visible) {
            Button("取消表单", role: .destructive) {
                app.activeForms.removeAll { $0.id == form.id }
            }
        }
        .onAppear {
            // 填充默认值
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

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(field.title ?? field.key)
                    .font(.subheadline.weight(.semibold))
                if field.required == true {
                    Text("*").foregroundStyle(.red)
                }
            }
            if let desc = field.description {
                Text(desc)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            switch field.type {
            case "multiselect":
                let opts = field.options ?? []
                ForEach(opts) { opt in
                    let selected = (value as? [String] ?? []).contains(opt.value)
                    Button {
                        var arr = value as? [String] ?? []
                        if selected {
                            arr.removeAll { $0 == opt.value }
                        } else {
                            arr.append(opt.value)
                        }
                        value = arr
                    } label: {
                        HStack {
                            Image(systemName: selected ? "checkmark.square.fill" : "square")
                                .foregroundStyle(selected ? Color.accentColor : .secondary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(opt.label)
                                    .foregroundStyle(.primary)
                                if let d = opt.description {
                                    Text(d).font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                        }
                    }
                    .buttonStyle(.plain)
                }

            case "boolean":
                Toggle("", isOn: Binding(
                    get: { value as? Bool ?? false },
                    set: { value = $0 }
                ))

            case "integer", "number":
                TextField("输入数字", text: Binding(
                    get: {
                        if let n = value as? Int { return String(n) }
                        if let d = value as? Double { return String(d) }
                        return ""
                    },
                    set: { value = field.type == "integer" ? (Int($0) as Any) : (Double($0) as Any) }
                ))
                .keyboardType(field.type == "integer" ? .numberPad : .decimalPad)
                .textFieldStyle(.roundedBorder)

            default: // string
                if let opts = field.options, !opts.isEmpty {
                    // 有选项的 string → 分段选择
                    Picker(field.title ?? field.key, selection: Binding(
                        get: { value as? String ?? "" },
                        set: { value = $0 }
                    )) {
                        Text("请选择").tag("")
                        ForEach(opts) { Text($0.label).tag($0.value) }
                    }
                    .pickerStyle(.menu)
                } else {
                    TextField(field.description ?? "输入回答", text: Binding(
                        get: { value as? String ?? "" },
                        set: { value = $0 }
                    ))
                    .textFieldStyle(.roundedBorder)
                }
            }
        }
    }
}
