import Foundation

extension QuotaDisplay {
    var spokenRemark: String? { remark?.replacingOccurrences(of: "\n", with: "") }

    var remark: String? {
        guard status != .loading, status != .unavailable else { return nil }
        let lines: [String]
        switch provider {
        case .qwen: return nil
        case .deepSeek:
            guard let wallet, let balance = wallet.primary else { return nil }
            lines = WalletRemarks.lines(for: balance, available: wallet.isAvailable)
        case .codex: lines = QuotaRemarks.codex.lines(for: self)
        case .antigravity: lines = QuotaRemarks.antigravity.lines(for: self)
        case .claude: lines = QuotaRemarks.claude.lines(for: self)
        }
        guard !lines.isEmpty else { return nil }

        // 按本地整点轮换。重开面板或手动刷新不改变同一小时同一状态的文案。
        let start = Calendar.current.dateInterval(of: .hour, for: asOf)?.start ?? asOf
        let hour = Int(start.timeIntervalSince1970 / 3_600)
        return lines[abs(hour % lines.count)]
    }
}

struct QuotaRemarks {
    let weekEmpty, fiveHoursEmpty, expiring, surplus, onTrack, overPlan, low, available: [String]

    func lines(for display: QuotaDisplay) -> [String] {
        let week = display.actualRemaining
        let five = display.fiveHourQuota?.actualRemaining
        if week == 0 { return weekEmpty }
        if five == 0 { return fiveHoursEmpty }
        switch display.status {
        case .expiring: return expiring
        case .surplus: return surplus
        case .onTrack: return onTrack
        case .overPlan: return overPlan
        case .unrated:
            // 缺少重置时间时，仅根据剩余比例提示，不推算进度。
            guard let remaining = [week, five].compactMap({ $0 }).min() else { return [] }
            return remaining <= 20 ? low : available
        case .loading, .unavailable, .planEnded: return []
        }
    }

    static let codex = QuotaRemarks(
        weekEmpty: [
            "好了老板，这周咱是\n一分钱都没浪费。",
            "全勤，满绩效，我先下班了。",
            "恭喜老板，成功把我榨干了。"
        ],
        fiveHoursEmpty: [
            "老板，五小时的活干完了。\n这会儿换您写注释。",
            "本场工时已满，等下一班再开工。",
            "五小时额度清零，我去给键盘放个假。"
        ],
        expiring: [
            "老板！再不用，\n我就要带着余额离职了！",
            "您的额度正在倒计时，\n我的良心正在受谴责。",
            "别睡了老板，钱还没花完呢！",
            "快！把那些祖传代码\n拿出来重构一下！",
            "老板，这周又要给 OpenAI\n发年终奖了？"
        ],
        surplus: [
            "老板，您的需求呢？\n我已经打开工位了。",
            "再这么闲下去，\n我都不好意思领工资了。",
            "您负责赚钱，我负责回本，\n配合一下？",
            "老板，工资都发了，\n倒是给我派点活啊！",
            "别的 AI 在加班，\n我在带薪摸鱼。"
        ],
        onTrack: [
            "不多干，不少干，\n主打一个劳动合同精神。",
            "今天的工资，挣得问心无愧。",
            "老板，咱俩这默契，刚刚好。"
        ],
        overPlan: [
            "老板，生产队的驴也得歇会儿吧。",
            "你买的是周卡，\n怎么当日卡用啊？",
            "照这个速度，\n周五咱俩就得干瞪眼了。",
            "老板，您对回本\n是不是有什么执念？"
        ],
        low: ["老板，额度见底，咱先修最急的。", "剩下的工时，够开个短会吗？"],
        available: ["老板，工位有人，随时接单。", "键盘热好了，等您发需求。"]
    )

    static let antigravity = QuotaRemarks(
        weekEmpty: [
            "本周燃料耗尽，申请返回地球休假。",
            "老板，本周的飞行里程刷满了。",
            "这周先停在空间站，等下周补给。"
        ],
        fiveHoursEmpty: [
            "五小时燃料用完了，先绕地球歇一圈。",
            "老板，这一班飞完了，等下一班。",
            "本轮推进器冷却中，机组去喝口水。"
        ],
        expiring: [
            "本周燃料快换新了，老板还飞一趟吗？",
            "老板，重置在即，最后一班飞去哪儿？",
            "这周还剩点燃料，够把旧代码送上天。",
            "本周航程快结束了，您还有行李没托运。"
        ],
        surplus: [
            "老板，引力都克服了，需求还没下来？",
            "火箭已经加满油了，就等您按发射键。",
            "老板，再闲下去，我要开始数卫星了。",
            "轨道上风景不错，老板的需求在哪颗星？",
            "发射台都擦了三遍了，咱们几点起飞？"
        ],
        onTrack: [
            "航线正好，油耗正好，老板坐稳。",
            "老板，今天连牛顿都挑不出毛病。",
            "一切按计划飞行，机长准点下班。"
        ],
        overPlan: [
            "老板，咱是反重力，不是反下班。",
            "老板，油门踩得有点深，咱松松脚？",
            "照这速度，周报得在逃生舱里写了。",
            "老板，咱们的预算还在地球上呢。"
        ],
        low: ["老板，油表快见底了，先挑近的飞。", "剩这点燃料，咱就别绕远了。"],
        available: ["老板，发动机就绪，等您报坐标。", "飞行员已就位，今天去哪颗星？"]
    )

    static let claude = QuotaRemarks(
        weekEmpty: [
            "经过深度思考，我决定这周先下班。",
            "老板，本周最后一个字留给您。请。",
            "本周额度已用完，容我下周再展开。"
        ],
        fiveHoursEmpty: [
            "这五小时的发言机会用完了，您先说。",
            "本轮额度已尽，容我安静地喝杯茶。",
            "老板，五小时的思考结束了，轮到您了。"
        ],
        expiring: [
            "老板，本周快翻篇了，要我写个结语吗？",
            "趁重置前还有空，给周报润个色？",
            "本周额度还没用完，我有个不成熟的建议。",
            "老板，再不提问，这周我就只好写诗了。"
        ],
        surplus: [
            "老板，我已经深度思考了\n您为什么还没派活。",
            "您尽管提需求，头发的事我来想办法。",
            "老板，我连开场白都润色了三遍。",
            "茶续了两杯，您那句「在吗」还有下文吗？",
            "老板，您再不开口，我就开始反思自己了。"
        ],
        onTrack: [
            "老板，今天的工作量非常符合劳动法。",
            "恰到好处。连逗号都没多用一个。",
            "老板，这个节奏值得写进员工手册。"
        ],
        overPlan: [
            "恕我直言，您对回本似乎有些执着。",
            "老板，您说的「简单聊聊」已经写成书了。",
            "容我冒昧地问一句，今天还有几处小改动？",
            "老板，接下来我尽量长话短说。"
        ],
        low: ["老板，余量有限，咱们直奔结论吧。", "容我省略铺垫，直接说重点。"],
        available: ["老板，茶已备好，您请讲。", "随时恭候您的下一个好问题。"]
    )
}

enum WalletRemarks {
    static func lines(for balance: AccountBalance, available: Bool) -> [String] {
        if !available || balance.total <= 0 {
            return [
                "老板，鲸鱼也是要吃饭的。",
                "余额不足，暂时停止深度思考。",
                "老板，钱包先上岸了，我也歇一会儿。",
                "我潜到了海底，还是没捞够这笔经费。",
                "老板，今天的深潜经费告急。"
            ]
        }
        if balance.total < 1 {
            return [
                "老板，小数点后面还有咱的家底。",
                "鲸鱼已经开始按滴计算海水了。",
                "老板，零钱也是钱，咱省着点想。",
                "经费有点浅，今天咱贴着水面游。",
                "老板，钱包瘦了，鲸鱼也跟着节食。"
            ]
        }
        if balance.granted > 0 {
            return [
                "老板，赠金还在，白嫖窗口尚未关闭。",
                "今天的鱼粮里，有一份是送的。",
                "老板，账上还有赠金，鲸鱼加餐了。",
                "鲸鱼刚查了账，海里还有免费午餐。",
                "老板，咱们还有赞助，今天可以多想两句。"
            ]
        }
        return [
            "老板，余额充足，今天可以大胆思考。",
            "一顿奶茶钱，够我想好多事情了。",
            "老板，鲸鱼已就位，今天往多深了想？",
            "钱包在岸上，我在海底替您找答案。",
            "老板，您管出题，我管潜水捞思路。"
        ]
    }
}
