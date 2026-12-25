import ChiakiClients
@testable import ChiakiFeatures
import ChiakiModels
import ComposableArchitecture
import Foundation
import Testing

private let accountID = UUID(uuidString: "00000000-0000-0000-0000-0000000000AB")!
private let profile = ProfileID(uuid: accountID)
private let denID = HardwareID(hex: "0123456789ab")!
private let den = RegistrationFlow.ConsoleTarget(
    address: "192.0.2.5",
    kind: .ps5,
    id: UUID(uuidString: "00000000-0000-0000-0000-0000000000C1")!,
    name: "Den",
    hardwareID: "0123456789ab"
)
private let attic = RegistrationFlow.ConsoleTarget(
    address: "192.0.2.6",
    kind: .ps5,
    id: UUID(uuidString: "00000000-0000-0000-0000-0000000000C2")!,
    name: "Attic",
    hardwareID: "ba9876543210"
)
private let lounge = RegistrationFlow.ConsoleTarget(
    address: "192.0.2.7",
    kind: .ps4,
    id: UUID(uuidString: "00000000-0000-0000-0000-0000000000C3")!,
    name: "Lounge",
    hardwareID: "aabbccddeeff"
)
private let session = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
private let visit = UUID(uuidString: "00000000-0000-0000-0000-0000000000F0")!
private let liveStatus = PartyVoiceStatus(stage: .live, members: [
    PartyVoiceMember(id: "1", onlineID: "me", isYou: true, heard: true, talking: false, muted: false),
    PartyVoiceMember(id: "2", onlineID: "host", isYou: false, heard: true, talking: true, muted: false)
])
private let liveVoice = PartyVoiceMachine.Phase.live(visit, party: .existing("p-1"), liveStatus)

private final class HomeJoinCalls: Sendable {
    let games = LockIsolated<[String]>([])
    let parties = LockIsolated<[String]>([])
    let cloudJoins = LockIsolated<[String]>([])
    let voiceLeft = LockIsolated<[UUID]>([])
    let voiceMuted = LockIsolated<[Bool]>([])
    let membersMuted = LockIsolated<[String]>([])
    let stream = StreamSessionCalls()

    func client(on base: StreamSessionClient) -> StreamSessionClient {
        var client = stream.client(on: base)
        client.joinOn = { [games] _, joined, _ throws(CloudInvitationFailure) in
            games.withValue {
                $0.append(joined)
            }
        }
        client.joinParty = { [parties] _, joined, _ throws(CloudInvitationFailure) in
            parties.withValue {
                $0.append(joined)
            }
        }
        client.joinOnCloud = { [cloudJoins] _, joined throws(CloudInvitationFailure) in
            cloudJoins.withValue {
                $0.append(joined)
            }
        }
        client.friends = { _ throws(CloudInvitationFailure) in
            []
        }
        return client
    }

    func voice(on base: PartyVoiceClient) -> PartyVoiceClient {
        var client = base
        client.leave = { [voiceLeft] left in
            voiceLeft.withValue {
                $0.append(left)
            }
        }
        client.setMuted = { [voiceMuted] _, muted in
            voiceMuted.withValue {
                $0.append(muted)
            }
        }
        client.setMemberMuted = { [membersMuted] _, member, _ in
            membersMuted.withValue {
                $0.append(member)
            }
        }
        return client
    }
}

private func invitation() -> CloudGameInvitation {
    CloudGameInvitation(
        id: session,
        inviter: "Friend",
        sessionName: "Lobby",
        titleIDs: ["PPSA01234_00"],
        sent: nil,
        unread: true,
        players: 1,
        maxPlayers: 4,
        joining: .joinable
    )
}

@MainActor private func homeStore(
    _ calls: HomeJoinCalls,
    also more: [RegistrationFlow.ConsoleTarget] = []
) -> TestStoreOf<RootFeature> {
    @Shared(.accounts) var accounts
    @Shared(.selectedAccount) var selected
    @Shared(.consoleCatalog) var catalog
    let registrations = [
        RegistrationFlow.Registration(profileID: accountID, console: den),
        RegistrationFlow.Registration(profileID: accountID, console: attic)
    ] + more.map {
        RegistrationFlow.Registration(profileID: accountID, console: $0)
    }
    let account = RegistrationFlow.Profile(id: accountID, name: "Player", kind: .npsso, accountID: nil)
    $accounts.withLock {
        $0 = [account]
    }
    $selected.withLock {
        $0 = accountID
    }
    $catalog.withLock {
        $0 = registrations
    }
    var state = RootFeature.State(route: .library)
    state.appData.restoreProfiles([account], selected: accountID)
    state.appData.restoreRegistrations(registrations)
    state.library.alerts.watch = .watching(profile, UUID(uuidString: "00000000-0000-0000-0000-0000000000E0")!)
    state.library.alerts.voice = PartyVoiceMachine(phase: liveVoice)
    state.library.alerts.voiceProfile = profile
    state.library.alerts.voiceAvailable = true
    state.library.alerts.panel = .open
    let store = TestStore(initialState: state) {
        RootFeature()
    } withDependencies: {
        $0.uuid = .incrementing
        $0.continuousClock = TestClock()
        $0.logger = .disabled
        $0.settings = .inMemory()
        $0.idleKakusanHosting()
        $0.accounts.selectAccount = { _ in
            true
        }
        $0.consoles.launchOptions = { _ in
            .success(ConsoleLaunchOptions())
        }
        $0.streamSession = calls.client(on: $0.streamSession)
        $0.partyVoice = calls.voice(on: $0.partyVoice)
    }
    store.exhaustivity = .off
    return store
}

@MainActor @Test func aHomeGameJoinStartsRemotePlaySendsTheJoinOnceItPlaysAndLeavesTheToastToThePS5(
) async throws {
    let calls = HomeJoinCalls()
    let store = homeStore(calls)
    await store.send(.library(.alerts(.joinGame(session, denID))))
    await store.receive(\.library.alertsPanelClosed)
    await store.receive(.library(.delegate(.requested(.startConsoleToJoin(den, .local, join: UUID(0))))))
    #expect(store.state.route == .stream)
    #expect(store.state.library.alerts.panel == .closed)
    await store.receive(.stream(.startConsole(account: accountID, console: den, route: .local)))
    await store.receive(.library(.alerts(.streamChanged(.connecting(denID)))))
    #expect(store.state.library.alerts.homeJoin.phase.isPending)
    #expect(calls.games.value.isEmpty)
    let id = try #require(store.state.stream.session.id)
    await store.send(.stream(.event(id, .firstFrame)))
    await store.receive(.library(.alerts(.streamChanged(.playing(denID)))))
    await store.receive(\.library.alerts.homeJoinFinished)
    #expect(calls.games.value == [session])
    #expect(store.state.library.alerts.homeJoin.phase == .joined(.game(session, on: denID)))
    #expect(store.state.stream.toasts.shown == nil)
    #expect(store.state.library.alerts.voice.phase == liveVoice)
    #expect(calls.voiceLeft.value.isEmpty)
    await store.send(.view(.leaveStream))
    #expect(store.state.library.alerts.voice.phase == liveVoice)
    await store.skipInFlightEffects(strict: false)
}

@MainActor @Test func aFailedHomeJoinIsToastedDuringTheStream() async throws {
    let calls = HomeJoinCalls()
    let store = homeStore(calls)
    store.dependencies.streamSession.joinParty = { _, _, _ throws(CloudInvitationFailure) in
        throw .sessionEnded
    }
    await store.send(.library(.alerts(.joinParty("p-2", denID))))
    await store.receive(.stream(.startConsole(account: accountID, console: den, route: .local)))
    let id = try #require(store.state.stream.session.id)
    await store.send(.stream(.event(id, .firstFrame)))
    await store.receive(\.library.alerts.homeJoinFinished)
    await store.receive(\.stream.toasts.received)
    #expect(store.state.stream.toasts.shown?.notice.kind == .invitationJoinFailed)
    #expect(store.state.library.alerts.voice.phase == liveVoice)
    await store.skipInFlightEffects(strict: false)
}

@MainActor @Test func aHomePartyJoinWhoseStreamFailsBeforeItPlaysIsDroppedWithoutSending() async throws {
    let calls = HomeJoinCalls()
    let store = homeStore(calls)
    await store.send(.library(.alerts(.joinParty("p-2", denID))))
    await store.receive(.stream(.startConsole(account: accountID, console: den, route: .local)))
    let id = try #require(store.state.stream.session.id)
    await store.send(.stream(.failed(id, .renderer)))
    await store.receive(.library(.alerts(.streamChanged(.idle))))
    #expect(store.state.library.alerts.homeJoin.phase == .idle)
    await store.send(.stream(.event(id, .firstFrame)))
    #expect(calls.parties.value.isEmpty)
    #expect(store.state.library.alerts.voice.phase == liveVoice)
    await store.skipInFlightEffects(strict: false)
}

@MainActor @Test func aHomeJoinWhileAnotherConsoleStreamsIsRefusedAsPlayOnIsAndSendsNothing() async throws {
    let calls = HomeJoinCalls()
    let store = homeStore(calls)
    await store.send(.view(.selectConsole(attic)))
    await store.send(.view(.play(.local)))
    await store.receive(\.stream.startConsole)
    let id = try #require(store.state.stream.session.id)
    await store.send(.stream(.event(id, .firstFrame)))
    await store
        .receive(.library(.alerts(.streamChanged(.playing(attic.hardwareID.flatMap(HardwareID.init(hex:)))))))
    await store.send(.library(.alerts(.joinGame(session, denID))))
    guard case .awaitingStream(_, let join) = store.state.library.alerts.homeJoin.phase else {
        Issue.record("The join did not wait for a stream")
        return
    }
    await store.receive(.library(.alerts(.homeJoinStreamRefused(join))))
    #expect(store.state.library.alerts.homeJoin.phase == .idle)
    #expect(store.state.stream.pairing?.console == attic)
    #expect(calls.games.value.isEmpty)
    await store.skipInFlightEffects(strict: false)
}

@MainActor @Test func aHomeJoinWhileRemotePlayToThatConsolePlaysGoesOutAtOnce() async throws {
    let calls = HomeJoinCalls()
    let store = homeStore(calls)
    await store.send(.view(.selectConsole(den)))
    await store.send(.view(.play(.local)))
    await store.receive(\.stream.startConsole)
    let id = try #require(store.state.stream.session.id)
    await store.send(.stream(.event(id, .firstFrame)))
    await store.receive(.library(.alerts(.streamChanged(.playing(denID)))))
    let started = calls.stream.started.value
    await store.send(.library(.alerts(.joinParty("p-3", denID))))
    await store.receive(\.library.alerts.homeJoinFinished)
    #expect(calls.parties.value == ["p-3"])
    #expect(calls.stream.started.value == started)
    #expect(store.state.library.alerts.voice.phase == liveVoice)
    await store.skipInFlightEffects(strict: false)
}

@MainActor @Test(.enabled(if: PS5CloudLaunchBuild.included))
func playingAGameInvitationInTheCloudJoinsItOnceItPlaysAndKeepsTheVoiceChatLive(
) async throws {
    let calls = HomeJoinCalls()
    let store = homeStore(calls)
    let games = try CloudLibrarySnapshot.decode(Data("""
    {"schemaVersion":11,"nativeMode":true,"settledLocale":"en-GB","resolvedStoreLang":"en",
    "games":[{"productId":"EP0000-PPSA01234_00-GAME000000000000","name":"New","platform":"ps5",
    "category":"owned","isOwned":true,"plusCatalog":true,"streamServiceType":"pscloud",
    "streamIdentifier":"new"}]}
    """.utf8))
    let request = try CloudLaunchRequest(accountID: accountID, game: games.games[0], joining: invitation())
    await store.send(.library(.cloudLibrary(.delegate(.play(request)))))
    #expect(store.state.route == .stream)
    await store.receive(\.stream.start)
    #expect(store.state.stream.invitations?.pendingJoin == invitation())
    let id = try #require(store.state.stream.session.id)
    await store.send(.stream(.event(id, .firstFrame)))
    await store.receive(.library(.alerts(.streamChanged(.playing(nil)))))
    await store.receive(\.stream.invitations.joinFinished)
    #expect(calls.cloudJoins.value == [session])
    #expect(store.state.library.alerts.voice.phase == liveVoice)
    #expect(calls.voiceLeft.value.isEmpty)
    await store.skipInFlightEffects(strict: false)
}

@MainActor private func voiceChatControls(_ store: TestStoreOf<RootFeature>) -> [StreamMenuControl] {
    StreamMenuVoiceChatControls.controls(
        for: store.state.library.alerts,
        consoles: store.state.library.partyConsoles
    )
}

@MainActor private func playOnDen(_ store: TestStoreOf<RootFeature>) async throws {
    await store.send(.view(.selectConsole(den)))
    await store.send(.view(.play(.local)))
    await store.receive(\.stream.startConsole)
    let id = try #require(store.state.stream.session.id)
    await store.send(.stream(.event(id, .firstFrame)))
    await store.receive(.library(.alerts(.streamChanged(.playing(denID)))))
}

@MainActor @Test func theStreamMenusVoiceChatControlsReachPartyVoiceAndNotificationsShowTheSameState() async {
    let calls = HomeJoinCalls()
    let store = homeStore(calls)
    #expect(voiceChatControls(store) == [
        .voiceMember("2"),
        .voiceMute,
        .voiceChannel,
        .voiceLeave,
        .voiceInvite
    ])
    #expect(Set(PSNAlertsPanel.controlRows(store.state.library.alerts.voice.phase).joined()
            .compactMap(StreamMenuVoiceChatControls.control(for:))) == Set(voiceChatControls(store)))
    await store.send(.library(.alerts(.toggleVoiceMute)))
    #expect(calls.voiceMuted.value == [true])
    await store.send(.library(.alerts(.toggleVoiceMember("2"))))
    #expect(calls.membersMuted.value == ["2"])
    await store.send(.library(.alerts(.chooseVoiceChannel(.game))))
    await store.receive(.stream(.microphone(.voiceChannelChanged(.game))))
    #expect(store.state.library.alerts.voice.voiceChannel == .game)
    #expect(store.state.stream.microphone.voiceChannel == .game)
    await store.send(.library(.alerts(.chooseVoiceChannel(.party))))
    await store.receive(.stream(.microphone(.voiceChannelChanged(.party))))
    #expect(store.state.stream.microphone.voiceChannel == .party)
    await store.send(.library(.alerts(.inviteToVoice)))
    #expect(store.state.library.alerts.destination?.inviteFriends?.target == .party("p-1"))
    #expect(voiceChatControls(store).prefix(2) == [.inviteBack, .inviteSend])
    await store.send(.library(.alerts(.destination(.dismiss))))
    #expect(store.state.library.alerts.destination == nil)
    await store.send(.library(.alerts(.leaveVoice)))
    await store.receive(.stream(.microphone(.voiceChannelChanged(nil))))
    #expect(calls.voiceLeft.value == [visit])
    #expect(store.state.stream.microphone.voiceChannel == nil)
    #expect(!StreamVoiceChat.shown(store.state.library.alerts.voice.phase))
    #expect(voiceChatControls(store).isEmpty)
    await store.skipInFlightEffects(strict: false)
}

@MainActor @Test func theStreamMenuMovesTheVoiceChatToTheStreamedPS5WithoutStartingAStream() async throws {
    let calls = HomeJoinCalls()
    let store = homeStore(calls)
    #expect(!voiceChatControls(store).contains(.voiceMove))
    try await playOnDen(store)
    #expect(voiceChatControls(store).last == .voiceMove)
    #expect(PSNAlertsFeature.voiceMoveConsole(
        store.state.library.alerts,
        among: store.state.library.partyConsoles
    )?.hardwareID == denID)
    let started = calls.stream.started.value
    await store.send(.library(.alerts(.moveVoice(denID))))
    await store.receive(\.library.alerts.homeJoinFinished)
    #expect(calls.parties.value == ["p-1"])
    #expect(calls.stream.started.value == started)
    #expect(calls.voiceLeft.value == [visit])
    #expect(voiceChatControls(store).isEmpty)
    #expect(store.state.route == .stream)
    await store.skipInFlightEffects(strict: false)
}

@MainActor @Test func aFailedMoveFromTheStreamMenuKeepsTheVoiceChat() async throws {
    let calls = HomeJoinCalls()
    let store = homeStore(calls)
    store.dependencies.streamSession.joinParty = { _, _, _ throws(CloudInvitationFailure) in
        throw .rejected
    }
    try await playOnDen(store)
    await store.send(.library(.alerts(.moveVoice(denID))))
    await store.receive(\.library.alerts.homeJoinFinished)
    #expect(store.state.library.alerts.voice.phase == liveVoice)
    #expect(calls.voiceLeft.value.isEmpty)
    #expect(voiceChatControls(store).last == .voiceMove)
    await store.skipInFlightEffects(strict: false)
}

@MainActor @Test func aPS4StreamOffersNoMoveAndAMoveToItOrAnotherConsoleSendsNothing() async throws {
    let calls = HomeJoinCalls()
    let store = homeStore(calls, also: [lounge])
    await store.send(.view(.selectConsole(lounge)))
    await store.send(.view(.play(.local)))
    await store.receive(\.stream.startConsole)
    let id = try #require(store.state.stream.session.id)
    await store.send(.stream(.event(id, .firstFrame)))
    await store.receive(.library(.alerts(.streamChanged(.playing(nil)))))
    #expect(!voiceChatControls(store).contains(.voiceMove))
    #expect(!voiceChatControls(store).isEmpty)
    let started = calls.stream.started.value
    let loungeID = try #require(lounge.hardwareID.flatMap(HardwareID.init(hex:)))
    for console in [loungeID, denID] {
        await store.send(.library(.alerts(.moveVoice(console))))
        #expect(store.state.library.alerts.homeJoin.phase == .idle)
    }
    #expect(calls.parties.value.isEmpty)
    #expect(calls.stream.started.value == started)
    #expect(store.state.library.alerts.voice.phase == liveVoice)
    await store.skipInFlightEffects(strict: false)
}

@MainActor @Test func remotePlayToAnotherPS5OffersTheMoveOnlyToThatPS5() async throws {
    let calls = HomeJoinCalls()
    let store = homeStore(calls)
    await store.send(.view(.selectConsole(attic)))
    await store.send(.view(.play(.local)))
    await store.receive(\.stream.startConsole)
    let id = try #require(store.state.stream.session.id)
    await store.send(.stream(.event(id, .firstFrame)))
    let atticID = try #require(attic.hardwareID.flatMap(HardwareID.init(hex:)))
    await store.receive(.library(.alerts(.streamChanged(.playing(atticID)))))
    #expect(PSNAlertsFeature.voiceMoveConsole(
        store.state.library.alerts,
        among: store.state.library.partyConsoles
    )?.hardwareID == atticID)
    let started = calls.stream.started.value
    await store.send(.library(.alerts(.moveVoice(denID))))
    #expect(store.state.library.alerts.homeJoin.phase == .idle)
    #expect(calls.parties.value.isEmpty)
    #expect(calls.stream.started.value == started)
    #expect(store.state.library.alerts.voice.phase == liveVoice)
    await store.skipInFlightEffects(strict: false)
}

@Test func theVoiceMoveIsOfferedOnlyForThePS5RemotePlayPlays() {
    let consoles = [PSNAlertsFeature.PartyConsole(hardwareID: denID, name: "Den")]
    var state = PSNAlertsFeature.State()
    state.voice = PartyVoiceMachine(phase: liveVoice)
    state.homeJoin = HomeJoinMachine(stream: .playing(denID))
    #expect(PSNAlertsFeature.voiceMoveConsole(state, among: consoles)?.name == "Den")
    for stream in [HomeJoinMachine.Stream.playing(nil), .connecting(denID), .idle, .closing] {
        state.homeJoin = HomeJoinMachine(stream: stream)
        #expect(PSNAlertsFeature.voiceMoveConsole(state, among: consoles) == nil)
    }
    state.homeJoin = HomeJoinMachine(stream: .playing(denID))
    #expect(PSNAlertsFeature.voiceMoveConsole(state, among: []) == nil)
    state.voice = PartyVoiceMachine(phase: .ended(nil, party: .existing("p-1")))
    #expect(PSNAlertsFeature.voiceMoveConsole(state, among: consoles) == nil)
    #expect(StreamMenuVoiceChatControls.controls(for: state, consoles: consoles).isEmpty)
}

@MainActor @Test(.enabled(if: PS5CloudLaunchBuild.included))
func aCloudStreamShowsTheVoiceChatWithoutAMoveAndAMoveSendsNothing() async throws {
    let calls = HomeJoinCalls()
    let store = homeStore(calls)
    let games = try CloudLibrarySnapshot.decode(Data("""
    {"schemaVersion":11,"nativeMode":true,"settledLocale":"en-GB","resolvedStoreLang":"en",
    "games":[{"productId":"EP0000-PPSA01234_00-GAME000000000000","name":"New","platform":"ps5",
    "category":"owned","isOwned":true,"plusCatalog":true,"streamServiceType":"pscloud",
    "streamIdentifier":"new"}]}
    """.utf8))
    let request = try CloudLaunchRequest(accountID: accountID, game: games.games[0], joining: nil)
    await store.send(.library(.cloudLibrary(.delegate(.play(request)))))
    await store.receive(\.stream.start)
    let id = try #require(store.state.stream.session.id)
    await store.send(.stream(.event(id, .firstFrame)))
    await store.receive(.library(.alerts(.streamChanged(.playing(nil)))))
    #expect(StreamVoiceChat.shown(store.state.library.alerts.voice.phase))
    #expect(voiceChatControls(store) == [
        .voiceMember("2"),
        .voiceMute,
        .voiceChannel,
        .voiceLeave,
        .voiceInvite
    ])
    let started = calls.stream.started.value
    await store.send(.library(.alerts(.moveVoice(denID))))
    #expect(store.state.library.alerts.homeJoin.phase == .idle)
    #expect(calls.parties.value.isEmpty)
    #expect(calls.stream.started.value == started)
    #expect(store.state.library.alerts.voice.phase == liveVoice)
    await store.skipInFlightEffects(strict: false)
}

@MainActor @Test func joiningThePartyTheMacIsInOnAHomePS5MovesTheVoiceChatToIt() async throws {
    let calls = HomeJoinCalls()
    let store = homeStore(calls)
    #expect(store.state.library.alerts.voice.handsOver(toConsoleJoining: "p-1"))
    await store.send(.library(.alerts(.joinParty("p-1", denID))))
    await store.receive(.stream(.startConsole(account: accountID, console: den, route: .local)))
    let id = try #require(store.state.stream.session.id)
    await store.send(.stream(.event(id, .firstFrame)))
    await store.receive(\.library.alerts.homeJoinFinished)
    #expect(calls.parties.value == ["p-1"])
    #expect(store.state.library.alerts.voice.phase == .leaving(visit, party: .existing("p-1")))
    for _ in 0 ..< 1000 where calls.voiceLeft.value.isEmpty {
        await Task.yield()
    }
    #expect(calls.voiceLeft.value == [visit])
    await store.skipInFlightEffects(strict: false)
}

@MainActor @Test func aFailedJoinOfThePartyTheMacIsInKeepsTheVoiceChat() async throws {
    let calls = HomeJoinCalls()
    let store = homeStore(calls)
    store.dependencies.streamSession.joinParty = { _, _, _ throws(CloudInvitationFailure) in
        throw .sessionEnded
    }
    await store.send(.library(.alerts(.joinParty("p-1", denID))))
    await store.receive(.stream(.startConsole(account: accountID, console: den, route: .local)))
    let id = try #require(store.state.stream.session.id)
    await store.send(.stream(.event(id, .firstFrame)))
    await store.receive(\.library.alerts.homeJoinFinished)
    #expect(store.state.library.alerts.voice.phase == liveVoice)
    #expect(calls.voiceLeft.value.isEmpty)
    await store.skipInFlightEffects(strict: false)
}

@MainActor @Test func joiningAnotherPartyOnAHomePS5KeepsTheVoiceChat() async throws {
    let calls = HomeJoinCalls()
    let store = homeStore(calls)
    #expect(!store.state.library.alerts.voice.handsOver(toConsoleJoining: "p-2"))
    await store.send(.library(.alerts(.joinParty("p-2", denID))))
    await store.receive(.stream(.startConsole(account: accountID, console: den, route: .local)))
    let id = try #require(store.state.stream.session.id)
    await store.send(.stream(.event(id, .firstFrame)))
    await store.receive(\.library.alerts.homeJoinFinished)
    #expect(calls.parties.value == ["p-2"])
    #expect(store.state.library.alerts.voice.phase == liveVoice)
    #expect(calls.voiceLeft.value.isEmpty)
    await store.skipInFlightEffects(strict: false)
}
