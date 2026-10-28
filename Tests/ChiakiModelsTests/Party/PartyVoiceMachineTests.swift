import ChiakiModels
import Foundation
import Testing

private let first = UUID()
private let second = UUID()
private let live = PartyVoiceStatus(stage: .live, members: [
    PartyVoiceMember(id: "1", onlineID: "me", isYou: true, heard: true, talking: false, muted: false)
])

@Test func voiceJoinsAfterPermissionGoesLiveAndLeaves() {
    var machine = PartyVoiceMachine()
    #expect(machine.handle(.join(first, partyID: "p-1")) == [.requestPermission(first)])
    #expect(machine.phase == .requestingPermission(first, partyID: "p-1"))
    #expect(machine.handle(.permission(first, granted: true)) == [.start(first, partyID: "p-1")])
    #expect(machine.phase.status?.stage == .joining)
    #expect(machine.handle(.status(first, PartyVoiceStatus(stage: .connecting))).isEmpty)
    #expect(machine.phase == .joining(first, partyID: "p-1", PartyVoiceStatus(stage: .connecting)))
    #expect(machine.handle(.status(first, live)).isEmpty)
    #expect(machine.phase == .live(first, partyID: "p-1", live))
    #expect(machine.handle(.mute(true)) == [.setMuted(first, true)])
    #expect(machine.handle(.leave) == [.stop(first)])
    #expect(machine.phase == .leaving(first, partyID: "p-1"))
    #expect(machine.handle(.ended(first, nil)).isEmpty)
    #expect(machine.phase == .ended(nil))
    #expect(machine.handle(.dismiss).isEmpty)
    #expect(machine.phase == .off)
}

@Test func voiceRefusedMicrophoneEndsWithoutStarting() {
    var machine = PartyVoiceMachine()
    _ = machine.handle(.join(first, partyID: "p-1"))
    #expect(machine.handle(.permission(first, granted: false)).isEmpty)
    #expect(machine.phase == .ended(.microphoneDenied))
    #expect(machine.handle(.join(second, partyID: "p-2")) == [.requestPermission(second)])
}

@Test func voiceIgnoresReportsFromAnAbandonedVisit() {
    var machine = PartyVoiceMachine()
    _ = machine.handle(.join(first, partyID: "p-1"))
    _ = machine.handle(.permission(first, granted: true))
    #expect(machine.handle(.permission(second, granted: true)).isEmpty)
    #expect(machine.handle(.status(second, live)).isEmpty)
    #expect(machine.handle(.ended(second, .timeout)).isEmpty)
    #expect(machine.phase.visit == first)
    #expect(machine.handle(.join(second, partyID: "p-2")).isEmpty)
    #expect(machine.phase.partyID == "p-1")
}

@Test func voiceLeavingBeforePermissionStartsNothing() {
    var machine = PartyVoiceMachine()
    _ = machine.handle(.join(first, partyID: "p-1"))
    #expect(machine.handle(.leave).isEmpty)
    #expect(machine.phase == .off)
    #expect(machine.handle(.permission(first, granted: true)).isEmpty)
    #expect(machine.phase == .off)
}

@Test func voiceFailureEndsWithItsProblem() {
    var machine = PartyVoiceMachine(phase: .live(first, partyID: "p-1", live))
    #expect(machine.handle(.mute(false)) == [.setMuted(first, false)])
    #expect(machine.handle(.ended(first, .connectionLost)).isEmpty)
    #expect(machine.phase == .ended(.connectionLost))
    #expect(machine.handle(.mute(true)).isEmpty)
    #expect(machine.handle(.leave).isEmpty)
}
