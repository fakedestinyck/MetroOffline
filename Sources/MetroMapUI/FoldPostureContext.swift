import SwiftUI

/// Coordinates are local to the GeometryReader, after the system safe area.
public struct FoldPostureContext: Equatable, Sendable {
    public enum Posture: String, Sendable, CaseIterable { case compact, expandedPortrait, expanded, book, tabletop }
    public let posture: Posture
    public let bounds: CGRect
    public let exclusion: CGRect
    public var usesSheet: Bool { posture == .compact || posture == .expandedPortrait }

    public var sheetStops: [CGFloat] {
        let h = bounds.height
        if posture == .expandedPortrait { return [h*0.17, h*0.52, h*0.84] }
        return [min(112, h*0.35), max(h*0.59, min(399, h*0.64)), h*0.88]
    }

    public init(simulating posture: Posture, in size: CGSize) {
        bounds = CGRect(origin: .zero, size: size)
        self.posture = posture
        switch posture {
        case .compact, .expandedPortrait, .expanded: exclusion = .null
        case .book: exclusion = CGRect(x: size.width/2-14, y: 0, width: 28, height: size.height)
        case .tabletop: exclusion = CGRect(x: 0, y: size.height/2-14, width: size.width, height: 28)
        }
    }

    public init(size: CGSize, division: CGRect? = nil, occlusions: [CGRect] = [], keyboardInset: CGFloat = 0) {
        var safe = CGRect(origin: .zero, size: size)
        for obstruction in occlusions {
            let rect = safe.intersection(obstruction)
            if rect.isNull || rect.isEmpty { continue }
            // Keep the largest unobstructed rectangle, including on an off-centre camera cutout.
            let candidates = [
                safe.divided(atDistance: rect.maxX-safe.minX, from: .minXEdge).remainder,
                safe.divided(atDistance: rect.maxY-safe.minY, from: .minYEdge).remainder,
                safe.divided(atDistance: safe.maxX-rect.minX, from: .maxXEdge).remainder,
                safe.divided(atDistance: safe.maxY-rect.minY, from: .maxYEdge).remainder
            ]
            safe = candidates.max { $0.width*$0.height < $1.width*$1.height }!
        }
        bounds = safe
        if let division, !division.intersection(safe).isNull {
            let vertical = division.height > division.width
            let pad = max(0, (28 - min(division.width, division.height))/2)
            let band = division.insetBy(dx: vertical ? -pad : 0, dy: vertical ? 0 : -pad)
            exclusion = band.intersection(safe)
            posture = vertical ? .book : .tabletop
        } else {
            exclusion = .null
            // A docked keyboard shortens the panels but does not rotate the device.
            let height = safe.height + keyboardInset
            if safe.width >= 640 {
                posture = height > safe.width ? .expandedPortrait : .expanded
            } else {
                posture = safe.width >= 555 && height < 450 ? .expanded : .compact
            }
        }
    }

    @MainActor public init(_ geometry: GeometryProxy, keyboardInset: CGFloat = 0) {
        if #available(iOS 27.1, macOS 27.1, *) {
            func rect(_ region: ReservedRegion) -> CGRect {
                let r = region.frame, m = region.margins
                return CGRect(x: r.minX-m.leading, y: r.minY-m.top,
                              width: r.width+m.leading+m.trailing, height: r.height+m.top+m.bottom)
            }
            self.init(size: geometry.size,
                      division: geometry.reservedRegions(kind: .division).first(where: \.isActive).map(rect),
                      occlusions: geometry.reservedRegions(kind: .occlusion).filter(\.isActive).map(rect),
                      keyboardInset: keyboardInset)
        } else {
            self.init(size: geometry.size, keyboardInset: keyboardInset)
        }
    }

    public func regions(sheet: CGFloat, meetup: Bool, header: CGFloat = 0) -> (map: CGRect, panel: CGRect) {
        func columns(in area: CGRect) -> (CGRect, CGRect) {
            let target = max(min(area.width * 0.55, area.width - 360), area.width * 0.4)
            let width = (meetup ? area.width * 0.38 : target).rounded()
            return area.divided(atDistance: width, from: .minXEdge)
        }
        var map = bounds, panel = bounds
        switch posture {
        case .compact, .expandedPortrait:
            let height = min(bounds.height, max(0, sheet))
            map.size.height -= height
            panel.origin.y += map.height
            panel.size.height = height
        case .expanded:
            return columns(in: bounds.divided(atDistance: header, from: .minYEdge).remainder)
        case .book:
            map.size.width = exclusion.minX - bounds.minX
            panel.origin.x = exclusion.maxX
            panel.size.width = bounds.maxX - exclusion.maxX
        case .tabletop:
            map.size.height = exclusion.minY - bounds.minY
            panel.origin.y = exclusion.maxY
            panel.size.height = bounds.maxY - exclusion.maxY
            // A docked keyboard can leave less than a query, its target and one result below the hinge.
            if panel.height < 160 && map.height > panel.height { return columns(in: map) }
        }
        return (map, panel)
    }
}
