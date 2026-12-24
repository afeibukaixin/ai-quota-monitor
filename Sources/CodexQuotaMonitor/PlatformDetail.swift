import SwiftUI
import StatusLineKit

struct PlatformDetail: View {
    @ObservedObject var store: QuotaMonitorStore
    let id: ProviderID
    let showSettings: (SettingsPage) -> Void
    @Environment(\.colorScheme) private var colorScheme

    private var state: ProviderState { store.state(id) }
    private var selected: QuotaGroup? { store.group(id) }
    private var display: QuotaDisplay { store.display(id) }
    private var tint: Color { display.status == .unrated ? id.color : Color(nsColor: display.status.tint) }
    private var pinned: Bool { id == store.pinned }
    // 模型组和采样说明各占一行，给重置时间留出可见空间。
    private var compact: Bool { id == .antigravity || id == .claude }

    var body: some View {
        VStack(spacing: 0) {
            header.frame(minHeight: 54).padding(.horizontal, 18)
            GeometryReader { geometry in
                ScrollView {
                    VStack(alignment: .leading, spacing: compact ? 8 : 12) {
                        if let error = state.error, state.qwenError != .signedOut, state.qwenError != .missing {
                            Label(state.snapshot == nil ? error : "数据未更新 · \(error)", systemImage: "exclamationmark.triangle")
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if id == .qwen {
                            qwenDetail
                        } else if state.needsKey {
                            welcome(icon: "key", title: "查看 DeepSeek 余额",
                                    text: "添加开放平台 API Key 后，可查看充值余额和赠金。密钥只保存在本机钥匙串。") {
                                Button("添加密钥") { showSettings(.key) }.buttonStyle(.borderedProminent)
                                Link("前往获取 API Key ↗", destination: SettingsView.keyURL)
                            }
                        } else if let wallet = state.snapshot?.wallet {
                            balance(wallet)
                        } else if let connection = state.snapshot?.claudeState, connection != .ready {
                            claudeGuide(connection)
                        } else if let snapshot = state.snapshot {
                            if id == .antigravity, snapshot.groups.count > 1, let selected {
                                modelPicker(snapshot.groups, selection: selected.id)
                            }
                            if let selected, !selected.isEmpty {
                                limits(selected)
                            } else if state.error == nil {
                                Text(state.isRefreshing ? "正在读取最新额度…" : "当前账号未返回有效额度")
                                    .foregroundStyle(.secondary)
                            }
                        } else if state.isRefreshing {
                            ProgressView("正在读取 \(id.rawValue)…").frame(maxWidth: .infinity)
                                .padding(.top, 90)
                        } else if state.error != nil {
                            Button("重新查询") { store.refresh(id) }
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.bottom, 16)
                    .frame(maxWidth: .infinity, minHeight: geometry.size.height, alignment: .topLeading)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .font(.system(size: 13))
    }

    private var header: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 7) {
                title
                Spacer(minLength: 0)
                if let countdown = display.countdown { capsule(countdown) }
                pin
            }
            VStack(alignment: .trailing, spacing: 4) {
                HStack(spacing: 7) {
                    title
                    Spacer(minLength: 0)
                    pin
                }
                if let countdown = display.countdown { capsule(countdown) }
            }
            .padding(.vertical, 9)
        }
    }

    private var title: some View {
        HStack(spacing: 7) {
            Text(id.rawValue).font(.system(size: 17, weight: .semibold))
            if let plan = display.plan, plan.provider == id {
                MembershipBadge(plan: plan, compact: true)
            }
        }.fixedSize()
    }

    private var pin: some View {
        Button { store.pin(id) } label: {
            Image(systemName: pinned ? "pin.fill" : "pin")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(pinned ? id.color : .secondary)
                .frame(width: 26, height: 26)
                .background(pinned ? id.color.opacity(0.12) : .clear, in: Circle())
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(pinned ? "已固定到菜单栏" : "固定 \(id.rawValue) 到菜单栏")
        .accessibilityLabel(pinned ? "已固定 \(id.rawValue)" : "固定 \(id.rawValue) 到菜单栏")
    }

    private func capsule(_ countdown: QuotaCountdown) -> some View {
        let color = countdownColor(countdown)
        return Text(countdown.text)
            .foregroundStyle(color)
            .font(.system(size: 11, weight: .medium))
            .monospacedDigit().fixedSize()
            .padding(.horizontal, 7).padding(.vertical, 4)
            .background(color.opacity(0.1), in: Capsule())
            .accessibilityLabel(countdown.accessibilityLabel)
    }

    private func countdownColor(_ countdown: QuotaCountdown) -> Color {
        if countdown.kind == .weeklyReset {
            // 保留品牌色相，提高小字号在浅色背景上的对比度。
            if id == .antigravity {
                return colorScheme == .dark ? Color(red: 0.33, green: 0.84, blue: 0.64)
                                           : Color(red: 0.04, green: 0.43, blue: 0.30)
            }
            return colorScheme == .dark ? Color(red: 1.0, green: 0.65, blue: 0.47)
                                       : Color(red: 0.66, green: 0.30, blue: 0.18)
        }
        switch countdown.level {
        case .normal: return colorScheme == .dark ? .green : Color(red: 0.04, green: 0.45, blue: 0.23)
        case .warning: return colorScheme == .dark ? .orange : Color(red: 0.63, green: 0.29, blue: 0.02)
        case .urgent: return colorScheme == .dark ? .red : Color(red: 0.74, green: 0.13, blue: 0.14)
        }
    }

    private func modelPicker(_ groups: [QuotaGroup], selection: String) -> some View {
        HStack(spacing: 3) {
            ForEach(groups) { group in
                let selected = selection == group.id
                Button {
                    store.selectGroup(group.id)
                } label: {
                    Text(group.name.replacingOccurrences(of: " models", with: "", options: .caseInsensitive)
                        .replacingOccurrences(of: " and ", with: " + "))
                        .font(.system(size: 12, weight: selected ? .semibold : .regular))
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity, minHeight: 25)
                        .background(selected ? Color(nsColor: .controlBackgroundColor) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .contentShape(Rectangle())
                }
                .help(group.name)
                .accessibilityLabel(group.name)
                .accessibilityAddTraits(selected ? [.isSelected] : [])
            }
        }
        .buttonStyle(.plain)
        .padding(3)
        .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    @ViewBuilder private var remarkCard: some View {
        if let remark = display.remark {
            HStack(spacing: 10) {
                Image(systemName: "ellipsis.bubble.fill").font(.system(size: 16)).foregroundStyle(tint)
                Text(remark).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background(tint.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
        }
    }

    @ViewBuilder private func limits(_ group: QuotaGroup) -> some View {
        if display.planEnded {
            VStack(spacing: 5) {
                Text(QuotaStatus.planEnded.rawValue).font(.system(size: 20, weight: .semibold))
                if display.status == .expiring {
                    Text(display.status.rawValue).foregroundStyle(tint).font(.caption)
                }
            }
            .frame(maxWidth: .infinity)
        } else if let balance = display.timeBalance {
            VStack(spacing: 5) {
                if display.status == .expiring {
                    Text(display.status.rawValue).foregroundStyle(tint).font(.caption)
                }
                Text(balance)
                    .font(.system(size: 26, weight: .semibold, design: .rounded))
                    .monospacedDigit().foregroundStyle(tint).lineLimit(1).minimumScaleFactor(0.75)
                Text(display.comparison).foregroundStyle(.secondary).font(.system(size: 12))
            }
            .frame(maxWidth: .infinity).padding(.vertical, compact ? 2 : 4)
        }
        remarkCard

        if let weekly = group.weeklyQuota {
            VStack(spacing: compact ? 5 : 8) {
                meter("本周额度", weekly.actualRemaining, tint, tick: display.plannedRemaining)
                if weekly.reset != nil && state.error == nil {
                    ForEach(display.details.dropFirst(), id: \.label) { row in detailRow(row.label, row.value) }
                } else {
                    detailRow("重置时间", weekly.reset.map { QuotaDisplay.time($0) } ?? "未知")
                }
            }
        } else if id == .codex {
            Text("当前账号未返回周额度").foregroundStyle(.secondary)
        }
        if let five = group.fiveHourQuota {
            if group.weeklyQuota != nil { Divider() }
            VStack(spacing: compact ? 8 : 10) {
                meter("5 小时额度", five.actualRemaining, id.color)
                detailRow("重置时间", five.reset.map { QuotaDisplay.time($0) } ?? "未知")
            }
        }
        ForEach(Array(group.otherLimits.enumerated()), id: \.offset) { _, item in
            detailRow(item.label, item.remaining.text)
            if let reset = item.reset { detailRow("重置时间", QuotaDisplay.time(reset)) }
        }
        if id == .claude {
            Text("手动刷新仅检查登录和本地采样，不会消耗额度。")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func meter(_ label: String, _ remaining: Double, _ color: Color, tick: Double? = nil) -> some View {
        let bar = state.error == nil ? color : Color.secondary
        return VStack(spacing: 8) {
            HStack {
                Text(label).fontWeight(.semibold)
                Spacer()
                Text(QuotaDisplay.percent(remaining)).monospacedDigit()
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
            }
            GeometryReader { geometry in
                Capsule().fill(bar.opacity(0.14))
                    .overlay(alignment: .leading) {
                        Capsule().fill(bar.gradient).frame(width: geometry.size.width * remaining / 100)
                    }
                    .overlay(alignment: .leading) {
                        if let tick, state.error == nil {
                            Capsule().fill(Color.primary.opacity(0.8))
                                .frame(width: 2, height: 11)
                                .offset(x: (geometry.size.width - 2) * tick / 100)
                                .help("理论剩余 \(QuotaDisplay.percent(tick))")
                        }
                    }
            }
            .frame(height: 7)
        }
        .accessibilityElement(children: .combine)
    }

    private func detailRow(_ label: String, _ value: String) -> some View {
        HStack(spacing: 6) {
            Text(label).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Text(value).fontWeight(.medium).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var qwenDetail: some View {
        if store.loggingInToQwen {
            welcome(icon: "safari", title: "请在浏览器中授权",
                    text: "完成阿里云登录后会自动查询余额。可以先关闭面板。") {
                ProgressView().controlSize(.small)
            }
        } else if let balance = state.snapshot?.aliyunBalance {
            VStack(spacing: 8) {
                Text("阿里云账户可用额度").foregroundStyle(.secondary)
                Text(balance.displayAvailable)
                    .font(.system(size: 34, weight: .semibold, design: .rounded))
                    .lineLimit(1).minimumScaleFactor(0.65).monospacedDigit()
                    .foregroundStyle(state.error == nil ? Color.primary : .secondary)
                if state.error == nil && balance.available < 0 {
                    Label("可用额度不足", systemImage: "exclamationmark.circle.fill").foregroundStyle(.red)
                }
            }.frame(maxWidth: .infinity).padding(.vertical, 20)
            VStack(spacing: 12) {
                detailRow("现金余额", balance.displayCash)
                Divider()
                detailRow("账务站点", store.qwenSite.label + " · " + balance.currency)
            }.cardStyle()
            Text("百炼与其他阿里云服务共用账户余额。可用额度还会受到未结清费用和信控额度的影响。")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            qwenLogin
        } else if state.qwenError == .missing {
            welcome(icon: "terminal", title: "需要阿里云 CLI",
                    text: QwenError.missing.localizedDescription) {
                Link("查看安装说明 ↗", destination: URL(string: "https://help.aliyun.com/zh/cli/")!)
                Button("重新检测") { store.refresh(.qwen) }
            }
        } else if state.isRefreshing {
            ProgressView("正在查询阿里云余额…").frame(maxWidth: .infinity).padding(.top, 90)
        } else {
            welcome(icon: "safari", title: "查看阿里云账户余额",
                    text: "选择账号所属站点，在浏览器中授权官方 CLI。应用只查询余额，无需填写百炼 API Key。") {
                qwenLogin
                if state.qwenError != .signedOut {
                    Button("重新查询") { store.refresh(.qwen) }.buttonStyle(.link)
                }
            }
        }
    }

    private var qwenLogin: some View {
        let current = store.qwenSite
        return HStack(spacing: 10) {
            Button(state.snapshot == nil ? "登录阿里云 · " + current.label : "重新登录") {
                store.loginToQwen(site: current)
            }.buttonStyle(.borderedProminent).tint(id.color)
            let other: QwenProvider.Site = current == .china ? .international : .china
            Button("登录" + other.label) { store.loginToQwen(site: other) }.buttonStyle(.link)
        }
        .disabled(state.isRefreshing)
    }

    @ViewBuilder private func balance(_ wallet: Wallet) -> some View {
        VStack(spacing: 7) {
            Text("总余额").foregroundStyle(.secondary)
            Text(wallet.primary?.displayTotal ?? "—")
                .font(.system(size: 34, weight: .semibold, design: .rounded))
                .lineLimit(1).minimumScaleFactor(0.65).monospacedDigit()
                .foregroundStyle(state.error == nil ? Color.primary : .secondary)
            if state.error == nil {
                Label(wallet.isAvailable ? "账户可用" : "余额不足",
                      systemImage: wallet.isAvailable ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                    .foregroundStyle(wallet.isAvailable ? Color.secondary : .red)
            }
        }
        .frame(maxWidth: .infinity).padding(.vertical, 18)
        remarkCard
        walletBreakdown(wallet)
        Button("管理密钥") { showSettings(.key) }.buttonStyle(.link)
    }

    private func walletBreakdown(_ wallet: Wallet) -> some View {
        ForEach(Array(wallet.balances.enumerated()), id: \.offset) { _, entry in
            VStack(spacing: 12) {
                if wallet.balances.count > 1 { detailRow("\(entry.currency) 总余额", entry.displayTotal) }
                detailRow("充值余额", entry.amount(entry.toppedUp))
                detailRow("未过期赠金", entry.amount(entry.granted))
            }.cardStyle()
        }
    }

    private func welcome<Actions: View>(icon: String, title: String, text: String,
                                        @ViewBuilder actions: () -> Actions) -> some View {
        VStack(spacing: 13) {
            Image(systemName: icon).font(.system(size: 30, weight: .medium)).foregroundStyle(id.color)
            Text(title).font(.system(size: 16, weight: .semibold))
            Text(text).foregroundStyle(.secondary).lineSpacing(3)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 6)
            actions()
        }
        .padding(.horizontal, 18)
        .padding(.top, 64)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private func claudeGuide(_ connection: ClaudeConnection) -> some View {
        switch connection {
        case .notInstalled:
            welcome(icon: "terminal", title: connection.message,
                    text: "在这台 Mac 安装 Claude Code 并登录订阅账号，然后启用终端同步。") {
                Link("查看安装说明 ↗", destination: SettingsView.claudeURL)
                Button("重新检测") { store.refresh(.claude) }
            }
        case .loggedOut, .unsupported, .unknownAccount, .failed:
            welcome(icon: "person.crop.circle", title: connection.message,
                    text: "请在终端运行 claude auth login，使用 Claude 订阅账号登录后重新检测。") {
                Button("重新检测") { store.refresh(.claude) }
            }
        case .disabled:
            welcome(icon: "arrow.triangle.2.circlepath", title: connection.message,
                    text: "使用官方 statusLine 接收终端读数，保留原有输出。可在设置中撤销。") {
                Button("前往终端同步") { showSettings(.sync) }.buttonStyle(.borderedProminent)
            }
        case .waiting, .ready:
            welcome(icon: "clock", title: ClaudeConnection.waiting.message,
                    text: "在 Claude Code 中正常使用订阅账号。收到回复且终端提供额度后，这里会自动更新。") {
                Button("检查同步设置") { showSettings(.sync) }.buttonStyle(.link)
            }
        }
    }
}
