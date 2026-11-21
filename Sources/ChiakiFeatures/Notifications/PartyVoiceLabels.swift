import ChiakiModels
import DesignSystem
import SwiftUI

/// One voice chat member's state as the Notifications panel and the stream menu's Voice chat panel show it: a
/// symbol for talking, muted or muted by the person, their name, and "Muted you" when they muted the person.
struct PartyVoiceMemberLabel: View {
    /// The member.
    let member: PartyVoiceMember

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: member.mutedByYou
                ? "speaker.slash"
                : (member.muted
                    ? "mic.slash"
                    : (member.talking
                        ? "waveform"
                        : "person.fill")))
                .foregroundStyle(member.talking && !member.mutedByYou
                    ? Palette.accent
                    : .secondary)
                    .frame(width: 18)
                    .accessibilityHidden(true)
            Text(PSNAlertsPanel.memberName(member))
                .font(.callout)
            if member.mutedYou {
                Text(.notificationsVoiceMutedYou)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(PSNAlertsPanel.memberState(member))
    }
}

/// The label of a voice chat control, shared by the Notifications panel and the stream menu's Voice chat panel so
/// both name and draw each control the same way.
enum PartyVoiceControlLabel {
    /// The person's own Mute: Mute, or Unmute while they are muted in the party.
    case mute(muted: Bool)
    /// The switch between Party chat and Game chat, showing the channel picked.
    case channel(VoiceChannel)
    /// Leave, which leaves the voice chat.
    case leave
    /// Invite, which opens the friend picker.
    case invite
    /// A member's Mute, which mutes them for the person only: Mute, or Unmute once muted.
    case member(PartyVoiceMember)

    /// The control's title.
    var title: LocalizedStringResource {
        switch self {
        case .mute(let muted):
            muted
                ? .notificationsPanelUnmute
                : .notificationsPanelMute
        case .channel(let channel):
            .notificationsVoiceChannelChat(channel: String(localized: channel.title))
        case .leave:
            .notificationsVoiceLeave
        case .invite:
            .notificationsVoiceInvite
        case .member(let member):
            member.mutedByYou
                ? .notificationsPanelUnmute
                : .notificationsPanelMute
        }
    }

    /// The control's SF Symbol name.
    var symbol: String {
        switch self {
        case .mute(let muted):
            muted
                ? "mic.slash.fill"
                : "mic.fill"
        case .channel(let channel):
            channel == .party
                ? "person.2.wave.2.fill"
                : "gamecontroller.fill"
        case .leave:
            "phone.down.fill"
        case .invite:
            "person.badge.plus"
        case .member(let member):
            member.mutedByYou
                ? "speaker.slash.fill"
                : "speaker.wave.2.fill"
        }
    }

    /// The control's title and symbol as a label.
    var label: Label<Text, Image> {
        Label(title, systemImage: symbol)
    }
}
