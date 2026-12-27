import SwiftUI

public struct RoomListView: View {
    @Environment(\.palette) var p
    @Bindable var store: VicheStore
    @Binding var selection: String?
    @Binding var showSettings: Bool
    @Binding var showTraffic: Bool
    @State var query = ""
    @State var hits: [SearchHit] = []
    @State var showNew = false

    public init(store: VicheStore, selection: Binding<String?>, showSettings: Binding<Bool>, showTraffic: Binding<Bool>) {
        self.store = store; _selection = selection; _showSettings = showSettings; _showTraffic = showTraffic
    }

    var sections: [(String, [Room])] {
        let live = store.rooms.filter { !$0.archived }
        let order: (Room, Room) -> Bool = { ($0.lastMessage?.createdAt ?? .distantPast) > ($1.lastMessage?.createdAt ?? .distantPast) }
        return [
            ("Channels", live.filter { $0.kind == .channel }.sorted(by: order)),
            ("Direct messages", live.filter { $0.kind == .dm }.sorted(by: order)),
            ("Groups", live.filter { $0.kind == .group }.sorted(by: order)),
        ].filter { !$0.1.isEmpty }
    }

    public var body: some View {
        List(selection: $selection) {
            if store.offline {
                Label("Offline. Showing what was saved; messages send when you're back.", systemImage: "wifi.slash")
                    .font(VFont.caption).foregroundStyle(p.secondary).listRowBackground(Color.clear)
                    .accessibilityIdentifier("offline.banner")
            }
            if !query.isEmpty {
                Section { ForEach(hits) { hit in SearchRow(hit: hit).tag(hit.roomId) } } header: { MonoLabel("Search") }
            } else {
                ForEach(sections, id: \.0) { title, rooms in
                    Section {
                        ForEach(rooms) { r in
                            RoomRow(room: r, hasDraft: store.drafts.has(room: r.id), pending: store.outbox.contains { $0.roomId == r.id })
                                .tag(r.id)
                                .listRowBackground(selection == r.id ? p.surface : Color.clear)
                                .accessibilityIdentifier("room.\(r.title)")
                        }
                    } header: { MonoLabel(title) }
                }
                if !store.joinable.isEmpty {
                    Section {
                        ForEach(store.joinable.filter { j in !store.rooms.contains { $0.id == j.id } }) { j in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("#" + j.name).font(.system(size: 16)).foregroundStyle(p.text)
                                    if let t = j.topic { Text(t).font(VFont.meta).foregroundStyle(p.secondary).lineLimit(1) }
                                }
                                Spacer()
                                Button("Join") { Task { if let r = await store.join(j) { selection = r.id } } }
                                    .buttonStyle(.bordered)
                            }
                            .listRowBackground(Color.clear)
                        }
                    } header: { MonoLabel("Channels you can join") }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(PageBackground())
        .navigationTitle("Viche")
        .searchable(text: $query, prompt: "Search messages")
        .task(id: query) {
            guard !query.isEmpty else { hits = []; return }
            try? await Task.sleep(nanoseconds: 250_000_000)
            hits = await store.search(query)
        }
        .refreshable { await store.refresh() }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button { showNew = true } label: { Label("New conversation", systemImage: "square.and.pencil") }
                    .accessibilityIdentifier("new.conversation")
                if store.profile?.hasAgentTraffic == true {
                    Button { showTraffic = true } label: { Label("Agent traffic", systemImage: "point.3.connected.trianglepath.dotted") }
                        .accessibilityIdentifier("open.traffic")
                }
                Button { showSettings = true } label: { Label("Settings", systemImage: "gearshape") }
                    .accessibilityIdentifier("open.settings")
            }
        }
        .sheet(isPresented: $showNew) {
            NewConversationView(store: store) { room in selection = room.id }
        }
    }
}

struct RoomRow: View {
    @Environment(\.palette) var p
    let room: Room
    let hasDraft: Bool
    let pending: Bool

    var icon: String {
        switch room.kind { case .channel: return "number"; case .dm: return "person"; case .group: return "person.2" }
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: icon).font(.system(size: 13)).foregroundStyle(p.tertiary).frame(width: 16)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(room.kind == .channel ? room.name : room.title)
                        .font(.system(size: 16, weight: room.unread > 0 && !room.muted ? .semibold : .regular))
                        .foregroundStyle(room.muted ? p.secondary : p.text)
                        .lineLimit(1)
                    if room.muted { Image(systemName: "bell.slash").font(.system(size: 11)).foregroundStyle(p.tertiary).accessibilityLabel("Muted") }
                    Spacer(minLength: 4)
                    if let at = room.lastMessage?.createdAt {
                        Text(RelativeTime.short(at)).font(VFont.caption).foregroundStyle(p.tertiary)
                    }
                }
                HStack(spacing: 6) {
                    if pending {
                        Text("Sending…").font(VFont.meta).foregroundStyle(p.accentText)
                    } else if hasDraft {
                        Text("Draft").font(VFont.meta).foregroundStyle(p.accentText)
                    } else if let last = room.lastMessage {
                        Text("\(last.authorHandle): \(SafeText.preview(last.preview, limit: 90))")
                            .font(VFont.meta).foregroundStyle(p.secondary).lineLimit(1)
                    } else {
                        Text("No messages yet").font(VFont.meta).foregroundStyle(p.tertiary)
                    }
                    Spacer(minLength: 4)
                    if room.mentionsUnread > 0 {
                        CountBadge(room.mentionsUnread, strong: true)
                    } else if room.unread > 0 && !room.muted {
                        CountBadge(room.unread, strong: room.kind == .dm)
                    }
                }
            }
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }
}

struct SearchRow: View {
    @Environment(\.palette) var p
    let hit: SearchHit
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(hit.roomName).font(VFont.caption.weight(.semibold)).foregroundStyle(p.secondary)
                Text(hit.message.authorHandle).font(VFont.caption).foregroundStyle(p.tertiary)
                Spacer()
                Text(RelativeTime.short(hit.message.createdAt)).font(VFont.caption).foregroundStyle(p.tertiary)
            }
            Text(SafeText.preview(hit.message.body, limit: 160)).font(VFont.meta).foregroundStyle(p.text).lineLimit(2)
        }
        .padding(.vertical, 4)
    }
}

public enum RelativeTime {
    public static func short(_ d: Date, now: Date = Date()) -> String {
        let s = now.timeIntervalSince(d)
        if s < 60 { return "now" }
        if s < 3600 { return "\(Int(s / 60))m" }
        if s < 86400 { return "\(Int(s / 3600))h" }
        if s < 7 * 86400 { return "\(Int(s / 86400))d" }
        return d.formatted(.dateTime.month(.abbreviated).day())
    }
}

struct NewConversationView: View {
    @Environment(\.palette) var p
    @Environment(\.dismiss) var dismiss
    let store: VicheStore
    let opened: (Room) -> Void
    @State var kind: RoomKind = .dm
    @State var name = ""
    @State var picked: Set<String> = []
    @State var isPrivate = false

    var people: [String] { store.people }

    var body: some View {
        NavigationStack {
            Form {
                if store.level >= 33 {
                    Picker("Kind", selection: $kind) {
                        Text("Direct message").tag(RoomKind.dm)
                        Text("Group").tag(RoomKind.group)
                        Text("Channel").tag(RoomKind.channel)
                    }
                    .pickerStyle(.segmented)
                }
                if kind != .dm {
                    TextField(kind == .channel ? "Channel name" : "Group name (optional)", text: $name)
                }
                if kind == .channel && store.level >= 33 {
                    Toggle("Private (only the people you add)", isOn: $isPrivate)
                }
                Section("People") {
                    ForEach(people, id: \.self) { handle in
                        Button {
                            if kind == .dm { picked = [handle] } else if picked.contains(handle) { picked.remove(handle) } else { picked.insert(handle) }
                        } label: {
                            HStack {
                                Text(handle).foregroundStyle(p.text)
                                Spacer()
                                if picked.contains(handle) { Image(systemName: "checkmark").foregroundStyle(p.accentText) }
                            }
                        }
                    }
                    if people.isEmpty { Text("Nobody else yet. Invite someone from a conversation's settings.").foregroundStyle(p.secondary) }
                }
            }
            .scrollContentBackground(.hidden)
            .background(PageBackground())
            .navigationTitle("New conversation")
            .onAppear { if store.level < 33 { kind = .channel } }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Start") {
                        Task {
                            let n = name.trimmingCharacters(in: .whitespaces)
                            if let r = await store.startConversation(kind: kind, name: n.isEmpty ? nil : n, handles: Array(picked), isPrivate: isPrivate) { opened(r) }
                            dismiss()
                        }
                    }
                    .disabled((kind != .channel && picked.isEmpty) || (kind == .channel && name.trimmingCharacters(in: .whitespaces).isEmpty))
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 420)
        #endif
    }
}
