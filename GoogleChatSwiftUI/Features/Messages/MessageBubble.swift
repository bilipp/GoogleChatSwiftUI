import SwiftUI

/// A single message rendered as a chat bubble.
///
/// Own messages sit right with an accent fill; others sit left with a neutral fill
/// and an avatar. Consecutive messages from one sender collapse into a block —
/// only the first shows an avatar and name, and only the last gets a tail — which
/// is what makes a long conversation scannable.
struct MessageBubble: View {
    @Environment(ChatSessionModel.self) private var session
    @Environment(\.openDirectMessage) private var openDirectMessage
    @Environment(\.openChatMessage) private var openChatMessage

    let message: CachedMessage
    /// Directory profile for the sender, when one has been resolved.
    let sender: UserProfile?
    /// Display names of the people this message mentions, keyed by user resource name.
    ///
    /// Both halves are needed: the name is what gets highlighted in Chat's plain copy
    /// of the body, and the resource name is how its formatted copy refers to them.
    let mentions: [String: String]
    /// Who can be mentioned in this conversation, so an edit can re-encode the names
    /// in the draft. Without it, correcting a typo in a message that mentions someone
    /// posts their name back as prose and quietly un-mentions them.
    var mentionCandidates: [MentionCandidate] = []
    let isOwn: Bool
    let isFirstInGroup: Bool
    let isLastInGroup: Bool
    /// True while this is the message a followed link, a search hit or a quote sent the
    /// reader to — see ``MessageHighlight``.
    var isHighlighted: Bool = false
    let spaceName: String
    /// Replies beneath this message's thread. Zero in unthreaded spaces.
    var threadReplyCount: Int = 0
    /// How many of those replies are unread.
    var newReplyCount: Int = 0
    /// The message this one quotes, resolved by the caller — a reply's line of context or a
    /// message forwarded in from elsewhere. Nil when it quotes nothing.
    var quoted: QuotedContent?
    /// Non-nil only in threaded spaces, where a thread pane makes sense.
    var onOpenThread: (() -> Void)?
    /// Starts an inline reply to this message. Nil where the surface has no composer
    /// to aim one at.
    var onReply: (() -> Void)?
    /// Jumps to the message a *reply* quotes. Nil where it is not reachable from here.
    ///
    /// A forward does not use this: its original is in another conversation, which only the
    /// sidebar can open — see ``OpenChatMessageAction``.
    var onOpenQuoted: (() -> Void)?
    /// Set in the thread inspector, which is far narrower than the main transcript.
    var isCompact: Bool = false

    @State private var isEditing = false
    @State private var isEmojiPickerPresented = false
    @State private var draft = ""
    @State private var isNamingApp = false
    @State private var appNameDraft = ""
    @State private var isConfirmingThreadDelete = false

    /// The opposite-side gutter that keeps own and other messages visibly aligned to
    /// their sides. In a narrow pane a fixed 48pt gutter eats the text instead.
    private var gutter: CGFloat { isCompact ? 12 : 48 }
    private var maxBubbleWidth: CGFloat { isCompact ? 380 : 520 }
    /// Cards need more room than prose; a 520pt cap makes multi-column cards unusable.
    private var maxContentWidth: CGFloat { isCompact ? 380 : 560 }

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            if isOwn {
                Spacer(minLength: gutter)
            } else {
                // Reserve the avatar's width on continuation rows so bubbles in a
                // block stay flush with each other.
                avatarSlot
            }

            VStack(alignment: isOwn ? .trailing : .leading, spacing: 2) {
                if isFirstInGroup && !isOwn {
                    senderLine
                }

                // Pins are shared with the whole space, so the marker sits outside the
                // bubble where it reads as a fact about the message, not part of it.
                if isPinned {
                    Label("Pinned", systemImage: "pin.fill")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                }

                if isEditing {
                    editor
                } else if !message.displayText.isEmpty || replyPreview != nil {
                    bubble
                }

                // Outside the bubble for the reason cards are, and immediately after the
                // comment the forwarder wrote: what they said comes first, then what they
                // sent on. See ``ForwardedMessageCard``.
                if let forwarded = quoted?.forwarded {
                    ForwardedMessageCard(
                        forwarded: forwarded,
                        onOpenOriginal: openForwardedOriginal(forwarded),
                        isCompact: isCompact
                    )
                    .contextMenu { contextMenu }
                }

                // Cards render outside the bubble: they carry their own surface and
                // border, and nesting them in a coloured bubble reads as two boxes.
                ForEach(Array(cards.enumerated()), id: \.offset) { _, card in
                    CardView(card: card)
                        .contextMenu { contextMenu }
                }

                ForEach(Array(richLinks.enumerated()), id: \.offset) { _, link in
                    RichLinkChip(link: link)
                }

                // Drive links Chat left as plain text. The URL stays tappable in the
                // bubble above; this adds the same preview an annotated link gets.
                ForEach(bareDriveLinks, id: \.fileID) { link in
                    DriveLinkChip(fileID: link.fileID, url: link.url)
                }

                // A GIF-only message has no bubble — `displayText` is empty for one, the
                // same as for a card — so the context menu is attached here as well. It is
                // otherwise unreachable, and with it goes every way to reply to, react to
                // or delete a message that is nothing but a GIF.
                if !message.attachedGifURIs.isEmpty {
                    AttachedGifList(uris: message.attachedGifURIs, isOwn: isOwn)
                        .contextMenu { contextMenu }
                }

                // Gated on the stored count rather than on the relationship: the
                // count comes off the message row already in memory, and the
                // overwhelming majority of messages have no attachments at all, so this
                // is the difference between touching the relationship on every row and
                // touching it only where there is something to draw.
                if message.attachmentCount > 0, !message.attachments.isEmpty {
                    AttachmentList(
                        attachments: message.attachments.map(\.display),
                        isOwn: isOwn
                    )
                }

                // Everything below is height-stable: nothing appears on hover, because
                // revealing controls inline reflows every message beneath the cursor.
                // The hover-only actions live in the context menu instead.
                if !message.reactions.isEmpty {
                    ReactionBar(
                        messageName: message.name,
                        reactions: message.reactions,
                        suggestions: session.recentEmoji.suggestions
                    ) { emoji in
                        Task { await session.toggleReaction(emoji, on: message.name) }
                    }
                }

                if threadReplyCount > 0, let onOpenThread {
                    threadRepliesButton(onOpenThread)
                }

                if isLastInGroup {
                    metadata
                }

                if let reason = message.sendFailureReason {
                    failureBanner(reason)
                }
            }
            .frame(maxWidth: message.hasCards ? maxContentWidth : maxBubbleWidth,
                   alignment: isOwn ? .trailing : .leading)

            if !isOwn { Spacer(minLength: gutter) }
        }
        .frame(maxWidth: .infinity, alignment: isOwn ? .trailing : .leading)
        .padding(.vertical, isFirstInGroup ? 4 : 1)
        // Around the whole row rather than the bubble: the band has to be findable by
        // someone scanning the transcript for it, and the row is what spans the pane.
        .messageHighlight(isHighlighted)
        // Deliberately not `.combine`: combining children replaces the selectable
        // Text with a single synthetic element and drag-selection stops working.
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilityDescription)
        .alert("Name this app", isPresented: $isNamingApp) {
            TextField("App name", text: $appNameDraft)
            Button("Save", action: saveAppName)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(
                """
                Google Chat gives out no names for apps and webhooks, so this one has \
                to come from you. It will be used everywhere this sender appears.
                """
            )
        }
        .alert("Delete this message and its replies?", isPresented: $isConfirmingThreadDelete) {
            Button("Delete Thread", role: .destructive) {
                Task { await session.delete(messageName: message.name, force: true) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(threadDeleteWarning)
        }
    }

    // MARK: - Deleting

    /// Deletes the message, asking first when a thread would go with it.
    ///
    /// Chat will not leave a thread's replies without the message that started them,
    /// so that delete is all-or-nothing — and the "all" reaches other people's replies.
    /// The cached count catches the usual case before a request is even sent; the
    /// server catches the rest, since a thread can hold replies this client never
    /// fetched, and refuses with a precondition failure rather than deleting.
    private func deleteMessage() async {
        guard cascadingReplyCount == 0 else {
            isConfirmingThreadDelete = true
            return
        }
        if await session.delete(messageName: message.name) == .needsThreadConfirmation {
            isConfirmingThreadDelete = true
        }
    }

    /// Replies that deleting this message would take with it, as far as the cache knows.
    private var cascadingReplyCount: Int {
        guard !message.isThreadReply, let thread = message.thread else { return 0 }
        // The stored tally, which counts exactly this — non-deleted replies, excluding
        // the root — and is maintained by `ChatStore.recomputeTallies` on every path
        // that changes a thread's contents. Walking `thread.messages` for it faulted
        // the whole thread in to produce a number already sitting on the row.
        return thread.replyCount
    }

    private var threadDeleteWarning: String {
        let count = cascadingReplyCount
        guard count > 0 else {
            return """
                This message starts a thread. Deleting it deletes every reply beneath \
                it too, including other people's.
                """
        }
        let replies = count == 1 ? "1 reply" : "\(count) replies"
        return "\(replies) beneath it will be deleted too, including other people's."
    }

    // MARK: - Pieces

    /// The quote drawn inside the bubble, which is a reply's and only a reply's. A forward
    /// gets a block of its own beneath — see ``QuotedContent``.
    private var replyPreview: QuotedMessagePreview? { quoted?.replyPreview }

    /// Where a click on the forwarded block's header should go, or nil where the forward
    /// named no source space and there is therefore nothing to aim at.
    ///
    /// Whether the space is one this account can *reach* is settled later, by the sidebar:
    /// only it can look, and looking per row while scrolling would be a fetch per frame.
    /// So the action is offered on the strength of a named source and declines out loud if
    /// it turns out to lead nowhere.
    private func openForwardedOriginal(_ forwarded: ForwardedMessage) -> (() -> Void)? {
        guard let space = forwarded.sourceSpaceName else { return nil }
        return { openChatMessage(forwarded.messageName, in: space) }
    }

    /// Who posted, by the rules in ``SenderIdentity`` — which are not obvious, and have
    /// to match the thread list, search and quotes.
    private var identity: SenderIdentity {
        SenderIdentity(message: message, sender: sender)
    }

    /// Who a click on this sender should open a chat with, or nil where there is nobody
    /// to open one with.
    ///
    /// Your own messages are out because a DM with yourself is not what the click means.
    /// Apps are out for a harder reason: Chat has no `findDirectMessage` for one and
    /// will not set up a membership for a non-human, so the DM with an app exists only
    /// if the app was installed — there is nothing this app could open.
    private var messageablePeer: String? {
        guard !isOwn, !identity.isApp else { return nil }
        return message.senderName
    }

    /// What to call the person in the tooltip and the menu. Not `identity.name`, whose
    /// placeholder would produce "Message Unknown" for a colleague the directory has
    /// simply not answered for yet — the chat can still be opened, so the wording
    /// stops claiming to know who it is with.
    private var messageableName: String {
        identity.resolvedName ?? "this person"
    }

    /// The name above the first bubble of a block, tagged when an app posted.
    ///
    /// The tag is what the web client shows too, and it earns its space: these messages
    /// are notifications from a system, and reading one as something a colleague said
    /// changes what it means.
    private var senderLine: some View {
        HStack(spacing: 4) {
            Text(identity.name)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            if identity.isApp {
                Text("APP")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 3)
                    .padding(.vertical, 1)
                    .overlay {
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .stroke(.tertiary, lineWidth: 0.5)
                    }
            }
        }
        .padding(.leading, 4)
        .opensDirectMessage(with: messageablePeer, named: messageableName)
    }

    @ViewBuilder
    private var avatarSlot: some View {
        if isFirstInGroup {
            // The resolved name rather than `identity.name`: an avatar showing "A" for
            // "App" would be inventing an initial for a sender that has no name.
            Avatar(
                name: identity.resolvedName,
                photoURL: identity.photoURL,
                isApp: identity.isApp
            )
            .opensDirectMessage(with: messageablePeer, named: messageableName)
        } else {
            Color.clear.frame(width: 28, height: 1)
        }
    }

    /// Cards render outside the bubble, and smart chips beneath it. Both come through
    /// ``DecodedMessageContent`` rather than off the message, so the JSON behind them is
    /// decoded once per payload instead of once per body evaluation.
    private var cards: [ChatCard] { DecodedMessageContent.cards(of: message) }

    private var richLinks: [RichLinkMetadata] { DecodedMessageContent.richLinks(of: message) }

    private var bareDriveLinks: [DriveFileLink] {
        DecodedMessageContent.bareDriveLinks(of: message)
    }

    /// Which of Chat's two copies of this body to render — see
    /// ``ChatTextRenderer/body(formatted:plain:mentions:)``.
    private var messageBody: ChatMessageBody {
        ChatTextRenderer.body(
            formatted: message.formattedText,
            plain: message.text,
            mentions: mentions
        )
    }

    /// Mention highlighting matches on display name, so the sender's own directory
    /// entry is irrelevant here — only the mentioned users' names matter.
    private var renderedBlocks: [ChatBlock] {
        guard !message.isDeleted, !messageBody.isEmpty else {
            return [.paragraph(AttributedString(message.displayText))]
        }
        return RenderedChatText.blocks(messageBody, mentions: mentions, isOwn: isOwn)
    }

    private var bubble: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Above the reply's own text, as in the web client: the quote is what the
            // message is answering, so it has to be read first.
            if let replyPreview {
                QuotedMessageChip(
                    preview: replyPreview,
                    isOwn: isOwn,
                    onOpen: onOpenQuoted
                )
            }

            if !message.displayText.isEmpty {
                FormattedMessageText(blocks: renderedBlocks, isOwn: isOwn)
                    .font(.body)
                    .italic(message.isDeleted)
                    .foregroundStyle(foreground)
                    // Selectable text claims right-click for the system's own text menu,
                    // so our menu is reachable from the padding around it rather than
                    // the glyphs. The two cannot coexist on one view; selection wins
                    // here because reading and quoting part of a message matters more
                    // than menu reach.
                    .textSelection(.enabled)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(background, in: shape)
        // Without an explicit hit shape the padding is not hit-testable, and
        // right-clicks fall straight through the bubble.
        .contentShape(shape)
        .contextMenu { contextMenu }
        .opacity(message.isPending ? 0.55 : 1)
        .popover(isPresented: $isEmojiPickerPresented, arrowEdge: .bottom) {
            EmojiPicker { emoji in
                isEmojiPickerPresented = false
                Task { await session.toggleReaction(emoji, on: message.name) }
            }
        }
    }

    /// Square off the inner corner on the sender's side so a run of messages reads
    /// as one block rather than a stack of separate pills.
    private var shape: UnevenRoundedRectangle {
        let tight: CGFloat = 5
        let round: CGFloat = 16
        return UnevenRoundedRectangle(
            topLeadingRadius: isOwn ? round : (isFirstInGroup ? round : tight),
            bottomLeadingRadius: isOwn ? round : (isLastInGroup ? round : tight),
            bottomTrailingRadius: isOwn ? (isLastInGroup ? round : tight) : round,
            topTrailingRadius: isOwn ? (isFirstInGroup ? round : tight) : round
        )
    }

    private var background: AnyShapeStyle {
        if message.isDeleted { return AnyShapeStyle(.quaternary) }
        return isOwn
            ? AnyShapeStyle(Color.accentColor.gradient)
            : AnyShapeStyle(.quinary)
    }

    private var foreground: Color {
        if message.isDeleted { return .secondary }
        return isOwn ? .white : .primary
    }

    private var metadata: some View {
        HStack(spacing: 4) {
            if message.isPending {
                Image(systemName: "clock")
                Text("Sending")
            } else if let created = message.createTime {
                Text(created.formatted(date: .omitted, time: .shortened))
            }
            if wasEdited {
                Text("· edited")
            }
        }
        .font(.caption2)
        .foregroundStyle(.tertiary)
        .padding(.horizontal, 4)
    }

    private var isPinned: Bool {
        session.isMessagePinned(message.name)
    }

    private var wasEdited: Bool {
        guard let updated = message.lastUpdateTime, let created = message.createTime else {
            return false
        }
        return updated.timeIntervalSince(created) > 1
    }

    private var editor: some View {
        VStack(alignment: .trailing, spacing: 6) {
            TextField("Edit message", text: $draft, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(1...10)
                .frame(minWidth: 260)
            HStack {
                Button("Save", action: saveEdit)
                    .keyboardShortcut(.return, modifiers: [])
                Button("Cancel", role: .cancel) { isEditing = false }
                    .keyboardShortcut(.escape, modifiers: [])
            }
            .controlSize(.small)
        }
    }

    /// Shown only when a thread actually exists, since a reply count is real
    /// information rather than an affordance. Starting a new thread is a context-menu
    /// action so it costs no vertical space.
    private func threadRepliesButton(_ open: @escaping () -> Void) -> some View {
        Button(action: open) {
            HStack(spacing: 4) {
                Image(systemName: "bubble.left.and.bubble.right.fill")
                    .font(.caption2)
                Text(threadReplyCount == 1 ? "1 reply" : "\(threadReplyCount) replies")
                    .font(.caption.weight(newReplyCount > 0 ? .semibold : .medium))
                // The unread replies are behind this button and nowhere else on
                // screen, so the count belongs where the way in is.
                if newReplyCount > 0 {
                    Text("\(newReplyCount) new")
                        .font(.caption2.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.accentColor, in: .capsule)
                }
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.accentColor)
        .padding(.top, 1)
        .accessibilityLabel(threadButtonDescription)
    }

    private var threadButtonDescription: String {
        let replies = "Open thread, \(threadReplyCount) replies"
        guard newReplyCount > 0 else { return replies }
        return "\(replies), \(newReplyCount) unread"
    }

    private func failureBanner(_ reason: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text("Not sent")
            Button("Retry") {
                Task {
                    await session.retrySend(
                        messageName: message.name,
                        text: message.text ?? "",
                        in: spaceName
                    )
                }
            }
            Button("Discard", role: .destructive) {
                Task { await session.discardFailedMessage(named: message.name) }
            }
        }
        .font(.caption)
        .controlSize(.small)
        .help(reason)
    }

    @ViewBuilder
    private var contextMenu: some View {
        // Continuation rows show no inline timestamp, so the menu carries the full
        // one — otherwise the exact time of most messages would be unreachable.
        if let created = message.createTime {
            Text(created.formatted(date: .abbreviated, time: .standard))
        }

        if !message.isDeleted && !message.isPending {
            Menu("Add Reaction") {
                ForEach(session.recentEmoji.suggestions, id: \.self) { emoji in
                    Button(session.emojiLabel(emoji)) {
                        Task { await session.toggleReaction(emoji, on: message.name) }
                    }
                }
                Divider()
                // A context menu can't host the grid picker, so this opens it as a
                // popover anchored on the bubble.
                Button("More…") { isEmojiPickerPresented = true }
            }

            // Two kinds of reply, listed in the order they cost the reader: quoting
            // answers one message in the conversation everyone is already reading,
            // while a thread moves the discussion somewhere they have to go and find.
            //
            // Both are inside the gate above for the same reason reactions are: a
            // quote has to name the message it answers, and a message still in flight
            // has no server-assigned name to give.
            if let onReply {
                Button("Reply", systemImage: "arrowshape.turn.up.left") { onReply() }
            }

            if let onOpenThread {
                Button(
                    threadReplyCount > 0 ? "Open Thread" : "Reply in Thread",
                    systemImage: "bubble.left.and.bubble.right"
                ) {
                    onOpenThread()
                }
            }

            Button(
                isPinned ? "Unpin" : "Pin for Everyone",
                systemImage: isPinned ? "pin.slash" : "pin"
            ) {
                let pin = !isPinned
                Task { await session.setMessagePinned(pin, messageName: message.name) }
            }
        }

        // The discoverable half of this: clicking the avatar or the name does the same
        // thing, but nothing on screen says so until the cursor is already over one.
        // Outside the gate above on purpose — this is about the person, not the
        // message, so it stays available on a deleted one.
        if let peer = messageablePeer {
            Divider()
            Button("Message \(messageableName)", systemImage: "bubble.left") {
                openDirectMessage(peer)
            }
        }

        Divider()

        Button("Copy Text") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(message.summaryText, forType: .string)
        }

        // Absent rather than disabled for a message still in flight: it has no
        // server-assigned name yet, so there is no link to copy for a second or two,
        // and a greyed-out row would be explaining a state that is already over.
        if let messageLink {
            Button("Copy Link") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(messageLink.absoluteString, forType: .string)
            }
            .help("Copy a chat.google.com link to this message")
        }

        // Absent for the same reason as the link above: the reminder's whole point is
        // the way back to the message, and one still in flight has no name to link to.
        if !message.isPending && !message.isDeleted {
            Button("Add to Reminders", systemImage: "checklist") {
                Task { await session.addToReminders(message, senderName: identity.name) }
            }
        }

        // Offered only for apps, because only apps need it: a colleague's name arrives
        // from the directory, while Chat will not say what an app is called under user
        // authentication and the People API has no entry for one. Without this the
        // sender of every webhook notification is permanently anonymous.
        if identity.isApp, message.senderName != nil {
            Divider()
            Button(identity.resolvedName == nil ? "Name This App…" : "Rename This App…") {
                appNameDraft = identity.resolvedName ?? ""
                isNamingApp = true
            }
        }

        // Chat permits editing and deleting only your own messages, so offering
        // these on someone else's would be a guaranteed 403.
        if isOwn && !message.isDeleted && !message.isPending {
            Divider()
            Button("Edit") {
                draft = ChatTextRenderer.editable(messageBody, mentions: mentions)
                isEditing = true
            }
            Button("Delete", role: .destructive) {
                Task { await deleteMessage() }
            }
        }
    }

    /// Chat's own permalink for this message.
    ///
    /// Built rather than fetched: no field on the `Message` resource carries it, and
    /// nothing in the API returns one. The shape is Chat's, though — see
    /// ``ChatDeepLink`` — so a link copied here opens the message in a colleague's
    /// browser, and back in this app when it comes home again.
    private var messageLink: URL? {
        guard !message.isPending else { return nil }
        return ChatDeepLink.messageURL(
            for: message.name,
            spaceURI: message.space?.spaceUri,
            spaceType: message.space?.spaceType
        )
    }

    /// Saves the edit, re-encoding whatever the draft still mentions.
    ///
    /// Chat renders a mention back into `text` as the plain name, so an edited message
    /// arrives here as "@Ada Lovelace" with the markup gone. Sending that back as-is
    /// would post it as prose, and the mention would disappear from a message that had
    /// one — visible to nobody, least of all the person who stopped being notified.
    /// The names are therefore encoded again on the way out, by the same rule the
    /// composer uses.
    ///
    /// The edit field itself offers no completion, so a *new* mention has to be typed
    /// out in full to be recognised.
    ///
    /// Compared against what the field was opened with rather than against `text`,
    /// since the draft starts from the formatted body: measuring an unchanged draft
    /// against the plain copy would call every formatted message edited and post its
    /// own markup back at it.
    private func saveEdit() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        isEditing = false
        let original = ChatTextRenderer.editable(messageBody, mentions: mentions)
        guard !text.isEmpty, text != original else { return }
        Task {
            await session.edit(
                messageName: message.name,
                newText: text,
                mentions: mentionCandidates
            )
        }
    }

    /// Stores the typed name against the sender rather than the message, so it names
    /// every message that app has posted and every one it posts next.
    ///
    /// An emptied field clears the name again, which is the only way back to the
    /// placeholder once one has been set.
    private func saveAppName() {
        guard let senderID = message.senderName else { return }
        let typed = appNameDraft
        Task { await session.setAppName(typed, for: senderID) }
    }

    private var accessibilityDescription: String {
        // Apps are called out, since the tag next to the name is not read aloud and
        // "Service said" is a different claim from "Service, app, posted".
        let who = isOwn
            ? "You"
            : (identity.isApp ? "\(identity.name), app" : identity.name)
        let time = message.createTime?.formatted(date: .omitted, time: .shortened) ?? ""
        // Said first, because it is why this row is the one being read: a band nobody
        // can see is no answer at all to "which message was meant".
        let mark = isHighlighted ? "The message you were sent to. " : ""
        // Stripped, because VoiceOver reading "asterisk shipped asterisk" aloud is
        // worse than losing the emphasis.
        return "\(mark)\(who) at \(time): \(RenderedChatText.plainText(message.summaryText))"
    }
}
