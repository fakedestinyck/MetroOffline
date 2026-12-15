import SwiftUI
import MetroCore
import MetroRouting
import MetroMapUI

extension Color {
    nonisolated static func pair(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(uiColor: UIColor { @Sendable trait in
            let n = trait.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat(n >> 16) / 255, green: CGFloat(n >> 8 & 255) / 255,
                           blue: CGFloat(n & 255) / 255, alpha: 1)
        })
    }
    static let paper = pair(0xF3F2EE, 0x0B0D11)
    static let panel = pair(0xF9F9F8, 0x13161B)
    static let card = pair(0xFFFFFF, 0x1B1F26)
    static let selectedBorder = pair(0x181A1F, 0xE8ECF2)
    static let hairline = pair(0xE4E4E0, 0x2A2F3A)
    static let ink = pair(0x121417, 0xF3F5F8)
    static let subInk = pair(0x5A606A, 0x9BA3B0)
    static let faint = pair(0x8C939E, 0x68707D)
    static let action = pair(0x0A66C2, 0x83BCFF)
    static let confirmed = pair(0x0B6B46, 0x4ADE9B)
    static let caution = pair(0x945400, 0xF5B749)
    static let danger = pair(0xB42318, 0xF97066)
    static let gain = pair(0x0F52BA, 0x6FB1FF)
    static let special = pair(0x7A2E0E, 0xFDBA8C)
}

extension Font {
    static let meta = Font.caption2.weight(.semibold)
    static let station = Font.callout.weight(.semibold)
    static let step = Font.subheadline.weight(.medium)
}

extension View {
    func surface(selected: Bool = false, padding: CGFloat = 12, radius: CGFloat = 14) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return self.padding(padding)
            .background(Color.card, in: shape)
            .overlay(shape.strokeBorder(selected ? Color.selectedBorder : Color.hairline, lineWidth: selected ? 1.5 : 0.8))
            .contentShape(shape)
    }

    func chip(active: Bool = false) -> some View {
        self.font(.caption.weight(.semibold))
            .foregroundStyle(active ? Color.card : .subInk)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(active ? Color.selectedBorder : .faint.opacity(0.12), in: Capsule())
            .contentShape(Capsule())
            .accessibilityAddTraits(active ? .isSelected : [])
    }
}

struct PressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) var reduced
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduced ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.72 : 1)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

struct Rule: View {
    var body: some View { Rectangle().fill(Color.hairline).frame(height: 0.7) }
}

struct SymbolButton: View {
    @Environment(\.dynamicTypeSize) private var type
    let symbol, title: String
    let action: () -> Void

    init(_ symbol: String, _ title: String, action: @escaping () -> Void) {
        self.symbol = symbol
        self.title = title
        self.action = action
    }

    var body: some View {
        let target: CGFloat = type.isAccessibilitySize ? 44 : 36
        Button(action: action) {
            Image(systemName: symbol).font(.subheadline.weight(.semibold))
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .frame(minWidth: target, minHeight: target)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(title)
    }
}

struct LineBadge: View {
    let line: Line
    let title: String
    @ScaledMetric(relativeTo: .caption2) private var height: CGFloat = 20

    init(_ line: Line, _ suffix: String = "", compact: Bool = false) {
        self.line = line
        title = compact && line.name.hasSuffix("号线") ? line.code : line.name + suffix
    }

    var body: some View {
        Text(title).font(.caption2.bold())
            .fixedSize()
            .foregroundStyle(Color(metroHex: line.foreground))
            .padding(.horizontal, 7).frame(minHeight: height)
            .background(Color(metroHex: line.background), in: .rect(cornerRadius: 6, style: .continuous))
    }
}

struct Tag: View {
    enum Tone {
        case exact, bound, insufficient, gain, outside, cutoff

        var style: (String, Color, Color) {
            switch self {
            case .exact: ("checkmark.seal.fill", .confirmed, .pair(0xE6F5EE, 0x102A20))
            case .bound: ("shield.lefthalf.filled", .caution, .pair(0xFDF2DF, 0x2C200D))
            case .insufficient: ("exclamationmark.octagon.fill", .danger, .pair(0xFEECEB, 0x2D1515))
            case .gain: ("clock.arrow.2.circlepath", .gain, .pair(0xE9F1FF, 0x13233D))
            case .outside: ("figure.walk.arrival", .special, .pair(0xFFF1EB, 0x2E1A12))
            case .cutoff: ("arrow.uturn.right.circle.fill", .special, .pair(0xFFF1EB, 0x2E1A12))
            }
        }
    }
    let tone: Tone
    let title: String
    init(_ tone: Tone, _ title: String) {
        self.tone = tone
        self.title = title
    }

    var body: some View {
        let (icon, ink, bg) = tone.style
        HStack(spacing: 4) {
            Image(systemName: icon).accessibilityHidden(true)
            Text(title).fixedSize(horizontal: false, vertical: true)
        }
        .font(.meta).foregroundStyle(ink)
        .padding(.horizontal, 6).padding(.vertical, 3)
        .background(bg, in: .rect(cornerRadius: 5))
        .accessibilityElement(children: .combine)
    }
}

struct Evidence: View {
    let trip: Journey
    var concise = false
    var body: some View {
        switch trip.confidence {
        case .exact: Tag(.exact, "精确时刻")
        case .conservativeBound:
            Tag(.bound, "保守推算 · ≤\(span(trip.maximumGap!))" + (concise ? "" : "间隔"))
        case .insufficientData: Tag(.insufficient, "数据不足 · 无法确认")
        case nil: Text("预计用时").foregroundStyle(Color.subInk).font(.meta)
        }
    }
}

struct Metric: View {
    let value, title: String
    var hero = false
    var trailing = false
    @ScaledMetric(relativeTo: .largeTitle) private var big: CGFloat = 32
    @ScaledMetric(relativeTo: .title3) private var small: CGFloat = 20

    init(_ value: String, _ title: String, hero: Bool = false, trailing: Bool = false) {
        self.value = value
        self.title = title
        self.hero = hero
        self.trailing = trailing
    }

    var body: some View {
        VStack(alignment: trailing ? .trailing : .leading, spacing: 3) {
            Text(value).font(.system(size: hero ? big : small, weight: hero ? .bold : .semibold))
                .tracking(hero ? -0.8 : -0.4).monospacedDigit().fixedSize()
            Text(title).font(.meta).foregroundStyle(Color.subInk)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title) \(value)")
    }
}

struct CalendarButton: View {
    @Environment(MetroSession.self) var model
    @Environment(\.accessibilityReduceMotion) var reduced

    var body: some View {
        Menu {
            ForEach(CalendarPreview.allCases, id: \.self) { item in
                Button {
                    withAnimation(reduced ? .easeOut(duration: 0.18) : .spring(response: 0.28, dampingFraction: 1)) {
                        model.preview = item
                    }
                } label: {
                    if item == model.preview { Label(item.rawValue, systemImage: "checkmark") }
                    else { Text(item.rawValue) }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(model.calendarTitle)
                Image(systemName: "chevron.down").imageScale(.small)
            }
            .font(.meta).foregroundStyle(Color.gain).fixedSize()
            .padding(.vertical, 6).contentShape(Rectangle())
        }
        .accessibilityIdentifier("calendar")
        .accessibilityLabel("运营日历 · " + model.calendarTitle)
    }
}

extension MetroSession {
    var calendarTitle: String {
        if preview != .auto { return preview.rawValue }
        return "今日" + (day.type.isExtended ? "延时" : day.type.isWeekend ? "假日" : "平日")
    }
}

func clock(_ seconds: Int) -> String { ServiceDay.clock(seconds) }

func span(_ seconds: Int) -> String { ServiceDay.duration(seconds) }

func minutes(_ seconds: Int) -> String { "\((seconds+59)/60)分" }

struct ServiceTimeField: View {
    let label: String
    @Binding var seconds: Int

    var body: some View {
        HStack(spacing: 2) {
            Text(label).font(.caption.weight(.medium)).foregroundStyle(Color.subInk)
            Menu {
                ForEach(4..<28) { hour in
                    Button(hour < 24 ? "\(hour) 时" : "次日 \(hour-24) 时") {
                        seconds = hour*3600 + seconds%3600
                    }
                }
            } label: {
                Text(String(clock(seconds).dropLast(3))).padding(.leading, 4).frame(minHeight: 34)
            }
            .accessibilityIdentifier("hour." + label)
            Text(":")
            Menu {
                ForEach(0..<60) { minute in
                    Button("\(minute) 分") { seconds = seconds/3600*3600 + minute*60 }
                }
            } label: {
                Text(String(clock(seconds).suffix(2))).padding(.trailing, 4).frame(minHeight: 34)
            }
            .accessibilityIdentifier("minute." + label)
        }
        .font(.subheadline.bold()).foregroundStyle(Color.action).fixedSize()
    }
}
