import SwiftUI
import CommandDockCore

struct KeyboardView: View {
    @ObservedObject var store: AppStore
    let launch: (UInt16) -> Void
    let dismiss: () -> Void
    let manageBindings: () -> Void
    let editBinding: (KeyboardKey) -> Void
    @State private var hoveredKey: UInt16?
    @State private var byName = false
    private let gap: CGFloat = 6
    private func width(_ units: Double) -> CGFloat { CGFloat(units) * 60 + CGFloat(units - 1) * gap }

    var body: some View {
        VStack(spacing: 12) {
            header
            if byName {
                bindingsByName
                    .frame(height: 66 * CGFloat(KeyboardLayout.rows.count) + gap * CGFloat(KeyboardLayout.rows.count) + 50)
            } else {
                keyboard
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 18)
        .frame(width: 999)
    }

    private var keyboard: some View {
        VStack(spacing: gap) {
            ForEach(KeyboardLayout.rows.indices, id: \.self) { index in
                HStack(spacing: gap) {
                    ForEach(KeyboardLayout.rows[index]) { key in
                        keycap(key)
                    }
                }
            }
            HStack(spacing: gap) {
                decorative("fn", 1)
                decorative("control", 1)
                decorative("option", 1)
                decorative("⌘", 1.25, accent: true)
                keycap(KeyboardKey(49, "space", width: 5.75), height: 50)
                decorative("⌘", 1.25, accent: true)
                decorative("option", 1)
                HStack(spacing: 3) {
                    Text("◀").frame(maxWidth: .infinity)
                    VStack(spacing: 0) { Text("▲"); Text("▼") }.frame(maxWidth: .infinity)
                    Text("▶").frame(maxWidth: .infinity)
                }.font(.system(size: 10)).foregroundColor(.secondary)
                    .frame(width: width(2.25), height: 50)
                    .background(Color.primary.opacity(0.04)).cornerRadius(8)
                    .accessibilityHidden(true)
            }
        }
    }

    private var keysByName: [KeyboardKey] {
        store.bindings.sorted { first, second in
            let order = first.value.name.localizedStandardCompare(second.value.name)
            return order == .orderedSame ? first.key < second.key : order == .orderedAscending
        }.compactMap { KeyboardLayout.key(code: $0.key) }
    }

    @ViewBuilder private var bindingsByName: some View {
        if store.bindings.isEmpty {
            VStack(spacing: 10) {
                Text("还没有绑定").font(.headline)
                Button("选择键位添加绑定") { byName = false }
            }.frame(maxWidth: .infinity)
        } else {
            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                    ForEach(keysByName) { key in
                        if let binding = store.binding(for: key.code) {
                            nameRow(key, binding: binding)
                        }
                    }
                }.padding(2)
            }
        }
    }

    private func nameRow(_ key: KeyboardKey, binding: AppBinding) -> some View {
        HStack(spacing: 4) {
            Button { launch(key.code) } label: {
                HStack(spacing: 10) {
                    Image(nsImage: store.icon(for: binding)).resizable().frame(width: 28, height: 28)
                    Text(binding.name).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 6)
                    Text(key.label).font(.system(.caption, design: .monospaced))
                        .padding(.horizontal, 6).frame(minWidth: 24, minHeight: 20)
                        .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 4))
                }
                .padding(7)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("打开\(binding.name)，\(key.label) 键")
            Button { editBinding(key) } label: {
                Image(systemName: "pencil").frame(width: 24, height: 28)
            }
            .buttonStyle(.borderless)
            .help("编辑 \(key.label) 键的绑定")
            .accessibilityLabel("编辑 \(key.label) 键的绑定")
        }
        .padding(.horizontal, 4)
        .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 8))
    }

    private var header: some View {
        HStack(spacing: 12) {
            Button(action: dismiss) {
                Text("esc").font(.system(.caption, design: .monospaced))
                    .frame(width: 44, height: 26)
            }
            .buttonStyle(KeycapStyle())
            .help("关闭浮窗（Esc）")
            .accessibilityLabel("关闭浮窗")
            if let key = store.unboundKeyHint {
                Text("\(key.label) 键尚未绑定").fontWeight(.medium)
                Button("绑定此键…") { editBinding(key) }
            } else if byName {
                Text("点按名称或按对应键启动").foregroundColor(.secondary)
            } else {
                Text(store.bindings.isEmpty ? "点按空键，添加第一个绑定" : "按键或点按图标启动 · 点按空键添加绑定")
                    .foregroundColor(.secondary)
            }
            Spacer()
            Picker("显示方式", selection: $byName) {
                Text("键盘").tag(false)
                Text("按名称").tag(true)
            }.pickerStyle(.segmented).labelsHidden().fixedSize()
            Button(action: manageBindings) {
                Label("管理绑定", systemImage: "slider.horizontal.3")
            }
        }
        .font(.callout)
        .controlSize(.small)
        .frame(height: 28)
    }

    @ViewBuilder private func keycap(_ key: KeyboardKey, height: CGFloat = 66) -> some View {
        if KeyboardLayout.reserved.contains(key.code) {
            decorative(key.label, key.width, height: height)
        } else {
            let binding = store.binding(for: key.code)
            let highlighted = store.unboundKeyHint?.code == key.code || hoveredKey == key.code
            Button {
                if binding != nil { launch(key.code) }
                else { editBinding(key) }
            } label: {
                VStack(alignment: .leading, spacing: 1) {
                    Text(key.label).font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundColor(binding == nil ? .secondary : .primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let binding = binding {
                        let layout = key.code == KeyboardLayout.space.code
                            ? AnyLayout(HStackLayout(spacing: 6))
                            : AnyLayout(VStackLayout(spacing: 1))
                        layout {
                            Image(nsImage: store.icon(for: binding)).resizable()
                                .frame(width: 24, height: 24)
                            Text(binding.name).font(.system(size: 10)).lineLimit(1)
                        }.frame(maxWidth: .infinity)
                    } else {
                        Image(systemName: "plus").font(.system(size: 12, weight: .medium))
                            .foregroundColor(.secondary)
                            .opacity(highlighted ? 1 : 0)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }.padding(6).frame(width: width(key.width), height: height, alignment: .top)
            }
            .buttonStyle(KeycapStyle(bound: binding != nil, highlighted: highlighted))
            .help(binding.map { "\(key.label) · \($0.name)" } ?? "为 \(key.label) 键添加绑定")
            .accessibilityLabel(binding.map { "\(key.label)，打开\($0.name)" } ?? "为 \(key.label) 键添加绑定")
            .onHover { inside in
                if inside { hoveredKey = key.code }
                else if hoveredKey == key.code { hoveredKey = nil }
            }
        }
    }
    private func decorative(_ text: String, _ units: Double, height: CGFloat = 50, accent: Bool = false) -> some View {
        Text(text).font(.system(size: accent ? 21 : 10, weight: .medium))
            .foregroundColor(accent ? .mint : .secondary)
            .frame(width: width(units), height: height)
            .background(accent ? Color.mint.opacity(0.10) : Color.primary.opacity(0.035))
            .cornerRadius(8)
            .accessibilityHidden(true)
    }
}

private struct KeycapStyle: ButtonStyle {
    var bound = false
    var highlighted = false
    func makeBody(configuration: Configuration) -> some View {
        let tint = configuration.isPressed || highlighted
        return configuration.label
            .background(tint ? Color.accentColor.opacity(configuration.isPressed ? 0.24 : 0.14) : Color.primary.opacity(bound ? 0.10 : 0.04))
            .cornerRadius(8)
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(tint ? Color.accentColor : Color.primary.opacity(bound ? 0.14 : 0.055), lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 8))
    }
}
