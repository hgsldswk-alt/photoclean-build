import SwiftUI

enum PlanningTone {
    case blue, mint, sand

    var ink: Color {
        switch self {
        case .blue: return Palette.adaptive(0x334E73, 0xB9D1F3)
        case .mint: return Palette.adaptive(0x265C50, 0xA5DBCC)
        case .sand: return Palette.adaptive(0x755424, 0xEFC997)
        }
    }

    var fill: Color {
        switch self {
        case .blue: return Palette.adaptive(0xE2EBF8, 0x293951)
        case .mint: return Palette.adaptive(0xDDEEE6, 0x263E38)
        case .sand: return Palette.adaptive(0xF6EBDA, 0x463A2D)
        }
    }
}

struct PlanningGlyph: View {
    let symbol: String
    let tone: PlanningTone
    var size: CGFloat = 38

    var body: some View {
        Image(systemName: symbol).font(.system(size: size * 0.45, weight: .semibold))
            .foregroundStyle(tone.ink).frame(width: size, height: size)
            .background(tone.fill, in: RoundedRectangle(cornerRadius: size * 0.28))
            .accessibilityHidden(true)
    }
}

struct PlanningTile: View {
    let title: String
    let symbol: String
    let tone: PlanningTone

    var body: some View {
        HStack(spacing: 9) {
            PlanningGlyph(symbol: symbol, tone: tone)
            Text(title).font(.subheadline.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(12).frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 18))
        .shadow(color: .black.opacity(0.07), radius: 12, y: 4)
        .accessibilityElement(children: .combine)
    }
}

struct PlanningPill: View {
    let title: String
    let tone: PlanningTone

    var body: some View {
        Text(title).font(.caption.weight(.semibold)).foregroundStyle(tone.ink)
            .padding(.horizontal, 9).padding(.vertical, 5).background(tone.fill, in: Capsule())
    }
}

struct PlanningAction: ButtonStyle {
    var secondary = false
    @Environment(\.cleanupTheme) private var theme
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.headline).multilineTextAlignment(.center)
            .padding(.horizontal, 14).padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 52)
            .foregroundStyle(secondary ? PlanningTone.blue.ink : Color.white)
            .background(secondary ? PlanningTone.blue.fill : theme.color, in: RoundedRectangle(cornerRadius: 14))
            .opacity(enabled ? (configuration.isPressed ? 0.75 : 1) : 0.5)
    }
}

struct PlanningIllustration: View {
    let symbol: String
    let smallSymbol: String

    var body: some View {
        ZStack {
            PlanningGlyph(symbol: "photo.on.rectangle", tone: .sand, size: 43).rotationEffect(.degrees(-11)).offset(x: -32, y: -10)
            PlanningGlyph(symbol: symbol, tone: .blue, size: 67)
            PlanningGlyph(symbol: smallSymbol, tone: .mint, size: 33).offset(x: 35, y: 21)
        }.frame(width: 111, height: 77).accessibilityHidden(true)
    }
}

extension View {
    func planningPanel(padding: CGFloat = 16) -> some View {
        self.padding(padding).frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.card, in: RoundedRectangle(cornerRadius: 18))
            .shadow(color: .black.opacity(0.07), radius: 12, y: 4)
    }
}

struct BackupHomeCard: View {
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(spacing: 10))
        layout {
            VStack(alignment: .leading, spacing: 7) {
                Text(L.t("核对备份再删")).font(.title2.bold()).foregroundStyle(Palette.ink)
                Text(L.t("逐项确认备份里有原件。")).font(.subheadline).foregroundStyle(Palette.sub)
                    .fixedSize(horizontal: false, vertical: true)
                Label(L.t("核对备份"), systemImage: "arrow.right")
                    .font(.footnote.bold()).foregroundStyle(PlanningTone.blue.ink).padding(.top, 5)
            }.frame(maxWidth: .infinity, alignment: .leading)
            PlanningIllustration(symbol: "externaldrive", smallSymbol: "checkmark.shield.fill")
        }
        .padding(20).frame(minHeight: 134)
        .background(
            LinearGradient(colors: [PlanningTone.blue.fill, Palette.card], startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 20)
        )
        .shadow(color: .black.opacity(0.08), radius: 12, y: 4)
        .contentShape(RoundedRectangle(cornerRadius: 20))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L.t("核对备份再删"))
        .accessibilityHint(L.t("逐项确认备份里有原件。"))
    }
}
