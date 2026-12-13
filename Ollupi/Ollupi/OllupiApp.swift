import SwiftUI
import OllupiProtocol

@main
struct OllupiApp: App {
    @State private var controller = GatewayController()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(controller)
                .tint(.lagoon)
                .environment(\.locale, Locale(identifier: "zh_CN"))
#if DEBUG && targetEnvironment(simulator)
                .task {
                    guard ProcessInfo.processInfo.arguments.contains("-connectSavedLoopback"),
                          controller.state == .disconnected else { return }
                    let saved = ConnectionSettings.load()
                    guard let url = try? gatewayWebSocketURL(from: saved.address),
                          url.host == "127.0.0.1", !saved.token.isEmpty else { return }
                    controller.connect(url: url, settings: saved)
                }
#endif
        }
    }
}

/// Connection screen while there is no live session; workspace and threads
/// once the gateway is up.
struct RootView: View {
    @Environment(GatewayController.self) private var controller

    @Environment(\.scenePhase) private var phase
    @State private var wasBackgrounded = false

    var body: some View {
        @Bindable var controller = controller
        Group {
            if controller.showsMainUI {
                TabView {
                    Tab("Super Agent", systemImage: "sparkles") {
                        NavigationStack { AgentHome() }
                    }
                    Tab("对话", systemImage: "bubble.left.and.bubble.right") {
                        ConversationTab()
                    }
                    .badge(controller.threadList.threads.filter {
                        [.waitingOnApproval, .waitingOnUserInput, .waitingOnClient].contains($0.status)
                        && !controller.isHub($0.workspaceId)
                    }.count)
                }
                .safeAreaInset(edge: .top) {
                    if !controller.isConnected {
                        HStack {
                            ProgressView()
                            Text(controller.connectionLabel)
                            Button("断开") { Task { await controller.disconnect() } }
                        }.padding(8).frame(maxWidth: .infinity).background(.bar)
                    }
                }
                .alert("Ollupi", isPresented: Binding(get: { controller.lastError != nil }, set: { if !$0 { controller.lastError = nil } })) {
                    Button("好") { controller.lastError = nil }
                } message: { Text(controller.lastError ?? "") }
            } else {
                ConnectionView()
            }
        }
        .onChange(of: phase) { _, new in
            if new == .background { wasBackgrounded = true }
            if new == .active && wasBackgrounded {
                wasBackgrounded = false
                if controller.isConnected { Task { await controller.refresh(foreground: true) } }
            }
        }
        .animation(.default, value: controller.showsMainUI)
    }
}

// swift-mark: Identifiable conformances for protocol types used in lists and sheets

extension WorkspaceRow: @retroactive Identifiable {}
extension ThreadRow: @retroactive Identifiable {}
extension ItemRow: @retroactive Identifiable {}
extension TurnRow: @retroactive Identifiable {}
extension UserInputQuestion: @retroactive Identifiable {}
extension PendingApproval: @retroactive Identifiable {}
extension PendingUserInput: @retroactive Identifiable {}

extension Color {
    static let lagoon = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
        ? UIColor(red: 0.35, green: 0.86, blue: 0.76, alpha: 1)
        : UIColor(red: 0.015, green: 0.42, blue: 0.37, alpha: 1)
    })
}

struct OllupiMark: View {
    let size: CGFloat
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.31)
                .fill(LinearGradient(colors: [Color(red: 0.04, green: 0.63, blue: 0.54),
                                              Color(red: 0.01, green: 0.32, blue: 0.32)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            ForEach([-1, 1], id: \.self) { direction in
                Capsule().stroke(.white, lineWidth: size * 0.078)
                    .frame(width: size * 0.30, height: size * 0.50)
                    .offset(x: CGFloat(direction) * size * 0.119)
                    .rotationEffect(.degrees(34))
            }
        }.frame(width: size, height: size).accessibilityHidden(true)
    }
}
