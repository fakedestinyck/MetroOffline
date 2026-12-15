import MetroRouting
import Testing

@Suite struct ReachabilityTests {
    @Test func anchorsAndWindowEquality() {
        #expect(TIBR.resolve(first: 0, last: 100, travel: 10, requiredArrival: 110,
                             maximumGap: nil) == .exact(departure: 100))
        #expect(TIBR.resolve(first: 50, last: 100, travel: 10, requiredArrival: 70,
                             maximumGap: 10) == .conservativeBound(platform: 50, limit: 60))
        #expect(TIBR.resolve(first: 50, last: 100, travel: 10, requiredArrival: 69,
                             maximumGap: 10) == .insufficientData(.outsideWindow))
        #expect(TIBR.resolve(first: 0, last: 100, travel: 10, requiredArrival: 99,
                             maximumGap: nil, scheduled: [50, 83, 90, 100]) == .exact(departure: 83))
    }

    @Test func uncertainIsNeverADeadline() {
        let reasons: [Reachability] = [
            TIBR.resolve(first: 0, last: 100, travel: nil, requiredArrival: 130, maximumGap: 10),
            TIBR.resolve(first: 0, last: 100, travel: 20, requiredArrival: 119, maximumGap: nil),
            TIBR.resolve(first: 101, last: 100, travel: 20, requiredArrival: 200, maximumGap: 10),
            TIBR.resolve(first: 0, last: 100, travel: 20, requiredArrival: 200, maximumGap: 10, disruption: .temporaryChange)
        ]
        #expect(reasons == [.insufficientData(.missingTravel), .insufficientData(.missingHeadway),
                            .insufficientData(.conflictingTimes), .insufficientData(.temporaryChange)])
        #expect(reasons.allSatisfy { $0.confidence == .insufficientData && $0.platform == nil })
    }

    @Test func worstCasePhases() throws {
        let second = TIBR.resolve(first: 0, last: 200, travel: 10, requiredArrival: 100, maximumGap: 7)
        let upstream = TIBR.resolve(first: 0, last: 200, travel: 15,
                                    requiredArrival: try #require(second.platform) - 3, maximumGap: 11)
        #expect(upstream == .conservativeBound(platform: 54, limit: 65))
        for phaseA in 0..<11 {
            for phaseB in 0..<7 {
                let ready = 54 + phaseA + 15 + 3
                #expect(ready <= 83 && 83 + phaseB + 10 <= 100)
            }
        }
    }
}
