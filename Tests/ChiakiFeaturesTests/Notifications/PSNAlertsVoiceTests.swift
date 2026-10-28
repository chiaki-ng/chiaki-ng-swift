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
    let started = LockIsolated<[String]>([])
    let left = LockIsolated<[UUID]>([])
    let muted = LockIsolated<[Bool]>([])

    init() {
        (events, continuation) = AsyncStream.makeStream()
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
            leave: { visit in
                script.left.withValue {
                    $0.append(visit)
                }
            },
            setMuted: { _, muted in
                script.muted.withValue {
                    $0.append(muted)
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
    #expect(store.state.voice.phase == .live(store.state.voice.phase.visit!, partyID: "p-1", liveStatus))
    #expect(script.started.value == ["p-1"])
    await store.send(.muteVoice(true))
    #expect(script.muted.value == [true])
    await store.send(.leaveVoice)
    #expect(script.left.value.count == 1)
    script.continuation.yield(.ended(nil))
    script.continuation.finish()
    await store.receive(\.voiceEvent)
    #expect(store.state.voice.phase == .ended(nil))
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
    #expect(store.state.voice.phase == .ended(.microphoneDenied))
    #expect(script.started.value.isEmpty)
    #expect(PSNAlertsPanel.problemNote(.microphoneDenied).contains("microphone"))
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
        .voiceNote(.requestingPermission(visit, partyID: "p")) == "Waiting for microphone access")
    #expect(PSNAlertsPanel.voiceNote(.joining(visit, partyID: "p", PartyVoiceStatus(stage: .connecting)))
        .hasPrefix("Connecting"))
    #expect(PSNAlertsPanel.voiceNote(.live(visit, partyID: "p", liveStatus)).hasPrefix("In voice chat"))
    #expect(PSNAlertsPanel.memberState(liveStatus.members[1]) == "Talking")
    #expect(PSNAlertsPanel.memberState(liveStatus.members[0]) == "Connected")
}
