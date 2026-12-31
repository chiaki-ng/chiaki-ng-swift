import Foundation

/// The voice chat lines that name the device the app runs on: "this Mac" on a Mac, "this device" on an
/// iPhone or iPad.
enum DeviceWording {
    /// The button that joins a party's voice chat.
    static var joinVoice: LocalizedStringResource {
        #if os(macOS)
            .notificationsVoiceJoinOnMac
        #else
            .notificationsVoiceJoinOnDevice
        #endif
    }

    /// The hint on the button that starts a party with voice chat.
    static var startPartyHint: LocalizedStringResource {
        #if os(macOS)
            .notificationsVoiceStartPartyHint
        #else
            .notificationsVoiceStartPartyHintDevice
        #endif
    }

    /// The note while voice chat is live.
    static var voiceLive: LocalizedStringResource {
        #if os(macOS)
            .notificationsVoiceNoteLive
        #else
            .notificationsVoiceNoteLiveDevice
        #endif
    }

    /// Why voice chat ended when the device cannot run it.
    static var voiceUnavailable: LocalizedStringResource {
        #if os(macOS)
            .notificationsVoiceProblemUnavailable
        #else
            .notificationsVoiceProblemUnavailableDevice
        #endif
    }

    /// What the setting that hides the device's address does.
    static var hideAddressDetail: LocalizedStringResource {
        #if os(macOS)
            .settingsNetworkPartyVoiceHideAddressDetail
        #else
            .settingsNetworkPartyVoiceHideAddressDetailDevice
        #endif
    }

    /// The note when a console takes over this device's voice chat.
    ///
    /// - Parameter console: The console's name.
    /// - Returns: The note.
    static func voiceMoveNote(console: String) -> LocalizedStringResource {
        #if os(macOS)
            .playbackVoiceChatMoveNote(console: console)
        #else
            .playbackVoiceChatMoveNoteDevice(console: console)
        #endif
    }
}
