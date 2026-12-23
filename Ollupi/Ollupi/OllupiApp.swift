import SwiftUI
import OllupiProtocol

@main
struct OllupiApp: App {
    @State private var controller = GatewayController()

    var body: some Scene {
        WindowGroup {
            RootView()
                .background(KeyboardDismissal())
                .environment(controller)
                .task { controller.resumeSaved() }
                .tint(.duskInk)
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

/// Observe taps on this window, including its sheets, without taking touches
/// away from buttons, links, scroll views or text selection.
private struct KeyboardDismissal: UIViewRepresentable {
    func makeUIView(context: Context) -> Observer {
        let observer = Observer()
        observer.isUserInteractionEnabled = false
        return observer
    }

    func updateUIView(_ uiView: Observer, context: Context) {}

    final class Observer: UIView, UIGestureRecognizerDelegate {
        private lazy var tap: UITapGestureRecognizer = {
            let gesture = UITapGestureRecognizer(target: self, action: #selector(dismissKeyboard))
            gesture.cancelsTouchesInView = false
            gesture.delaysTouchesEnded = false
            gesture.delegate = self
            return gesture
        }()

        override func willMove(toWindow newWindow: UIWindow?) {
            super.willMove(toWindow: newWindow)
            tap.view?.removeGestureRecognizer(tap)
            newWindow?.addGestureRecognizer(tap)
        }

        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            var view = touch.view
            while let current = view {
                if current is UITextField || (current as? UITextView)?.isEditable == true { return false }
                view = current.superview
            }
            return true
        }

        func gestureRecognizer(_ gesture: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

        @objc private func dismissKeyboard() {
            window?.endEditing(false)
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
                        AgentHome()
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
                        HStack(spacing: 12) {
                            if case .failed = controller.state {
                                Label("离线浏览", systemImage: "wifi.slash")
                                Spacer()
                                Button("重新连接") { controller.retryConnection() }
                            } else {
                                ProgressView().controlSize(.small)
                                Text(controller.connectionLabel).lineLimit(2)
                                Spacer()
                            }
                            Button("断开") { Task { await controller.disconnect() } }
                        }
                        .font(.subheadline).foregroundStyle(Color.duskText)
                        .padding(.horizontal, 20).frame(minHeight: 44)
                        .background(Color.duskPeach.opacity(0.35))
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
            if new == .background { wasBackgrounded = true; controller.background() }
            if new == .active && wasBackgrounded {
                wasBackgrounded = false
                controller.foreground()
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

// Dusk values mirror ollupi-desktop/packages/ui/src/theme.css.
extension Color {
    private static func pair(_ light: Int, _ dark: Int) -> Color {
        Color(uiColor: UIColor { traits in
            let rgb = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat((rgb >> 16) & 255) / 255,
                           green: CGFloat((rgb >> 8) & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        })
    }
    static let duskCanvas = pair(0xfaf9f7, 0x191821)
    static let duskCard = pair(0xffffff, 0x262530)
    static let duskBubble = pair(0xece9f7, 0x38344e)
    static let duskGround = pair(0xf1ece8, 0x14121c)
    static let duskSurface = pair(0xefeef1, 0x2c2a37)
    static let duskText = pair(0x26222f, 0xece8f4)
    static let duskMuted = pair(0x696477, 0xbdb7cc)
    static let duskInk = pair(0x494078, 0xd6ccf6)
    static let duskOnInk = pair(0xf6f3fb, 0x1d1830)
    static let duskAccent = pair(0xa13c25, 0xf0947b)
    static let duskRadar = pair(0xefd5df, 0x37273b)
    static let duskLilac = pair(0xc4b2ec, 0x5c48a0)
    static let duskPeach = pair(0xf7cdba, 0x8c4646)
    static let duskBlue = pair(0xbed0ee, 0x30488c)
}

/// The paper wash belongs behind the workspace drawer and welcome screens.
/// Reading surfaces stay flat, like the desktop conversation sheet.
struct DuskGround: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        GeometryReader { geo in
            let radius = max(geo.size.width, geo.size.height) * 0.52
            ZStack {
                Color.duskGround
                RadialGradient(colors: [.duskLilac.opacity(scheme == .dark ? 0.55 : 0.75), .clear],
                               center: .bottomLeading, startRadius: 0, endRadius: radius)
                RadialGradient(colors: [.duskPeach.opacity(scheme == .dark ? 0.4 : 0.7), .clear],
                               center: .topTrailing, startRadius: 0, endRadius: radius)
                RadialGradient(colors: [.duskBlue.opacity(scheme == .dark ? 0.45 : 0.65), .clear],
                               center: .bottomTrailing, startRadius: 0, endRadius: radius * 0.8)
                Image(decorative: "Paper").resizable(resizingMode: .tile)
            }
        }.ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct OllupiMark: View {
    let size: CGFloat
    var body: some View {
        Image(decorative: "DuskEmblem").resizable().scaledToFit().frame(width: size, height: size)
    }
}

struct OllupiWordmark: View {
    let width: CGFloat
    var body: some View {
        Image("Wordmark").resizable().scaledToFit().frame(width: width)
            .foregroundStyle(Color.duskText).accessibilityLabel("Ollupi")
    }
}
