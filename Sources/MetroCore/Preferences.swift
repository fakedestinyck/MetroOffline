import Foundation

public enum WalkPace: String, CaseIterable, Sendable, Codable {
    case fast = "快速", standard = "标准", relaxed = "从容"

    public func adjusted(_ seconds: Int) -> Int {
        switch self {
        case .fast: (seconds * 4 + 4) / 5
        case .standard: seconds
        case .relaxed: (seconds * 5 + 3) / 4
        }
    }
}

public struct TravelPreferences: Codable, Equatable, Sendable {
    public var allowOutside = true
    public var includeAirport = false
    public var includeMaglev = false
    public var pace = WalkPace.standard
    public var margin = 120
    public var personalWalks: [String: Int] = [:]

    public init() {}

    public func walkTime(_ transfer: Transfer) -> Int {
        personalWalks[transfer.key] ?? pace.adjusted(transfer.walk)
    }

    public func permits(_ mode: LineMode) -> Bool {
        switch mode {
        case .metro: true
        case .airport: includeAirport
        case .maglev: includeMaglev
        }
    }
}

public struct UserProfile: Codable, Equatable, Sendable {
    public var work, home: String?
    public var favorites: [String] = []
    public var travel = TravelPreferences()
    public init() {}
}

extension TransitGraphSnapshot {
    static func searchKey(_ string: String) -> String {
        string.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    public func search(_ text: String, profile: UserProfile = UserProfile()) -> [Station] {
        let query = Self.searchKey(text)
        if query.isEmpty {
            var seen = Set<Int>()
            return ([profile.home, profile.work].compactMap { $0 } + profile.favorites)
                .compactMap { stationIDs[$0] }.filter { seen.insert($0).inserted }.map { stations[$0] }
        }
        let preferred = switch query {
        case "家", "住家", "回家", "home": profile.home
        case "公司", "工位", "上班", "work": profile.work
        default: nil as String?
        }
        var results: [(id: Int, score: Int)] = []
        for station in stations {
            let words = terms[station.id]
            let score: Int
            if preferred == station.key { score = 0 }
            else if words.contains(query) { score = 1 }
            else if words.contains(where: { $0.hasPrefix(query) }) { score = 2 }
            else if words.contains(where: { $0.contains(query) }) { score = 3 }
            else { continue }
            results.append((station.id, score * 2 - (profile.favorites.contains(station.key) ? 1 : 0)))
        }
        return results.sorted { $0.score < $1.score }.map { stations[$0.id] }
    }

    public func searchLines(_ query: String) -> [Line] {
        let q = Self.searchKey(query)
        return lines.filter {
            q.isEmpty || $0.name.contains(q) || $0.code == q || q == "line" + $0.code ||
                ($0.mode == .airport && q == "airport") || ($0.mode == .maglev && q == "maglev")
        }
    }

    public func nearest(latitude: Double, longitude: Double, limit: Int = 5) -> [(station: Station, meters: Int)] {
        let radians = Double.pi / 180
        let lat = latitude * radians
        return stations.map { s in
            let dy = sin((s.latitude - latitude) * radians * 0.5)
            let dx = sin((s.longitude - longitude) * radians * 0.5)
            let h = dy * dy + cos(lat) * cos(s.latitude * radians) * dx * dx
            return (station: s, meters: Int((12_742_000 * asin(min(1, sqrt(h)))).rounded()))
        }.sorted { $0.meters < $1.meters }.prefix(limit).map { $0 }
    }
}
