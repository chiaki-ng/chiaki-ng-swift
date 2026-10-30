import ChiakiModels
import Foundation
import Testing

private let first = UUID()
private let second = UUID()

@Test func microphoneConnectsAfterPermissionAndTogglesMute() {
    var machine = MicrophoneMachine()
    #expect(machine.handle(.toggle(first)) == [.requestPermission(first)])
    #expect(machine.phase == .requestingPermission(first))
    #expect(machine.handle(.permission(first, granted: true)) == [.startCapture(first)])
    #expect(machine.phase == .connecting(first))
    #expect(machine.handle(.connected(first)).isEmpty)
    #expect(machine.phase == .live(first, muted: false))
    #expect(machine.transmitting)
    #expect(machine.handle(.toggle(second)) == [.setMuted(first, true)])
    #expect(machine.phase == .live(first, muted: true))
    #expect(!machine.transmitting)
    #expect(machine.handle(.toggle(second)) == [.setMuted(first, false)])
    #expect(machine.phase == .live(first, muted: false))
}

@Test func microphoneIgnoresPermissionForACancelledRequest() {
    var machine = MicrophoneMachine()
    _ = machine.handle(.toggle(first))
    #expect(machine.handle(.toggle(second)).isEmpty)
    #expect(machine.phase == .off)
    #expect(machine.handle(.permission(first, granted: true)).isEmpty)
    #expect(machine.phase == .off)
    _ = machine.handle(.toggle(second))
    #expect(machine.handle(.permission(first, granted: false)).isEmpty)
    #expect(machine.phase == .requestingPermission(second))
    #expect(machine.handle(.permission(second, granted: false)).isEmpty)
    #expect(machine.phase == .denied)
    #expect(machine.handle(.toggle(first)) == [.requestPermission(first)])
}

@Test func microphoneIgnoresCaptureEventsFromAnAbandonedConnection() {
    var machine = MicrophoneMachine()
    _ = machine.handle(.toggle(first))
    _ = machine.handle(.permission(first, granted: true))
    #expect(machine.handle(.toggle(second)) == [.stopCapture(first)])
    #expect(machine.phase == .off)
    #expect(machine.handle(.connected(first)).isEmpty)
    #expect(machine.handle(.failed(first, .consoleRejected)).isEmpty)
    #expect(machine.phase == .off)
}

@Test func microphoneFailureStopsCaptureAndAllowsARetry() {
    var machine = MicrophoneMachine(phase: .live(first, muted: false))
    #expect(machine.handle(.failed(second, .consoleRejected)).isEmpty)
    #expect(machine.handle(.failed(first, .interrupted("gone"))) == [.stopCapture(first)])
    #expect(machine.phase == .failed(.interrupted("gone")))
    #expect(machine.handle(.toggle(second)) == [.requestPermission(second)])
}

@Test func microphoneOnlyFailsForTheMuteStateItStillShows() {
    var machine = MicrophoneMachine(phase: .live(first, muted: true))
    #expect(machine.handle(.muteApplied(first, muted: false, failure: .consoleRejected)).isEmpty)
    #expect(machine.handle(.muteApplied(first, muted: true, failure: nil)).isEmpty)
    #expect(machine.phase == .live(first, muted: true))
    #expect(machine
        .handle(.muteApplied(first, muted: true, failure: .consoleRejected)) == [.stopCapture(first)])
    #expect(machine.phase == .failed(.consoleRejected))
}

@Test func microphoneResetStopsAnyCapture() {
    var live = MicrophoneMachine(phase: .live(first, muted: true))
    #expect(live.handle(.reset) == [.stopCapture(first)])
    #expect(live.phase == .off)
    var asking = MicrophoneMachine(phase: .requestingPermission(first))
    #expect(asking.handle(.reset).isEmpty)
    #expect(asking.phase == .off)
    var failed = MicrophoneMachine(phase: .failed(.streamUnavailable))
    #expect(failed.handle(.reset).isEmpty)
    #expect(failed.phase == .off)
}

@Test func partyVoiceMutesALiveMicrophoneAndLeavingUnmutesIt() {
    var machine = MicrophoneMachine(phase: .live(first, muted: false))
    #expect(machine.handle(.claim(.party, second)) == [.setMuted(first, true)])
    #expect(machine.phase == .live(first, muted: true))
    #expect(machine.claim == .party(own: .unmuted))
    #expect(!machine.transmitting)
    #expect(machine.handle(.claim(.party, second)).isEmpty)
    #expect(machine.handle(.claim(nil, second)) == [.setMuted(first, false)])
    #expect(machine.claim == .none)
    #expect(machine.transmitting)
}

@Test func pressesWhilePartyVoiceHoldsTheMicrophoneOnlyChangeTheUsersOwnChoice() {
    var machine = MicrophoneMachine(claim: .party(own: .off))
    #expect(machine.handle(.toggle(first)).isEmpty)
    #expect(machine.phase == .off)
    #expect(machine.own == .unmuted)
    #expect(machine.handle(.toggle(first)).isEmpty)
    #expect(machine.own == .muted)
    #expect(machine.handle(.toggle(first)).isEmpty)
    #expect(machine.own == .unmuted)
    #expect(machine.handle(.claim(nil, second)) == [.requestPermission(second)])
    #expect(machine.phase == .requestingPermission(second))
}

@Test func leavingPartyVoiceWithoutAStreamStartsNothing() {
    var machine = MicrophoneMachine(claim: .party(own: .unmuted))
    #expect(machine.handle(.claim(nil, nil)).isEmpty)
    #expect(machine.phase == .off)
    #expect(machine.claim == .none)
}

@Test func partyVoiceStopsAStartingCaptureSoNothingLeaks() {
    var machine = MicrophoneMachine(phase: .connecting(first))
    #expect(machine.handle(.claim(.party, second)) == [.stopCapture(first)])
    #expect(machine.phase == .off)
    #expect(machine.own == .unmuted)
    #expect(machine.handle(.connected(first)).isEmpty)
    #expect(machine.phase == .off)

    var asking = MicrophoneMachine(phase: .requestingPermission(first))
    #expect(asking.handle(.claim(.party, second)).isEmpty)
    #expect(asking.handle(.permission(first, granted: true)).isEmpty)
    #expect(asking.phase == .off)
    #expect(asking.own == .unmuted)
}

@Test func gameTurnsTheMicrophoneOnAndLeavingRestoresTheUsersChoiceOfOff() {
    var machine = MicrophoneMachine(claim: .party(own: .off))
    #expect(machine.handle(.claim(.game, first)) == [.requestPermission(first)])
    #expect(machine.claim == .game(own: .off))
    _ = machine.handle(.permission(first, granted: true))
    _ = machine.handle(.connected(first))
    #expect(machine.transmitting)
    #expect(machine.own == .off)
    #expect(machine.handle(.claim(.party, second)) == [.setMuted(first, true)])
    #expect(machine.handle(.claim(.game, second)) == [.setMuted(first, false)])
    #expect(machine.handle(.claim(nil, second)) == [.stopCapture(first)])
    #expect(machine.phase == .off)
    #expect(machine.claim == .none)
}

@Test func gameWithoutAStreamWaitsForTheStreamsStartSetting() {
    var machine = MicrophoneMachine(claim: .party(own: .off))
    #expect(machine.handle(.claim(.game, nil)).isEmpty)
    #expect(machine.phase == .off)
    #expect(machine.handle(.preference(false, first)) == [.requestPermission(first)])
    #expect(machine.own == .off)
}

@Test func theStartSettingUnderPartyVoiceIsKeptForLaterAndStartsNothing() {
    var machine = MicrophoneMachine(claim: .party(own: .off))
    #expect(machine.handle(.preference(true, first)).isEmpty)
    #expect(machine.phase == .off)
    #expect(machine.own == .unmuted)
    var without = MicrophoneMachine()
    #expect(without.handle(.preference(false, first)).isEmpty)
    #expect(without.handle(.preference(true, first)) == [.requestPermission(first)])
}

@Test func aStreamEndingForgetsTheOwnChoiceButKeepsTheClaim() {
    var machine = MicrophoneMachine(phase: .live(first, muted: true), claim: .party(own: .unmuted))
    #expect(machine.handle(.reset) == [.stopCapture(first)])
    #expect(machine.claim == .party(own: .off))
    var game = MicrophoneMachine(phase: .live(first, muted: false), claim: .game(own: .muted))
    _ = game.handle(.reset)
    #expect(game.claim == .game(own: .off))
}

@Test func aReconnectRestartsCaptureExceptWhilePartyVoiceHoldsIt() {
    var machine = MicrophoneMachine(phase: .live(first, muted: false))
    #expect(machine.handle(.restart(second)) == [.stopCapture(first), .requestPermission(second)])
    var held = MicrophoneMachine(phase: .live(first, muted: true), claim: .party(own: .unmuted))
    #expect(held.handle(.restart(second)) == [.stopCapture(first)])
    #expect(held.phase == .off)
    #expect(held.own == .unmuted)
    var off = MicrophoneMachine()
    #expect(off.handle(.restart(second)).isEmpty)
}

@Test func aMuteInGameIsTheChoiceKeptWhenPartyVoiceEnds() {
    var machine = MicrophoneMachine(phase: .live(first, muted: false), claim: .game(own: .unmuted))
    #expect(machine.handle(.toggle(second)) == [.setMuted(first, true)])
    #expect(machine.own == .muted)
    #expect(machine.handle(.claim(.party, second)).isEmpty)
    #expect(machine.handle(.claim(nil, second)).isEmpty)
    #expect(machine.phase == .live(first, muted: true))
}

@Test func aMutedChoiceStopsACaptureStillStartingWhenPartyVoiceEnds() {
    var machine = MicrophoneMachine(phase: .connecting(first), claim: .game(own: .muted))
    #expect(machine.handle(.claim(nil, second)) == [.stopCapture(first)])
    #expect(machine.phase == .off)
}

@Test func theStartSettingUnderGameLeavesARunningMicrophoneAlone() {
    var machine = MicrophoneMachine(phase: .live(first, muted: true), claim: .game(own: .off))
    #expect(machine.handle(.preference(true, second)).isEmpty)
    #expect(machine.phase == .live(first, muted: true))
    #expect(machine.own == .unmuted)
}
