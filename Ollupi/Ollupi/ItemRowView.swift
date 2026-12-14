import SwiftUI
import OllupiProtocol

/// Renders one item row; the store has already merged delta text into
/// `item.text`.
struct ItemRowView: View {
    let item: ItemRow
    let isAgent: Bool
    var isRadar = false

    var body: some View {
        Group {
            switch item.type {
            case .userMessage:
                if item.fromRadar == true {
                    RadarCard(item: item)
                } else {
                    VStack(alignment: .trailing, spacing: 6) {
                    if item.sentByThreadId != nil {
                        Label("Super Agent 代你发来", systemImage: "sparkles").font(.caption).foregroundStyle(Color.duskInk)
                    }
                    bubble(text: item.text ?? "", isUser: true)
                    }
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
                Text(text).foregroundStyle(Color.duskText).textSelection(.enabled)
                    .padding(.horizontal, 16).padding(.vertical, 12)
                    .background(Color.duskSurface, in: RoundedRectangle(cornerRadius: 20))
                    .padding(.leading, 36).frame(maxWidth: .infinity, alignment: .trailing)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 7) {
                        Text(isRadar ? "Radar" : isAgent ? "Super Agent" : "Ollupi").font(.subheadline.weight(.semibold)).foregroundStyle(Color.duskInk)
                        if item.status == .inProgress { ProgressView().controlSize(.mini) }
                        Spacer()
                        Text(item.startedAt, style: .time).font(.caption).foregroundStyle(.secondary)
                        CopyReply(text: text)
                    }
                    let parts = text.components(separatedBy: String(repeating: "\u{60}", count: 3))
                    ForEach(parts.indices, id: \.self) { index in
                        if index.isMultiple(of: 2) {
                            let body = parts[index].trimmingCharacters(in: .newlines)
                            if !body.isEmpty {
                                ReplyText(text: body)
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
        case "read_file": return "阅读文件"
        case "edit_file": return "编辑文件"
        case "write_file": return "写入文件"
        case "run_command": return "运行命令"
        case "grep", "glob": return "检索文件"
        case "radar_projects": return "查看工作区"
        case "radar_decide": return "分派线索"
        case "web_search": return "搜索网页"
        case "browser_navigate": return "访问网页"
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
        }.padding(12).background(Color.duskSurface, in: RoundedRectangle(cornerRadius: 14))
    }
    @ViewBuilder
    private func systemNotice(icon: String, text: String, tint: Color) -> some View {
        if !text.isEmpty {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.caption2)
                    .foregroundStyle(tint)
                Text(text)
                    .font(.subheadline)
                    .foregroundStyle(tint)
                    .textSelection(.enabled)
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
                .foregroundStyle(Color.duskInk)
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
        }.background(Color.duskSurface, in: RoundedRectangle(cornerRadius: 14))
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

struct ConversationRows: View {
    let items: [ItemRow]
    let isAgent: Bool
    let isRadar: Bool

    var body: some View {
        ForEach(ConversationEntry.timeline(items)) { entry in
            switch entry {
            case .message(let item):
                ItemRowView(item: item, isAgent: isAgent, isRadar: isRadar)
            case .activity(let steps):
                ActivitySummary(steps: steps, isAgent: isAgent, isRadar: isRadar)
            }
        }
    }
}

private struct ActivitySummary: View {
    let steps: ArraySlice<ItemRow>
    let isAgent: Bool
    let isRadar: Bool
    @State private var expanded = false

    var body: some View {
        let failed = steps.count { $0.status == .failed }
        let declined = steps.count { $0.status == .declined }
        let running = steps.contains { $0.status == .pending || $0.status == .inProgress }
        let tools = steps.count { $0.type == .toolCall }
        VStack(alignment: .leading, spacing: 6) {
            Button {
                expanded.toggle()
            } label: {
                HStack(spacing: 8) {
                    if running { ProgressView().controlSize(.small) }
                    else { Image(systemName: "list.bullet.indent").foregroundStyle(Color.duskInk) }
                    Text(running ? "执行中" : "执行过程").fontWeight(.medium)
                    Text(tools > 0 ? "\(tools) 次调用" : "\(steps.count) 步").foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    if failed > 0 { Text("\(failed) 失败").foregroundStyle(.red) }
                    if declined > 0 { Text("\(declined) 拒绝").foregroundStyle(.orange) }
                    Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.caption.bold()).foregroundStyle(.secondary)
                }.font(.subheadline).padding(.horizontal, 13).frame(minHeight: 44)
                    .background(Color.duskSurface, in: RoundedRectangle(cornerRadius: 14))
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityValue(expanded ? "已展开" : "已折叠")
            if expanded {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(steps) { step in
                        if step.type == .agentMessage {
                            Text(step.text ?? "").font(.subheadline).foregroundStyle(.secondary).textSelection(.enabled)
                        } else {
                            ItemRowView(item: step, isAgent: isAgent, isRadar: isRadar)
                        }
                    }
                }
                .padding(.leading, 14).padding(.vertical, 6)
                .overlay(alignment: .leading) { Capsule().fill(Color.duskInk.opacity(0.25)).frame(width: 2) }
            }
        }
    }
}

private struct RadarCard: View {
    let item: ItemRow
    @State private var expanded = false
    var body: some View {
        let source = RadarSource.read(item)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                Label("Radar", systemImage: "dot.radiowaves.left.and.right").fontWeight(.semibold)
                if let post = source?.post {
                    Text("@\(post.author)").lineLimit(1).foregroundStyle(Color.duskMuted)
                    if let n = post.photos, n > 0 {
                        Label("\(n)", systemImage: "photo").foregroundStyle(Color.duskMuted)
                    }
                }
                Spacer(minLength: 0)
                if let url = source?.url {
                    Link(destination: url) {
                        Label("原帖", systemImage: "arrow.up.right").frame(minHeight: 40)
                    }
                }
            }.font(.subheadline).foregroundStyle(Color.duskInk)
            Text(source?.post.text ?? item.text ?? "Radar 线索").foregroundStyle(Color.duskText).lineSpacing(3)
                .lineLimit(expanded ? nil : 3).textSelection(.enabled)
            if expanded {
                if let reason = source?.match, !reason.isEmpty {
                    Text(reason).font(.subheadline).foregroundStyle(.secondary).textSelection(.enabled)
                }
                if source != nil {
                    DisclosureGroup("派发原文") {
                        Text(item.text ?? "").font(.footnote).textSelection(.enabled)
                    }.font(.footnote)
                }
            }
            Button {
                expanded.toggle()
            } label: {
                Label(expanded ? "收起" : "查看线索", systemImage: expanded ? "chevron.up" : "chevron.down")
                    .font(.footnote.weight(.medium)).frame(minHeight: 36)
            }
        }.padding(.horizontal, 15).padding(.vertical, 5)
            .background(Color.duskRadar.opacity(0.55), in: RoundedRectangle(cornerRadius: 18))
    }
}

private struct CopyReply: View {
    let text: String
    @State private var copied = false
    var body: some View {
        Button {
            UIPasteboard.general.string = text
            copied = true
        } label: {
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                .font(.subheadline).frame(width: 36, height: 32).contentShape(Rectangle())
        }.foregroundStyle(copied ? Color.duskInk : Color.secondary)
            .accessibilityLabel(copied ? "已复制" : "复制回答")
            .task(id: copied) {
                guard copied else { return }
                try? await Task.sleep(for: .seconds(2))
                copied = false
            }
    }
}

private struct ReplyText: View {
    let text: String
    private func rich(_ source: String) -> AttributedString {
        (try? AttributedString(markdown: source, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(source)
    }
    private var paragraphs: [String] {
        text.components(separatedBy: "\n\n").map { $0.trimmingCharacters(in: .newlines) }.filter { !$0.isEmpty }
    }
    var body: some View {
        let blocks = paragraphs
        VStack(alignment: .leading, spacing: 12) {
            ForEach(blocks.indices, id: \.self) { index in
                let block = blocks[index]
                let hashes = block.prefix(while: { $0 == "#" }).count
                if (1...6).contains(hashes) && block.dropFirst(hashes).first == " " {
                    let parts = block.dropFirst(hashes + 1).split(separator: "\n", maxSplits: 1)
                    Text(rich(String(parts.first ?? ""))).font(hashes <= 2 ? .title3.bold() : .headline)
                    if parts.count == 2 { Text(rich(String(parts[1]))) }
                } else {
                    Text(rich(block.replacingOccurrences(of: #"(?m)^[-*] "#, with: "•  ", options: .regularExpression)))
                }
            }
        }.foregroundStyle(Color.duskText).lineSpacing(4).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
    }
}
