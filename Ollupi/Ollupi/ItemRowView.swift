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
            case .reasoning, .contextCompaction, .memoryContext:
                EmptyView()
            case .toolCall:
                if let approval = item.approval, approval.decision == nil {
                    systemNotice(icon: "hand.raised", text: "等待审批", tint: .secondary)
                } else if item.input?.answered == false {
                    systemNotice(icon: "questionmark.bubble", text: "等待回答", tint: .secondary)
                } else if let client = item.client {
                    systemNotice(icon: "desktopcomputer", text: "等待设备响应 · \(client.deviceName)", tint: .secondary)
                }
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
                Text(text).foregroundStyle(Color.duskText).textSelection(.enabled).lineSpacing(3)
                    .padding(.horizontal, 16).padding(.vertical, 11)
                    .background(Color.duskBubble, in: UnevenRoundedRectangle(
                        topLeadingRadius: 21, bottomLeadingRadius: 21, bottomTrailingRadius: 7, topTrailingRadius: 21))
                    .padding(.leading, 42).frame(maxWidth: .infinity, alignment: .trailing)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Image(systemName: isRadar ? "dot.radiowaves.left.and.right" : "sparkles")
                            .font(.footnote.weight(.medium)).accessibilityHidden(true)
                        Text(isRadar ? "Radar" : isAgent ? "Super Agent" : "Ollupi")
                            .font(.subheadline.weight(.semibold))
                        Text(item.startedAt, style: .time).font(.caption).foregroundStyle(Color.duskMuted)
                        Spacer(minLength: 0)
                        CopyReply(text: text)
                    }.foregroundStyle(Color.duskInk).padding(.trailing, -10)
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
                Text(code).font(.system(.footnote, design: .monospaced)).lineSpacing(3)
                    .textSelection(.enabled).padding(14)
            }
        }.background(Color.duskSurface, in: RoundedRectangle(cornerRadius: 16))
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
                .font(.subheadline).frame(width: 44, height: 44).contentShape(Rectangle())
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
