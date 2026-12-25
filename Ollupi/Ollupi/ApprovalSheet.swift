import SwiftUI
import OllupiProtocol

/// Decision sheet for a parked tool-call approval.
struct ApprovalSheet: View {
    @State private var confirmAlways = false
    let approval: PendingApproval
    let onRespond: (Decision) -> Void

    private var decisions: [Decision] {
        approval.request.availableDecisions.isEmpty
            ? [.accept, .decline]
            : approval.request.availableDecisions
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Label(approval.request.tool, systemImage: "wrench.and.screwdriver")
                        .font(.headline).foregroundStyle(Color.duskInk)
                    if let reason = approval.request.reason, !reason.isEmpty {
                        Text(reason)
                            .font(.subheadline)
                    }
                    if let content = approval.request.content, !content.isEmpty {
                        Text(content)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    let arguments = jsonPreview(approval.request.arguments)
                    if !arguments.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("操作参数").font(.caption.weight(.semibold)).foregroundStyle(Color.duskMuted)
                            Text(arguments).font(.system(.footnote, design: .monospaced))
                                .foregroundStyle(Color.duskText).textSelection(.enabled)
                        }
                        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.duskCard, in: RoundedRectangle(cornerRadius: 16))
                        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.duskAccent.opacity(0.24)))
                    }
                    VStack(spacing: 8) {
                        ForEach(decisions, id: \.self) { decision in
                            Button {
                                if decision == .acceptAlways {
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                    confirmAlways = true
                                } else {
                                    UINotificationFeedbackGenerator().notificationOccurred(decision == .decline ? .warning : .success)
                                    onRespond(decision)
                                }
                            } label: {
                                Text(decisionLabel(decision))
                                    .font(.headline)
                                    .foregroundStyle(decision == .accept ? Color.duskOnInk :
                                        decision == .decline ? .duskAccent : .duskInk)
                                    .frame(maxWidth: .infinity, minHeight: 50)
                                    .background(decision == .accept ? Color.duskInk : .duskSurface,
                                                in: RoundedRectangle(cornerRadius: 16))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.top, 6)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
            }
            .background(Color.duskCanvas.ignoresSafeArea())
            .navigationTitle("需要审批")
            .navigationBarTitleDisplayMode(.inline)
        }
        .confirmationDialog("始终允许此操作？", isPresented: $confirmAlways, titleVisibility: .visible) {
            Button("始终允许") { onRespond(.acceptAlways) }
            Button("取消", role: .cancel) {}
        } message: { Text("以后匹配此规则的操作可能不再询问。") }
        .presentationDetents([.medium, .large])
    }

    private func decisionLabel(_ decision: Decision) -> String {
        switch decision {
        case .accept: return "允许一次"
        case .acceptForSession: return "本次会话允许"
        case .acceptAlways: return "始终允许"
        case .decline: return "拒绝"
        }
    }
}

private func jsonPreview(_ value: JSONValue) -> String {
    if case let .string(text) = value { return text }
    let encoder = JSONEncoder.makeProtocolEncoder()
    if let data = try? encoder.encode(value),
       let string = String(data: data, encoding: .utf8) {
        return string
    }
    return ""
}
