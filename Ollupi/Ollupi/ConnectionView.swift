import SwiftUI
import OllupiProtocol

struct ConnectionView: View {
    @Environment(GatewayController.self) private var controller
    @State private var form = ConnectionSettings.load()
    @State private var savedAddress = ConnectionSettings.load().address
    @State private var validation = ""

    @State private var access = !ConnectionSettings.load().clientID.isEmpty
    @State private var confirmForget = false
    @FocusState private var focused: Field?
    private enum Field { case address, token, id, secret }
    private var busy: Bool { controller.state == .connecting }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    VStack(spacing: 6) {
                        OllupiMark(size: 78)
                        OllupiWordmark(width: 120)
                        Text("连接服务器，继续你的对话")
                            .font(.subheadline).foregroundStyle(Color.duskMuted)
                    }.frame(maxWidth: .infinity).padding(.top, 12).padding(.bottom, 4)
                    VStack(alignment: .leading, spacing: 14) {
                        field("服务器地址", icon: "globe") {
                            TextField("wss://gateway.example.com", text: $form.address)
                                .keyboardType(.URL).focused($focused, equals: .address)
                                .submitLabel(.next).onSubmit { focused = .token }
                                .onChange(of: form.address) { _, new in
                                    if !savedAddress.isEmpty && new != savedAddress {
                                        form.token = ""
                                        form.clientID = ""
                                        form.secret = ""
                                        savedAddress = ""
                                    }
                                }
                        }
                        Divider()
                        field("用户 Token", icon: "key") {
                            SecureField("输入桌面端使用的 Token", text: $form.token)
                                .focused($focused, equals: .token)
                                .submitLabel(access ? .next : .done).onSubmit { focused = access ? .id : nil }
                        }
                    }.foregroundStyle(Color.duskText).panel().disabled(busy)
                    VStack(alignment: .leading, spacing: 16) {
                        Toggle(isOn: $access) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Cloudflare Access").font(.headline)
                                Text("仅在服务器启用 Access 时打开").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        if access {
                            Divider()
                            field("Access Client ID", icon: "person.text.rectangle") {
                                TextField("输入 Client ID", text: $form.clientID)
                                    .focused($focused, equals: .id).submitLabel(.next).onSubmit { focused = .secret }
                            }
                            Divider()
                            field("Access Client Secret", icon: "lock") {
                                SecureField("输入 Client Secret", text: $form.secret)
                                    .focused($focused, equals: .secret).submitLabel(.done)
                            }
                        }
                    }.foregroundStyle(Color.duskText).panel().disabled(busy)
                    if let message = validation.isEmpty ? controller.lastError : validation {
                        Label(message, systemImage: "exclamationmark.circle").font(.subheadline).foregroundStyle(.red)
                    }
                    VStack(spacing: 14) {
                        Button {
                            focused = nil
                            if busy { Task { await controller.disconnect() } } else { connect() }
                        } label: {
                            HStack {
                                if busy { ProgressView().tint(.duskOnInk) }
                                Text(busy ? "正在连接 · 点击取消" : "连接服务器")
                                if !busy { Image(systemName: "arrow.right") }
                            }.font(.headline).foregroundStyle(Color.duskOnInk).frame(maxWidth: .infinity).padding(.vertical, 8)
                        }
                        .buttonStyle(.borderedProminent).tint(.duskInk).controlSize(.large)
                        .disabled(!busy && (form.address.isEmpty || form.token.isEmpty))
                        Label("连接成功后，凭据将保存在本机钥匙串", systemImage: "lock.shield")
                            .font(.caption).foregroundStyle(.secondary)
                        if !savedAddress.isEmpty {
                            Button("忘记此服务器") { confirmForget = true }
                                .font(.subheadline).disabled(busy).padding(.top, 10)
                        }
                    }
                }.padding(22).frame(maxWidth: 530).frame(maxWidth: .infinity)
            }
            .background { DuskGround() }
            .scrollDismissesKeyboard(.interactively)
            .textInputAutocapitalization(.never).autocorrectionDisabled()
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成") { focused = nil }
                }
            }
            .confirmationDialog("删除本机保存的服务器、凭据、所有离线对话和草稿？", isPresented: $confirmForget, titleVisibility: .visible) {
                Button("忘记此服务器", role: .destructive) {
                    ConnectionSettings.forget()
                    form = ConnectionSettings()
                    savedAddress = ""
                    access = false
                    validation = ""
                    controller.lastError = nil
                }
                Button("取消", role: .cancel) {}
            }
        }
    }

    private func field<Content: View>(_ title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Label(title, systemImage: icon).font(.subheadline.weight(.semibold)).foregroundStyle(Color.duskInk)
            content().accessibilityLabel(title).frame(minHeight: 30)
        }
    }

    private func connect() {
        validation = ""
        guard let url = try? gatewayWebSocketURL(from: form.address) else {
            validation = "请输入有效的 wss:// 或 https:// 地址。仅本机允许 ws://。"
            return
        }
        let trim: (String) -> String = { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        let settings = ConnectionSettings(address: url.absoluteString, token: trim(form.token),
                                          clientID: access ? trim(form.clientID) : "", secret: access ? trim(form.secret) : "")
        guard !access || (!settings.clientID.isEmpty && !settings.secret.isEmpty) else {
            validation = "Access Client ID 和 Secret 需要成对填写。"
            return
        }
        controller.connect(url: url, settings: settings)
    }
}

private extension View {
    func panel() -> some View {
        padding(18).background(Color.duskCanvas, in: RoundedRectangle(cornerRadius: 22))
            .overlay(RoundedRectangle(cornerRadius: 22).stroke(Color.duskText.opacity(0.07)))
            .shadow(color: .black.opacity(0.045), radius: 12, y: 5)
    }
}
