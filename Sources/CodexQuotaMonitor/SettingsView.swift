import SwiftUI
import StatusLineKit

struct SettingsView: View {
    @ObservedObject var store: QuotaMonitorStore
    let page: SettingsPage
    @State private var key = ""
    @State private var feedback: String?
    @State private var confirmDeletion = false

    var body: some View {
        VStack(alignment: .leading, spacing: page == .platforms ? 9 : 12) {
            switch page {
            case .platforms: platformList
            case .sync:
                terminalSettings(.claude)
                terminalSettings(.antigravity)
                Text("启用会备份并修改对应 CLI 的 statusLine，保留现有命令的输出。可随时撤销。")
                    .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            case .key: credentials
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onDisappear { key.removeAll() }
    }

    @ViewBuilder private var platformList: some View {
        Text("显示的平台").fontWeight(.medium)
        VStack(spacing: 7) {
            ForEach(ProviderID.allCases) { id in
                HStack {
                    BrandLogo(id: id, size: 23)
                    Text(id.rawValue).fontWeight(.medium)
                    Spacer()
                    Toggle(id.rawValue, isOn: Binding(get: { store.enabled.contains(id) },
                                                      set: { store.setEnabled(id, $0) }))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .disabled(store.enabled.count == 1 && store.enabled.contains(id))
                }
            }
        }.cardStyle()
        Text("关闭平台将暂停刷新，保留密钥和终端设置。点击详情页右上角的图钉可固定到菜单栏。")
            .font(.system(size: 12)).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

        HStack {
            Text("额度分配").fontWeight(.medium)
            Spacer()
            Text("从周重置起连续计算 · 每天 1～24 小时").font(.caption).foregroundStyle(.secondary)
        }
        VStack(spacing: 7) {
            HStack {
                Spacer()
                Text("分配天数").frame(width: 98)
                Text("每日工作时长").frame(width: 102)
            }
            .font(.caption).foregroundStyle(.secondary)
            HStack {
                Text("全局默认").fontWeight(.medium)
                Spacer(minLength: 0)
                Picker("全局分配天数", selection: Binding(
                    get: { store.defaultAllocationDays }, set: { store.setDefaultAllocationDays($0) }
                )) {
                    ForEach(WeeklyAllocation.validDays, id: \.self) { days in
                        Text("\(days) 天").tag(days)
                    }
                }
                .labelsHidden().frame(width: 98)
                .help("从每周重置时刻开始计算，调整计划不会改变平台重置时间。")
                WorkHoursField(store: store, provider: nil)
            }
            Divider()
            ForEach(ProviderID.allCases.filter { $0 != .deepSeek }) { id in
                HStack {
                    Text(id.rawValue)
                    Spacer(minLength: 0)
                    Picker("\(id.rawValue) 分配天数", selection: Binding(
                        get: { store.allocationOverrides[id] }, set: { store.setAllocationDays($0, for: id) }
                    )) {
                        Text("全局 \(store.defaultAllocationDays) 天").tag(nil as Int?)
                        ForEach(WeeklyAllocation.validDays, id: \.self) { days in
                            Text("\(days) 天").tag(Optional(days))
                        }
                    }
                    .labelsHidden().frame(width: 98)
                    .help("选择「全局 \(store.defaultAllocationDays) 天」跟随全局，也可以单独指定天数。")
                    WorkHoursField(store: store, provider: id)
                }
            }
        }
        .pickerStyle(.menu)
        .controlSize(.small)
        .cardStyle()
    }

    @ViewBuilder private var credentials: some View {
        HStack {
            BrandLogo(id: .deepSeek, size: 22)
            Text("DeepSeek 开放平台").fontWeight(.medium)
        }
        Link("前往获取 API Key ↗", destination: Self.keyURL)
        VStack(alignment: .leading, spacing: 10) {
            let needsKey = store.state(.deepSeek).needsKey || !store.enabled.contains(.deepSeek)
            SecureField(needsKey ? "输入 API Key" : "输入新的 API Key", text: $key)
                .textFieldStyle(.roundedBorder)
                .onSubmit { if !key.isEmpty { save(key) } }
            Text("密钥保存在本机钥匙串，仅用于查询 DeepSeek 账户余额。保存后会启用该平台。")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                if !needsKey {
                    Button(confirmDeletion ? "确认删除" : "删除密钥", role: .destructive) {
                        if confirmDeletion { save(nil) } else { confirmDeletion = true }
                    }
                    if confirmDeletion { Button("取消") { confirmDeletion = false } }
                }
                Spacer()
                Button("保存并查询") { save(key) }
                    .buttonStyle(.borderedProminent)
                    .disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .controlSize(.small)
            if let feedback { Text(feedback).font(.caption).foregroundStyle(.secondary) }
            if let error = store.state(.deepSeek).error {
                Text(error).font(.caption).foregroundStyle(.orange)
            } else if let wallet = store.state(.deepSeek).snapshot?.wallet {
                Text(wallet.isAvailable ? "余额查询成功" : "已连接，余额不足")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .disabled(store.changingKey)
        .cardStyle()
    }

    static let keyURL = URL(string: "https://platform.deepseek.com/api_keys")!
    static let claudeURL = URL(string: "https://code.claude.com/docs/zh-CN/setup")!

    private func terminalSettings(_ terminal: Terminal) -> some View {
        let claude = terminal == .claude
        let status = store.integrations[terminal] ?? .off
        let active = status == .active
        let installed = claude ? ClaudeProvider.executable != nil : AntigravityProvider.executable != nil
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                BrandLogo(id: claude ? .claude : .antigravity, size: 22)
                Text(claude ? "Claude Code 额度" : "Antigravity 会员铭牌").fontWeight(.semibold)
                Spacer()
                if active { Text("已启用").foregroundStyle(.secondary).font(.caption) }
            }
            Text(claude ? "通过官方状态栏同步 5 小时与周额度。首次收到模型回复后才有读数。"
                        : "从交互式 agy 获取真实套餐。关闭后仍可查询额度。")
                .font(.system(size: 12)).foregroundStyle(.secondary)
            if let message = store.syncErrors[terminal] {
                Text(message).font(.caption).foregroundStyle(.orange)
            } else if status == .conflict {
                Text(IntegrationError.conflict.localizedDescription).font(.caption).foregroundStyle(.orange)
            }
            if status != .conflict {
                if !installed && !active {
                    Link(claude ? "安装 Claude Code ↗" : "安装 Antigravity CLI ↗",
                         destination: claude ? Self.claudeURL : URL(string: "https://antigravity.google/docs/cli/getting-started/")!)
                } else {
                    Button(active ? "撤销同步并恢复原设置" : (claude ? "启用 Claude 额度同步" : "同步会员铭牌")) {
                        store.setSync(terminal, enabled: !active)
                    }
                    .disabled(store.changingSync.contains(terminal))
                    .controlSize(.small)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .cardStyle()
    }

    private func save(_ value: String?) {
        guard !store.changingKey else { return }
        confirmDeletion = false
        key.removeAll()
        feedback = nil
        Task {
            do {
                try await store.changeKey(value)
                feedback = value == nil ? "已删除密钥" : "密钥已保存到钥匙串"
            } catch { feedback = error.localizedDescription }
        }
    }
}

private struct WorkHoursField: View {
    @ObservedObject var store: QuotaMonitorStore
    let provider: ProviderID?
    @State private var draft: String?
    @FocusState private var focused: Bool

    private var followsGlobal: Bool {
        guard let provider else { return false }
        return store.workHoursOverrides[provider] == nil
    }

    private var formattedHours: String {
        let hours = provider.map(store.workHoursPerDay(for:)) ?? store.defaultWorkHours
        return hours.formatted(.number.precision(.fractionLength(0...12)))
    }

    // 跟随时只显示提示值，切换焦点不会把全局值写成平台单独设置。
    private var fieldText: String {
        draft ?? (followsGlobal ? "" : formattedHours)
    }

    private var invalid: Bool {
        if let draft { return WeeklyAllocation.parseWorkHours(draft) == nil }
        return false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                TextField("\(provider?.rawValue ?? "全局") 每日工作时长（小时）", text: Binding(
                    get: { fieldText },
                    set: { if $0 != fieldText { draft = $0 } }
                ), prompt: followsGlobal ? Text(formattedHours).foregroundColor(.secondary) : nil)
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .frame(width: 51)
                .focused($focused)
                .onSubmit(save)
                .onChange(of: focused) { if !focused { save() } }
                .help("填写 1～24 小时，可输入小数。回车保存。")
                if let provider {
                    if followsGlobal {
                        Text("随全局").foregroundStyle(.secondary)
                    } else {
                        Button("跟随全局") {
                            focused = false
                            draft = nil
                            store.setWorkHours(nil, for: provider)
                        }
                        .buttonStyle(.link)
                        .accessibilityLabel("\(provider.rawValue) 每日工时恢复跟随全局")
                    }
                } else {
                    Text("小时").foregroundStyle(.secondary)
                }
            }
            if invalid {
                Text("请输入 1～24 小时").foregroundStyle(.red)
            }
        }
        .font(.system(size: 11))
        .frame(width: 102, alignment: .leading)
        .onDisappear(perform: save)
    }

    // 输入完整后再提交，避免把超出范围的「25」先保存为「2」。
    private func save() {
        guard let draft, let hours = WeeklyAllocation.parseWorkHours(draft) else { return }
        if let provider {
            store.setWorkHours(hours, for: provider)
        } else {
            store.setDefaultWorkHours(hours)
        }
        self.draft = nil
    }
}

extension View {
    func cardStyle() -> some View {
        let frame = RoundedRectangle(cornerRadius: 13, style: .continuous)
        return padding(13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.78), in: frame)
            .overlay(frame.strokeBorder(Color.primary.opacity(0.075), lineWidth: 1))
    }
}
