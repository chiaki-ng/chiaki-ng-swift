import ChiakiClients
import ChiakiModels
import ComposableArchitecture
import Foundation
import Testing
@testable import ChiakiFeatures

private let profile = ProfileID(uuid: UUID(200))
private let other = ProfileID(uuid: UUID(201))

private final class VoiceScript: Sendable {
    let events: AsyncStream<PartyVoiceEvent>
    let continuation: AsyncStream<PartyVoiceEvent>.Continuation
    let createdEvents: AsyncStream<PartyVoiceEvent>
    let createdContinuation: AsyncStream<PartyVoiceEvent>.Continuation
    let started = LockIsolated<[String]>([])
    let created = LockIsolated(0)
    let invited = LockIsolated<[InvitationTarget]>([])
    let left = LockIsolated<[UUID]>([])
    let muted = LockIsolated<[Bool]>([])
    let mutedMembers = LockIsolated<[String: Bool]>([:])

    init() {
        (events, continuation) = AsyncStream.makeStream()
        (createdEvents, createdContinuation) = AsyncStream.makeStream()
    }
}

@MainActor private func voiceStore(
    _ script: VoiceScript,
    available: Bool = true,
    microphone: Bool = true
) -> TestStoreOf<PSNAlertsFeature> {
    let store = TestStore(initialState: PSNAlertsFeature.State()) {
        PSNAlertsFeature()
    } withDependencies: {
        $0.uuid = .incrementing
        $0.date.now = Date(timeIntervalSince1970: 2_000_000)
        $0.continuousClock = ImmediateClock()
        $0.settings = .inMemory()
        $0.platform.notificationPermission = {
            .allowed
        }
        $0.streamSession = StreamSessionClient(
            invitations: { _ throws(CloudInvitationFailure) in
                []
            },
            joinParty: { _, _, _ throws(CloudInvitationFailure) in
            },
            dismissNotifications: { _, _ throws(CloudInvitationFailure) in
            },
            psnAlerts: { _ in
                AsyncStream { _ in
                }
            },
            friends: { _ throws(CloudInvitationFailure) in
                [PSNFriend(id: "222", onlineID: "Friend", online: true)]
            },
            inviteFriends: { _, target, _ throws(CloudInvitationFailure) in
                script.invited.withValue {
                    $0.append(target)
                }
            }
        )
        $0.partyVoice = PartyVoiceClient(
            available: {
                available
            },
            requestMicrophone: {
                microphone
            },
            start: { _, _, party in
                script.started.withValue {
                    $0.append(party)
                }
                return script.events
            },
            startParty: { _, _ in
                script.created.withValue {
                    $0 += 1
                }
                return script.createdEvents
            },
            leave: { visit in
                script.left.withValue {
                    $0.append(visit)
                }
            },
            setMuted: { _, muted in
                script.muted.withValue {
                    $0.append(muted)
                }
            },
            setMemberMuted: { _, member, muted in
                script.mutedMembers.withValue {
                    $0[member] = muted
                }
            }
        )
    }
    store.exhaustivity = .off
    return store
}

private let liveStatus = PartyVoiceStatus(stage: .live, members: [
    PartyVoiceMember(id: "200", onlineID: "me", isYou: true, heard: true, talking: false, muted: false),
    PartyVoiceMember(id: "42", onlineID: "host", isYou: false, heard: true, talking: true, muted: false)
])

@MainActor @Test func joiningVoiceAsksForTheMicrophoneThenRunsTheVisit() async {
    let script = VoiceScript()
    let store = voiceStore(script)
    await store.send(.watch(profile))
    await store.send(.opened)
    #expect(store.state.voiceAvailable)
    await store.send(.joinVoice("p-1"))
    await store.receive(\.voicePermission)
    #expect(store.state.voice.phase.partyID == "p-1")
    script.continuation.yield(.status(liveStatus))
    await store.receive(\.voiceEvent)
    #expect(store.state.voice.phase == .live(
        store.state.voice.phase.visit!,
        party: .existing("p-1"),
        liveStatus
    ))
    #expect(script.started.value == ["p-1"])
    await store.send(.muteVoice(true))
    #expect(script.muted.value == [true])
    await store.send(.leaveVoice)
    #expect(script.left.value.count == 1)
    script.continuation.yield(.ended(nil))
    script.continuation.finish()
    await store.receive(\.voiceEvent)
    #expect(store.state.voice.phase == .ended(nil, party: .existing("p-1")))
    await store.send(.dismissVoice)
    #expect(store.state.voice.phase == .off)
    await store.send(.watch(nil))
}

@MainActor @Test func aRefusedMicrophoneNeverStartsTheVisit() async {
    let script = VoiceScript()
    let store = voiceStore(script, microphone: false)
    await store.send(.watch(profile))
    await store.send(.opened)
    await store.send(.joinVoice("p-1"))
    await store.receive(\.voicePermission)
    #expect(store.state.voice.phase == .ended(.microphoneDenied, party: .existing("p-1")))
    #expect(script.started.value.isEmpty)
    #expect(String(localized: PSNAlertsPanel.problemNote(.microphoneDenied)).contains("microphone"))
    await store.send(.watch(nil))
}

@MainActor @Test func voiceIsNotOfferedWhenUnavailable() async {
    let script = VoiceScript()
    let store = voiceStore(script, available: false)
    await store.send(.watch(profile))
    await store.send(.opened)
    await store.send(.joinVoice("p-1"))
    #expect(store.state.voice.phase == .off)
    await store.send(.watch(nil))
}

@MainActor @Test func switchingAccountsEndsTheVoiceChat() async {
    let script = VoiceScript()
    let store = voiceStore(script)
    await store.send(.watch(profile))
    await store.send(.opened)
    await store.send(.joinVoice("p-1"))
    await store.receive(\.voicePermission)
    await store.send(.watch(other))
    #expect(store.state.voice.phase == .off)
    #expect(store.state.voiceProfile == nil)
    await store.send(.watch(nil))
}

@MainActor @Test func theVoiceNotesNameEveryStage() {
    let visit = UUID()
    #expect(PSNAlertsPanel
        .voiceNote(.requestingPermission(visit, party: .existing("p"))) == "Waiting for microphone access")
    #expect(PSNAlertsPanel.voiceNote(.joining(
        visit,
        party: .existing("p"),
        PartyVoiceStatus(stage: .connecting)
    ))
    .hasPrefix("Connecting"))
    #expect(PSNAlertsPanel.voiceNote(.joining(visit, party: .new, PartyVoiceStatus(stage: .joining)))
        == "Starting a party")
    #expect(PSNAlertsPanel.voiceNote(.joining(
        visit,
        party: .existing("p"),
        PartyVoiceStatus(stage: .joining)
    ))
        == "Joining the party")
    #expect(PSNAlertsPanel.voiceNote(.live(visit, party: .existing("p"), liveStatus))
        .hasPrefix("In voice chat"))
    #expect(String(localized: PSNAlertsPanel.problemNote(.startRefused)).contains("didn't start the party"))
    #expect(PSNAlertsPanel.voiceNote(.joining(visit, party: .rejoin("p"), PartyVoiceStatus(stage: .joining)))
        == "Rejoining your party")
    #expect(String(localized: PSNAlertsPanel.problemNote(.microphoneDenied)).hasSuffix("to use voice chat."))
    #expect(String(localized: PSNAlertsPanel.problemNote(.removed)).contains("took you out of the party"))
    #expect(PSNAlertsPanel.memberState(liveStatus.members[1]) == "Talking")
    #expect(PSNAlertsPanel.memberState(liveStatus.members[0]) == "Connected")
}

private let startedStatus = PartyVoiceStatus(stage: .live, members: liveStatus.members, partyID: "p-new")

@MainActor @Test func startingAPartyRunsANewVisitAndInvitesFriendsToIt() async {
    let script = VoiceScript()
    let store = voiceStore(script)
    await store.send(.watch(profile))
    await store.send(.opened)
    await store.send(.startParty)
    await store.receive(\.voicePermission)
    #expect(script.created.value == 1)
    #expect(script.started.value.isEmpty)
    #expect(store.state.voice.phase.party == .new)
    await store.send(.inviteToVoice)
    #expect(store.state.destination == nil)
    script.createdContinuation.yield(.status(startedStatus))
    await store.receive(\.voiceEvent)
    #expect(store.state.voice.phase.partyID == "p-new")
    #expect(store.state.voice.startedParty == "p-new")
    await store.send(.startParty)
    #expect(script.created.value == 1)
    await store.send(.inviteToVoice)
    guard case .inviteFriends(let picker) = store.state.destination else {
        Issue.record("the friend picker did not open")
        return
    }
    #expect(picker.target == .party("p-new"))
    await store.receive(\.destination.presented.inviteFriends.friendsListed)
    await store.send(.destination(.presented(.inviteFriends(.toggled("222")))))
    await store.send(.destination(.presented(.inviteFriends(.send))))
    await store.receive(\.destination.presented.inviteFriends.sent)
    #expect(script.invited.value == [.party("p-new")])
    await store.send(.leaveVoice)
    #expect(store.state.destination == nil)
    script.createdContinuation.yield(.ended(nil))
    script.createdContinuation.finish()
    await store.receive(\.voiceEvent)
    #expect(store.state.voice.phase == .ended(nil, party: .new))
    #expect(store.state.voice.startedParty == "p-new")
    await store.send(.watch(nil))
    #expect(store.state.voice.startedParty == nil)
}

@MainActor @Test func rejoiningTheStartedPartyJoinsTheSameSessionWithoutStartingANewOne() async {
    let script = VoiceScript()
    let store = voiceStore(script)
    await store.send(.watch(profile))
    await store.send(.opened)
    await store.send(.rejoinParty)
    #expect(store.state.voice.phase == .off)
    await store.send(.startParty)
    await store.receive(\.voicePermission)
    script.createdContinuation.yield(.status(startedStatus))
    await store.receive(\.voiceEvent)
    script.createdContinuation.yield(.ended(.connectionLost))
    script.createdContinuation.finish()
    await store.receive(\.voiceEvent)
    #expect(store.state.voice.phase == .ended(.connectionLost, party: .new))
    await store.send(.rejoinParty)
    await store.receive(\.voicePermission)
    #expect(script.started.value == ["p-new"])
    #expect(script.created.value == 1)
    #expect(store.state.voice.phase.party == .rejoin("p-new"))
    script.continuation.yield(.ended(.joinRefused))
    script.continuation.finish()
    await store.receive(\.voiceEvent)
    #expect(store.state.voice.phase == .ended(.joinRefused, party: .rejoin("p-new")))
    #expect(store.state.voice.startedParty == nil)
    await store.send(.rejoinParty)
    #expect(store.state.voice.phase == .ended(.joinRefused, party: .rejoin("p-new")))
    await store.send(.watch(nil))
}

@MainActor @Test func aStaleHomeJoinAnswerIsIgnored() async {
    let console = HardwareID(hex: "0123456789ab")!
    var state = PSNAlertsFeature.State()
    state.homeJoin = HomeJoinMachine(phase: .sending(.party("p-1", on: console), operation: UUID(5)))
    let store = TestStore(initialState: state) {
        PSNAlertsFeature()
    } withDependencies: {
        $0.uuid = .incrementing
        $0.settings = .inMemory()
    }
    store.exhaustivity = .off
    await store.send(.homeJoinFinished(UUID(9), nil))
    #expect(store.state.homeJoin.phase == .sending(.party("p-1", on: console), operation: UUID(5)))
    await store.send(.homeJoinFinished(UUID(5), nil))
    #expect(store.state.homeJoin.phase == .joined(.party("p-1", on: console)))
}

@MainActor @Test func voiceFocusReturnsToTheButtonThatStartedAnOwnPartyOrToRejoin() {
    let visit = UUID()
    let starting = PartyVoiceMachine.Phase.requestingPermission(visit, party: .new)
    let joining = PartyVoiceMachine.Phase.joining(visit, party: .new, PartyVoiceStatus(stage: .joining))
    #expect(PSNAlertsPanel.voiceFocus(
        from: starting, to: joining, focused: .startParty, handoff: .voiceMute, rejoinOffered: false
    ) == .voiceMute)
    #expect(PSNAlertsPanel.voiceFocus(
        from: starting, to: .ended(.microphoneDenied, party: .new), focused: .startParty, handoff: .voiceMute,
        rejoinOffered: false
    ) == .startParty)
    #expect(PSNAlertsPanel.voiceFocus(
        from: joining, to: .ended(.startRefused, party: .new), focused: .voiceMute, handoff: nil,
        rejoinOffered: false
    ) == .startParty)
    #expect(PSNAlertsPanel.voiceFocus(
        from: .leaving(visit, party: .new), to: .ended(nil, party: .new), focused: .refresh, handoff: nil,
        rejoinOffered: true
    ) == .rejoinParty)
    #expect(PSNAlertsPanel.voiceFocus(
        from: .leaving(visit, party: .new), to: .ended(nil, party: .new), focused: .refresh, handoff: nil,
        rejoinOffered: false
    ) == .refresh)
    #expect(PSNAlertsPanel.voiceFocus(
        from: .requestingPermission(visit, party: .rejoin("p")), to: .ended(
            .microphoneDenied,
            party: .rejoin("p")
        ),
        focused: .rejoinParty, handoff: .voiceMute, rejoinOffered: true
    ) == .rejoinParty)
    #expect(PSNAlertsPanel.voiceFocus(
        from: .requestingPermission(visit, party: .existing("p")),
        to: .ended(.microphoneDenied, party: .existing("p")), focused: .joinVoice("party:p"),
        handoff: .voiceMute,
        rejoinOffered: false
    ) == nil)
    #expect(PSNAlertsPanel.voiceFocus(
        from: .requestingPermission(visit, party: .existing("p")),
        to: .ended(.microphoneDenied, party: .existing("p")), focused: nil,
        handoff: .voiceMute,
        rejoinOffered: false,
        joinStop: .joinVoice("party:p")
    ) == .joinVoice("party:p"))
}

@MainActor @Test func mutingAMemberAsksTheVisitToMuteThemForThePersonOnly() async {
    let script = VoiceScript()
    let store = voiceStore(script)
    await store.send(.watch(profile))
    await store.send(.opened)
    await store.send(.joinVoice("p-1"))
    await store.receive(\.voicePermission)
    await store.send(.toggleVoiceMember("42"))
    #expect(script.mutedMembers.value.isEmpty)
    script.continuation.yield(.status(liveStatus))
    await store.receive(\.voiceEvent)
    await store.send(.toggleVoiceMember("42"))
    #expect(script.mutedMembers.value == ["42": true])
    await store.send(.toggleVoiceMember("200"))
    #expect(script.mutedMembers.value == ["42": true])
    await store.send(.toggleVoiceMember("42"))
    #expect(script.mutedMembers.value == ["42": false])
    #expect(script.muted.value.isEmpty)
    await store.send(.toggleVoiceMute)
    #expect(script.muted.value == [true])
    await store.send(.leaveVoice)
    script.continuation.yield(.ended(nil))
    script.continuation.finish()
    await store.receive(\.voiceEvent)
    await store.send(.watch(nil))
}

@MainActor @Test func membersSayWhoMutedWhomAndOnlyOthersGetAMuteStopOnceLive() {
    let muted = PartyVoiceMember(
        id: "42", onlineID: "host", isYou: false, heard: true, talking: false, muted: false,
        mutedByYou: true, mutedYou: true
    )
    #expect(PSNAlertsPanel.memberState(muted) == "Connected, Muted by you, Muted you")
    #expect(PSNAlertsPanel.memberMuteLabel(muted) == "Unmute host")
    #expect(PSNAlertsPanel.memberMuteLabel(liveStatus.members[1]) == "Mute host")
    #expect(PSNAlertsPanel.memberName(liveStatus.members[0]) == "You")
    let unnamed = PartyVoiceMember(
        id: "7",
        onlineID: "",
        isYou: false,
        heard: false,
        talking: false,
        muted: true
    )
    #expect(PSNAlertsPanel.memberName(unnamed) == "Party member")
    #expect(PSNAlertsPanel.memberState(unnamed) == "Muted")

    let visit = UUID()
    #expect(PSNAlertsPanel.controlRows(.live(visit, party: .existing("p"), liveStatus)) == [
        [.memberMute("42")], [.voiceMute, .voiceLeave, .voiceInvite], [.voiceChannel]
    ])
    #expect(PSNAlertsPanel.controlRows(.joining(visit, party: .existing("p"), liveStatus)) == [
        [.voiceMute, .voiceLeave], [.voiceChannel]
    ])
    let three: [[PSNAlertsPanel.Focus]] = [
        [.memberMute("42")], [.memberMute("43")], [.memberMute("44")], [.voiceMute, .voiceLeave, .voiceInvite]
    ]
    let control: [[PSNAlertsPanel.Focus]] = [[.voiceMute, .voiceLeave, .voiceInvite]]
    #expect(PSNAlertsPanel.memberFocus(
        focused: .memberMute("43"), from: three, to: [[.memberMute("42")], [.memberMute("44")]] + control
    ) == .memberMute("44"))
    #expect(PSNAlertsPanel.memberFocus(
        focused: .memberMute("44"), from: three, to: [[.memberMute("42")], [.memberMute("43")]] + control
    ) == .memberMute("43"))
    #expect(PSNAlertsPanel.memberFocus(focused: .memberMute("42"), from: three, to: control) == .voiceMute)
    #expect(PSNAlertsPanel.memberFocus(
        focused: .memberMute("42"), from: three, to: [[.voiceMute, .voiceLeave]]
    ) == .voiceMute)
    #expect(PSNAlertsPanel.memberFocus(
        focused: .memberMute("42"), from: three, to: [[.memberMute("44")], [.memberMute("42")]] + control
    ) == nil)
    #expect(PSNAlertsPanel.memberFocus(focused: .voiceMute, from: three, to: control) == nil)
    #expect(PSNAlertsPanel.memberFocus(
        focused: .voiceInvite, from: three, to: [[.voiceMute, .voiceLeave]]
    ) == .voiceMute)
    #expect(PSNAlertsPanel.memberFocus(focused: .voiceInvite, from: three, to: control) == nil)
    #expect(PSNAlertsPanel.memberFocus(focused: .voiceLeave, from: three, to: []) == nil)
    #expect(PSNAlertsPanel.memberFocus(focused: .memberMute("42"), from: three, to: []) == nil)
    #expect(PSNAlertsPanel.voiceFocus(
        from: .live(visit, party: .existing("p"), liveStatus),
        to: .ended(nil, party: .existing("p")),
        focused: .memberMute("42"),
        handoff: nil,
        rejoinOffered: false
    ) == .refresh)
}

@MainActor @Test func gameChatMutesTheVoiceChatAndPartyChatBringsTheOwnMuteBack() async {
    let script = VoiceScript()
    let store = voiceStore(script)
    await store.send(.watch(profile))
    await store.send(.opened)
    await store.send(.joinVoice("p-1"))
    await store.receive(\.voicePermission)
    script.continuation.yield(.status(liveStatus))
    await store.receive(\.voiceEvent)
    #expect(store.state.voice.streamChannel == .party)
    await store.send(.chooseVoiceChannel(.game))
    #expect(store.state.voice.streamChannel == .game)
    #expect(script.muted.value == [true])
    await store.send(.toggleVoiceMute)
    #expect(script.muted.value == [true])
    #expect(store.state.voice.ownMicrophoneMuted)
    await store.send(.toggleVoiceMute)
    await store.send(.chooseVoiceChannel(.party))
    #expect(script.muted.value == [true, false])
    await store.send(.chooseVoiceChannel(.game))
    await store.send(.leaveVoice)
    #expect(store.state.voice.streamChannel == nil)
    script.continuation.yield(.ended(nil))
    script.continuation.finish()
    await store.receive(\.voiceEvent)
    #expect(store.state.voice.voiceChannel == .party)
    await store.send(.watch(nil))
}

@Test func theChannelNotesSayWhereTheMicrophoneGoes() {
    #expect(String(localized: PSNAlertsPanel.channelNote(.party)).contains("stream's microphone stays off"))
    #expect(String(localized: PSNAlertsPanel.channelNote(.game)).contains("you still hear it"))
    #expect(String(localized: PSNAlertsPanel.channelNote(.game)).contains("only during a stream"))
    #expect(PSNAlertsPanel.otherChannel(.party) == .game)
    #expect(PSNAlertsPanel.otherChannel(.game) == .party)
    #expect(StreamMenuMicrophoneControl.heldNote(.unmuted).contains("turns on when you leave party voice"))
    #expect(StreamMenuMicrophoneControl.heldNote(.off).contains("stays off"))
}

@Test func theJoinButtonOfThePartyTheMacIsInMovesTheVoiceChat() {
    #expect(PSNAlertsPanel.joinTitle(console: "Den", among: 1, pending: false, moving: true)
        == "Move voice chat to Den")
    #expect(PSNAlertsPanel
        .joinTitle(console: "Den", among: 1, pending: false, moving: false) == "Join on Den")
    #expect(PSNAlertsPanel.joinTitle(console: "Den", among: 2, pending: false, moving: true) == "Den")
    #expect(PSNAlertsPanel.joinTitle(console: "Den", among: 1, pending: true, moving: true) == "Moving")
    #expect(PSNAlertsPanel.joinTitle(console: "Den", among: 1, pending: true, moving: false) == "Joining")
    let visit = UUID()
    let live = PartyVoiceMachine(phase: .live(visit, party: .existing("p-1"), liveStatus))
    #expect(live.handsOver(toConsoleJoining: "p-1"))
    #expect(!live.handsOver(toConsoleJoining: "p-2"))
    #expect(!PartyVoiceMachine(phase: .leaving(visit, party: .existing("p-1")))
        .handsOver(toConsoleJoining: "p-1"))
    #expect(!PartyVoiceMachine(phase: .ended(nil, party: .existing("p-1")))
        .handsOver(toConsoleJoining: "p-1"))
}
