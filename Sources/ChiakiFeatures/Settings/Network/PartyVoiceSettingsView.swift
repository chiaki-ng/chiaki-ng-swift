import ChiakiModels
import ComposableArchitecture
import DesignSystem
import SwiftUI

/// How party voice chat connects: directly to other members when it can, or through PlayStation Network's voice
/// server only, which keeps this Mac's IP address from them.
public struct PartyVoiceSettingsView: View {
    /// The persisted party voice settings being edited.
    @Bindable public var store: StoreOf<PersistedSettingFeature<PartyVoiceSettings>>

    /// Creates a party voice settings view.
    ///
    /// - Parameter store: The persisted party voice settings being edited.
    public init(store: StoreOf<PersistedSettingFeature<PartyVoiceSettings>>) {
        self.store = store
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(.settingsNetworkPartyVoiceHeading).font(.headline)
            Toggle(.settingsNetworkPartyVoiceHideAddress, isOn: $store.draft.hidesIPAddress)
                .accessibilityIdentifier("network-party-voice-hide-ip")
                .disabled(!store.isEditable)
            Text(.settingsNetworkPartyVoiceHideAddressDetail)
                .font(.caption)
                .foregroundStyle(.secondary)
            SettingsPersistenceBanner(store.setting, subject: .settingsNetworkPartyVoiceSubject) {
                store.send(.retry)
            }
        }
        .onAppear {
            store.send(.appeared)
        }
    }
}
