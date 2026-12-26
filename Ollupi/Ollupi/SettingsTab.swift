import SwiftUI
import OllupiProtocol

enum AppAppearance: String, CaseIterable {
    case system = "跟随系统"
    case light = "浅色"
    case dark = "深色"

    var scheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

struct SettingsTab: View {
    @Environment(GatewayController.self) private var controller
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("appearance") private var appearance = AppAppearance.system
    @AppStorage("wolfMotion") private var wolfMotion = true
    @State private var diagnostics = false
    @State private var confirmDisconnect = false
    @State private var refreshing = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    connectionCard
                    section("连接与同步") {
                        Button { diagnostics = true } label: {
                            row("waveform.path.ecg", "网络诊断", tint: .teal) {
                                if let ms = controller.probeMS {
                                    Text("\(ms) ms").monospacedDigit()
                                } else {
                                    Text(controller.networkType)
                                }
                                Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                            }
                        }
                        separator
                        Button {
                            refreshing = true
                            Task {
                                await controller.refresh()
                                refreshing = false
                            }
                        } label: {
                            row("arrow.triangle.2.circlepath", refreshing ? "正在刷新…" : "刷新对话与状态", tint: .indigo) {
                                if refreshing { ProgressView().controlSize(.small) }
                            }
                        }
                        .disabled(refreshing || !controller.isConnected)
                        .opacity(controller.isConnected ? 1 : 0.5)
                    }

                    section("外观与动效") {
                        Menu {
                            Picker("外观", selection: $appearance) {
                                ForEach(AppAppearance.allCases, id: \.self) { option in
                                    Text(option.rawValue).tag(option)
                                }
                            }
                        } label: {
                            row("circle.lefthalf.filled", "外观", tint: .purple) {
                                Text(appearance.rawValue)
                                Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.semibold))
                            }
                        }
                        separator
                        Toggle(isOn: $wolfMotion) {
                            HStack(spacing: 12) {
                                tile("pawprint.fill", tint: .orange)
                                Text("小狼动效")
                            }
                        }
                        .tint(Color.indigo)
                        .frame(minHeight: 56)
                        .padding(.horizontal, 16)
                    }
                    if reduceMotion && wolfMotion {
                        Text("系统已开启“减弱动态效果”，小狼会保持静止。")
                            .font(.footnote).foregroundStyle(Color.duskMuted)
                            .padding(.horizontal, 12).padding(.top, -12)
                    }

                    Button(role: .destructive) { confirmDisconnect = true } label: {
                        Text("断开连接")
                            .font(.body.weight(.medium))
                            .foregroundStyle(Color.duskAccent)
                            .frame(maxWidth: .infinity, minHeight: 52)
                            .background(Color.duskCard, in: RoundedRectangle(cornerRadius: 18))
                    }
                    .confirmationDialog("断开服务器连接？", isPresented: $confirmDisconnect, titleVisibility: .visible) {
                        Button("断开连接", role: .destructive) { Task { await controller.disconnect() } }
                        Button("取消", role: .cancel) {}
                    } message: { Text("登录信息、草稿和已缓存的对话仍保存在本机。") }

                    Text("Ollupi  ·  \(Contract.appVersion)")
                        .font(.footnote).monospacedDigit()
                        .foregroundStyle(Color.duskMuted)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.duskText)
                .padding(.horizontal, 18)
                .padding(.top, 6)
                .padding(.bottom, 26)
                .frame(maxWidth: 620)
                .frame(maxWidth: .infinity)
            }
            .background(DuskGround())
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.large)
            .sheet(isPresented: $diagnostics) { ConnectionDiagnostics() }
        }
    }

    private var connectionCard: some View {
        let connected = controller.isConnected
        return HStack(spacing: 4) {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 7) {
                    Circle().fill(connected ? Color.mint : Color.orange)
                        .frame(width: 7, height: 7)
                    Text(connected ? "已连接" : "未连接")
                        .font(.caption.weight(.semibold))
                }
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(.white.opacity(0.14), in: Capsule())
                Text("Ollupi 桌面端")
                    .font(.title2.weight(.bold))
                    .fixedSize(horizontal: false, vertical: true)
                Text(controller.connectionLabel)
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.88))
                    .lineLimit(2).truncationMode(.middle)
            }
            .foregroundStyle(.white)
            .padding(.vertical, 20)
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            PlayfulWolf(size: 98)
                .shadow(color: .black.opacity(0.22), radius: 5, y: 4)
                .offset(y: 6)
        }
        .padding(.leading, 20).padding(.trailing, 12)
        .frame(minHeight: 146)
        .background(TwilightLandscape())
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .shadow(color: Color.black.opacity(0.09), radius: 12, y: 6)
    }

    private func section<Rows: View>(_ name: String, @ViewBuilder rows: () -> Rows) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(name)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.duskMuted)
                .padding(.leading, 10)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 0, content: rows)
                .background(Color.duskCard, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
    }

    private var separator: some View {
        Divider().padding(.leading, 58)
    }

    private func tile(_ icon: String, tint: Color) -> some View {
        Image(systemName: icon)
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 30, height: 30)
            .background(tint.gradient, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .accessibilityHidden(true)
    }

    private func row<Trailing: View>(_ icon: String, _ title: String, tint: Color,
                                     @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 12) {
            tile(icon, tint: tint)
            Text(title).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            HStack(spacing: 6, content: trailing)
                .font(.subheadline).foregroundStyle(Color.duskMuted)
        }
        .frame(minHeight: 56)
        .padding(.horizontal, 16)
        .contentShape(Rectangle())
    }
}

/// A small dusk landscape behind the interactive wolf. All layers scale with
/// the card, leaving the leading side dark for the connection text.
private struct TwilightLandscape: View {
    var body: some View {
        Canvas { context, size in
            let w = size.width, h = size.height
            let dusk = Color(red: 0.18, green: 0.15, blue: 0.33)
            let lilac = Color(red: 0.46, green: 0.4, blue: 0.66)
            let peach = Color(red: 1, green: 0.74, blue: 0.62)
            let sky = Path(CGRect(origin: .zero, size: size))
            context.fill(sky, with: .linearGradient(Gradient(colors: [dusk, lilac]),
                                                  startPoint: .zero, endPoint: CGPoint(x: w, y: h * 0.5)))
            context.fill(sky, with: .radialGradient(Gradient(colors: [peach, peach.opacity(0)]),
                                                    center: CGPoint(x: w - 54, y: h), startRadius: 0, endRadius: 145))
            let moon = CGRect(x: w - 118, y: 23, width: 23, height: 23)
            context.fill(Path(ellipseIn: moon), with: .color(Color(red: 1, green: 0.93, blue: 0.82)))
            for i in 0..<24 {
                let x = w - CGFloat((i * 83 + 17) % 186)
                let y = CGFloat((i * i * 11 + 17 * i) % 76 + 6)
                let r: CGFloat = i % 6 == 0 ? 1.2 : 0.65
                context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 2 * r, height: 2 * r)),
                             with: .color(.white.opacity(0.65)))
            }
            for layer in 0..<3 {
                var ridge = Path()
                ridge.move(to: CGPoint(x: 0, y: h))
                for i in 0...60 {
                    let u = CGFloat(i) / 60
                    let y = h - 40 + CGFloat(layer) * 13 + 8 * sin(9 * u + CGFloat(layer) * 1.8) + 4 * cos(u * 19)
                    ridge.addLine(to: CGPoint(x: u * w, y: y))
                }
                ridge.addLine(to: CGPoint(x: w, y: h))
                ridge.closeSubpath()
                context.fill(ridge, with: .color(dusk.opacity(0.25 + Double(layer) * 0.19)))
            }
            context.fill(sky, with: .linearGradient(Gradient(colors: [dusk.opacity(0.87), .clear]),
                                                  startPoint: CGPoint(x: w * 0.25, y: 0), endPoint: CGPoint(x: w - 82, y: 0)))
        }
        .accessibilityHidden(true)
    }
}
