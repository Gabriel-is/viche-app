import SwiftUI

public struct RoomView: View {
    @Environment(\.palette) var p
    @Bindable var store: VicheStore
    let roomID: String
    @Binding var threadRoot: ThreadRef?
    @State var editing: Message?
    @State var showInfo = false
    @State var showPins = false
    @State var noMoreOlder = false
    @State var loadingEarlier = false

    public init(store: VicheStore, roomID: String, threadRoot: Binding<ThreadRef?>) {
        self.store = store; self.roomID = roomID; _threadRoot = threadRoot
    }

    var room: Room? { store.room(roomID) }

    public var body: some View {
        let list = store.timeline(room: roomID)
        let pending = store.pending(room: roomID)
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if list.count >= 50 && !noMoreOlder {
                        Button(loadingEarlier ? "Loading…" : "Show earlier messages") {
                            loadingEarlier = true
                            Task { noMoreOlder = !(await store.loadEarlier(room: roomID)); loadingEarlier = false }
                        }
                        .font(VFont.meta).frame(maxWidth: .infinity, minHeight: 44)
                        .disabled(loadingEarlier)
                        .accessibilityIdentifier("history.earlier")
                    }
                    if let r = room, list.isEmpty && pending.isEmpty {
                        Text(r.kind == .dm ? "This is the start of your conversation with \(r.title)." : "This is the start of \(r.title).")
                            .font(VFont.meta).foregroundStyle(p.tertiary).padding(20)
                    }
                    ForEach(Array(list.enumerated()), id: \.element.id) { i, m in
                        let grouped = i > 0 && list[i - 1].authorHandle == m.authorHandle && m.createdAt.timeIntervalSince(list[i - 1].createdAt) < 300 && list[i-1].card == nil
                        MessageRow(store: store, message: m, me: room?.yourHandle ?? "", grouped: grouped, canPost: room?.canPost ?? false,
                                   onThread: { threadRoot = ThreadRef(room: roomID, root: m.threadRoot ?? m.id) },
                                   onEdit: { editing = m })
                            .id(m.id)
                    }
                    ForEach(pending) { PendingRow(store: store, item: $0) }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(.vertical, 8)
            }
            .defaultScrollAnchor(.bottom)
            .onChange(of: list.last?.id) { _, _ in withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("bottom", anchor: .bottom) } }
            .onChange(of: pending.count) { _, _ in proxy.scrollTo("bottom", anchor: .bottom) }
        }
        .background(PageBackground())
        .safeAreaInset(edge: .bottom) {
            if let r = room {
                Composer(store: store, room: r, thread: nil, editing: $editing)
            }
        }
        .navigationTitle(room?.title ?? "")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if !(store.pins[roomID] ?? []).isEmpty {
                    Button { showPins = true } label: { Label("Pinned", systemImage: "pin") }
                }
                Button { showInfo = true } label: { Label("Conversation settings", systemImage: "info.circle") }
                    .accessibilityIdentifier("room.info")
            }
        }
        .task { await store.open(room: roomID) }
        .onDisappear { if store.visibleRoom == roomID { store.visibleRoom = nil } }
        .sheet(item: $threadRoot) { ref in
            NavigationStack { ThreadView(store: store, ref: ref) }
                #if os(macOS)
                .frame(minWidth: 480, minHeight: 560)
                #endif
        }
        .sheet(isPresented: $showInfo) {
            NavigationStack { RoomSettingsView(store: store, roomID: roomID) }
                #if os(macOS)
                .frame(minWidth: 520, minHeight: 600)
                #endif
        }
        .sheet(isPresented: $showPins) {
            NavigationStack { PinsView(store: store, roomID: roomID) }
                #if os(macOS)
                .frame(minWidth: 460, minHeight: 420)
                #endif
        }
        .overlay(alignment: .top) {
            if let b = store.banner {
                Text(b).font(VFont.meta).foregroundStyle(p.text).padding(10)
                    .background(RoundedRectangle(cornerRadius: 6).fill(p.elevated))
                    .padding(.top, 8)
                    .onTapGesture { store.banner = nil }
                    .task { try? await Task.sleep(nanoseconds: 4_000_000_000); store.banner = nil }
            }
        }
    }
}

/// The sender line: a person's handle is verified; an agent's name and model are only claimed.
public struct SenderLabel: View {
    @Environment(\.palette) var p
    let message: Message
    public init(message: Message) { self.message = message }

    public static func claimText(_ m: Message) -> String? {
        guard m.authorKind == .agent else { return nil }
        var parts = ["agent"]
        if let a = m.agentClaimed, !a.isEmpty { parts.append("\(a) (claimed)") }
        if let model = m.modelClaimed, !model.isEmpty { parts.append("\(model) (claimed)") }
        return parts.joined(separator: " · ")
    }

    public var body: some View {
        // One line when it fits; on a narrow phone the claim drops to its own line, never cut off.
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 6) { name; claim; time }
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 6) { name; time }
                claim
            }
        }
    }

    @ViewBuilder var name: some View {
        if message.authorKind == .agent {
            Image(systemName: "sparkle").font(.system(size: 11)).foregroundStyle(p.agent).accessibilityHidden(true)
        }
        Text(message.authorHandle).font(.system(size: 15, weight: .semibold)).foregroundStyle(message.authorKind == .agent ? p.agent : p.text)
    }

    @ViewBuilder var claim: some View {
        if let c = SenderLabel.claimText(message) {
            Text(c).font(VFont.label).foregroundStyle(p.tertiary).fixedSize()
                .accessibilityLabel("Agent. Name and model as the agent claims: \(c)")
        }
    }

    @ViewBuilder var time: some View {
        Text(message.createdAt.formatted(date: .omitted, time: .shortened)).font(VFont.caption).foregroundStyle(p.tertiary).fixedSize()
        if message.pinned { Image(systemName: "pin.fill").font(.system(size: 10)).foregroundStyle(p.accentText).accessibilityLabel("Pinned") }
    }
}

struct MessageRow: View {
    @Environment(\.palette) var p
    let store: VicheStore
    let message: Message
    let me: String
    var grouped = false
    var canPost = true
    var inThread = false
    var onThread: () -> Void = {}
    var onEdit: () -> Void = {}
    @State var hovering = false
    @State var confirmDelete = false

    static let quickReactions = ["👍", "❤️", "😂", "🎉", "👀", "✅"]

    var mine: Bool { message.authorHandle == me && message.authorKind == .person }
    var mentionsMe: Bool { message.mentions(handle: me) && !mine }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !grouped { SenderLabel(message: message).padding(.top, 6) }
            if message.deleted {
                Text("This message was deleted.").font(VFont.meta.italic()).foregroundStyle(p.tertiary)
            } else if let card = message.card {
                CardView(card: card, canTap: canPost) { action in Task { await store.cardTap(message, action: action) } }
            } else {
                Text(SafeText.render(message.body))
                    .font(VFont.body).foregroundStyle(p.text)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("message.body")
            }
            if message.editedAt != nil && !message.deleted {
                Text("(edited)").font(VFont.caption).foregroundStyle(p.tertiary)
            }
            if message.alsoInChannel && !inThread {
                Text("replied in a thread").font(VFont.caption).foregroundStyle(p.tertiary)
            }
            if !message.reactions.isEmpty {
                HStack(spacing: 6) {
                    ForEach(message.reactions, id: \.emoji) { r in
                        Button { Task { await store.toggleReaction(message, emoji: r.emoji) } } label: {
                            Text("\(r.emoji) \(r.count)").font(.system(size: 13, design: .monospaced))
                                .padding(.horizontal, 6).padding(.vertical, 3)
                                .foregroundStyle(r.mine ? p.accentText : p.secondary)
                                .background(RoundedRectangle(cornerRadius: 2).fill(r.mine ? p.accent.opacity(0.12) : p.surface))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(r.emoji) \(r.count)\(r.mine ? ", you reacted" : "")")
                    }
                }
            }
            if message.replyCount > 0 && !inThread {
                Button(action: onThread) {
                    HStack(spacing: 6) {
                        Text("\(message.replyCount) \(message.replyCount == 1 ? "reply" : "replies")").font(.system(size: 14, weight: .medium))
                            .foregroundStyle(p.accentText)
                        if let at = message.lastReplyAt { Text("last \(RelativeTime.short(at))").font(VFont.caption).foregroundStyle(p.tertiary) }
                    }
                    .frame(minHeight: 32)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("thread.open")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 2)
        .background(alignment: .leading) {
            if mentionsMe {
                HStack(spacing: 0) { p.accent.frame(width: 2); p.accent.opacity(0.06) }
            }
        }
        .contentShape(Rectangle())
        .contextMenu { if !message.deleted { menu } }
        // Deleting redacts for good, for everyone, so it asks once.
        .confirmationDialog("Delete this message for everyone?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { Task { await store.delete(message) } }
        } message: { Text("This can't be undone.") }
        #if os(macOS)
        .onHover { hovering = $0 }
        .overlay(alignment: .topTrailing) { if hovering && !message.deleted { hoverBar } }
        #endif
    }

    @ViewBuilder var menu: some View {
        if !inThread && message.threadRoot == nil {
            Button { onThread() } label: { Label("Reply in thread", systemImage: "bubble.left.and.bubble.right") }
        }
        Menu {
            ForEach(Self.quickReactions, id: \.self) { e in Button(e) { Task { await store.toggleReaction(message, emoji: e) } } }
        } label: { Label("React", systemImage: "face.smiling") }
        Button { copy(message.body) } label: { Label("Copy text", systemImage: "doc.on.doc") }
        Button { Task { await store.togglePin(message) } } label: { Label(message.pinned ? "Unpin" : "Pin", systemImage: message.pinned ? "pin.slash" : "pin") }
        if mine && message.card == nil {
            Button { onEdit() } label: { Label("Edit", systemImage: "pencil") }
            Button(role: .destructive) { confirmDelete = true } label: { Label("Delete", systemImage: "trash") }
        }
    }

    #if os(macOS)
    var hoverBar: some View {
        HStack(spacing: 2) {
            ForEach(Self.quickReactions.prefix(3), id: \.self) { e in
                Button(e) { Task { await store.toggleReaction(message, emoji: e) } }.buttonStyle(.borderless)
            }
            if !inThread && message.threadRoot == nil {
                Button { onThread() } label: { Image(systemName: "bubble.left") }.buttonStyle(.borderless).help("Reply in thread")
            }
        }
        .padding(4)
        .background(RoundedRectangle(cornerRadius: 4).fill(p.elevated))
        .padding(.trailing, 12)
    }
    #endif

    func copy(_ s: String) {
        #if os(iOS)
        UIPasteboard.general.string = s
        #else
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(s, forType: .string)
        #endif
    }
}

struct PendingRow: View {
    @Environment(\.palette) var p
    let store: VicheStore
    let item: PendingMessage
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(SafeText.render(item.body)).font(VFont.body).foregroundStyle(p.secondary)
            HStack(spacing: 10) {
                switch item.state {
                case .failed:
                    Text(item.failure ?? "Not sent.").font(VFont.caption).foregroundStyle(p.bad)
                    Button("Try again") { Task { await store.retry(item.id) } }.font(VFont.caption)
                    Button("Discard", role: .destructive) { Task { await store.discard(item.id) } }.font(VFont.caption)
                default:
                    Label(store.offline ? "Waiting for a connection" : "Sending…", systemImage: "clock")
                        .font(VFont.caption).foregroundStyle(p.tertiary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16).padding(.vertical, 6)
        .accessibilityIdentifier("pending.message")
    }
}

/// The message box: @mention suggestions, drafts, edit mode, and for a
/// thread the "Also send to channel" switch.
struct Composer: View {
    @Environment(\.palette) var p
    let store: VicheStore
    let room: Room
    let thread: String?
    @Binding var editing: Message?
    var closed = false
    @State var text = ""
    @State var alsoToChannel = false
    @FocusState var focused: Bool

    var suggestions: [Participant] {
        guard let q = Mentions.activeQuery(in: text) else { return [] }
        return Mentions.suggestions(for: q, among: store.mentionCandidates(room: room.id).filter { $0.handle != room.yourHandle })
    }

    var body: some View {
        VStack(spacing: 0) {
            if !suggestions.isEmpty {
                // A short list above the box (people first, then anyone's agents).
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(suggestions) { s in
                        Button { text = Mentions.complete(text, with: s.handle) } label: {
                            HStack(spacing: 8) {
                                Image(systemName: s.kind == .agent ? "sparkle" : "person").font(.system(size: 12)).frame(width: 16)
                                Text("@" + s.handle).font(.system(size: 15, weight: .medium))
                                if s.kind == .agent, let m = s.modelClaimed { Text("\(m) (claimed)").font(VFont.label).foregroundStyle(p.tertiary) }
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 14).frame(minHeight: 40)
                            .foregroundStyle(s.kind == .agent ? p.agent : p.text)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("mention.\(s.handle)")
                    }
                }
                .padding(.vertical, 4)
                .background(p.surface)
            }
            if let e = editing {
                HStack {
                    Text("Editing").font(VFont.label).foregroundStyle(p.accentText)
                    Text(SafeText.preview(e.body, limit: 60)).font(VFont.caption).foregroundStyle(p.tertiary).lineLimit(1)
                    Spacer()
                    Button("Cancel") { editing = nil; text = store.drafts.get(room: room.id, thread: thread) }.font(VFont.caption)
                }
                .padding(.horizontal, 14).padding(.top, 6)
            }
            if thread != nil && room.kind != .dm {
                Toggle(isOn: $alsoToChannel) {
                    Text("Also send to \(room.title)").font(VFont.meta).foregroundStyle(p.secondary)
                }
                .toggleStyle(.switch)
                .padding(.horizontal, 14).padding(.top, 6)
                .accessibilityIdentifier("thread.alsoToChannel")
            }
            HStack(alignment: .bottom, spacing: 8) {
                TextField(closed ? "This thread is closed" : room.canPost ? placeholder : "You can read but not post here", text: $text, axis: .vertical)
                    .lineLimit(1...6)
                    .textFieldStyle(.plain)
                    .font(VFont.body)
                    .padding(.horizontal, 12).padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 6).fill(p.surface))
                    .focused($focused)
                    .disabled(!room.canPost || closed)
                    .onSubmit(send)
                    .accessibilityIdentifier("composer.field")
                Button(action: send) {
                    Image(systemName: editing == nil ? "arrow.up" : "checkmark")
                        .font(.system(size: 16, weight: .bold))
                        .frame(width: 44, height: 44)
                        .foregroundStyle(canSend ? p.onAccent : p.tertiary)
                        .background(RoundedRectangle(cornerRadius: 6).fill(canSend ? p.accent : p.surface))
                }
                .buttonStyle(.plain)
                .disabled(!canSend)
                .keyboardShortcut(.return, modifiers: .command)
                .accessibilityLabel(editing == nil ? "Send" : "Save edit")
                .accessibilityIdentifier("composer.send")
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
        }
        .background(p.bg.opacity(0.97))
        .overlay(alignment: .top) { p.border.frame(height: 1) }
        .onAppear { text = store.drafts.get(room: room.id, thread: thread) }
        .onChange(of: text) { _, v in if editing == nil { store.saveDraft(v, room: room.id, thread: thread) } }
        .onChange(of: editing) { _, e in if let e { text = e.body; focused = true } }
    }

    var placeholder: String { thread == nil ? "Message \(room.title)" : "Reply in thread" }
    var canSend: Bool { room.canPost && !closed && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    func send() {
        guard canSend else { return }
        let t = text
        text = ""
        if let e = editing {
            editing = nil
            Task { await store.edit(e, body: t); text = store.drafts.get(room: room.id, thread: thread) }
        } else {
            let also = alsoToChannel
            alsoToChannel = false
            Task { await store.send(t, room: room.id, thread: thread, alsoToChannel: also) }
        }
    }
}

struct ThreadView: View {
    @Environment(\.palette) var p
    @Environment(\.dismiss) var dismiss
    @Bindable var store: VicheStore
    let ref: ThreadRef
    @State var editing: Message?

    var body: some View {
        let list = store.threads[ref.root] ?? []
        let room = store.room(ref.room)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(list.enumerated()), id: \.element.id) { i, m in
                    MessageRow(store: store, message: m, me: room?.yourHandle ?? "", canPost: room?.canPost ?? false, inThread: true, onEdit: { editing = m })
                    if i == 0 && list.count > 1 {
                        HStack { MonoLabel("\(list.count - 1) \(list.count == 2 ? "reply" : "replies")"); VStack { p.border.frame(height: 1) } }
                            .padding(.horizontal, 16).padding(.vertical, 8)
                    }
                }
                ForEach(store.pending(room: ref.room, thread: ref.root)) { PendingRow(store: store, item: $0) }
            }
            .padding(.vertical, 8)
        }
        .defaultScrollAnchor(.bottom)
        .background(PageBackground())
        .safeAreaInset(edge: .bottom) {
            if let room { Composer(store: store, room: room, thread: ref.root, editing: $editing, closed: list.first?.threadClosed ?? false) }
        }
        .navigationTitle("Thread")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        .task { await store.openThread(room: ref.room, root: ref.root) }
        .onDisappear { store.visibleThread = nil }
    }
}

struct PinsView: View {
    @Environment(\.palette) var p
    @Environment(\.dismiss) var dismiss
    let store: VicheStore
    let roomID: String
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                ForEach(store.pins[roomID] ?? []) { m in
                    MessageRow(store: store, message: m, me: store.room(roomID)?.yourHandle ?? "", inThread: true)
                }
            }
            .padding(.vertical, 8)
        }
        .background(PageBackground())
        .navigationTitle("Pinned")
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
    }
}
