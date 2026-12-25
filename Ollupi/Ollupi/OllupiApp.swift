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
                    Tab("对话", systemImage: "bubble.left.and.bubble.right") {
                        ConversationTab()
                    }
                    .badge(controller.threadList.waitingCount)
                    Tab("Super Agent", systemImage: "sparkles") {
                        AgentHome()
                    }
                    Tab("设置", systemImage: "gearshape") {
                        SettingsTab()
                    }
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
