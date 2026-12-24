import SwiftUI
import StatusLineKit

enum SettingsPage: String, CaseIterable {
    case platforms = "平台", sync = "终端同步", key = "API Key"
}

struct PanelNavigation {
    var selected: ProviderID?
    var settings: SettingsPage?

    func current(in enabled: Set<ProviderID>, pinned: ProviderID) -> ProviderID {
        guard let selected, enabled.contains(selected) else { return pinned }
        return selected
    }
}

extension ProviderID {
    var color: Color {
        switch self {
        case .codex: Color(red: 0.36, green: 0.42, blue: 0.97)
        case .antigravity: Color(red: 0.11, green: 0.63, blue: 0.46)
        case .deepSeek: Color(red: 0.25, green: 0.46, blue: 1)
        case .qwen: Color(red: 0.38, green: 0.33, blue: 0.96)
        case .claude: Color(red: 0.83, green: 0.46, blue: 0.33)
        }
    }
}

struct BrandLogo: View {
    let id: ProviderID
    var size: CGFloat = 28

    // SVG 的滤镜在不同 macOS 版本表现不同，使用随包提供的高分辨率透明渲染。
    private static let images: [ProviderID: NSImage] = {
        var result = [ProviderID: NSImage]()
        for id in ProviderID.allCases {
            let file = id.rawValue.lowercased() + ".png"
            let resource = Bundle.main.resourceURL?.appendingPathComponent("Brand/" + file)
            let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
                .deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("Resources/Brand/" + file)
            result[id] = resource.flatMap(NSImage.init(contentsOf:)) ?? NSImage(contentsOf: source)
        }
        return result
    }()

    var body: some View {
        Group {
            if let icon = Self.images[id] {
                Image(nsImage: icon).resizable().interpolation(.high).scaledToFit()
            } else {
                Text(String(id.rawValue.prefix(1))).bold().foregroundStyle(id.color)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct QuotaDetailsView: View {
    @ObservedObject var store: QuotaMonitorStore
    let resized: (CGSize) -> Void
    @State private var navigation = PanelNavigation()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var current: ProviderID { navigation.current(in: store.enabled, pinned: store.pinned) }
    private var panelHeight: CGFloat { max(310, min(552, (NSScreen.main?.visibleFrame.height ?? 760) - 64)) }

    var body: some View {
        VStack(spacing: 0) {
            if let page = navigation.settings {
                HStack {
                    Button { navigation.settings = nil } label: {
                        Label("返回", systemImage: "chevron.left")
                    }
                    .buttonStyle(.plain)
                    Spacer()
                    Text("监控设置").font(.system(size: 15, weight: .semibold))
                    Spacer()
                    Button("完成") { navigation.settings = nil }.buttonStyle(.borderless)
                }
                .padding(.horizontal, 18)
                .frame(height: 46)
                Picker("设置分类", selection: Binding(get: { page }, set: { navigation.settings = $0 })) {
                    ForEach(SettingsPage.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .labelsHidden().pickerStyle(.segmented)
                .padding(.horizontal, 18).padding(.bottom, 12)
                ScrollView {
                    SettingsView(store: store, page: page).padding(18)
                }
                .scrollBounceBehavior(.basedOnSize)
                .id(page)
            } else {
                navigationBar
                Divider()
                PlatformDetail(store: store, id: current, showSettings: openSettings)
                    .id(current)
                    .transition(.opacity)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider()
            footer.frame(height: 44).padding(.horizontal, 16)
        }
        .frame(width: 360, height: panelHeight)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { resized($0) }
        .onDisappear { navigation = PanelNavigation() }
    }

    private func openSettings(_ page: SettingsPage) {
        store.checkIntegrations()
        navigation.settings = page
    }

    private var navigationBar: some View {
        HStack(spacing: 0) {
            ForEach(store.visible) { id in
                let selected = current == id
                Button {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) { navigation.selected = id }
                } label: {
                    VStack(spacing: 4) {
                        BrandLogo(id: id, size: 26)
                        Text(id.rawValue)
                            .font(.system(size: 10.5, weight: selected ? .semibold : .regular))
                            .foregroundStyle(selected ? Color.primary : .secondary)
                            .lineLimit(1).minimumScaleFactor(0.82)
                        Capsule().fill(selected ? id.color : Color.clear)
                            .frame(width: 26, height: 3).padding(.top, 2)
                    }
                    .padding(.top, 11)
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .accessibilityAddTraits(selected ? [.isSelected] : [])
                .help("查看 \(id.rawValue)")
            }
            Button { openSettings(.platforms) } label: {
                Image(systemName: "gearshape").font(.system(size: 15)).foregroundStyle(.secondary)
                    .frame(width: 32, height: 38).contentShape(Rectangle())
            }
            .accessibilityLabel("监控设置")
            .help("监控设置")
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 10)
        .frame(height: 64, alignment: .bottom)
    }

    private var footer: some View {
        let state = store.state(current)
        let time = state.lastSuccess.map { date in
            QuotaDisplay.time(date, format: Calendar.current.isDateInToday(date) ? "HH:mm" : "M/d HH:mm")
        }
        return HStack(spacing: 7) {
            Button { store.refresh(current) } label: {
                Group {
                    if state.isRefreshing { ProgressView().controlSize(.mini) }
                    else { Image(systemName: "arrow.clockwise") }
                }.frame(width: 20, height: 22).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(state.isRefreshing)
            .accessibilityLabel("刷新 \(current.rawValue)")
            .help("刷新 \(current.rawValue)，右键可刷新全部")
            .contextMenu { Button("刷新全部平台") { store.refreshAll() } }
            Text(time.map { (current == .claude ? "上次采样 " : "上次更新 ") + $0 } ?? (state.isRefreshing ? "正在更新" : "暂无读数"))
                .foregroundStyle(.secondary).monospacedDigit().lineLimit(1).minimumScaleFactor(0.85)
            Spacer(minLength: 0)
            Picker("自动刷新", selection: $store.interval) {
                ForEach(RefreshInterval.allCases, id: \.self) {
                    Text("\($0.rawValue) 分钟").tag($0)
                }
            }
            .labelsHidden().frame(width: 87).help("自动刷新间隔")
            Button("退出") { NSApp.terminate(nil) }
                .keyboardShortcut("q", modifiers: .command).buttonStyle(.borderless)
        }
        .font(.system(size: 12)).controlSize(.small)
    }
}
