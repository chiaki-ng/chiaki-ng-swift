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
    #expect(machine.phase == .requestingPermission(first, party: .existing("p-1")))
    #expect(machine.handle(.permission(first, granted: true)) == [.start(first, partyID: "p-1")])
    #expect(machine.phase.status?.stage == .joining)
    #expect(machine.handle(.status(first, PartyVoiceStatus(stage: .connecting))).isEmpty)
    #expect(machine.phase == .joining(first, party: .existing("p-1"), PartyVoiceStatus(stage: .connecting)))
    #expect(machine.handle(.status(first, live)).isEmpty)
    #expect(machine.phase == .live(first, party: .existing("p-1"), live))
    #expect(machine.handle(.mute(true)) == [.setMuted(first, true)])
    #expect(machine.handle(.leave) == [.stop(first)])
    #expect(machine.phase == .leaving(first, party: .existing("p-1")))
    #expect(machine.handle(.ended(first, nil)).isEmpty)
    #expect(machine.phase == .ended(nil, party: .existing("p-1")))
    #expect(machine.handle(.dismiss).isEmpty)
    #expect(machine.phase == .off)
}

@Test func voiceRefusedMicrophoneEndsWithoutStarting() {
    var machine = PartyVoiceMachine()
    _ = machine.handle(.join(first, partyID: "p-1"))
    #expect(machine.handle(.permission(first, granted: false)).isEmpty)
    #expect(machine.phase == .ended(.microphoneDenied, party: .existing("p-1")))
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
    var machine = PartyVoiceMachine(phase: .live(first, party: .existing("p-1"), live))
    #expect(machine.handle(.mute(false)) == [.setMuted(first, false)])
    #expect(machine.handle(.ended(first, .connectionLost)).isEmpty)
    #expect(machine.phase == .ended(.connectionLost, party: .existing("p-1")))
    #expect(machine.handle(.mute(true)).isEmpty)
    #expect(machine.handle(.leave).isEmpty)
}

@Test func startingAPartyAsksForTheMicrophoneThenStartsItAndLearnsItsID() {
    var machine = PartyVoiceMachine()
    #expect(machine.handle(.startParty(first)) == [.requestPermission(first)])
    #expect(machine.phase == .requestingPermission(first, party: .new))
    #expect(machine.phase.partyID == nil)
    #expect(machine.handle(.join(second, partyID: "p-2")).isEmpty)
    #expect(machine.handle(.permission(first, granted: true)) == [.startParty(first)])
    #expect(machine.phase.partyID == nil)
    let created = PartyVoiceStatus(stage: .connecting, partyID: "p-new")
    #expect(machine.handle(.status(first, created)).isEmpty)
    #expect(machine.phase == .joining(first, party: .new, created))
    #expect(machine.phase.partyID == "p-new")
    let inParty = PartyVoiceStatus(stage: .live, members: live.members, partyID: "p-new")
    #expect(machine.handle(.status(first, inParty)).isEmpty)
    #expect(machine.phase == .live(first, party: .new, inParty))
    #expect(machine.handle(.startParty(second)).isEmpty)
    #expect(machine.handle(.leave) == [.stop(first)])
    #expect(machine.phase == .leaving(first, party: .new))
    #expect(machine.handle(.ended(first, nil)).isEmpty)
    #expect(machine.phase == .ended(nil, party: .new))
    #expect(machine.phase.lastParty == .new)
    #expect(machine.startedParty == "p-new")
    #expect(machine.handle(.rejoin(second)) == [.requestPermission(second)])
    #expect(machine.phase == .requestingPermission(second, party: .rejoin("p-new")))
    #expect(machine.handle(.permission(second, granted: true)) == [.start(second, partyID: "p-new")])
    #expect(machine.phase.partyID == "p-new")
}

@Test func rejoinIsOfferedOnlyAfterAPartyReportedItsID() {
    var machine = PartyVoiceMachine()
    #expect(machine.handle(.rejoin(first)).isEmpty)
    #expect(machine.phase == .off)
    _ = machine.handle(.startParty(first))
    _ = machine.handle(.permission(first, granted: true))
    #expect(machine.handle(.status(first, PartyVoiceStatus(stage: .joining))).isEmpty)
    #expect(machine.startedParty == nil)
    #expect(machine.handle(.ended(first, .timeout)).isEmpty)
    #expect(machine.handle(.rejoin(second)).isEmpty)
}

@Test func aRefusedRejoinForgetsTheStartedPartyButOtherFailuresKeepIt() {
    var machine = PartyVoiceMachine(startedParty: "p-new")
    _ = machine.handle(.rejoin(first))
    _ = machine.handle(.permission(first, granted: true))
    #expect(machine.handle(.ended(first, .connectionLost)).isEmpty)
    #expect(machine.startedParty == "p-new")
    _ = machine.handle(.rejoin(second))
    _ = machine.handle(.permission(second, granted: true))
    #expect(machine.handle(.ended(second, .joinRefused)).isEmpty)
    #expect(machine.phase == .ended(.joinRefused, party: .rejoin("p-new")))
    #expect(machine.startedParty == nil)
    #expect(machine.handle(.rejoin(UUID())).isEmpty)
}

@Test func anInvitedPartyIsNeverRememberedAsStarted() {
    var machine = PartyVoiceMachine()
    _ = machine.handle(.join(first, partyID: "p-1"))
    _ = machine.handle(.permission(first, granted: true))
    _ = machine.handle(.status(first, PartyVoiceStatus(stage: .live, partyID: "p-1")))
    #expect(machine.startedParty == nil)
    #expect(PartyVoiceParty.existing("p-1").isOwn == false)
    #expect(PartyVoiceParty.rejoin("p-1").isOwn)
}

@Test func aRefusedNewPartyEndsWithItsProblem() {
    var machine = PartyVoiceMachine()
    _ = machine.handle(.startParty(first))
    _ = machine.handle(.permission(first, granted: true))
    #expect(machine.handle(.ended(first, .startRefused)).isEmpty)
    #expect(machine.phase == .ended(.startRefused, party: .new))
    #expect(machine.startedParty == nil)
    #expect(machine.handle(.startParty(second)) == [.requestPermission(second)])
}

@Test func voiceMutesAnotherMemberOnlyWhileLiveAndAQuickSecondPressFlipsBack() {
    let host = PartyVoiceMember(
        id: "42",
        onlineID: "host",
        isYou: false,
        heard: true,
        talking: false,
        muted: false
    )
    let withHost = PartyVoiceStatus(stage: .live, members: live.members + [host])
    var machine = PartyVoiceMachine(phase: .live(first, party: .existing("p-1"), withHost))
    #expect(machine.handle(.toggleMemberMute("42")) == [.setMemberMuted(first, member: "42", true)])
    #expect(machine.handle(.toggleMemberMute("42")) == [.setMemberMuted(first, member: "42", false)])
    #expect(machine.handle(.toggleMemberMute("42")) == [.setMemberMuted(first, member: "42", true)])
    let mutedHost = PartyVoiceMember(
        id: "42", onlineID: "host", isYou: false, heard: true, talking: false, muted: false, mutedByYou: true
    )
    let reported = PartyVoiceStatus(stage: .live, members: live.members + [mutedHost])
    #expect(machine.handle(.status(first, reported)).isEmpty)
    #expect(machine.handle(.toggleMemberMute("42")) == [.setMemberMuted(first, member: "42", false)])
    #expect(machine.handle(.toggleMemberMute("1")).isEmpty)
    #expect(machine.handle(.toggleMemberMute("7")).isEmpty)

    var joining = PartyVoiceMachine(phase: .joining(first, party: .existing("p-1"), withHost))
    #expect(joining.handle(.toggleMemberMute("42")).isEmpty)
    var off = PartyVoiceMachine()
    #expect(off.handle(.toggleMemberMute("42")).isEmpty)
}

@Test func voiceMicrophoneTogglesFromTheLastAskOrTheReport() {
    var machine = PartyVoiceMachine(phase: .live(first, party: .existing("p-1"), live))
    #expect(machine.handle(.toggleMute) == [.setMuted(first, true)])
    #expect(machine.handle(.toggleMute) == [.setMuted(first, false)])
    #expect(machine.handle(.toggleMute) == [.setMuted(first, true)])
    let muted = PartyVoiceStatus(stage: .live, members: live.members, microphoneMuted: true)
    #expect(machine.handle(.status(first, muted)).isEmpty)
    #expect(machine.handle(.toggleMute) == [.setMuted(first, false)])
    var off = PartyVoiceMachine()
    #expect(off.handle(.toggleMute).isEmpty)
}

@Test func voiceMembersCarryWhoMutedWhom() {
    let member = PartyVoiceMember(
        id: "42", onlineID: "host", isYou: false, heard: true, talking: false, muted: false,
        mutedByYou: true, mutedYou: true
    )
    #expect(member.mutedByYou)
    #expect(member.mutedYou)
    let plain = PartyVoiceMember(
        id: "42",
        onlineID: "host",
        isYou: false,
        heard: true,
        talking: false,
        muted: false
    )
    #expect(!plain.mutedByYou)
    #expect(!plain.mutedYou)
}

private let mutedLive = PartyVoiceStatus(stage: .live, members: live.members, microphoneMuted: true)

@Test func gameMutesThePartyAndPartyRestoresTheUsersOwnMute() {
    var machine = PartyVoiceMachine(phase: .live(first, party: .existing("p-1"), live))
    #expect(machine.voiceChannel == .party)
    #expect(machine.streamChannel == .party)
    #expect(machine.handle(.choose(.game)) == [.setMuted(first, true)])
    #expect(machine.channel == .game(partyMuted: false))
    #expect(machine.streamChannel == .game)
    #expect(machine.handle(.choose(.game)).isEmpty)
    #expect(machine.handle(.status(first, mutedLive)).isEmpty)
    #expect(!machine.ownMicrophoneMuted)
    #expect(machine.handle(.choose(.party)) == [.setMuted(first, false)])
    #expect(machine.channel == .party)
}

@Test func muteInGameChangesOnlyTheMuteKeptForParty() {
    var machine = PartyVoiceMachine(phase: .live(first, party: .existing("p-1"), mutedLive))
    #expect(machine.handle(.choose(.game)).isEmpty)
    #expect(machine.channel == .game(partyMuted: true))
    #expect(machine.handle(.toggleMute).isEmpty)
    #expect(machine.channel == .game(partyMuted: false))
    #expect(!machine.ownMicrophoneMuted)
    #expect(machine.handle(.mute(true)).isEmpty)
    #expect(machine.ownMicrophoneMuted)
    #expect(machine.handle(.choose(.party)).isEmpty)
    #expect(machine.handle(.toggleMute) == [.setMuted(first, false)])
}

@Test func gameKeepsThePartyMutedWhenAReportSaysOtherwise() {
    var machine = PartyVoiceMachine(phase: .live(first, party: .existing("p-1"), live))
    _ = machine.handle(.choose(.game))
    #expect(machine.handle(.status(first, live)).isEmpty)
    #expect(machine.handle(.status(first, mutedLive)).isEmpty)
    #expect(machine.handle(.status(first, live)) == [.setMuted(first, true)])
}

@Test func theChannelIsOnlyOfferedWhileAVisitHoldsTheMicrophoneAndEachVisitStartsOnParty() {
    var machine = PartyVoiceMachine()
    #expect(machine.handle(.choose(.game)).isEmpty)
    _ = machine.handle(.join(first, partyID: "p-1"))
    #expect(machine.streamChannel == nil)
    #expect(machine.handle(.choose(.game)).isEmpty)
    _ = machine.handle(.permission(first, granted: true))
    #expect(machine.streamChannel == .party)
    #expect(machine.handle(.choose(.game)) == [.setMuted(first, true)])
    _ = machine.handle(.leave)
    #expect(machine.streamChannel == nil)
    _ = machine.handle(.ended(first, nil))
    #expect(machine.channel == .party)
    _ = machine.handle(.join(second, partyID: "p-2"))
    #expect(machine.channel == .party)
}
