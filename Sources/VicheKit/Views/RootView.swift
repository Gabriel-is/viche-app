import SwiftUI

/// The whole app: sign-in, the calm set-up state, or the conversations.
public struct RootView: View {
    @Bindable var store: VicheStore
    @AppStorage("viche.theme") var theme: ThemeChoice = .system
    @State var selection: String?
    @State var showSettings = false
    @State var showTraffic = false
    @State var threadRoot: ThreadRef?
    @Environment(\.scenePhase) var scenePhase

    public init(store: VicheStore) { self.store = store }

    public var body: some View {
        Group {
            switch store.phase {
            case .signedOut: SignInView(store: store)
            case .settingUp: SetupStateView(store: store)
            case .loading where store.rooms.isEmpty: LoadingView()
            default: main
            }
        }
        .modifier(Themed(theme))
        .task { if store.phase != .signedOut { await store.refresh(); store.startLive() } }
        .onChange(of: scenePhase) { _, new in
            // The web app's rhythm: 2 s when in front, 5 s when not focused; push when in the background.
            store.pollSeconds = new == .active ? 2 : 5
            if new == .active { Task { await store.refresh(); store.startLive() } } else if new == .background { store.stopLive() }
        }
        .onChange(of: store.phase) { _, new in if new == .ready { store.startLive() } }
        .onOpenURL { store.handle(url: $0) }
        .onChange(of: store.deepLink) { _, link in
            guard let link else { return }
            switch link {
            case .room(let id, let thread):
                selection = id
                if let t = thread { threadRoot = ThreadRef(room: id, root: t) }
            case .traffic:
                if store.profile?.hasAgentTraffic == true { showTraffic = true }
            }
            store.deepLink = nil
        }
    }

    var main: some View {
        NavigationSplitView {
            RoomListView(store: store, selection: $selection, showSettings: $showSettings, showTraffic: $showTraffic)
                #if os(macOS)
                .navigationSplitViewColumnWidth(min: 240, ideal: 280)
                #endif
        } detail: {
            if let id = selection, store.room(id) != nil {
                RoomView(store: store, roomID: id, threadRoot: $threadRoot).id(id)
            } else {
                EmptyDetail()
            }
        }
        .sheet(isPresented: $showSettings) { SettingsView(store: store).modifier(Themed(theme)) }
        .sheet(isPresented: $showTraffic) {
            NavigationStack { AgentTrafficView(store: store) }.modifier(Themed(theme))
                #if os(macOS)
                .frame(minWidth: 560, minHeight: 520)
                #endif
        }
    }
}

public struct ThreadRef: Identifiable, Hashable {
    public var room: String
    public var root: String
    public var id: String { root }
}

struct LoadingView: View {
    @Environment(\.palette) var p
    var body: some View {
        ZStack { PageBackground(); ProgressView().tint(p.secondary) }
    }
}

struct EmptyDetail: View {
    @Environment(\.palette) var p
    var body: some View {
        ZStack {
            PageBackground()
            VStack(spacing: 8) {
                Text("Viche").font(VFont.display).foregroundStyle(p.text)
                Text("Pick a conversation.").font(VFont.meta).foregroundStyle(p.secondary)
            }
        }
    }
}

/// rooms_not_set_up / rooms_disabled: nothing is wrong, it's just not on yet.
public struct SetupStateView: View {
    @Environment(\.palette) var p
    let store: VicheStore
    @State var checking = false
    public init(store: VicheStore) { self.store = store }
    public var body: some View {
        ZStack {
            PageBackground()
            VStack(spacing: 14) {
                Image(systemName: "leaf").font(.system(size: 34, weight: .light)).foregroundStyle(p.accentText)
                Text("Viche is being set up").font(VFont.display).foregroundStyle(p.text)
                    .accessibilityIdentifier("setup.title")
                Text("The conversations aren't switched on yet. This screen checks again every minute, so you can leave it open.")
                    .font(VFont.body).foregroundStyle(p.secondary).multilineTextAlignment(.center).frame(maxWidth: 360)
                Button {
                    checking = true
                    Task { await store.refresh(); checking = false }
                } label: {
                    Text(checking ? "Checking…" : "Check now").frame(minWidth: 120, minHeight: 44)
                }
                .buttonStyle(.bordered).disabled(checking)
                Button("Sign out") { Task { await store.signOut() } }
                    .font(VFont.meta).foregroundStyle(p.tertiary)
            }
            .padding(32)
        }
    }
}

public struct SignInView: View {
    @Environment(\.palette) var p
    let store: VicheStore
    @State var email = ""
    @State var password = ""
    @State var error: String?
    @State var busy = false
    public init(store: VicheStore) { self.store = store }

    public var body: some View {
        ZStack {
            PageBackground()
            VStack(alignment: .leading, spacing: 16) {
                Text("Viche").font(.system(size: 40, design: .serif)).foregroundStyle(p.text)
                Text("Sign in with your my2b.ai account.").font(VFont.body).foregroundStyle(p.secondary)
                VStack(spacing: 10) {
                    TextField("Email", text: $email)
                        .textContentType(.username)
                        #if os(iOS)
                        .keyboardType(.emailAddress).textInputAutocapitalization(.never)
                        #endif
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("signin.email")
                    SecureField("Password", text: $password)
                        .textContentType(.password)
                        .accessibilityIdentifier("signin.password")
                        .onSubmit(go)
                }
                .textFieldStyle(.plain)
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 6).fill(p.surface))
                if let error { Text(error).font(VFont.meta).foregroundStyle(p.bad) }
                Button(action: go) {
                    Text(busy ? "Signing in…" : "Sign in").font(.system(size: 16, weight: .semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(p.onAccent)
                        .background(RoundedRectangle(cornerRadius: 6).fill(p.accent))
                }
                .buttonStyle(.plain)
                .disabled(busy || email.isEmpty || password.isEmpty)
                .accessibilityIdentifier("signin.go")
                Link("Forgot your password?", destination: URL(string: "https://my2b.ai/login")!)
                    .font(VFont.meta)
            }
            .frame(maxWidth: 380)
            .padding(28)
        }
    }

    func go() {
        busy = true; error = nil
        Task {
            do { try await store.signIn(email: email, password: password); password = "" } catch let e as VicheError {
                error = e == .unauthorized ? "That email and password don't match." : e.userMessage
            } catch { self.error = "That didn't work. Try again." }
            busy = false
        }
    }
}
