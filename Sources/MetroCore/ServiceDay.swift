import Foundation

public enum DayType: Int, Codable, Sendable {
    case weekday = 1, extendedWeekday = 2, weekend = 4, extendedWeekend = 8

    public var isExtended: Bool { self == .extendedWeekday || self == .extendedWeekend }
    public var isWeekend: Bool { self == .weekend || self == .extendedWeekend }
}

public enum CalendarPreview: String, CaseIterable, Codable, Sendable {
    case auto = "今日", weekday = "工作日", late = "周五延时", saturday = "周六延时", holiday = "节假日"
}

public struct ServiceDay: Equatable, Sendable {
    public let key: String
    public let type: DayType
    public let time: Int

    public init(key: String, type: DayType, time: Int) {
        self.key = key
        self.type = type
        self.time = time
    }

    public static func seconds(hour: Int, minute: Int, second: Int = 0) -> Int {
        ((hour < 4 ? hour + 24 : hour) * 60 + minute) * 60 + second
    }

    public static func clock(_ seconds: Int, nextDay: Bool = true) -> String {
        let minutes = seconds / 60
        let text = String(format: "%02d:%02d", (minutes / 60) % 24, minutes % 60)
        return nextDay && minutes >= 1440 ? "次" + text : text
    }

    public static func duration(_ seconds: Int) -> String {
        let whole = seconds/60, rest = seconds%60
        if rest == 0 { return "\(whole)分" }
        if rest == 30 { return "\(whole).5分" }
        if whole == 0 { return "\(rest)秒" }
        return "\(whole)分\(rest)秒"
    }
}

extension TransitGraphSnapshot {
    public func serviceDay(at instant: Date = .now, preview: CalendarPreview = .auto) -> ServiceDay {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: timeZone)!
        let time = cal.dateComponents([.hour, .minute, .second], from: instant)
        let day = time.hour! < 4 ? cal.date(byAdding: .day, value: -1, to: instant)! : instant
        let local = cal.dateComponents([.year, .month, .day, .weekday], from: day)
        let dateKey = String(format: "%04d%02d%02d", local.year!, local.month!, local.day!)
        let normal: DayType = switch local.weekday! {
        case 1: .weekend
        case 6: .extendedWeekday
        case 7: .extendedWeekend
        default: .weekday
        }
        let type: DayType = switch preview {
        case .auto: calendar[dateKey] ?? normal
        case .weekday: .weekday
        case .late: .extendedWeekday
        case .saturday: .extendedWeekend
        case .holiday: .weekend
        }
        return ServiceDay(key: preview == .auto ? dateKey : "", type: type,
                          time: ServiceDay.seconds(hour: time.hour!, minute: time.minute!, second: time.second!))
    }
}

public struct ServiceNotice: Sendable {
    public enum Action: String, Sendable {
        case skip, closed, earlyEnd = "early_end", uncertain, advisory, info

        public var restrictsTravel: Bool {
            switch self {
            case .closed, .skip, .earlyEnd, .uncertain: true
            case .advisory, .info: false
            }
        }
    }

    public let fromDate, toDate: String
    public let start, end: Int
    public let line, station: Int?
    public let action: Action
    public let title, published, summary, source: String

    public init(fromDate: String, toDate: String, line: Int?, station: Int?, start: Int, end: Int,
                action: Action, summary: String, source: String, title: String? = nil, published: String = "") {
        self.fromDate = fromDate
        self.toDate = toDate
        self.line = line
        self.station = station
        self.start = start
        self.end = end
        self.action = action
        self.summary = summary
        self.source = source
        self.title = title ?? summary
        self.published = published
    }
}
