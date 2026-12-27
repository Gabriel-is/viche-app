import SwiftUI

/// App settings: look, notifications, account, access tokens.
public struct SettingsView: View {
    @Environment(\.palette) var p
    @Environment(\.dismiss) var dismiss
    @Environment(\.openURL) var openURL
    let store: VicheStore
    @AppStorage("viche.theme") var theme: ThemeChoice = .system
    @State var tokens: [AccessToken] = []

    public init(store: VicheStore) { self.store = store }

    public var body: some View {
        NavigationStack {
            Form {
                Section("Look") {
                    Picker("Theme", selection: $theme) {
                        ForEach(ThemeChoice.allCases) { Text($0.label).tag($0) }
                    }
                    .accessibilityIdentifier("settings.theme")
                }
                Section {
                    Button("Notification settings") {
                        #if os(iOS)
                        if let u = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(u) }
                        #else
                        if let u = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") { openURL(u) }
                        #endif
                    }
                } header: { Text("Notifications") } footer: {
                    Text("Mute a conversation from its settings. Muted conversations still notify you when someone mentions you.")
                }
                Section {
                    ForEach(tokens.filter { !$0.revoked }) { t in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(t.label)
                                Text("\(t.scope) · used \(t.lastUsedAt.map { RelativeTime.short($0) } ?? "never")").font(VFont.caption).foregroundStyle(p.tertiary)
                            }
                            Spacer()
                            Button("Revoke", role: .destructive) { Task { try? await store.service.revokeToken(id: t.id); await loadTokens() } }
                                .accessibilityIdentifier("token.revoke.\(t.id)")
                        }
                    }
                    if tokens.filter({ !$0.revoked }).isEmpty { Text("No agent tokens.").foregroundStyle(p.secondary) }
                } header: { Text("Agent tokens") } footer: {
                    Text("Tokens let your agents read and post in your conversations. Revoking one cuts that agent off at once.")
                }
                Section("Account") {
                    if let h = store.profile?.handle, !h.isEmpty { LabeledContent("Signed in as", value: h) }
                    Button("Sign out", role: .destructive) { Task { await store.signOut(); dismiss() } }
                }
                Section("About") {
                    Link("Viche is open source (AGPL-3.0)", destination: URL(string: "https://github.com/Gabriel-is/viche-app")!)
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .background(PageBackground())
            .navigationTitle("Settings")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task { await loadTokens() }
        }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 520)
        #endif
    }

    func loadTokens() async { tokens = (try? await store.service.tokens()) ?? [] }
}

/// One conversation's switches, people and permissions. Owners can widen
/// permissions; everyone else can only narrow what their own agents may do.
public struct RoomSettingsView: View {
    @Environment(\.palette) var p
    @Environment(\.dismiss) var dismiss
    @Bindable var store: VicheStore
    let roomID: String
    @State var policies: [AgentPolicy] = []
    @State var invites: [Invite] = []
    @State var audit: [AuditEntry] = []
    @State var created: CreatedInvite?
    @State var inviteRole: Role = .member
    @State var error: String?

    public init(store: VicheStore, roomID: String) { self.store = store; self.roomID = roomID }

    var room: Room? { store.room(roomID) }
    var isOwner: Bool { room?.role == .owner }

    public var body: some View {
        Form {
            if let r = room {
                Section {
                    Toggle("Mute", isOn: Binding(get: { r.muted }, set: { v in Task { await store.setMuted(roomID, v) } }))
                        .accessibilityIdentifier("room.mute")
                    if isOwner {
                        Toggle("Agents may answer when mentioned", isOn: Binding(get: { r.agentsMayAnswer }, set: { v in Task { await store.setAgentsMayAnswer(roomID, v) } }))
                            .accessibilityIdentifier("room.agentsMayAnswer")
                    } else {
                        LabeledContent("Agents may answer when mentioned", value: r.agentsMayAnswer ? "On" : "Off")
                    }
                } header: { Text(r.title) } footer: {
                    Text(isOwner ? "When on, an agent someone @mentions may reply on its own, without tools, and stops after three agent replies in a row until a person speaks. Off by default."
                         : "Only the owner can change whether agents answer on their own.")
                }

                Section("People") {
                    ForEach(store.members[roomID]?.people ?? []) { person in
                        HStack {
                            Text(person.handle)
                            Spacer()
                            if isOwner && person.handle != r.yourHandle {
                                Menu((person.role ?? .member).rawValue.capitalized) {
                                    Button("Member (can post)") { Task { await setRole(person.handle, .member) } }
                                    Button("Viewer (read only)") { Task { await setRole(person.handle, .viewer) } }
                                    Divider()
                                    Button("Remove from conversation", role: .destructive) { Task { await remove(person.handle) } }
                                }
                                .fixedSize()
                            } else {
                                Text((person.role ?? .member).rawValue.capitalized).foregroundStyle(p.secondary)
                            }
                        }
                    }
                }

                Section {
                    ForEach(policies) { pol in
                        PolicyRow(policy: pol, canWiden: isOwner, canEdit: isOwner || pol.personHandle == r.yourHandle) { new in
                            Task { await setPolicy(new) }
                        }
                    }
                } header: { Text("What each person's agents may do") } footer: {
                    Text("Agents always act for a person and never get more than that person has. Only the owner can allow more.")
                }

                if isOwner {
                    Section {
                        ForEach(invites.filter(\.isActive)) { inv in
                            HStack {
                                VStack(alignment: .leading) {
                                    Text("\(inv.role.rawValue.capitalized) invite")
                                    Text("expires \(inv.expiresAt.formatted(date: .abbreviated, time: .omitted))").font(VFont.caption).foregroundStyle(p.tertiary)
                                }
                                Spacer()
                                Button("Revoke", role: .destructive) { Task { try? await store.service.revokeInvite(room: roomID, invite: inv.id); await load() } }
                            }
                        }
                        if let c = created {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Send this link to the person yourself. It works once and is shown only now.").font(VFont.caption).foregroundStyle(p.secondary)
                                Text(c.acceptLink).font(.system(size: 13, design: .monospaced)).textSelection(.enabled)
                                ShareLink("Share link", item: c.acceptLink)
                            }
                        }
                        HStack {
                            Picker("Role", selection: $inviteRole) {
                                Text("Member").tag(Role.member)
                                Text("Viewer").tag(Role.viewer)
                            }
                            Button("Make invite") {
                                Task {
                                    do { created = try await store.service.createInvite(room: roomID, role: inviteRole, expiresDays: 7); await load() } catch let e as VicheError { error = e.userMessage } catch {}
                                }
                            }
                            .accessibilityIdentifier("invite.create")
                        }
                    } header: { Text("Invites") }

                    Section("Activity log") {
                        ForEach(audit.prefix(50)) { e in
                            HStack {
                                Text(e.sentence)
                                Spacer()
                                Text(RelativeTime.short(e.at)).font(VFont.caption).foregroundStyle(p.tertiary)
                            }
                        }
                        if audit.isEmpty { Text("Nothing yet.").foregroundStyle(p.secondary) }
                    }
                }
                if let error { Text(error).foregroundStyle(p.bad) }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .background(PageBackground())
        .navigationTitle("Conversation")
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        .task { await load() }
    }

    func load() async {
        let s = store.service
        policies = (try? await s.agentPolicy(room: roomID)) ?? []
        if isOwner {
            invites = (try? await s.invites(room: roomID)) ?? []
            audit = (try? await s.audit(room: roomID)) ?? []
        }
        await store.open(room: roomID)
    }

    func setRole(_ h: String, _ r: Role) async {
        do { try await store.service.setRole(room: roomID, handle: h, role: r); await load() } catch let e as VicheError { error = e.userMessage } catch {}
    }

    func remove(_ h: String) async {
        do { try await store.service.removeMember(room: roomID, handle: h); await load() } catch let e as VicheError { error = e.userMessage } catch {}
    }

    func setPolicy(_ pol: AgentPolicy) async {
        do { try await store.service.setAgentPolicy(room: roomID, policy: pol); await load() } catch let e as VicheError { error = e.userMessage } catch {}
    }
}

struct PolicyRow: View {
    @Environment(\.palette) var p
    let policy: AgentPolicy
    let canWiden: Bool
    let canEdit: Bool
    let change: (AgentPolicy) -> Void

    func toggle(_ title: String, _ kp: WritableKeyPath<AgentPolicy, Bool>) -> some View {
        let on = policy[keyPath: kp]
        return Toggle(title, isOn: Binding(get: { on }, set: { v in var n = policy; n[keyPath: kp] = v; change(n) }))
            // Turning something ON is widening: owners only.
            .disabled(!canEdit || (!on && !canWiden))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(policy.personHandle)'s agents").font(.system(size: 15, weight: .medium))
            toggle("Post messages", \.mayPost)
            toggle("Answer on their own when mentioned", \.mayAnswerWhenMentioned)
            toggle("Post cards", \.mayPostCards)
        }
        .accessibilityIdentifier("policy.\(policy.personHandle)")
    }
}

/// Owner only, read only: Gabe watching his own agents talk on the bus.
public struct AgentTrafficView: View {
    @Environment(\.palette) var p
    @Environment(\.dismiss) var dismiss
    let store: VicheStore
    @State var page: TrafficPage?
    @State var problemsOnly = false
    @State var error: String?

    public init(store: VicheStore) { self.store = store }

    var events: [TrafficEvent] { (page?.events ?? []).filter { !problemsOnly || $0.status.isProblem } }

    public var body: some View {
        List {
            if let error { Text(error).foregroundStyle(p.bad).listRowBackground(Color.clear) }
            Section {
                ForEach(page?.sessions ?? []) { s in HealthRow(health: s) }
            } header: { MonoLabel("Sessions") }
            Section {
                Picker("Show", selection: $problemsOnly) {
                    Text("Everything").tag(false)
                    Text("Problems").tag(true)
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                ForEach(events) { e in TrafficRow(event: e) }
                if events.isEmpty && page != nil { Text("Nothing to show.").foregroundStyle(p.secondary) }
            } header: { MonoLabel("Live") }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(PageBackground())
        .navigationTitle("Agent traffic")
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        .task {
            while !Task.isCancelled {
                do { page = try await store.service.agentTraffic(cursor: nil); error = nil } catch let e as VicheError { error = e.userMessage } catch {}
                try? await Task.sleep(nanoseconds: 3_000_000_000)
            }
        }
    }
}

struct HealthRow: View {
    @Environment(\.palette) var p
    let health: SessionHealth
    var color: Color {
        switch health.level { case .healthy: return p.ok; case .attention: return p.warn; case .failing: return p.bad; case .idle: return p.tertiary }
    }
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Circle().fill(color).frame(width: 9, height: 9)
            VStack(alignment: .leading, spacing: 2) {
                Text(health.session).font(.system(size: 15, weight: .medium)).foregroundStyle(p.text)
                Text(summary).font(VFont.caption).foregroundStyle(p.secondary)
            }
            Spacer()
            Text(health.lastSeenAt.map { RelativeTime.short($0) } ?? "—").font(VFont.caption).foregroundStyle(p.tertiary)
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
    }
    var summary: String {
        var parts = ["\(health.sent) sent", "\(health.received) received"]
        if health.unacked > 0 { parts.append("\(health.unacked) unacked") }
        if health.undelivered > 0 { parts.append("\(health.undelivered) undelivered") }
        if health.expired > 0 { parts.append("\(health.expired) expired") }
        if health.failedWakes > 0 { parts.append("\(health.failedWakes) failed wakes") }
        return parts.joined(separator: " · ")
    }
}

struct TrafficRow: View {
    @Environment(\.palette) var p
    let event: TrafficEvent
    var icon: String {
        switch event.kind { case .send: return "arrow.up.right"; case .receive: return "arrow.down.left"; case .ack: return "checkmark"; case .wake: return "bell" }
    }
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: icon).font(.system(size: 12)).foregroundStyle(p.tertiary).frame(width: 16)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(event.session).font(.system(size: 14, weight: .medium)).foregroundStyle(p.text)
                    if let peer = event.peer { Text("→ \(peer)").font(VFont.caption).foregroundStyle(p.secondary) }
                    if event.status.isProblem {
                        Text(event.status.rawValue.uppercased()).font(VFont.label)
                            .padding(.horizontal, 4).padding(.vertical, 1)
                            .foregroundStyle(event.status == .failed ? p.bad : p.warn)
                            .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(event.status == .failed ? p.bad : p.warn, lineWidth: 1))
                    }
                }
                Text(event.headline).font(VFont.meta).foregroundStyle(p.secondary).lineLimit(2)
            }
            Spacer()
            Text(event.at.formatted(date: .omitted, time: .shortened)).font(VFont.caption).foregroundStyle(p.tertiary)
        }
        .padding(.vertical, 2)
    }
}
