@testable import ChiakiClientsLive
import Foundation
import Testing

@Test func aMuteAskedBeforeTheVisitHasAHandleReachesTheCoreWhenItOpens() {
    let visits = PartyVoiceVisits()
    let visit = UUID()
    var told: [String] = []
    visits.setMuted(visit, true) { handle, muted in
        told.append("early \(handle) \(muted)")
    }
    #expect(told.isEmpty)
    let handle = visits.open(visit) { handle, muted in
        told.append("open \(handle) \(muted)")
    }
    #expect(handle == 1)
    #expect(told == ["open 1 true"])
    visits.setMuted(visit, false) { handle, muted in
        told.append("later \(handle) \(muted)")
    }
    #expect(told == ["open 1 true", "later 1 false"])
}

@Test func onlyTheLastMuteAskedBeforeTheHandleIsPassedOn() {
    let visits = PartyVoiceVisits()
    let visit = UUID()
    visits.setMuted(visit, true) { _, _ in
    }
    visits.setMuted(visit, false) { _, _ in
    }
    var told: [Bool] = []
    _ = visits.open(visit) { _, muted in
        told.append(muted)
    }
    #expect(told == [false])
}

@Test func aVisitThatLeftBeforeItOpenedForgetsItsMute() {
    let visits = PartyVoiceVisits()
    let visit = UUID()
    visits.setMuted(visit, true) { _, _ in
    }
    #expect(visits.leave(visit) == nil)
    var told: [Bool] = []
    #expect(visits.open(visit) { _, muted in
        told.append(muted)
    } == nil)
    #expect(told.isEmpty)
    #expect(visits.open(UUID()) { _, muted in
        told.append(muted)
    } == 1)
    #expect(told.isEmpty)
}
