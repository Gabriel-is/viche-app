import SwiftUI

/// App settings: look, notifications, account, agent tokens.
public struct SettingsView: View {
    @Environment(\.palette) var p
    @Environment(\.dismiss) var dismiss
    @Environment(\.openURL) var openURL
    let store: VicheStore
    @AppStorage("viche.theme") var theme: ThemeChoice = .system
    @State var tokens: [AccessToken] = []
    @State var error: String?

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
                    Text("Choose what each conversation tells you in its settings: every message, only mentions, or nothing. The same choices apply on the web.")
                }
                Section {
                    ForEach(tokens.filter { !$0.revoked }) { t in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(t.name)
                                Text("\(t.scopes.joined(separator: ", ")) · used \(t.lastUsedAt.map { RelativeTime.short($0) } ?? "never")")
                                    .font(VFont.caption).foregroundStyle(p.tertiary)
                            }
                            Spacer()
                            Button("Revoke", role: .destructive) {
                                Task {
                                    do { try await store.service.revokeToken(id: t.id) } catch let e as VicheError { error = e.userMessage } catch {}
                                    await loadTokens()
                                }
                            }
                            .accessibilityIdentifier("token.revoke.\(t.id)")
                        }
                    }
                    if tokens.filter({ !$0.revoked }).isEmpty { Text("No agent tokens.").foregroundStyle(p.secondary) }
                    if let error { Text(error).foregroundStyle(p.bad) }
                } header: { Text("Agent tokens") } footer: {
                    Text("Tokens let your agents read and post in your conversations. Revoking one cuts that agent off at once. New tokens are made on the web: https://my2b.ai/go/viche/")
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

/// One conversation's switches, people and permissions. Only an owner
/// widens anything; everyone else can only narrow what their own agents may
/// do. The server enforces this too (GET/PATCH /api/rooms/:id/settings).
public struct RoomSettingsView: View {
    @Environment(\.palette) var p
    @Environment(\.dismiss) var dismiss
    @Bindable var store: VicheStore
    let roomID: String
    @State var settings: RoomSettings?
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
                    Picker("Notify me about", selection: Binding(get: { r.notify }, set: { v in Task { await store.setNotify(roomID, v) } })) {
                        ForEach(NotifyLevel.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    .accessibilityIdentifier("room.notify")
                    if isOwner {
                        Toggle("Agents may answer when mentioned", isOn: Binding(get: { r.agentsMayAnswer }, set: { v in Task { await store.setAgentsMayAnswer(roomID, v); await load() } }))
                            .accessibilityIdentifier("room.agentsMayAnswer")
                    } else {
                        LabeledContent("Agents may answer when mentioned", value: r.agentsMayAnswer ? "On" : "Off")
                    }
                } header: { Text(r.title) } footer: {
                    Text(isOwner ? "When on, an agent someone @mentions may reply on its own, without tools, and stops after three agent replies in a row until a person speaks. Off by default."
                         : "Only the owner can change whether agents answer on their own.")
                }

                if let s = settings {
                    Section("People") {
                        ForEach(s.people.filter { !$0.revoked }) { person in
                            HStack {
                                Text(person.handle + (person.you ? " (you)" : ""))
                                Spacer()
                                Text(person.role.rawValue.capitalized).foregroundStyle(p.secondary)
                                if isOwner && !person.you && person.role != .owner {
                                    Menu {
                                        Button("Remove from conversation", role: .destructive) { Task { await remove(person.handle) } }
                                    } label: { Image(systemName: "ellipsis.circle") }
                                    .menuStyle(.borderlessButton).fixedSize()
                                    .accessibilityLabel("More for \(person.handle)")
                                }
                            }
                        }
                    }

                    if s.level >= 34 {
                        Section {
                            ForEach(s.people.filter { $0.agentPerms != nil && !$0.revoked }) { person in
                                PermsRow(person: person, words: s.words, canWiden: s.canWiden,
                                         canNarrow: s.canWiden || (person.you && s.canNarrowOwn)) { new in Task { await setPerms(person.handle, new) } }
                            }
                        } header: { Text("What each person's agents may do") } footer: {
                            Text("Agents act for a person and never get more than that person has. Only the owner can allow more.")
                        }
                    }

                    if isOwner {
                        Section {
                            ForEach(s.invites.filter(\.isActive)) { inv in
                                HStack {
                                    VStack(alignment: .leading) {
                                        Text("\(inv.role.rawValue.capitalized) invite")
                                        if let e = inv.expiresAt { Text("expires \(e.formatted(date: .abbreviated, time: .omitted))").font(VFont.caption).foregroundStyle(p.tertiary) }
                                    }
                                    Spacer()
                                    Button("Revoke", role: .destructive) { Task { await revokeInvite(inv.id) } }
                                        .accessibilityIdentifier("invite.revoke.\(inv.id)")
                                }
                            }
                            if let c = created {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text("Send this link to the person yourself. It works once and is shown only now.").font(VFont.caption).foregroundStyle(p.secondary)
                                    Text(c.link).font(.system(size: 13, design: .monospaced)).textSelection(.enabled)
                                    ShareLink("Share link", item: c.link)
                                }
                            }
                            HStack {
                                Picker("Role", selection: $inviteRole) {
                                    Text("Member").tag(Role.member)
                                    Text("Viewer").tag(Role.viewer)
                                }
                                Button("Make invite") { Task { await makeInvite() } }
                                    .accessibilityIdentifier("invite.create")
                            }
                        } header: { Text("Invites (Hromada)") }
                    }

                    Section("Activity log") {
                        ForEach(s.events.prefix(50)) { e in
                            HStack {
                                Text(e.sentence)
                                Spacer()
                                Text(RelativeTime.short(e.at)).font(VFont.caption).foregroundStyle(p.tertiary)
                            }
                        }
                        if s.events.isEmpty { Text("Nothing yet.").foregroundStyle(p.secondary) }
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

    func run(_ f: () async throws -> Void) async {
        do { try await f(); error = nil } catch let e as VicheError { error = e.userMessage } catch { self.error = "That didn't work." }
        await load()
    }

    func load() async {
        do { settings = try await store.service.settings(room: roomID) } catch let e as VicheError {
            if case .notUpgraded = e {} else { error = e.userMessage }
        } catch {}
    }

    func remove(_ h: String) async { await run { try await store.service.removeMember(room: roomID, handle: h) } }
    func setPerms(_ h: String, _ perms: AgentPerms) async { await run { try await store.service.setPerms(room: roomID, handle: h, perms: perms) } }
    func revokeInvite(_ id: String) async { await run { try await store.service.revokeInvite(room: roomID, invite: id) } }
    func makeInvite() async {
        await run { created = try await store.service.createInvite(room: roomID, role: inviteRole, expiresDays: 7) }
    }
}

struct PermsRow: View {
    @Environment(\.palette) var p
    let person: SettingsPerson
    let words: [String: String]
    let canWiden: Bool
    let canNarrow: Bool
    let change: (AgentPerms) -> Void

    var body: some View {
        let perms = person.agentPerms ?? AgentPerms()
        VStack(alignment: .leading, spacing: 4) {
            Text("\(person.handle)'s agents").font(.system(size: 15, weight: .medium))
            ForEach(AgentPerms.keys, id: \.self) { key in
                let on = perms[key]
                Toggle(RoomSettings.word(key, words), isOn: Binding(get: { on }, set: { v in var n = perms; n[key] = v; change(n) }))
                    // Turning something on widens: owners only. Turning it off narrows.
                    .disabled(on ? !canNarrow : !canWiden)
            }
        }
        .accessibilityIdentifier("perms.\(person.handle)")
    }
}

/// Your own agents' bus traffic, live and read only (GET /api/bus/traffic):
/// sessions with a health line, the problems (undelivered, unacked,
/// expired, missed wake-ups, slow replies), then everything.
public struct AgentTrafficView: View {
    @Environment(\.palette) var p
    @Environment(\.dismiss) var dismiss
    let store: VicheStore
    @State var page: TrafficPage?
    @State var problemsOnly = false
    @State var error: String?

    public init(store: VicheStore) { self.store = store }

    public var body: some View {
        List {
            if let error { Text(error).foregroundStyle(p.bad).listRowBackground(Color.clear) }
            Section {
                ForEach(page?.sessions ?? []) { s in HealthRow(health: s, level: s.level(issues: page?.issues ?? [])) }
            } header: { MonoLabel("Sessions") }
            Section {
                ForEach(page?.issues ?? []) { i in IssueRow(issue: i) }
                if page != nil && (page?.issues.isEmpty ?? true) { Text("No problems.").foregroundStyle(p.secondary) }
            } header: { MonoLabel("Problems") }
            Section {
                Picker("Show", selection: $problemsOnly) {
                    Text("Everything").tag(false)
                    Text("Expired only").tag(true)
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                ForEach((page?.events ?? []).filter { !problemsOnly || $0.type == "expired" }) { e in TrafficRow(event: e) }
            } header: { MonoLabel("Live (last 24 hours)") }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(PageBackground())
        .navigationTitle("Agent traffic")
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        .task {
            while !Task.isCancelled {
                do { page = try await store.service.agentTraffic(since: "24h"); error = nil } catch let e as VicheError { error = e.userMessage } catch {}
                try? await Task.sleep(nanoseconds: 3_000_000_000)
            }
        }
    }
}

struct HealthRow: View {
    @Environment(\.palette) var p
    let health: SessionHealth
    let level: SessionHealth.Level
    var color: Color {
        switch level { case .healthy: return p.ok; case .attention: return p.warn; case .failing: return p.bad; case .idle: return p.tertiary }
    }
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Circle().fill(color).frame(width: 9, height: 9)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(health.session).font(.system(size: 15, weight: .medium)).foregroundStyle(p.text)
                    if let n = health.name, n != health.session { Text(n).font(VFont.caption).foregroundStyle(p.secondary) }
                    if health.waiting { MonoLabel("waiting") }
                }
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
        if health.expired > 0 { parts.append("\(health.expired) expired") }
        if let m = health.medianReplyLatencyS { parts.append("replies in ~\(m < 120 ? "\(m)s" : "\(m / 60) min")") }
        return parts.joined(separator: " · ")
    }
}

struct IssueRow: View {
    @Environment(\.palette) var p
    let issue: TrafficIssue
    var bad: Bool { issue.kind == "expired" || issue.kind == "wake_missed" }
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(issue.kind.replacingOccurrences(of: "_", with: " ").uppercased()).font(VFont.label)
                .padding(.horizontal, 4).padding(.vertical, 1)
                .foregroundStyle(bad ? p.bad : p.warn)
                .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(bad ? p.bad : p.warn, lineWidth: 1))
            Text(issue.note).font(VFont.meta).foregroundStyle(p.text).lineLimit(3)
        }
        .padding(.vertical, 2)
    }
}

struct TrafficRow: View {
    @Environment(\.palette) var p
    let event: TrafficEvent
    var icon: String {
        switch event.type { case "sent": return "arrow.up.right"; case "delivered": return "arrow.down.left"; case "acked": return "checkmark"; case "wake": return "bell"; default: return "clock.badge.xmark" }
    }
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: icon).font(.system(size: 12)).foregroundStyle(event.type == "expired" ? p.bad : p.tertiary).frame(width: 16)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(event.type).font(VFont.label).foregroundStyle(p.tertiary)
                    Text(event.from ?? event.session ?? "").font(.system(size: 14, weight: .medium)).foregroundStyle(p.text)
                    if let to = event.to { Text("→ \(to)").font(VFont.caption).foregroundStyle(p.secondary) }
                }
                if let h = event.headline { Text(h).font(VFont.meta).foregroundStyle(p.secondary).lineLimit(2) }
            }
            Spacer()
            Text(event.at.formatted(date: .omitted, time: .shortened)).font(VFont.caption).foregroundStyle(p.tertiary)
        }
        .padding(.vertical, 2)
    }
}
