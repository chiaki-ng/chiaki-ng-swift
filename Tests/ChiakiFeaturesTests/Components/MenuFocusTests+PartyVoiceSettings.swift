@testable import ChiakiFeatures
import ChiakiModels
import ChiakiTestSupport
import ComposableArchitecture
import DesignSystem
import MenuFocus
import PlatformUI
import SwiftUI
import Testing

extension MenuFocusTests {
    @Test func hidingTheIPAddressInPartyVoiceChatIsReachedFromTheNetworkTab() async {
        let store = FeatureFocusStores.settingsStore(tab: .network)
        let harness = MenuFocusHarness(width: 1000, height: 900) { window in
            MenuFocusHostingView(rootView: SettingsView(
                store: store, pageLayoutWidth: 800, window: window
            ))
        }
        let window = harness.window
        defer {
            harness.close()
        }
        await harness.open()
        harness.perform([.down], in: window)
        await harness.pause(200)
        #expect(store.partyVoice.isEditable)
        #expect(!store.partyVoice.draft.hidesIPAddress)
        var previous = window.firstResponder
        for _ in 0..<24 {
            await harness.send(.down)
            if window.firstResponder === previous {
                break
            }
            previous = window.firstResponder
        }
        await harness.send([.up, .up, .up, .up])
        let leaveChoice = window.firstResponder
        await harness.send(.up)
        let hideToggle = window.firstResponder
        #expect(hideToggle !== leaveChoice)
        await harness.send(.confirm)
        await harness.pause(100)
        #expect(store.partyVoice.draft.hidesIPAddress)
        #expect(window.firstResponder === hideToggle)
        await harness.send(.down)
        // Down lands on the leave-action segments below, not always on the segment Up started from.
        #expect(window.firstResponder !== hideToggle)
        await harness.send(.up)
        #expect(window.firstResponder === hideToggle)
        await harness.send(.confirm)
        await harness.pause(100)
        #expect(!store.partyVoice.draft.hidesIPAddress)
    }
}
