import ChiakiClients
import ChiakiModels
import ComposableArchitecture
import DesignSystem
import Foundation
import MenuFocus
import PlatformUI
import SwiftUI

/// The Notifications panel the library's bell opens: the game and party invitations and messages PSN told the
/// account about, with Reply on each message and Mute on each sender, a Join button for each of the account's PS5s
/// under a party invitation or a joinable game invitation, a Play button once a PS5 joined a game, the switches for
/// which kinds raise an alert, and the muted senders. A party invitation also offers to join its voice chat on this
/// device; once joined, the entry lists the party's members with Mute and Leave in one row. A Messages row
/// opens the account's conversations, and Reply opens a message's conversation, each in place of the list.
///
/// Refresh and Clear all share the top row, an entry's Reply and Mute share theirs, and an invitation's Join
/// buttons share theirs; every other control, the Messages row included, is a row of its own. Up and Down move between
/// rows, Left and Right along a row, Back closes the panel and focus starts on Refresh, or on the control that
/// opened a conversation when the panel comes back from it.
struct PSNAlertsPanel: View {
    /// A focus stop of the panel.
    enum Focus: Hashable {
        /// The Messages button, which opens the conversations.
        case conversations
        /// The Refresh button.
        case refresh
        /// The Clear all button.
        case clearAll
        /// The Mute or Unmute button of the entry with this id.
        case mute(String)
        /// The Reply button of the message entry with this id.
        case reply(String)
        /// The Join button of the party or game invitation entry with this id for this console.
        case joinHome(String, HardwareID)
        /// The Play button of the game invitation entry with this id, which starts Remote Play to the console that
        /// joined it.
        case playOn(String, HardwareID)
        /// The Play in the cloud button of the game invitation entry with this id.
        case playInCloud(String)
        /// The Join voice chat button of the party entry with this id.
        case joinVoice(String)
        /// The Mute or Unmute button of the party voice chat.
        case voiceMute
        /// The Leave button of the party voice chat.
        case voiceLeave
        /// The game invitation alerts switch.
        case invitations
        /// The message alerts switch.
        case messages
        /// The Unmute button of this muted sender.
        case unmute(String)
    }

    /// The account's alerts.
    let store: StoreOf<PSNAlertsFeature>
    /// The account's PS5s that can join a party or a game.
    var consoles: [PSNAlertsFeature.PartyConsole] = []
    /// The game invitation entries whose game the account can play in the cloud, which offer Play in the cloud.
    var cloudPlayable: Set<String> = []
    /// Closes the panel.
    let close: () -> Void
    @MenuFocusState private var focus: Focus?
    @Environment(\.menuNavigator) private var navigator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hostWindow: PlatformWindow?
    @State private var listHeight: CGFloat = Self.listLimit
    @State private var returnFocus: Focus?
    @State private var voiceHandoff: Focus?

    /// The tallest the list grows before it scrolls.
    static let listLimit: CGFloat = 360

    /// The scroll id of the voice chat's Mute and Leave row.
    static let voiceControlsID = "voice-controls"

    var body: some View {
        Group {
            if let conversation = store.scope(
                state: \.destination?.conversation,
                action: \.destination.conversation
            ) {
                ConversationView(store: conversation) {
                    store.send(.destination(.dismiss))
                }
            } else if let conversations = store.scope(
                state: \.destination?.conversations,
                action: \.destination.conversations
            ) {
                ConversationsView(store: conversations) {
                    store.send(.destination(.dismiss))
                }
            } else {
                alerts
            }
        }
        .padding(20)
        .background(WindowAccessor { hostWindow = $0 })
        .onChange(of: hostWindow) { old, window in
            if let old {
                WindowFocus(old).releaseInput()
            }
            if let window {
                WindowFocus(window).claimInput()
            }
        }
        .onDisappear {
            if let hostWindow {
                WindowFocus(hostWindow).releaseInput()
            }
        }
        .menuHandlers(back: { window in
            guard window === hostWindow else {
                return false
            }
            stepOut()
            return true
        })
    }

    /// Steps out one level for the controller's Back: from a conversation to the list it came from or to the
    /// panel, from the list to the panel, and from the panel closes it. A popover closes itself on Escape, so
    /// Back is answered here rather than left to become one.
    private func stepOut() {
        switch store.destination {
        case .conversations(let list) where list.conversation != nil:
            store.send(.destination(.presented(.conversations(.conversation(.dismiss)))))
        case .conversations, .conversation:
            store.send(.destination(.dismiss))
        case nil:
            close()
        }
    }

    private var alerts: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            conversationsButton
            if let note = Self.systemAlertsNote(store.systemAlerts) {
                Label(note, systemImage: "bell.slash")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            entries
            Divider()
            switches
            if !store.muted.isEmpty {
                mutedSenders
            }
        }
        .frame(width: 400, alignment: .leading)
        .onAppear {
            let initial = returnFocus.flatMap { stop in
                rows.joined().contains(stop)
                    ? stop
                    : nil
            } ?? .refresh
            let returning = returnFocus != nil
            returnFocus = nil
            focus = initial
            if returning {
                FocusRestore.settle(initial) {
                    focus
                } write: { stop in
                    focus = stop
                }
            }
            navigator?.ensureFocus(
                in: { hostWindow },
                reset: {},
                apply: {
                    guard focus == nil else {
                        return
                    }
                    focus = initial
                }
            )
        }
        .onMenuExitCommand {
            close()
        }
        .onChange(of: store.voice.phase.status != nil) { _, inVoice in
            let next: Focus?
            if inVoice {
                next = voiceHandoff
            } else {
                switch focus {
                case .voiceMute, .voiceLeave, nil:
                    next = .refresh
                default:
                    next = voiceHandoff == nil
                        ? nil
                        : .refresh
                }
            }
            voiceHandoff = nil
            guard let next else {
                return
            }
            focus = next
            FocusRestore.settle(next) {
                focus
            } write: { stop in
                focus = stop
            }
        }
    }

    /// The panel's stops, row by row.
    var rows: [[Focus]] {
        let muteEntries = Set(Self.muteEntries(in: store.items))
        let entries = store.items.flatMap { item -> [[Focus]] in
            var rows: [[Focus]] = []
            var row: [Focus] = []
            if Self.replies(item) {
                row.append(.reply(item.id))
            }
            if muteEntries.contains(item.id) {
                row.append(.mute(item.id))
            }
            if !row.isEmpty {
                rows.append(row)
            }
            if Self.joinsOnHome(item), !consoles.isEmpty {
                rows.append(consoles.map {
                    .joinHome(item.id, $0.hardwareID)
                })
                if let console = playable(item) {
                    rows.append([.playOn(item.id, console)])
                }
            }
            if cloudPlayable.contains(item.id) {
                rows.append([.playInCloud(item.id)])
            }
            rows += voiceRows(item)
            return rows
        }
        return [[.refresh] + (store.items.isEmpty
                ? []
                : [.clearAll]), [.conversations]] + entries + [[.invitations], [.messages]] + store.muted
            .map {
                [.unmute($0)]
            }
    }

    /// The voice chat stops under an entry: Mute and Leave while this device is in the party's voice chat, Join
    /// voice chat for any other party when voice chat can be joined.
    ///
    /// - Parameter item: The entry.
    /// - Returns: The entry's voice rows.
    private func voiceRows(_ item: PSNAlertsFeature.Item) -> [[Focus]] {
        guard case .party(let party) = item.kind else {
            return []
        }
        if store.voice.phase.partyID == party.sessionID {
            switch store.voice.phase {
            case .joining, .live:
                return [[.voiceMute, .voiceLeave]]
            case .requestingPermission, .leaving, .off, .ended:
                return []
            }
        }
        guard store.voiceAvailable, store.voice.phase.visit == nil else {
            return []
        }
        return [[.joinVoice(item.id)]]
    }

    /// Whether an entry offers Reply: a message whose push named its conversation's thread.
    ///
    /// - Parameter item: The entry.
    /// - Returns: `true` for a message that can be answered.
    static func replies(_ item: PSNAlertsFeature.Item) -> Bool {
        guard case .message(let message) = item.kind else {
            return false
        }
        return !message.groupID.isEmpty && !message.threadID.isEmpty
    }

    /// Whether an entry offers Join buttons on the account's PS5s: a party invitation, or a game invitation to a
    /// SessionManager session that can be joined.
    ///
    /// - Parameter item: The entry.
    /// - Returns: `true` for a party or a joinable PS5 game invitation.
    static func joinsOnHome(_ item: PSNAlertsFeature.Item) -> Bool {
        switch item.kind {
        case .party:
            true
        case .invitation(let invitation):
            invitation.kind == .game && invitation.joining == .joinable
                && CloudInvitationsFeature.joinsByGameIntent(invitation)
        case .message:
            false
        }
    }

    /// The console a game invitation entry offers Play on: the PS5 that joined its session.
    ///
    /// - Parameter item: The entry.
    /// - Returns: The console, or `nil` when no PS5 joined this entry's game.
    private func playable(_ item: PSNAlertsFeature.Item) -> HardwareID? {
        guard case .invitation(let invitation) = item.kind,
              case .joined(invitation.id, let console) = store.homeJoin else {
            return nil
        }
        return console
    }

    /// The entries that carry their sender's Mute button: each sender's newest entry.
    ///
    /// - Parameter items: The entries, newest first.
    /// - Returns: The entries' ids, in list order.
    static func muteEntries(in items: [PSNAlertsFeature.Item]) -> [String] {
        var senders = Set<String>()
        return items.compactMap { item in
            guard !item.sender.isEmpty, senders.insert(item.sender).inserted else {
                return nil
            }
            return item.id
        }
    }

    /// The stop a direction moves focus to.
    ///
    /// - Parameters:
    ///   - current: The focused stop.
    ///   - rows: The panel's stops, row by row.
    ///   - direction: The direction pressed.
    /// - Returns: The next stop, or `nil` when focus stays.
    nonisolated static func move(from current: Focus, in rows: [[Focus]],
                                 _ direction: MenuMoveDirection) -> Focus? {
        FocusRows.move(from: current, in: rows, direction)
    }

    private var header: some View {
        HStack {
            Text(.notificationsPanelTitle).font(.title3.weight(.semibold))
            Spacer()
            stopButton(.refresh) {
                store.send(.refresh)
            } label: {
                Label(.commonRefresh, systemImage: "arrow.clockwise")
                    .font(.callout.weight(.medium))
            }
            .focusBorderShape(.capsule)
            if !store.items.isEmpty {
                stopButton(.clearAll) {
                    focus = .refresh
                    store.send(.clearAll)
                } label: {
                    Label(.notificationsPanelClearAll, systemImage: "trash")
                        .font(.callout.weight(.medium))
                }
                .focusBorderShape(.capsule)
            }
        }
    }

    private var conversationsButton: some View {
        stopButton(.conversations) {
            returnFocus = .conversations
            store.send(.openConversations)
        } label: {
            HStack {
                Label(.notificationsConversationsTitle, systemImage: "bubble.left.and.bubble.right")
                Spacer()
                Image(systemName: "chevron.right").accessibilityHidden(true)
            }
            .font(.callout.weight(.medium))
            .frame(maxWidth: .infinity)
        }
        .focusBorderShape(.capsule)
        .accessibilityLabel(.notificationsConversationsTitle)
    }

    @ViewBuilder private var entries: some View {
        if store.items.isEmpty {
            Text(emptyText)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            let muteEntries = Set(Self.muteEntries(in: store.items))
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(store.items) { item in
                            row(item, mutes: muteEntries.contains(item.id))
                                .id(item.id)
                        }
                    }
                    .padding(6)
                    .onGeometryChange(for: CGFloat.self) {
                        $0.size.height
                    } action: { height in
                        listHeight = height
                    }
                }
                .selfManagedFocusScrolling()
                .frame(height: min(listHeight, Self.listLimit))
                .onChange(of: focus) { _, focused in
                    let target: String?
                    switch focused {
                    case .mute(let id), .reply(let id), .joinHome(let id, _), .playOn(let id, _),
                         .playInCloud(let id), .joinVoice(let id):
                        target = id
                    case .voiceMute, .voiceLeave:
                        target = Self.voiceControlsID
                    case .refresh:
                        target = store.items.first?.id
                    default:
                        target = nil
                    }
                    guard let target else {
                        return
                    }
                    withAnimation(reduceMotion
                        ? nil
                        : .easeInOut(duration: 0.2)) {
                            proxy.scrollTo(target)
                        }
                }
            }
        }
    }

    private var emptyText: LocalizedStringResource {
        switch store.listing {
        case .loading:
            .notificationsPanelLoading
        case .failed:
            .notificationsPanelLoadFailed
        case .idle:
            .notificationsPanelEmpty
        }
    }

    private func row(_ item: PSNAlertsFeature.Item, mutes: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            entry(item, mutes: mutes)
            if Self.joinsOnHome(item), !consoles.isEmpty {
                switch item.kind {
                case .party(let party):
                    homeJoin(item.id, session: party.sessionID, game: false)
                case .invitation(let invitation):
                    homeJoin(item.id, session: invitation.id, game: true)
                case .message:
                    EmptyView()
                }
            }
            if case .party(let party) = item.kind {
                voiceSection(item.id, session: party.sessionID)
            }
            if cloudPlayable.contains(item.id) {
                stopButton(.playInCloud(item.id)) {
                    store.send(.playInCloud(item.id))
                } label: {
                    Label(.notificationsPanelPlayInCloud, systemImage: AppIcon.cloud.rawValue)
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                }
                .focusBorderShape(.capsule)
                .padding(.leading, 44)
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func homeJoin(_ id: String, session: String, game: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if consoles.count > 1 {
                Text(game
                    ? LocalizedStringResource.notificationsPanelJoinGameOn
                    : .notificationsPanelJoinPartyOn)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                ForEach(consoles) { console in
                    stopButton(.joinHome(id, console.hardwareID)) {
                        store.send(game
                            ? .joinGame(session, console.hardwareID)
                            : .joinParty(session, console.hardwareID))
                    } label: {
                        Label {
                            joinTitle(session: session, console: console)
                        } icon: {
                            Image(systemName: game
                                ? "gamecontroller.fill"
                                : "person.2.fill")
                        }
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                    }
                    .focusBorderShape(.capsule)
                }
            }
            if let note = Self.joinNote(store.homeJoin, session: session, game: game, consoles: consoles) {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if game, case .joined(session, let console) = store.homeJoin {
                stopButton(.playOn(id, console)) {
                    store.send(.playOn(console))
                } label: {
                    Label(playOnTitle(console), systemImage: "play.fill")
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                }
                .focusBorderShape(.capsule)
            }
        }
        .padding(.leading, 44)
    }

    @ViewBuilder private func voiceSection(_ id: String, session: String) -> some View {
        let phase = store.voice.phase
        VStack(alignment: .leading, spacing: 6) {
            if phase.partyID == session {
                Text(Self.voiceNote(phase))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let status = phase.status {
                    ForEach(status.members) { member in
                        voiceMember(member)
                    }
                }
                if phase.status != nil {
                    HStack(spacing: 8) {
                        stopButton(.voiceMute) {
                            store.send(.muteVoice(!(phase.status?.microphoneMuted ?? false)))
                        } label: {
                            Label(
                                phase.status?.microphoneMuted == true
                                    ? "Unmute"
                                    : "Mute",
                                systemImage: phase.status?.microphoneMuted == true
                                    ? "mic.slash.fill"
                                    : "mic.fill"
                            )
                            .font(.callout.weight(.medium))
                        }
                        .focusBorderShape(.capsule)
                        stopButton(.voiceLeave) {
                            focus = .refresh
                            store.send(.leaveVoice)
                        } label: {
                            Label("Leave voice chat", systemImage: "phone.down.fill")
                                .font(.callout.weight(.medium))
                        }
                        .focusBorderShape(.capsule)
                    }
                    .id(Self.voiceControlsID)
                }
            } else if store.voiceAvailable, phase.visit == nil {
                if case .ended(let problem?) = phase {
                    Text(Self.problemNote(problem))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                stopButton(.joinVoice(id)) {
                    voiceHandoff = .voiceMute
                    store.send(.joinVoice(session))
                } label: {
                    Label("Join voice chat on this Mac", systemImage: "headphones")
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                }
                .focusBorderShape(.capsule)
            }
        }
        .padding(.leading, 44)
    }

    private func voiceMember(_ member: PartyVoiceMember) -> some View {
        HStack(spacing: 8) {
            Image(systemName: member.muted
                ? "mic.slash"
                : (member.talking
                    ? "waveform"
                    : "person.fill"))
                .foregroundStyle(member.talking
                    ? Palette.accent
                    : .secondary)
                    .frame(width: 18)
                    .accessibilityHidden(true)
            Text(member.isYou
                ? "You"
                : (member.onlineID.isEmpty
                    ? "Party member"
                    : member.onlineID))
                .font(.callout)
            Spacer()
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(Self.memberState(member))
    }

    /// What a member's voice row says to assistive technologies.
    ///
    /// - Parameter member: The member.
    /// - Returns: Their state in words.
    static func memberState(_ member: PartyVoiceMember) -> String {
        if member.muted {
            return "Muted"
        }
        if member.talking {
            return "Talking"
        }
        return member.heard
            ? "Connected"
            : "Not connected"
    }

    /// The line above the voice chat's members.
    ///
    /// - Parameter phase: Where the voice chat is.
    /// - Returns: The line.
    static func voiceNote(_ phase: PartyVoiceMachine.Phase) -> String {
        switch phase {
        case .requestingPermission:
            return "Waiting for microphone access"
        case .joining(_, _, let status):
            return status.stage == .connecting
                ? "Connecting to the party's voice chat"
                : "Joining the party"
        case .live:
            return "In voice chat on this Mac, through PlayStation Network's voice server"
        case .leaving:
            return "Leaving the voice chat"
        case .off, .ended:
            return ""
        }
    }

    /// Why the last voice chat ended, in words.
    ///
    /// - Parameter problem: The problem.
    /// - Returns: The line.
    static func problemNote(_ problem: PartyVoiceProblem) -> String {
        switch problem {
        case .unavailable:
            "Voice chat isn't available on this Mac."
        case .signedOut:
            "Sign in to PlayStation Network again to join voice chat."
        case .microphoneDenied:
            "Allow chiaki-ng to use the microphone in System Settings to join voice chat."
        case .joinRefused:
            "PlayStation Network didn't let you join this party."
        case .partyUnreadable, .bridgeRefused, .connectionFailed:
            "Couldn't connect to the party's voice chat. Try again."
        case .connectionLost:
            "The voice chat connection was lost."
        case .timeout:
            "The voice chat didn't answer in time. Try again."
        case .partyEnded:
            "The party ended."
        case .leaveIncomplete:
            "You left the voice chat, but PlayStation Network may show you in the party for a while."
        }
    }

    private func joinTitle(session: String, console: PSNAlertsFeature.PartyConsole) -> Text {
        if case .joining(session, console.hardwareID, _) = store.homeJoin {
            return Text(.notificationsPanelJoining)
        }
        return consoles.count > 1
            ? Text(verbatim: console.name)
            : Text(.notificationsPanelJoinOn(console: console.name))
    }

    private func playOnTitle(_ console: HardwareID) -> LocalizedStringResource {
        guard let name = consoles.first(where: { $0.hardwareID == console })?.name else {
            return .notificationsPanelPlayOnYourConsole
        }
        return .notificationsPanelPlayOn(console: name)
    }

    /// The line under an invitation's Join buttons about its latest join on a PS5.
    ///
    /// - Parameters:
    ///   - join: Where the latest home PS5 join stands.
    ///   - session: The party or game session shown.
    ///   - game: Whether the invitation is to a game rather than a party.
    ///   - consoles: The consoles offered.
    /// - Returns: The line, or `nil` when the latest join is about another session or none was asked for.
    static func joinNote(
        _ join: PSNAlertsFeature.HomeJoin,
        session: String,
        game: Bool,
        consoles: [PSNAlertsFeature.PartyConsole]
    ) -> LocalizedStringResource? {
        guard join.session == session else {
            return nil
        }
        let name = { (console: HardwareID) in
            consoles.first { $0.hardwareID == console }?.name
                ?? String(localized: .notificationsPanelYourConsole)
        }
        switch join {
        case .idle, .joining:
            return nil
        case .joined(_, let console):
            return game
                ? .notificationsHomeJoinJoinedGame(console: name(console))
                : .notificationsHomeJoinJoinedParty(console: name(console))
        case let .failed(_, console, failure):
            switch failure {
            case .sessionEnded, .cannotJoin, .full, .alreadyJoined:
                return game
                    ? .notificationsHomeJoinCannotJoinGame
                    : .notificationsHomeJoinCannotJoinParty
            case .rejected:
                return game
                    ? .notificationsHomeJoinRejectedGame(console: name(console))
                    : .notificationsHomeJoinRejectedParty(console: name(console))
            case .failed:
                return game
                    ? .notificationsHomeJoinFailedGame(console: name(console))
                    : .notificationsHomeJoinFailedParty(console: name(console))
            case .noCloudConsole, .consoleUnavailable:
                return .notificationsHomeJoinUnreachable(console: name(console))
            case .timedOut:
                return .notificationsHomeJoinTimedOut(console: name(console))
            case .signedOut, .auth:
                return .notificationsHomeJoinSignedOut
            case .unavailable, .cancelled:
                return .notificationsHomeJoinUnavailable
            }
        }
    }

    private func entry(_ item: PSNAlertsFeature.Item, mutes: Bool) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: Self.symbol(of: item))
                .font(.body.weight(.semibold))
                .frame(width: 32, height: 32)
                .background(Palette.accent.opacity(0.22), in: .circle)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.notice.title).font(.headline).lineLimit(2)
                ForEach(Self.details(of: item), id: \.self) { line in
                    Text(line)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if Self.replies(item) {
                stopButton(.reply(item.id)) {
                    returnFocus = .reply(item.id)
                    store.send(.reply(item.id))
                } label: {
                    Text(.notificationsPanelReply).font(.callout.weight(.medium))
                }
                .focusBorderShape(.capsule)
                .accessibilityLabel(.notificationsPanelReplyTo(sender: item.sender))
            }
            if mutes {
                let muted = store.alertSettings.isMuted(item.sender)
                stopButton(.mute(item.id)) {
                    store.send(.setMuted(item.sender, !muted))
                } label: {
                    Text(muted
                        ? LocalizedStringResource.notificationsPanelUnmute
                        : .notificationsPanelMute)
                        .font(.callout.weight(.medium))
                }
                .focusBorderShape(.capsule)
                .accessibilityLabel(muted
                    ? LocalizedStringResource.notificationsPanelUnmuteSender(sender: item.sender)
                    : .notificationsPanelMuteSender(sender: item.sender))
            }
        }
    }

    /// The symbol beside an entry.
    ///
    /// - Parameter item: The entry.
    /// - Returns: The SF Symbol name.
    static func symbol(of item: PSNAlertsFeature.Item) -> String {
        switch item.kind {
        case .invitation:
            "person.badge.plus"
        case .party:
            "person.2.fill"
        case .message:
            "message.fill"
        }
    }

    /// The line about macOS notifications: why the app asks, or how to turn them back on.
    ///
    /// - Parameter permission: Whether macOS shows the app's alerts, or `nil` before it was checked.
    /// - Returns: The line, or `nil` when there is nothing to say.
    static func systemAlertsNote(
        _ permission: PlatformClient.NotificationPermission?
    ) -> LocalizedStringResource? {
        switch permission {
        case .notAsked:
            .notificationsPanelSystemAlertsNotAsked
        case .denied:
            .notificationsPanelSystemAlertsDenied
        case .allowed, nil:
            nil
        }
    }

    /// The lines under an entry's title: the session's name, how many times its sender asked, and when.
    ///
    /// - Parameter item: The entry.
    /// - Returns: The lines.
    static func details(of item: PSNAlertsFeature.Item) -> [String] {
        var lines: [String] = []
        if !item.notice.detail.isEmpty {
            lines.append(item.notice.detail)
        }
        if item.repeats > 1 {
            lines.append(String(localized: item.isInvitation
                    ? .notificationsPanelInvitedTimes(count: item.repeats)
                    : .notificationsPanelSentMessages(count: item.repeats)))
        }
        lines.append(item.arrived.formatted(.relative(presentation: .named)))
        return lines
    }

    private var switches: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(.notificationsPanelAlertMeAbout).font(.callout.weight(.semibold))
            switchRow(
                .notificationsPanelInvitations,
                isOn: store.alertSettings.invitations,
                stop: .invitations
            ) {
                store.send(.setInvitations(!store.alertSettings.invitations))
            }
            switchRow(.notificationsPanelMessages, isOn: store.alertSettings.messages, stop: .messages) {
                store.send(.setMessages(!store.alertSettings.messages))
            }
        }
    }

    private var mutedSenders: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(.notificationsPanelMuted).font(.callout.weight(.semibold))
            ForEach(store.muted, id: \.self) { sender in
                HStack {
                    Text(sender).font(.callout)
                    Spacer()
                    stopButton(.unmute(sender)) {
                        store.send(.setMuted(sender, false))
                    } label: {
                        Text(.notificationsPanelUnmute).font(.callout.weight(.medium))
                    }
                    .focusBorderShape(.capsule)
                    .accessibilityLabel(.notificationsPanelUnmuteSender(sender: sender))
                }
            }
        }
    }

    private func switchRow(
        _ title: LocalizedStringResource,
        isOn: Bool,
        stop: Focus,
        action: @escaping () -> Void
    ) -> some View {
        FocusButton(action: action) {
            HStack(spacing: 8) {
                PSNAlertsCheckbox(isOn: isOn)
                Text(title)
            }
            .padding(.vertical, 2)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .focusHighlightShape(.roundedRectangle(6))
        .menuFocused($focus, equals: stop)
        .environment(\.menuMove) { direction in
            move(from: stop, direction)
        }
        .accessibilityLabel(title)
        .accessibilityValue(isOn
            ? LocalizedStringResource.commonOn
            : .commonOff)
            .accessibilityAddTraits(.isToggle)
    }

    private func stopButton(
        _ stop: Focus,
        action: @escaping () -> Void,
        @ViewBuilder label: () -> some View
    ) -> some View {
        let content = label()
        return FocusButton(action: action) {
            content
        }
        .glassControlStyle()
        .menuFocused($focus, equals: stop)
        .environment(\.menuMove) { direction in
            move(from: stop, direction)
        }
    }

    private func move(from current: Focus, _ direction: MenuMoveDirection) {
        if let next = Self.move(from: current, in: rows, direction) {
            focus = next
        }
    }
}

/// The checkbox drawn in a Notifications panel switch row: the app's accent box, filled when on.
private struct PSNAlertsCheckbox: View {
    /// Whether the switch is on.
    let isOn: Bool

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(
                    isOn
                        ? Palette.accent
                        : Color.primary.opacity(0.08)
                )
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .strokeBorder(
                    isOn
                        ? Color.clear
                        : Color.primary.opacity(0.3),
                    lineWidth: 1
                )
            if isOn {
                Image(systemName: "checkmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.black)
            }
        }
        .frame(width: 16, height: 16)
        .accessibilityHidden(true)
    }
}
