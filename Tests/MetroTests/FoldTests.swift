import Foundation
import Testing
import MetroMapUI

struct FoldTests {
    @Test(arguments: FoldPostureContext.Posture.allCases)
    func injection(_ posture: FoldPostureContext.Posture) {
        let size = CGSize(width: 820, height: 640)
        let context = FoldPostureContext(simulating: posture, in: size)
        let gap = context.exclusion
        #expect(context.posture == posture)
        #expect(context.bounds.size == size)
        switch posture {
        case .compact, .expandedPortrait, .expanded: #expect(gap.isNull)
        case .book: #expect(gap.width == 28 && gap.height == 640)
        case .tabletop: #expect(gap.height == 28 && gap.width == 820)
        }
    }

    @Test func outerAndInner() {
        let phone = FoldPostureContext(size: CGSize(width: 356, height: 743))
        #expect(phone.posture == .compact)
        for height: CGFloat in [116, 422, 642] {
            let parts = phone.regions(sheet: height, meetup: false)
            #expect(parts.map.maxY == parts.panel.minY)
            #expect(parts.panel.height == height)
        }
        let inner = FoldPostureContext(size: CGSize(width: 1000, height: 760))
        #expect(inner.posture == .expanded)
        #expect(inner.regions(sheet: 422, meetup: false).map.width == 550)
        let meeting = inner.regions(sheet: 422, meetup: true, header: 90)
        #expect(meeting.map.size == CGSize(width: 380, height: 670))
        #expect(meeting.panel.minY == 90)
        #expect(meeting.panel.maxX == 1000)
    }

    @Test func unfoldedPortrait() {
        let context = FoldPostureContext(size: CGSize(width: 669, height: 867))
        #expect(context.posture == .expandedPortrait)
        #expect(context.usesSheet)
        #expect(context.sheetStops.map { Int($0.rounded()) } == [147, 451, 728])
        let typing = FoldPostureContext(size: CGSize(width: 669, height: 519), keyboardInset: 316)
        #expect(typing.posture == .expandedPortrait)
        #expect(typing.regions(sheet: 380, meetup: true).panel.maxY == 519)
        for meeting in [false, true] {
            let (map, panel) = context.regions(sheet: 450, meetup: meeting, header: 90)
            #expect(map == CGRect(x: 0, y: 0, width: 669, height: 417))
            #expect(panel == CGRect(x: 0, y: 417, width: 669, height: 450))
        }
    }

    @Test(arguments: [(639, 900, FoldPostureContext.Posture.compact), (640, 641, .expandedPortrait),
                      (640, 640, .expanded), (867, 669, .expanded), (555, 449, .expanded),
                      (555, 450, .compact), (554, 449, .compact)])
    func boundaries(width: Int, height: Int, posture: FoldPostureContext.Posture) {
        let context = FoldPostureContext(size: CGSize(width: width, height: height))
        #expect(context.posture == posture)
        #expect(context.usesSheet == (posture != .expanded))
    }

    @Test(arguments: [CGRect(x: 358, y: 0, width: 0, height: 820),
                      CGRect(x: 317, y: 0, width: 32, height: 820),
                      CGRect(x: 0, y: 392, width: 740, height: 1),
                      CGRect(x: 0, y: 383, width: 740, height: 44)])
    func hinge(_ band: CGRect) {
        let context = FoldPostureContext(size: CGSize(width: 740, height: 820), division: band)
        let vertical = band.height > band.width
        #expect(!context.usesSheet)
        #expect(context.posture == (vertical ? .book : .tabletop))
        for meeting in [true, false] {
            let (map, panel) = context.regions(sheet: 400, meetup: meeting, header: 90)
            #expect(!map.intersects(band) || map.intersection(band).isEmpty)
            #expect(!panel.intersects(band) || panel.intersection(band).isEmpty)
            #expect((vertical ? panel.minX - map.maxX : panel.minY - map.maxY) >= 28)
            #expect(panel.maxX == 740 && panel.maxY == 820)
        }
    }

    @Test func tabletopKeyboard() {
        let band = CGRect(x: 0, y: 351, width: 669, height: 80)
        for height: CGFloat in [420, 455, 520] {
            let context = FoldPostureContext(size: CGSize(width: 669, height: height), division: band)
            for meetup in [true, false] {
                let parts = context.regions(sheet: 320, meetup: meetup)
                #expect(parts.map.maxY == band.minY)
                #expect(parts.panel.maxY == band.minY)
                #expect(parts.panel.width >= 360)
                #expect(parts.map.maxX == parts.panel.minX)
            }
        }
        let restored = FoldPostureContext(size: CGSize(width: 669, height: 820), division: band)
        #expect(restored.regions(sheet: 320, meetup: false).panel.minY == band.maxY)
    }

    @Test func cameraAndSplitWindow() {
        let size = CGSize(width: 440, height: 691)
        let context = FoldPostureContext(size: size, occlusions: [CGRect(x: 135, y: -10, width: 170, height: 32)])
        #expect(context.bounds.minY == 22)
        #expect(context.posture == .compact)
        let rotated = FoldPostureContext(size: CGSize(width: 691, height: 440))
        #expect(rotated.posture == .expanded)
    }
}
