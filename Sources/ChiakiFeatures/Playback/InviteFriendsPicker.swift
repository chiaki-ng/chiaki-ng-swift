import ChiakiModels
import ComposableArchitecture
import DesignSystem
import MenuFocus
import SwiftUI

/// The friend picker inside the stream menu's Invitations panel: Back, Send invitations and, when anyone may join
/// the session, Share link, then the player's friends, online friends first, each picked or unpicked with Confirm.
/// The Voice chat panel shows it too, to invite friends to the party, without the game session's line.
struct InviteFriendsPicker: View {
    /// The picker's store.
    let store: StoreOf<InviteFriendsFeature>
    /// The stream menu focus binding, or `nil` when the panel is shown outside controller navigation.
    let focus: MenuFocusState<StreamMenuFocusTarget?>.Binding?
    /// The stream menu control that holds focus.
    let focusedControl: StreamMenuControl?
    /// Closes the picker.
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                FocusButton(action: close) {
                    Label(.commonBack, systemImage: "chevron.left")
                        .labelStyle(.iconOnly)
                        .font(.callout.weight(.semibold))
                        .frame(width: 22, height: 22)
                }
                .modifier(OptionalStreamMenuButtonFocus(
                    focus: focus,
                    target: .inviteBack,
                    focused: focusedControl == .inviteBack
                ))
                .glassControlStyle()
                .focusBorderShape(.circle)
                .accessibilityLabel(invitesToParty
                    ? .playbackInviteBackToVoiceChat
                    : .playbackInviteBackLabel)
                Text(invitesToParty
                    ? .playbackInviteTitleParty
                    : .playbackInviteTitle)
                    .font(.title2.weight(.semibold))
            }
            if !invitesToParty {
                sessionLine
            }
            FocusButton {
                store.send(.send)
            } label: {
                Label(Self.sendTitle(store.state), systemImage: "paperplane")
                    .frame(maxWidth: .infinity)
            }
            .modifier(OptionalStreamMenuButtonFocus(
                focus: focus,
                target: .inviteSend,
                focused: focusedControl == .inviteSend
            ))
            .glassProminentControlStyle()
            .controlSize(.large)
            if let note = Self.sendNote(store.state) {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if store.found?.openToAnyone == true {
                shareButton
                linkView
            }
            friends
        }
    }

    private var invitesToParty: Bool {
        if case .party = store.target {
            return true
        }
        return false
    }

    @ViewBuilder private var sessionLine: some View {
        switch store.session {
        case .finding:
            Text(.playbackInviteFinding)
                .font(.callout)
                .foregroundStyle(.secondary)
        case .found(let session):
            if session.maxPlayers > 0 {
                Text(.playbackInvitePlayers(players: session.players, maxPlayers: session.maxPlayers))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        case .none:
            Text(.playbackInviteNotOnline)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        case .failed:
            Text(.playbackInviteSessionFailed)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    /// The Send button's title: how many invitations it sends, or that they are being sent.
    ///
    /// - Parameter state: The picker's state.
    /// - Returns: The title.
    static func sendTitle(_ state: InviteFriendsFeature.State) -> LocalizedStringResource {
        if case .sending = state.sending {
            return .playbackInviteSending
        }
        return state.selected.isEmpty
            ? .playbackInviteSend
            : .playbackInviteSendCount(count: state.selected.count)
    }

    /// The line under the Send button: what the last send did, or a hint to pick friends.
    ///
    /// - Parameter state: The picker's state.
    /// - Returns: The line, or `nil` when there is nothing to say.
    static func sendNote(_ state: InviteFriendsFeature.State) -> LocalizedStringResource? {
        switch state.sending {
        case .sent(let count):
            .playbackInviteSent(count: count)
        case .failed:
            .playbackInviteSendFailed
        case .idle, .sending:
            state.invitationTarget != nil && state.selected.isEmpty && !state.listed.isEmpty
                ? .playbackInvitePickHint
                : nil
        }
    }

    /// The line shown in place of the friends while they load, after a failure, or when there are none.
    ///
    /// - Parameter friends: Where the friends list stands.
    /// - Returns: The line, or `nil` when friends are listed.
    static func friendsNote(_ friends: InviteFriendsFeature.Friends) -> LocalizedStringResource? {
        switch friends {
        case .loading:
            .playbackInviteLoadingFriends
        case .failed:
            .playbackInviteFriendsFailed
        case .loaded(let listed):
            listed.isEmpty
                ? .playbackInviteNoFriends
                : nil
        }
    }

    private var shareButton: some View {
        FocusButton {
            store.send(.share)
        } label: {
            Label(.playbackInviteShareLink, systemImage: "link")
                .frame(maxWidth: .infinity)
        }
        .modifier(OptionalStreamMenuButtonFocus(
            focus: focus,
            target: .inviteShare,
            focused: focusedControl == .inviteShare
        ))
        .glassControlStyle()
        .controlSize(.large)
    }

    @ViewBuilder private var linkView: some View {
        switch store.link {
        case .idle:
            EmptyView()
        case .loading:
            Text(.playbackInviteMakingLink)
                .font(.caption)
                .foregroundStyle(.secondary)
        case .shown(let link):
            VStack(alignment: .leading, spacing: 8) {
                if let image = link.imageURL {
                    CloudArtworkView(url: image)
                        .frame(width: 160, height: 160)
                        .clipShape(.rect(cornerRadius: 8))
                        .accessibilityLabel(.playbackInviteLinkCode)
                }
                Text(link.url.absoluteString)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                Text(.playbackInviteLinkNote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .failed:
            Text(.playbackInviteLinkFailed)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var friends: some View {
        if let note = Self.friendsNote(store.friends) {
            InviteFriendsNote(note, loading: store.friends.isLoading)
        } else {
            ForEach(store.listed) { friend in
                row(friend)
            }
        }
    }

    private func row(_ friend: PSNFriend) -> some View {
        let picked = store.selected.contains(friend.id)
        return FocusButton {
            store.send(.toggled(friend.id))
        } label: {
            InviteFriendLabel(friend: friend, picked: picked)
        }
        .buttonStyle(.plain)
        .modifier(OptionalStreamMenuButtonFocus(
            focus: focus,
            target: .inviteFriend(friend.id),
            focused: focusedControl == .inviteFriend(friend.id)
        ))
        .focusHighlightShape(.roundedRectangle(10))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(picked
            ? .isSelected
            : [])
    }

    /// The line under a friend's name: what they play, or whether they are online.
    ///
    /// - Parameter friend: The friend.
    /// - Returns: The line.
    static func status(of friend: PSNFriend) -> LocalizedStringResource {
        guard friend.online else {
            return .playbackInviteOffline
        }
        return friend.playing.isEmpty
            ? .playbackInviteOnline
            : .playbackInvitePlaying(game: friend.playing)
    }
}

/// A friend's row inside a friend picker: their avatar, name and what they do now, with a mark that shows whether
/// they are picked.
struct InviteFriendLabel: View {
    /// The friend.
    let friend: PSNFriend
    /// Whether the friend is picked to be invited.
    let picked: Bool

    var body: some View {
        HStack(spacing: 12) {
            CloudArtworkView(url: friend.avatarURL)
                .frame(width: 36, height: 36)
                .clipShape(.circle)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(friend.name)
                    .font(.headline)
                    .lineLimit(1)
                Text(InviteFriendsPicker.status(of: friend))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Image(systemName: picked
                ? "checkmark.circle.fill"
                : "circle")
                .font(.title3)
                .foregroundStyle(picked
                    ? Palette.accent
                    : .secondary)
                    .accessibilityHidden(true)
        }
        .padding(6)
        .contentShape(.rect)
    }
}

/// The line a friend picker shows in place of its friends, with a spinner while they load.
struct InviteFriendsNote: View {
    /// The line.
    let text: LocalizedStringResource
    /// Whether the friends are still loading.
    let loading: Bool

    /// Creates the line.
    ///
    /// - Parameters:
    ///   - text: The line.
    ///   - loading: Whether the friends are still loading.
    init(_ text: LocalizedStringResource, loading: Bool) {
        self.text = text
        self.loading = loading
    }

    var body: some View {
        HStack(spacing: 10) {
            if loading {
                ProgressView().controlSize(.small)
            }
            Text(text)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
