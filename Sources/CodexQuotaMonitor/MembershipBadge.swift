import SwiftUI

// 保留 Codex 的原始 planType，其余平台通过独立白名单解析，避免同名套餐混用。
enum MembershipPlan: String, Sendable {
    case free, go, plus, prolite, pro, promax, team, business, enterprise, edu

    case googleFree, googlePlus, googlePro, googleUltra
    case claudePro, claudeMax, claudeUltra, claudeTeam, claudeEnterprise

    var provider: ProviderID {
        switch self {
        case .googleFree, .googlePlus, .googlePro, .googleUltra: .antigravity
        case .claudePro, .claudeMax, .claudeUltra, .claudeTeam, .claudeEnterprise: .claude
        default: .codex
        }
    }

    static func parse(_ value: String?, for provider: ProviderID) -> Self? {
        guard let tier = value?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else { return nil }
        switch provider {
        case .codex:
            guard let plan = Self(rawValue: tier), plan.provider == .codex else { return nil }
            return plan
        case .antigravity:
            return ["free": .googleFree, "plus": .googlePlus, "pro": .googlePro, "ultra": .googleUltra,
                    "google ai plus": .googlePlus, "google ai pro": .googlePro, "google ai ultra": .googleUltra][tier]
        case .claude:
            return ["pro": .claudePro, "max": .claudeMax, "ultra": .claudeUltra,
                    "team": .claudeTeam, "enterprise": .claudeEnterprise][tier]
        case .deepSeek, .qwen: return nil
        }
    }

    var displayName: String {
        switch self {
        case .prolite, .claudePro: "Pro"
        case .googleFree: "Free"
        case .googlePlus: "AI Plus"
        case .googlePro: "AI Pro"
        case .googleUltra: "AI Ultra"
        case .claudeMax: "Max"
        case .claudeUltra: "Ultra"
        case .claudeTeam: "Team"
        case .claudeEnterprise: "Enterprise"
        case .pro: "Pro (More)"
        case .promax: "Pro (Max)"
        default: rawValue.capitalized
        }
    }
}

private extension Color {
    init(metalRGB rgb: UInt32) {
        self.init(.sRGB, red: Double((rgb >> 16) & 0xFF) / 255,
                  green: Double((rgb >> 8) & 0xFF) / 255, blue: Double(rgb & 0xFF) / 255)
    }
}

private struct MetalFinish {
    let symbol: String
    let highlight, base, shade, bounce, lettering: Color
    let darkFace: Bool

    // 从入射高光过渡到暗部和反射光，深色金属上使用浅色刻字。
    init(_ symbol: String, _ highlight: UInt32, _ base: UInt32, _ shade: UInt32,
         _ bounce: UInt32, darkInk: UInt32? = nil) {
        self.symbol = symbol
        self.highlight = Color(metalRGB: highlight)
        self.base = Color(metalRGB: base)
        self.shade = Color(metalRGB: shade)
        self.bounce = Color(metalRGB: bounce)
        self.lettering = Color(metalRGB: darkInk ?? 0xF9FBFF)
        self.darkFace = darkInk == nil
    }
}

private extension MembershipPlan {
    var finish: MetalFinish {
        switch self {
        case .googlePro: MetalFinish("sparkles", 0xEDF5FF, 0x8BE1EA, 0xA6A1F4, 0xFFD4DA, darkInk: 0x242249)
        case .googleUltra: MetalFinish("crown.fill", 0x80654B, 0x473155, 0x1D1B30, 0x446B72, darkInk: 0xFFE6A5)
        case .claudePro: MetalFinish("star.fill", 0xFFE6D4, 0xE6A382, 0xCE805D, 0xFBCDB4, darkInk: 0x4C1E0C)
        case .claudeMax: MetalFinish("crown.fill", 0xFFF2C3, 0xFFCB75, 0xE59943, 0xFFDEA1, darkInk: 0x582300)
        case .claudeUltra: MetalFinish("crown.fill", 0x775234, 0x3E2F24, 0x171411, 0x866030, darkInk: 0xFFE5A2)
        case .free, .googleFree: MetalFinish("person.fill",        0xD6D9DC, 0xBBBFC4, 0x969DA5, 0xCACFD3, darkInk: 0x222830)
        case .go:         MetalFinish("bolt.fill",          0xD8FFFF, 0x86DCE9, 0x43A5BD, 0xB1F3FC, darkInk: 0x053340)
        case .plus, .googlePlus: MetalFinish("star.fill",          0x467CCA, 0x164E9F, 0x08295F, 0x2265B5)
        case .prolite:    MetalFinish("diamond.fill",       0xFFFFFF, 0xDCE3EC, 0x9DA9B9, 0xF3F8FF, darkInk: 0x202B3D)
        case .pro:        MetalFinish("crown.fill",         0xFFF2C2, 0xE6BD65, 0xB7812D, 0xF5D98B, darkInk: 0x3C2006)
        case .promax:     MetalFinish("crown.fill",         0x8960B7, 0x54307E, 0x29113F, 0x7048A4)
        case .team, .claudeTeam: MetalFinish("person.2.fill",      0x686FBB, 0x3B438E, 0x202550, 0x545DA7)
        case .business:   MetalFinish("briefcase.fill",     0x496C91, 0x1F4162, 0x071B32, 0x28547B)
        case .enterprise, .claudeEnterprise: MetalFinish("building.2.fill",    0x785380, 0x4C265C, 0x271132, 0x603476)
        case .edu:        MetalFinish("graduationcap.fill", 0x358775, 0x086452, 0x02362F, 0x117967)
        }
    }
}

struct MembershipBadge: View {
    let plan: MembershipPlan
    let compact: Bool

    var body: some View {
        let finish = plan.finish
        HStack(spacing: 3) {
            Image(systemName: finish.symbol)
                .font(.system(size: compact ? 9 : 10, weight: .semibold))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(emblem(for: finish))
                .shadow(color: .white.opacity(0.65), radius: 0.15, y: -0.4)
                .shadow(color: .black.opacity(0.44), radius: 0.32, y: 0.55)
                .accessibilityHidden(true)
            Text(plan.displayName)
                .font(.system(size: compact ? 10 : 11, weight: .semibold))
                .foregroundStyle(finish.lettering)
                .shadow(color: .black.opacity(0.32), radius: 0.25, y: -0.35)
                .shadow(color: finish.darkFace ? .black.opacity(0.8) : .white.opacity(0.65),
                        radius: 0.15, y: 0.5)
                .accessibilityLabel("会员身份 \(plan.displayName)")
        }
        .fixedSize()
        .padding(.horizontal, compact ? 5 : 6)
        .padding(.vertical, 3)
        .allowsHitTesting(false)
        .background { MetalPlate(finish: finish, matte: plan == .free) }
    }

    private func emblem(for finish: MetalFinish) -> LinearGradient {
        let colors: [Color] = switch plan {
        case .googleUltra, .claudeUltra: [Color(metalRGB: 0xFFF3BD), Color(metalRGB: 0xEDB758)]
        case .pro: [Color(metalRGB: 0x96601A), Color(metalRGB: 0x522902), Color(metalRGB: 0x754308)]
        case .promax: [Color(metalRGB: 0xFFF7C8), Color(metalRGB: 0xFFCF5C), Color(metalRGB: 0xDE9422)]
        default: [finish.lettering, finish.lettering.opacity(0.82), finish.lettering]
        }
        return LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom)
    }
}

private struct MetalPlate: View {
    let finish: MetalFinish
    let matte: Bool
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pointer: CGPoint?

    private let outline = RoundedRectangle(cornerRadius: 6, style: .continuous)

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack {
                outline.fill(finish.shade).brightness(finish.darkFace ? -0.085 : -0.2)
                    .offset(y: 1)
                    .shadow(color: .black.opacity(colorScheme == .dark ? 0.55 : 0.26),
                            radius: 1.15, y: 0.65)
                ZStack {
                    surface
                    reflection(in: size)
                }
                .mask(outline)
                .overlay {
                    outline.strokeBorder(
                        LinearGradient(colors: [.white.opacity(matte ? 0.5 : 0.93), finish.highlight,
                                                finish.shade, .black.opacity(0.38)],
                                       startPoint: .top, endPoint: .bottom),
                        lineWidth: 0.85
                    )
                }
            }
            .contentShape(outline)
            .onContinuousHover { phase in
                guard !reduceMotion else { return }
                switch phase {
                case .active(let point):
                    pointer = point
                case .ended:
                    withAnimation(.easeOut(duration: 0.3)) { pointer = nil }
                }
            }
            .onChange(of: reduceMotion) { pointer = nil }
            .onDisappear { pointer = nil }
        }
    }

    private var surface: some View {
        Canvas { context, size in
            let rect = CGRect(origin: .zero, size: size)
            let face = Path(rect)
            context.fill(face, with: .linearGradient(Gradient(stops: [
                .init(color: finish.highlight, location: 0),
                .init(color: finish.base, location: 0.38),
                .init(color: finish.shade, location: 0.73),
                .init(color: finish.bounce, location: 1)
            ]), startPoint: .zero, endPoint: CGPoint(x: size.width, y: size.height)))
            // 上沿聚光，中部稍暗，底部接收环境反光。
            context.fill(face, with: .linearGradient(Gradient(stops: [
                .init(color: .white.opacity(0.32), location: 0),
                .init(color: .white.opacity(0.02), location: 0.37),
                .init(color: .black.opacity(finish.darkFace ? 0.08 : 0.035), location: 0.55),
                .init(color: .white.opacity(0.21), location: 0.93),
                .init(color: .black.opacity(0.15), location: 1)
            ]), startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            if let grain = Self.brushing {
                context.opacity = 0.08
                context.draw(Image(decorative: grain, scale: 2), in: rect)
            }
        }
    }

    private func reflection(in size: CGSize) -> some View {
        let center = pointer ?? CGPoint(x: size.width * 0.34, y: size.height * 0.5)
        let strength = matte ? 0.17 : (finish.darkFace ? 0.27 : 0.56)
        return LinearGradient(stops: [
            .init(color: .clear, location: 0),
            .init(color: .black.opacity(0.13), location: 0.15),
            .init(color: .clear, location: 0.27),
            .init(color: .white.opacity(0.30), location: 0.42),
            .init(color: .white, location: 0.50),
            .init(color: .white.opacity(0.52), location: 0.57),
            .init(color: .white.opacity(0.17), location: 0.69),
            .init(color: .clear, location: 0.76),
            .init(color: .black.opacity(0.18), location: 0.84),
            .init(color: .clear, location: 1)
        ], startPoint: .leading, endPoint: .trailing)
        .frame(width: size.width * 0.76, height: size.height * 3)
        .rotationEffect(.degrees(26))
        .position(center)
        .opacity(strength * (pointer == nil ? 0.78 : 1))
    }

    // 全部铭牌复用一张灰度纹理。沿同一行保持相近亮度，让细丝有长短变化。
    private static let brushing: CGImage? = {
        let width = 216, height = 40
        var pixels = [UInt8](repeating: 0, count: width * height)
        var seed: UInt32 = 0xB12A55
        for y in 0..<height {
            var tone: UInt8 = 0
            for x in 0..<width {
                seed = seed &* 1664525 &+ 1013904223
                if x == 0 || seed >> 27 == 0 { tone = UInt8(seed >> 16 & 0xFF) }
                pixels[y * width + x] = tone
            }
        }
        guard let data = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8,
                       bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: [],
                       provider: data, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }()
}
