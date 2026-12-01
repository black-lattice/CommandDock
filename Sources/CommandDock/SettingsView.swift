import SwiftUI
import ServiceManagement
import CommandDockCore

final class SettingsNavigation: ObservableObject {
    enum Tab { case general, bindings }
    @Published var tab = Tab.general
    @Published var editingKey: KeyboardKey?
}

struct SettingsView: View {
    @ObservedObject var store: AppStore
    @ObservedObject var navigation: SettingsNavigation
    let retryPermission: () -> Void
    let requestPermission: () -> Void
    let preview: () -> Void
    @State private var query = ""
    @State private var loginEnabled = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?
    @State private var resetConfirm = false

    var body: some View {
        TabView(selection: $navigation.tab) {
            general.tabItem { Label("通用", systemImage: "gearshape") }.tag(SettingsNavigation.Tab.general)
            bindings.tabItem { Label("按键绑定", systemImage: "keyboard") }.tag(SettingsNavigation.Tab.bindings)
        }.padding(12).frame(minWidth: 560, minHeight: 370)
        .onChange(of: navigation.tab) { tab in
            if tab == .bindings { store.refreshApplicationCache() }
        }
        .sheet(item: $navigation.editingKey) { key in
            BindingEditor(store: store, key: key)
        }
        .alert("恢复默认绑定？", isPresented: $resetConfirm) {
            Button("取消", role: .cancel) {}
            Button("恢复", role: .destructive) { store.installDefaults() }
        } message: { Text("这会替换当前绑定。建议先导出一份备份。") }
    }
    private var general: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                connection
                TriggerSettingsView(store: store)
                Toggle("暂停全局触发", isOn: $store.paused)
                Toggle("登录时自动启动", isOn: $loginEnabled)
                    .onChange(of: loginEnabled) { enabled in
                        do {
                            if enabled { try SMAppService.mainApp.register() }
                            else { try SMAppService.mainApp.unregister() }
                            loginError = SMAppService.mainApp.status == .requiresApproval ? "请在系统设置 → 通用 → 登录项中允许 CommandDock。" : nil
                        } catch {
                            loginError = "登录项设置失败：\(error.localizedDescription)"
                            loginEnabled = SMAppService.mainApp.status == .enabled
                        }
                    }
                if let loginError = loginError { Text(loginError).font(.caption).foregroundColor(.orange) }
                ApplicationPauseSettings(store: store)
                if store.triggerMode != .shortcut {
                    HStack {
                        Text("单击最长按住时间")
                        Slider(value: $store.tapDuration, in: 0.2...0.8, step: 0.1).frame(width: 160)
                        Text(String(format: "%.1f 秒", store.tapDuration)).monospacedDigit()
                    }
                }
                GroupBox {
                    VStack(alignment: .leading, spacing: 10) {
                        Toggle("盲操作实验：延迟显示键盘提示", isOn: $store.blindLaunchEnabled)
                        Text("呼出后立即接收绑定键，快速按键可直接执行操作。等待后才显示浮窗；未绑定键立即显示提示。菜单栏预览始终立即显示。")
                            .font(.caption).foregroundColor(.secondary)
                        if store.blindLaunchEnabled {
                            HStack {
                                Text("提示延迟")
                                Slider(value: $store.hintDelay, in: 0.1...0.6, step: 0.05).frame(width: 160)
                                Text(String(format: "%.0f 毫秒", store.hintDelay * 1000)).monospacedDigit()
                            }
                            Text("本次运行：提示前启动 \(store.experiment.launchesBeforeHint) 次 · 提示后启动 \(store.experiment.launchesAfterHint) 次 · 取消 \(store.experiment.cancellations) 次")
                                    .font(.caption).foregroundColor(.secondary)
                            HStack {
                                if let average = store.experiment.averageResponseTime {
                                    Text(String(format: "从触发到操作按键平均 %.0f 毫秒", average * 1000))
                                        .font(.caption).foregroundColor(.secondary)
                                }
                                Spacer()
                                Button("清零统计") { store.experiment = LauncherExperiment() }
                            }
                            Text("仅统计实验模式中的次数和耗时，退出后清零，不保存键位、应用名或输入内容。")
                                .font(.caption).foregroundColor(.secondary)
                        }
                    }.padding(8).frame(maxWidth: .infinity, alignment: .leading)
                }
                Text("⌘C、⌘V、⌘Tab 等组合键保持原有功能。浮窗显示时按组合键会先收起浮窗。安全输入模式（例如密码框）可能暂时阻止全局监听。")
                    .font(.caption).foregroundColor(.secondary)
                Spacer(minLength: 0)
                HStack {
                    Spacer()
                    Text("CommandDock \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "开发版") · 原生 macOS")
                        .font(.caption).foregroundColor(.secondary)
                }
            }.padding(16).frame(maxWidth: 640).frame(maxWidth: .infinity)
        }
    }
    private var connection: some View {
        let available = store.listenerReady && !store.paused && store.autoPausedAppName == nil
        return GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label(store.listenerStatus, systemImage: available ? "checkmark.circle.fill" : "exclamationmark.circle")
                        .foregroundColor(available ? .primary : .orange)
                    Spacer()
                    Button("试用浮窗", action: preview)
                }
                if store.paused {
                    Text("恢复全局触发后即可使用快捷键。")
                } else if !store.listenerReady {
                    Text("在系统设置中允许 CommandDock 使用辅助功能，然后点击「重新连接」。")
                    HStack {
                        Button("启用全局快捷键", action: requestPermission)
                        Button("重新连接", action: retryPermission)
                    }
                    if !store.listenerMessage.isEmpty {
                        Text(store.listenerMessage).font(.caption).foregroundColor(.secondary)
                    }
                } else if available {
                    Text("关闭设置或切回其他应用后，即可使用当前呼出方式。")
                        .foregroundColor(.secondary)
                }
            }.font(.callout).padding(8).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var searchText: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var matchingKeys: [KeyboardKey] { store.keys(matching: searchText) }

    private var bindings: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundColor(.secondary)
                TextField("查找名称或键位", text: $query)
                    .textFieldStyle(.roundedBorder).frame(maxWidth: 280)
                    .onSubmit { navigation.editingKey = matchingKeys.first }
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.borderless).accessibilityLabel("清除搜索")
                }
                Spacer()
                Button("试用浮窗", action: preview)
                Menu("更多") {
                    Button("导入绑定…") { store.importBindings() }
                    Button("导出绑定…") { store.exportBindings() }
                    Divider()
                    Button("恢复默认绑定…") { resetConfirm = true }
                }.fixedSize()
            }
            if searchText.isEmpty {
                Text("点击键位编辑，或拖入目标。拖动已有绑定可移动或交换键位。")
                    .font(.callout).foregroundColor(.secondary)
                GeometryReader { area in
                    ScrollView([.horizontal, .vertical]) {
                        BindingKeyboardView(store: store) { navigation.editingKey = $0 }
                            .frame(minWidth: area.size.width)
                    }
                }
            } else if matchingKeys.isEmpty {
                Text("没有找到「\(searchText)」").foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(matchingKeys) { key in
                            let binding = store.binding(for: key.code)
                            Button { navigation.editingKey = key } label: {
                                HStack(spacing: 12) {
                                    Text(key.label).font(.system(.body, design: .monospaced))
                                        .frame(width: 44, height: 26)
                                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 5))
                                    if let binding {
                                        Image(nsImage: store.icon(for: binding)).resizable().frame(width: 20, height: 20)
                                    }
                                    Text(binding?.name ?? "添加绑定").lineLimit(1)
                                    Spacer()
                                    Text(binding?.kind.title ?? "").foregroundColor(.secondary)
                                    Image(systemName: "pencil").foregroundColor(.secondary)
                                }.padding(8).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            Divider()
                        }
                    }
                }
            }
        }.padding(16).frame(maxHeight: .infinity, alignment: .top)
    }
}
