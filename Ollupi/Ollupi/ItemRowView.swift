import SwiftUI
import OllupiProtocol

/// Renders one item row; the store has already merged delta text into
/// `item.text`.
struct ItemRowView: View {
    let item: ItemRow
    let isAgent: Bool

    var body: some View {
        Group {
            switch item.type {
            case .userMessage:
                VStack(alignment: .trailing, spacing: 6) {
                    if item.sentByThreadId != nil {
                        Label("Super Agent 代你发来", systemImage: "sparkles").font(.caption).foregroundStyle(Color.lagoon)
                    }
                    bubble(text: item.text ?? "", isUser: true)
                }
            case .agentMessage, .agentReport:
                bubble(text: item.text ?? "", isUser: false)
            case .reasoning:
                reasoningBlock
            case .toolCall:
                toolCallBlock
            case .contextCompaction, .memoryContext:
                systemNotice(
                    icon: "arrow.triangle.2.circlepath",
                    text: item.text ?? "上下文已整理",
                    tint: .secondary
                )
            case .error:
                systemNotice(
                    icon: "exclamationmark.triangle.fill",
                    text: item.text ?? item.error ?? "执行出错",
                    tint: .red
                )
            case .notice:
                systemNotice(icon: "info.circle", text: item.text ?? "", tint: .secondary)
            }
        }
    }

    // swift-mark: blocks

    @ViewBuilder
    private func bubble(text: String, isUser: Bool) -> some View {
        if !text.isEmpty {
            if isUser {
                Text(text).textSelection(.enabled)
                    .padding(.horizontal, 16).padding(.vertical, 12)
                    .background(Color.lagoon.opacity(0.11), in: RoundedRectangle(cornerRadius: 20))
                    .padding(.leading, 36).frame(maxWidth: .infinity, alignment: .trailing)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 7) {
                        OllupiMark(size: 22)
                        Text(isAgent ? "Super Agent" : "Ollupi").font(.subheadline.bold())
                        if item.status == .inProgress { ProgressView().controlSize(.mini) }
                    }
                    let parts = text.components(separatedBy: String(repeating: "\u{60}", count: 3))
                    ForEach(parts.indices, id: \.self) { index in
                        if index.isMultiple(of: 2) {
                            let body = parts[index].trimmingCharacters(in: .newlines)
                            if !body.isEmpty {
                                Text((try? AttributedString(markdown: body, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(body))
                                    .lineSpacing(5).textSelection(.enabled)
                            }
                        } else { CodeBlock(source: parts[index]) }
                    }
                }
            }
        }
    }

    private var reasoningBlock: some View {
        DisclosureGroup {
            Text(item.text ?? "").font(.subheadline).foregroundStyle(.secondary).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            Label(item.status == .inProgress ? "正在思考" : "思考过程", systemImage: "brain")
                .font(.subheadline).foregroundStyle(.secondary)
        }
    }

    private var toolTitle: String {
        let title: String
        switch item.tool {
        case "start_conversation": title = "分派任务"
        case "send_message": title = "发送后续消息"
        case "set_conversation_model": title = "设置下一轮模型"
        case "list_models": return "查看可用模型"
        default: return item.tool ?? "工具调用"
        }
        let result = item.result?.output["connection"]?.stringValue
        let args = item.arguments.flatMap { try? JSONValue.parse(Data($0.utf8)) }
        guard let model = result ?? args?["connection"]?.stringValue else { return title }
        return "\(title) · \(model)"
    }

    private var toolCallBlock: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 10) {
                if let arguments = item.arguments, !arguments.isEmpty {
                    Text("参数").font(.caption.bold())
                    Text(arguments)
                }
                if let output = item.result?.output {
                    Text("结果").font(.caption.bold())
                    Text(jsonPreview(output))
                }
                if let error = item.error { Text(error).foregroundStyle(.red) }
            }.font(.system(.footnote, design: .monospaced)).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
        } label: {
            HStack {
                Label(toolTitle, systemImage: "terminal").lineLimit(2)
                Spacer()
                statusBadge
            }.font(.subheadline.weight(.medium))
        }.padding(12).background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
    }
    @ViewBuilder
    private func systemNotice(icon: String, text: String, tint: Color) -> some View {
        if !text.isEmpty {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.caption2)
                    .foregroundStyle(tint)
                Text(text)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var statusBadge: some View {
        switch item.status {
        case .pending:
            Text("等待中")
                .font(.caption2)
                .foregroundStyle(.secondary)
        case .inProgress:
            ProgressView()
                .controlSize(.small)
        case .completed:
            Image(systemName: "checkmark.circle.fill")
                .font(.caption2)
                .foregroundStyle(.green)
        case .failed:
            Image(systemName: "xmark.circle.fill")
                .font(.caption2)
                .foregroundStyle(.red)
        case .declined:
            Image(systemName: "minus.circle.fill")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

}

private struct CodeBlock: View {
    let source: String
    @State private var copied = false
    var body: some View {
        let lines = source.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
        let code = lines.count == 2 ? String(lines[1]) : source
        VStack(spacing: 0) {
            HStack {
                Text(lines.count == 2 && !lines[0].isEmpty ? String(lines[0]) : "代码").lineLimit(1)
                Spacer()
                Button(copied ? "已复制" : "复制", systemImage: copied ? "checkmark" : "doc.on.doc") {
                    UIPasteboard.general.string = code
                    copied = true
                }.task(id: copied) {
                    if copied { try? await Task.sleep(for: .seconds(2)); copied = false }
                }
            }.font(.caption.weight(.medium)).padding(12)
            Divider()
            ScrollView(.horizontal) {
                Text(code).font(.system(.footnote, design: .monospaced)).textSelection(.enabled).padding(12)
            }
        }.background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
    }
}

/// Compact preview of a JSON value for rows and sheets.
func jsonPreview(_ value: JSONValue) -> String {
    if case let .string(text) = value { return text }
    let encoder = JSONEncoder.makeProtocolEncoder()
    if let data = try? encoder.encode(value),
       let string = String(data: data, encoding: .utf8) {
        return string
    }
    return ""
}
