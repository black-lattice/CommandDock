import SwiftUI
import CommandDockCore

struct BindingEditor: View {
    @ObservedObject var store: AppStore
    let key: KeyboardKey
    @Environment(\.dismiss) private var dismiss
    @State private var draft: AppBinding
    @State private var fileName: String
    @State private var runningApplications: [AppBinding] = []
    @State private var validation: String?

    init(store: AppStore, key: KeyboardKey) {
        self.store = store
        self.key = key
        var binding = store.binding(for: key.code) ?? AppBinding(path: "", name: "")
        let resolved = store.editorFileTarget(for: binding)
        // Old app bindings may use the bundle filename rather than its localized name.
        let legacyName = binding.kind == .application && binding.path.hasPrefix("/")
            ? URL(fileURLWithPath: binding.path).deletingPathExtension().lastPathComponent : nil
        let fileName = binding.name == legacyName ? binding.name : resolved?.name ?? ""
        if binding.name == Self.suggestedName(for: binding, fileName: fileName) {
            binding.name = ""
        }
        if let resolved { binding.path = resolved.path }
        _draft = State(initialValue: binding)
        _fileName = State(initialValue: fileName)
    }

    private static func suggestedName(for binding: AppBinding, fileName: String) -> String {
        switch binding.kind {
        case .website: return AppBinding.websiteURL(binding.path)?.host ?? ""
        case .shortcut: return binding.path.trimmingCharacters(in: .whitespacesAndNewlines)
        default: return fileName
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("设置 \(key.label) 键").font(.title2).fontWeight(.semibold)
            Form {
                Picker("类型", selection: $draft.kind) {
                    ForEach(BindingKind.allCases, id: \.self) { Text($0.title).tag($0) }
                }.onChange(of: draft.kind) { _ in
                    draft.path = ""; draft.bundleIdentifier = nil
                    draft.browserIdentifier = nil; draft.browserPath = nil
                    fileName = ""
                    validation = nil
                }
                if draft.kind == .shortcut {
                    TextField("快捷指令名称", text: $draft.path, prompt: Text("与快捷指令 App 中的名称一致"))
                    Text("执行本机已有的快捷指令。改名或删除后需更新此处；运行结果及授权由快捷指令 App 显示。")
                        .font(.caption).foregroundColor(.secondary)
                        .frame(width: 380, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("打开快捷指令 App") {
                        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.shortcuts") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                } else if draft.kind == .website {
                    TextField("网址", text: $draft.path, prompt: Text("https://example.com"))
                    HStack {
                        Text("浏览器")
                        Text(draft.browserPath.map { URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent } ?? "系统默认")
                            .foregroundColor(.secondary).lineLimit(1)
                        Spacer()
                        Button("选择…") {
                            if let url = AppStore.chooseURL(kind: .application) {
                                draft.browserIdentifier = Bundle(url: url)?.bundleIdentifier
                                draft.browserPath = url.path
                            }
                        }
                        Button("默认") { draft.browserIdentifier = nil; draft.browserPath = nil }
                    }
                } else {
                    fileTargetPicker
                }
                let suggested = Self.suggestedName(for: draft, fileName: fileName)
                TextField("显示名称", text: $draft.name, prompt: Text(suggested.isEmpty ? "自动使用目标名称" : suggested))
                if draft.kind == .application {
                    Toggle("已在前台时隐藏应用", isOn: $draft.toggleVisibility)
                }
            }
            if let validation = validation { Text(validation).font(.callout).foregroundColor(.red) }
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存", action: save).keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 540)
    }

    private var fileTargetPicker: some View {
        LabeledContent("启动目标") {
            VStack(alignment: .leading, spacing: 6) {
                if !draft.path.isEmpty {
                    Text(draft.path).foregroundColor(.secondary).lineLimit(2).truncationMode(.middle)
                }
                HStack {
                    if draft.kind == .application {
                        Menu("正在运行的应用") {
                            ForEach(runningApplications, id: \.path) { app in
                                Button(app.name) { selectTarget(app) }
                            }
                        }
                        .fixedSize()
                        .disabled(runningApplications.isEmpty)
                        .onReceive(NSWorkspace.shared.publisher(for: \.runningApplications).receive(on: RunLoop.main)) { apps in
                            runningApplications = AppStore.runningApplicationBindings(from: apps)
                        }
                    }
                    Button(draft.kind == .application ? "浏览应用…" : "选择\(draft.kind.title)…", action: browse)
                }
            }
        }
    }

    private func browse() {
        guard let url = AppStore.chooseURL(kind: draft.kind) else { return }
        guard let target = AppStore.fileBinding(url), target.kind == draft.kind else {
            validation = "请选择有效的\(draft.kind.title)。"
            return
        }
        selectTarget(target)
    }

    private func selectTarget(_ binding: AppBinding) {
        draft.path = binding.path
        draft.bundleIdentifier = binding.bundleIdentifier
        fileName = binding.name
        validation = nil
    }

    private func save() {
        if draft.kind == .website || draft.kind == .shortcut {
            draft.path = draft.path.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        draft.name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if draft.kind == .shortcut {
            guard draft.shortcutURL != nil else { validation = "请输入快捷指令名称。"; return }
            if draft.name.isEmpty { draft.name = draft.path }
        } else if draft.kind == .website {
            guard let url = AppBinding.websiteURL(draft.path) else {
                validation = "请输入完整的 http:// 或 https:// 网址。"; return
            }
            draft.path = url.absoluteString
            if draft.name.isEmpty { draft.name = url.host ?? "网址" }
        } else {
            guard let selected = store.editorFileTarget(for: draft) else {
                validation = "请选择有效的\(draft.kind.title)。"; return
            }
            draft.path = selected.path
            draft.bundleIdentifier = selected.bundleIdentifier
            if draft.name.isEmpty { draft.name = fileName.isEmpty ? selected.name : fileName }
        }
        store.set(draft, for: key.code)
        dismiss()
    }
}
