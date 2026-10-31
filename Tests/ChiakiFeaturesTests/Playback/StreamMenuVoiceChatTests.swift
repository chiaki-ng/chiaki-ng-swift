import ChiakiModels
import Foundation
import Testing
@testable import ChiakiFeatures

private let visit = UUID(uuidString: "00000000-0000-0000-0000-0000000000F2")!
private let den = HardwareID(hex: "0123456789ab")!

private func status(_ stage: PartyVoiceStage, others: [String]) -> PartyVoiceStatus {
    PartyVoiceStatus(
        stage: stage,
        members: [PartyVoiceMember(
            id: "1",
            onlineID: "me",
            isYou: true,
            heard: true,
            talking: false,
            muted: false
        )]
            + others.map {
                PartyVoiceMember(
                    id: $0,
                    onlineID: "m\($0)",
                    isYou: false,
                    heard: true,
                    talking: false,
                    muted: false
                )
            },
        partyID: "p-1"
    )
}

private func alerts(_ phase: PartyVoiceMachine.Phase,
                    stream: HomeJoinMachine.Stream = .idle) -> PSNAlertsFeature.State {
    var state = PSNAlertsFeature.State()
    state.voice = PartyVoiceMachine(phase: phase)
    state.homeJoin = HomeJoinMachine(stream: stream)
    state.items = [
        PSNAlertsFeature.Item(
            id: "party:p-1",
            kind: .party(PSNPartyAlert(sender: "Host", sessionID: "p-1")),
            arrived: Date(timeIntervalSince1970: 0)
        )
    ]
    return state
}

@MainActor @Test func theVoiceChatPanelShowsOnlyWhileTheVoiceChatJoinsOrIsLive() {
    let party = PartyVoiceParty.existing("p-1")
    #expect(StreamVoiceChat.shown(.joining(visit, party: party, status(.connecting, others: []))))
    #expect(StreamVoiceChat.shown(.live(visit, party: party, status(.live, others: []))))
    #expect(!StreamVoiceChat.shown(.off))
    #expect(!StreamVoiceChat.shown(.requestingPermission(visit, party: party)))
    #expect(!StreamVoiceChat.shown(.leaving(visit, party: party)))
    #expect(!StreamVoiceChat.shown(.ended(.connectionLost, party: party)))
}

@MainActor @Test func aJoiningVoiceChatOffersMuteTheSwitchAndLeaveOnly() {
    let consoles = [PSNAlertsFeature.PartyConsole(hardwareID: den, name: "Den")]
    let state = alerts(.joining(visit, party: .existing("p-1"), status(.connecting, others: ["2"])))
    #expect(StreamMenuVoiceChatControls.controls(for: state, consoles: []) == [
        .voiceMute,
        .voiceChannel,
        .voiceLeave
    ])
    let streamed = alerts(
        .joining(visit, party: .existing("p-1"), status(.connecting, others: ["2"])),
        stream: .playing(den)
    )
    #expect(StreamMenuVoiceChatControls.controls(for: streamed, consoles: consoles)
        == [.voiceMute, .voiceChannel, .voiceLeave, .voiceMove])
}

@MainActor @Test func theVoiceChatPanelHoldsNoJoinStopsAndMovesOnlyToTheStreamedPS5() {
    let consoles = [
        PSNAlertsFeature.PartyConsole(hardwareID: den, name: "Den"),
        PSNAlertsFeature.PartyConsole(hardwareID: HardwareID(hex: "ba9876543210")!, name: "Attic")
    ]
    let live = PartyVoiceMachine.Phase.live(visit, party: .existing("p-1"), status(.live, others: ["2"]))
    let expected: [StreamMenuControl] = [
        .voiceMember("2"),
        .voiceMute,
        .voiceChannel,
        .voiceLeave,
        .voiceInvite
    ]
    #expect(StreamMenuVoiceChatControls.controls(for: alerts(live, stream: .playing(nil)), consoles: consoles)
        == expected)
    #expect(StreamMenuVoiceChatControls.controls(for: alerts(live, stream: .playing(den)), consoles: consoles)
        == expected + [.voiceMove])
    let notifications: [PSNAlertsPanel.Focus] = [
        .joinHome("party:p-1", den), .joinVoice("party:p-1"), .playOn("party:p-1", den), .startParty, .refresh
    ]
    #expect(notifications.compactMap(StreamMenuVoiceChatControls.control(for:)).isEmpty)
}

@MainActor @Test func focusMovesWithinTheVoiceChatPanelWhenItsFocusedControlGoes() {
    let live: [StreamMenuControl] = [
        .voiceMember("2"), .voiceMember("3"), .voiceMute, .voiceChannel, .voiceLeave, .voiceInvite
    ]
    let oneLeft: [StreamMenuControl] = [
        .voiceMember("2"),
        .voiceMute,
        .voiceChannel,
        .voiceLeave,
        .voiceInvite
    ]
    let joining: [StreamMenuControl] = [.voiceMute, .voiceChannel, .voiceLeave]
    let picker: [StreamMenuControl] = [.inviteBack, .inviteSend, .inviteFriend("9")]
    #expect(StreamMenuVoiceChatControls
        .focus(after: .voiceMember("3"), from: live, to: oneLeft) == .voiceMember("2"))
    #expect(StreamMenuVoiceChatControls.focus(after: .voiceMember("2"), from: live, to: oneLeft) == nil)
    #expect(StreamMenuVoiceChatControls.focus(after: .voiceInvite, from: live, to: joining) == .voiceMute)
    #expect(StreamMenuVoiceChatControls.focus(after: .voiceMove, from: oneLeft + [.voiceMove], to: oneLeft)
        == .voiceMute)
    #expect(StreamMenuVoiceChatControls.focus(after: .voiceInvite, from: live, to: picker) == .inviteBack)
    #expect(StreamMenuVoiceChatControls.focus(
        after: .inviteFriend("9"),
        from: picker,
        to: [.inviteBack, .inviteSend]
    )
        == .inviteBack)
    #expect(StreamMenuVoiceChatControls
        .focus(after: .inviteFriend("9"), from: picker, to: live) == .voiceInvite)
    #expect(StreamMenuVoiceChatControls.focus(after: .inviteSend, from: picker, to: joining) == .voiceMute)
    #expect(StreamMenuVoiceChatControls.focus(after: .voiceMute, from: live, to: []) == nil)
}
