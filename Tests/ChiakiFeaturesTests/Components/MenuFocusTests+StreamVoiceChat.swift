import ChiakiClients
import ChiakiModels
import ComposableArchitecture
import Foundation
import SwiftUI
import Testing
@testable import ChiakiFeatures
import MenuFocus
import ChiakiTestSupport

private let voiceVisit = UUID(uuidString: "00000000-0000-0000-0000-0000000000F1")!
private let voiceDen = HardwareID(hex: "0123456789ab")!

private func voiceMember(_ id: String, _ name: String, mutedByYou: Bool = false) -> PartyVoiceMember {
    PartyVoiceMember(
        id: id, onlineID: name, isYou: false, heard: true, talking: false, muted: false,
        mutedByYou: mutedByYou
    )
}

private func voiceStatus(_ stage: PartyVoiceStage = .live, others: [PartyVoiceMember]) -> PartyVoiceStatus {
    PartyVoiceStatus(
        stage: stage,
        members: [
            PartyVoiceMember(id: "1", onlineID: "me", isYou: true, heard: true, talking: false, muted: false)
        ] + others,
        partyID: "p-1"
    )
}

private final class StreamVoiceCalls: Sendable {
    let muted = LockIsolated<[Bool]>([])
    let members = LockIsolated<[String]>([])
    let left = LockIsolated<[UUID]>([])
    let parties = LockIsolated<[String]>([])
}

extension MenuFocusTests {
    private struct VoiceChatMenu {
        let menu: StoreOf<StreamMenuReducer>
        let alerts: StoreOf<PSNAlertsFeature>
        let harness: MenuFocusHarness
        let override: KeyWindowOverride
    }

    @MainActor private func voiceAlerts(
        _ calls: StreamVoiceCalls,
        others: [PartyVoiceMember] = [voiceMember("2", "Host")],
        streamingDen: Bool = false
    ) -> StoreOf<PSNAlertsFeature> {
        var state = PSNAlertsFeature.State()
        let profile = ProfileID(uuid: UUID(1))
        state.watch = .watching(profile, UUID(0))
        state.voiceAvailable = true
        state.voiceProfile = profile
        state.voice = PartyVoiceMachine(phase: .live(
            voiceVisit,
            party: .existing("p-1"),
            voiceStatus(others: others)
        ))
        if streamingDen {
            state.homeJoin = HomeJoinMachine(stream: .playing(voiceDen))
        }
        return Store(initialState: state) {
            PSNAlertsFeature()
        } withDependencies: {
            $0.uuid = .incrementing
            $0.logger = .disabled
            $0.settings = .inMemory()
            $0.partyVoice = PartyVoiceClient(
                available: {
                    true
                },
                requestMicrophone: {
                    true
                },
                start: { _, _, _ in
                    AsyncStream { _ in
                    }
                },
                leave: { visit in
                    calls.left.withValue {
                        $0.append(visit)
                    }
                },
                setMuted: { _, muted in
                    calls.muted.withValue {
                        $0.append(muted)
                    }
                },
                setMemberMuted: { _, member, _ in
                    calls.members.withValue {
                        $0.append(member)
                    }
                }
            )
            $0.streamSession.friends = { _ throws(CloudInvitationFailure) in
                [PSNFriend(id: "222", onlineID: "Friend", online: true)]
            }
            $0.streamSession.joinParty = { _, party, _ throws(CloudInvitationFailure) in
                calls.parties.withValue {
                    $0.append(party)
                }
            }
        }
    }

    @MainActor private func openVoiceChatPanel(
        _ alerts: StoreOf<PSNAlertsFeature>,
        consoles: [PSNAlertsFeature.PartyConsole] = []
    ) async -> VoiceChatMenu {
        let menu = Store(initialState: StreamMenuReducer.State(context: .console(.local))) {
            StreamMenuReducer()
        } withDependencies: {
            $0.uuid = .incrementing
            $0.streamSession.loadTuning = { _ in
                StreamTuningConfiguration(nativeHeight: 1080)
            }
            $0.streamSession.saveTuning = { _, _ in
            }
        }
        let harness = MenuFocusHarness(width: 1000, height: 1000) { _ in
            MenuFocusHostingView(rootView: StreamMenuOverlay(
                store: menu,
                stopTitle: "Disconnect",
                voiceChat: StreamVoiceChat(store: alerts, consoles: consoles)
            ))
        }
        await harness.open()
        let override = KeyWindowOverride(harness.window)
        await harness.pause(200)
        testNavigator.commands.send(.streamMenu, to: harness.window)
        await harness.pause(150)
        await harness.send(.confirm)
        await harness.pause(300)
        while menu.navigation.panel != .voiceChat {
            let before = menu.navigation.panel
            await harness.send(.next)
            await harness.pause(200)
            if menu.navigation.panel == before {
                break
            }
        }
        await harness.pause(200)
        await harness.send(.up)
        await harness.pause(300)
        return VoiceChatMenu(menu: menu, alerts: alerts, harness: harness, override: override)
    }

    @Test func streamVoiceChatPanelMutesSwitchesAndMutesAMemberWithTheController() async {
        let calls = StreamVoiceCalls()
        let opened = await openVoiceChatPanel(voiceAlerts(calls))
        let harness = opened.harness
        let alerts = opened.alerts
        defer {
            opened.override.restore()
            harness.close()
        }
        #expect(opened.menu.navigation.panel == .voiceChat)
        await harness.send(.confirm)
        await waitUntil(harness) {
            calls.muted.value == [true]
        }
        #expect(calls.muted.value == [true])
        await harness.send([.down, .right])
        await waitUntil(harness) {
            alerts.voice.voiceChannel == .game
        }
        #expect(alerts.voice.voiceChannel == .game)
        await harness.send(.left)
        await waitUntil(harness) {
            alerts.voice.voiceChannel == .party
        }
        #expect(alerts.voice.voiceChannel == .party)
        await harness.send([.up, .up, .confirm])
        await waitUntil(harness) {
            calls.members.value == ["2"]
        }
        #expect(calls.members.value == ["2"])
        #expect(calls.left.value.isEmpty)
    }

    @Test func streamVoiceChatFocusFollowsAMemberWhoLeavesAndOneWhoJoins() async {
        let calls = StreamVoiceCalls()
        let alerts = voiceAlerts(calls, others: [voiceMember("2", "Host"), voiceMember("3", "Guest")])
        let opened = await openVoiceChatPanel(alerts)
        let harness = opened.harness
        defer {
            opened.override.restore()
            harness.close()
        }
        await harness.send(.up)
        await harness.pause(200)
        alerts.send(.voiceEvent(voiceVisit, .status(voiceStatus(others: [voiceMember("2", "Host")]))))
        await harness.pause(300)
        await harness.send(.confirm)
        await waitUntil(harness) {
            calls.members.value == ["2"]
        }
        #expect(calls.members.value == ["2"])
        alerts.send(.voiceEvent(voiceVisit, .status(voiceStatus(others: [
            voiceMember("2", "Host"), voiceMember("4", "Newcomer")
        ]))))
        await harness.pause(300)
        await harness.send([.down, .confirm])
        await waitUntil(harness) {
            calls.members.value == ["2", "4"]
        }
        #expect(calls.members.value == ["2", "4"])
    }

    @Test func streamVoiceChatInvitesFromThePanelAndBackReturnsToInvite() async {
        let calls = StreamVoiceCalls()
        let opened = await openVoiceChatPanel(voiceAlerts(calls))
        let harness = opened.harness
        let alerts = opened.alerts
        defer {
            opened.override.restore()
            harness.close()
        }
        await harness.send([.down, .down, .down, .down, .confirm])
        await waitUntil(harness) {
            alerts.destination?.inviteFriends?.listed.count == 1
        }
        #expect(alerts.destination?.inviteFriends?.target == .party("p-1"))
        await harness.send(.back)
        await waitUntil(harness) {
            alerts.destination == nil
        }
        #expect(alerts.destination == nil)
        #expect(opened.menu.navigation.panel == .voiceChat)
        await harness.pause(300)
        await harness.send(.confirm)
        await waitUntil(harness) {
            alerts.destination?.inviteFriends?.listed.count == 1
        }
        #expect(alerts.destination != nil)
        #expect(calls.muted.value.isEmpty)
        #expect(calls.left.value.isEmpty)
    }

    @Test func streamVoiceChatPanelShowsOnAConsoleStreamAndGoesToSoundWhenTheVoiceChatEnds() async {
        let calls = StreamVoiceCalls()
        let opened = await openVoiceChatPanel(voiceAlerts(calls))
        let harness = opened.harness
        let menu = opened.menu
        defer {
            opened.override.restore()
            harness.close()
        }
        #expect(menu.navigation.panel == .voiceChat)
        opened.alerts.send(.voiceEvent(voiceVisit, .ended(.connectionLost)))
        await waitUntil(harness) {
            menu.navigation.panel == .sound
        }
        #expect(menu.navigation.panel == .sound)
        let spatial = menu.draft.spatialAudio.appleSpatial
        await harness.send([.up, .confirm])
        await waitUntil(harness) {
            menu.draft.spatialAudio.appleSpatial != spatial
        }
        #expect(menu.draft.spatialAudio.appleSpatial != spatial)
        for _ in 0 ..< 12 {
            await harness.send(.next)
            await harness.pause(120)
            #expect(menu.navigation.panel != .voiceChat)
        }
    }

    @Test func streamVoiceChatMovesToTheStreamedPS5AndThePanelCloses() async {
        let calls = StreamVoiceCalls()
        let alerts = voiceAlerts(calls, streamingDen: true)
        let opened = await openVoiceChatPanel(
            alerts,
            consoles: [PSNAlertsFeature.PartyConsole(hardwareID: voiceDen, name: "Den")]
        )
        let harness = opened.harness
        let menu = opened.menu
        defer {
            opened.override.restore()
            harness.close()
        }
        await harness.send([.down, .down, .down, .down, .confirm])
        await waitUntil(harness) {
            menu.navigation.panel == .sound
        }
        #expect(calls.parties.value == ["p-1"])
        #expect(calls.left.value == [voiceVisit])
        #expect(menu.navigation.panel == .sound)
        let spatial = menu.draft.spatialAudio.appleSpatial
        await harness.send([.up, .confirm])
        await waitUntil(harness) {
            menu.draft.spatialAudio.appleSpatial != spatial
        }
        #expect(menu.draft.spatialAudio.appleSpatial != spatial)
    }

    @Test func streamVoiceChatPickerClosesWhenThePanelIsLeftAndFocusElsewhereStaysWhenVoiceEnds() async {
        let calls = StreamVoiceCalls()
        let opened = await openVoiceChatPanel(voiceAlerts(calls))
        let harness = opened.harness
        let alerts = opened.alerts
        let menu = opened.menu
        defer {
            opened.override.restore()
            harness.close()
        }
        await harness.send([.down, .down, .down, .down, .confirm])
        await waitUntil(harness) {
            alerts.destination?.inviteFriends?.listed.count == 1
        }
        await harness.send(.next)
        await waitUntil(harness) {
            alerts.destination == nil
        }
        #expect(alerts.destination == nil)
        #expect(menu.navigation.panel != .voiceChat)
        let shown = menu.navigation.panel
        alerts.send(.voiceEvent(voiceVisit, .ended(.connectionLost)))
        await harness.pause(400)
        #expect(menu.navigation.panel == shown)
        #expect(calls.left.value.isEmpty)
    }
}
