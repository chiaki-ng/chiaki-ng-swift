import ChiakiModels
import Foundation
import Testing

private let first = UUID()
private let second = UUID()
private let den = HardwareID(hex: "0123456789ab")!
private let attic = HardwareID(hex: "ba9876543210")!

@Test func aHomeJoinStartsRemotePlayAndSendsOnceTheStreamPlays() {
    var machine = HomeJoinMachine()
    let party = HomeJoinMachine.Target.party("p-1", on: den)
    #expect(machine.handle(.join(party, operation: first)) == [.startStream(first, console: den)])
    #expect(machine.phase == .awaitingStream(party, operation: first))
    #expect(machine.handle(.join(party, operation: second)).isEmpty)
    #expect(machine.handle(.streamChanged(.connecting(den))).isEmpty)
    #expect(machine.phase == .awaitingStream(party, operation: first))
    #expect(machine.handle(.streamChanged(.playing(den))) == [.send(first, party)])
    #expect(machine.phase == .sending(party, operation: first))
    #expect(machine.handle(.finished(second, nil)).isEmpty)
    #expect(machine.handle(.streamChanged(.idle)).isEmpty)
    #expect(machine.phase == .sending(party, operation: first))
    #expect(machine.handle(.finished(first, nil)) == [.report(party, nil)])
    #expect(machine.phase == .joined(party))
    #expect(machine.stream == .idle)
}

@Test func aHomeJoinIsDroppedWhenItsStreamStopsGoesElsewhereOrIsRefusedBeforeItPlays() {
    let game = HomeJoinMachine.Target.game("g-1", on: den)
    for ending in [HomeJoinMachine.Stream.idle, .closing, .playing(attic), .playing(nil),
                   .connecting(attic)] {
        var machine = HomeJoinMachine()
        _ = machine.handle(.join(game, operation: first))
        _ = machine.handle(.streamChanged(.connecting(den)))
        #expect(machine.handle(.streamChanged(ending)).isEmpty, "\(ending)")
        #expect(machine.phase == .idle, "\(ending)")
        #expect(machine.handle(.streamChanged(.playing(den))).isEmpty, "\(ending)")
    }
    var machine = HomeJoinMachine()
    _ = machine.handle(.join(game, operation: first))
    #expect(machine.handle(.streamRefused(second)).isEmpty)
    #expect(machine.phase == .awaitingStream(game, operation: first))
    #expect(machine.handle(.streamRefused(first)).isEmpty)
    #expect(machine.phase == .idle)
}

@Test func aHomeJoinGoesOutAtOnceWhileThatConsolePlaysAndWaitsWhileItConnects() {
    let party = HomeJoinMachine.Target.party("p-1", on: den)
    var playing = HomeJoinMachine(stream: .playing(den))
    #expect(playing.handle(.join(party, operation: first)) == [.send(first, party)])
    let failed = CloudInvitationFailure.timedOut
    #expect(playing.handle(.finished(first, failed)) == [.report(party, failed)])
    #expect(playing.phase == .failed(party, failed))
    var connecting = HomeJoinMachine(stream: .connecting(den))
    #expect(connecting.handle(.join(party, operation: first)).isEmpty)
    #expect(connecting.phase == .awaitingStream(party, operation: first))
    var elsewhere = HomeJoinMachine(stream: .playing(attic))
    #expect(elsewhere.handle(.join(party, operation: first)) == [.startStream(first, console: den)])
}

@Test func aNewHomeJoinReplacesTheCommandInFlightAndAResetForgetsIt() {
    let party = HomeJoinMachine.Target.party("p-1", on: den)
    let other = HomeJoinMachine.Target.party("p-1", on: attic)
    var machine = HomeJoinMachine(stream: .playing(den))
    _ = machine.handle(.join(party, operation: first))
    #expect(machine.handle(.join(other, operation: second)) == [
        .cancel,
        .startStream(second, console: attic)
    ])
    #expect(machine.handle(.finished(first, nil)).isEmpty)
    #expect(machine.phase == .awaitingStream(other, operation: second))
    #expect(machine.handle(.reset).isEmpty)
    #expect(machine.phase == .idle)
    _ = machine.handle(.join(party, operation: first))
    #expect(machine.handle(.reset) == [.cancel])
    #expect(machine.stream == .playing(den))
}
