import SwiftUI
import AVKit
import OllupiProtocol

/// Renders one item row; the store has already merged delta text into
/// `item.text`.
struct ItemRowView: View {
    let item: ItemRow
    let isAgent: Bool
    var workspaceID: String? = nil

    var body: some View {
        Group {
            switch item.type {
            case .userMessage:
                VStack(alignment: .trailing, spacing: 6) {
                    if item.sentByThreadId != nil {
                        Label {
                            Text("Super Agent 代你发来")
                        } icon: {
                            OllupiMark(size: 18)
                        }
                        .font(.caption).foregroundStyle(Color.duskInk)
                    }
                    bubble(text: item.text ?? "", isUser: true)
                }
            case .agentMessage:
                bubble(text: item.text ?? "", isUser: false)
            case .agentReport:
                AgentReportRow(item: item)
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
                Text(text)
                    .font(.subheadline)
                    .foregroundStyle(Color.duskText)
                    .textSelection(.enabled)
                    .lineSpacing(3.5)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color.duskBubble, in: UnevenRoundedRectangle(
                        topLeadingRadius: 18, bottomLeadingRadius: 18, bottomTrailingRadius: 6, topTrailingRadius: 18))
                    .padding(.leading, 28)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    let parts = text.components(separatedBy: String(repeating: "\u{60}", count: 3))
                    ForEach(parts.indices, id: \.self) { index in
                        if index.isMultiple(of: 2) {
                            let body = parts[index].trimmingCharacters(in: .newlines)
                            if !body.isEmpty {
                                ReplyText(text: body, workspaceID: workspaceID)
                            }
                        } else {
                            CodeBlock(source: parts[index])
                        }
                    }
                    HStack(spacing: 8) {
                        Text(item.startedAt, style: .time)
                            .font(.caption2)
                            .monospacedDigit()
                            .foregroundStyle(Color.duskMuted.opacity(0.8))
                        Spacer(minLength: 0)
                        CopyReply(text: text)
                    }
                    .padding(.top, -2)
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

struct ActivityFoldRow: View {
    let items: [ItemRow]
    @State private var expanded = false

    private var visibleSteps: [ItemRow] {
        items.filter { item in
            switch item.type {
            case .reasoning:
                item.status == .inProgress || !(item.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            case .agentMessage:
                !(item.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            case .toolCall:
                true
            default:
                false
            }
        }
    }

    private var isThinking: Bool {
        visibleSteps.contains { $0.status == .inProgress }
    }

    private var summaryTitle: String {
        let reasoningCount = visibleSteps.filter { $0.type == .reasoning }.count
        let toolCount = visibleSteps.filter { $0.type == .toolCall }.count
        if isThinking {
            if toolCount > 0 { return "正在处理 · 已执行 \(toolCount) 步" }
            return "思考中…"
        }
        var parts: [String] = []
        if reasoningCount > 0 { parts.append("思考") }
        if toolCount > 0 { parts.append("\(toolCount) 步操作") }
        if parts.isEmpty { return "推理过程" }
        return "查看\(parts.joined(separator: "与"))"
    }

    var body: some View {
        let steps = visibleSteps
        if !steps.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Button {
                    withAnimation(.snappy(duration: 0.2)) { expanded.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Color.duskMuted.opacity(0.8))
                            .rotationEffect(.degrees(expanded ? 90 : 0))
                        if isThinking {
                            ProgressView().controlSize(.mini)
                        }
                        Text(summaryTitle)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Color.duskMuted)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 40)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(expanded ? "已展开" : "已折叠")

                if expanded {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(steps) { step in
                            stepRow(step)
                        }
                    }
                        .padding(.leading, 12)
                        .overlay(alignment: .leading) {
                            Rectangle()
                                .fill(Color.duskLine)
                                .frame(width: 1.5)
                        }
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
        }
    }

    @ViewBuilder
    private func stepRow(_ step: ItemRow) -> some View {
        switch step.type {
        case .reasoning:
            if let text = step.text, !text.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Label(step.status == .inProgress ? "思考中" : "思考", systemImage: "lightbulb")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(Color.duskMuted.opacity(0.85))
                    Text(text)
                        .font(.caption)
                        .foregroundStyle(Color.duskMuted)
                        .lineSpacing(3)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        case .agentMessage:
            if let text = step.text, !text.isEmpty {
                Text(text)
                    .font(.caption)
                    .foregroundStyle(Color.duskMuted)
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        case .toolCall:
            HStack(spacing: 6) {
                Image(systemName: step.status == .failed ? "exclamationmark.triangle" : "wrench.and.screwdriver")
                    .font(.caption2)
                    .foregroundStyle(step.status == .failed ? Color.duskAccent : Color.duskMuted.opacity(0.8))
                Text(step.text?.isEmpty == false ? step.text! : "工具调用")
                    .font(.caption)
                    .foregroundStyle(step.status == .failed ? Color.duskAccent : Color.duskMuted)
                    .lineLimit(2)
            }
        default:
            EmptyView()
        }
    }
}

private struct WorkspaceMediaView: View {
    @Environment(GatewayController.self) private var controller
    let alt: String
    let source: String
    let workspaceID: String?

    @State private var loadedImage: UIImage?
    @State private var videoPlayer: AVPlayer?
    @State private var failed = false
    @State private var expanded = false

    private var isRemoteURL: Bool {
        let lower = source.lowercased()
        return lower.hasPrefix("https://") || lower.hasPrefix("http://")
    }

    private var isVideo: Bool {
        let clean = source.components(separatedBy: CharacterSet(charactersIn: "?#")).first?.lowercased() ?? source.lowercased()
        return [".mp4", ".m4v", ".webm", ".mov"].contains { clean.hasSuffix($0) }
    }

    private var labelText: String {
        alt.isEmpty ? (URL(string: source)?.lastPathComponent ?? source) : alt
    }

    var body: some View {
        Group {
            if isRemoteURL, let url = URL(string: source) {
                if isVideo {
                    if let player = videoPlayer {
                        VideoPlayer(player: player)
                            .frame(height: 220)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    } else {
                        placeholder
                            .onAppear { videoPlayer = AVPlayer(url: url) }
                    }
                } else {
                    AsyncImage(url: url) { phase in
                        switch phase {
                        case .success(let image):
                            Button {
                                expanded = true
                            } label: {
                                image
                                    .resizable()
                                    .scaledToFit()
                                    .frame(maxHeight: 280)
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    .accessibilityLabel(labelText)
                            }
                            .buttonStyle(.plain)
                            .sheet(isPresented: $expanded) {
                                NavigationStack {
                                    ScrollView([.horizontal, .vertical]) {
                                        image
                                            .resizable()
                                            .scaledToFit()
                                            .padding()
                                            .accessibilityLabel(labelText)
                                    }
                                    .background(Color.duskGround)
                                    .navigationTitle(labelText)
                                    .navigationBarTitleDisplayMode(.inline)
                                    .toolbar {
                                        ToolbarItem(placement: .confirmationAction) {
                                            Button("完成") { expanded = false }
                                        }
                                    }
                                }
                            }
                        case .failure:
                            failureView
                        default:
                            placeholder
                        }
                    }
                }
            } else if let loadedImage {
                Button {
                    expanded = true
                } label: {
                    Image(uiImage: loadedImage)
                        .resizable()
                        .scaledToFit()
                        .frame(maxHeight: 280)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .accessibilityLabel(labelText)
                }
                .buttonStyle(.plain)
                .sheet(isPresented: $expanded) {
                    NavigationStack {
                        ScrollView([.horizontal, .vertical]) {
                            Image(uiImage: loadedImage)
                                .resizable()
                                .scaledToFit()
                                .padding()
                        }
                        .background(Color.duskGround)
                        .navigationTitle(labelText)
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("完成") { expanded = false }
                            }
                        }
                    }
                }
            } else if let videoPlayer {
                VideoPlayer(player: videoPlayer)
                    .frame(height: 220)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else if failed {
                failureView
            } else {
                placeholder
            }
        }
        .task(id: "\(workspaceID ?? "")|\(source)") {
            guard !isRemoteURL else { return }
            await loadWorkspaceMedia()
        }
        .onDisappear {
            videoPlayer?.pause()
        }
    }

    private var placeholder: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(labelText)
                .font(.caption)
                .foregroundStyle(Color.duskMuted)
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color.duskSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var failureView: some View {
        Label(labelText, systemImage: isVideo ? "video.slash" : "photo")
            .font(.caption)
            .foregroundStyle(Color.duskMuted)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.duskSurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func loadWorkspaceMedia() async {
        guard let workspaceID,
              let request = controller.workspaceFileRequest(workspaceID: workspaceID, path: source),
              let url = request.url
        else {
            failed = true
            return
        }
        if isVideo {
            let auth = request.value(forHTTPHeaderField: "Authorization")
            let options: [String: Any] = auth.map { ["AVURLAssetHTTPHeaderFieldsKey": ["Authorization": $0]] } ?? [:]
            let asset = AVURLAsset(url: url, options: options)
            videoPlayer = AVPlayer(playerItem: AVPlayerItem(asset: asset))
            return
        }
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let image = UIImage(data: data)
            else {
                failed = true
                return
            }
            loadedImage = image
        } catch {
            failed = true
        }
    }
}

private struct AgentReportRow: View {
    let item: ItemRow
    @State private var expanded = false

    var body: some View {
        let failed = item.status == .failed
        let detailText = (item.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let title = failed ? "子任务失败" : "子任务报告"
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.snappy(duration: 0.2)) { expanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.duskMuted.opacity(0.8))
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                    Image(systemName: "cpu")
                        .font(.caption2)
                        .foregroundStyle(failed ? Color.duskAccent : Color.duskMuted)
                    Text(title)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(failed ? Color.duskAccent : Color.duskMuted)
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 40)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(expanded ? "已展开" : "已折叠")

            if expanded {
                VStack(alignment: .leading, spacing: 6) {
                    if !detailText.isEmpty {
                        ReplyText(text: detailText)
                    }
                    if let error = item.error, !error.isEmpty {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(Color.duskAccent)
                            .textSelection(.enabled)
                    }
                }
                .padding(.leading, 12)
                .overlay(alignment: .leading) {
                    Rectangle()
                        .fill(Color.duskLine)
                        .frame(width: 1.5)
                }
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
        let lang = lines.count == 2 ? String(lines[0]).trimmingCharacters(in: .whitespaces) : ""
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        VStack(spacing: 0) {
            HStack {
                Text(lang.isEmpty ? "代码" : lang)
                    .foregroundStyle(Color.duskMuted)
                    .lineLimit(1)
                Spacer()
                Button(copied ? "已复制" : "复制", systemImage: copied ? "checkmark" : "doc.on.doc") {
                    UIPasteboard.general.string = code
                    copied = true
                }
                .foregroundStyle(copied ? Color.duskInk : Color.duskMuted)
                .task(id: copied) {
                    if copied { try? await Task.sleep(for: .seconds(2)); copied = false }
                }
            }
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            Rectangle().fill(Color.duskLine).frame(height: 1)
            ScrollView(.horizontal, showsIndicators: false) {
                Text(code)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(Color.duskText)
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
            }
        }
        .background(Color.duskSurface, in: shape)
        .overlay(shape.strokeBorder(Color.duskLine, lineWidth: 1))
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
                .font(.caption)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 44, height: 36)
                .contentShape(Rectangle())
        }.foregroundStyle(copied ? Color.duskInk : Color.secondary)
            .accessibilityLabel(copied ? "已复制" : "复制回答")
            .sensoryFeedback(.success, trigger: copied) { _, isCopied in isCopied }
            .task(id: copied) {
                guard copied else { return }
                try? await Task.sleep(for: .seconds(2))
                copied = false
            }
    }
}

private struct ReplyText: View {
    let text: String
    var workspaceID: String? = nil

    @ScaledMetric(relativeTo: .subheadline) private var bodySize: CGFloat = 15
    @ScaledMetric(relativeTo: .subheadline) private var codeSize: CGFloat = 13
    @ScaledMetric(relativeTo: .headline) private var h2Size: CGFloat = 17
    @ScaledMetric(relativeTo: .subheadline) private var h3Size: CGFloat = 15.5
    @ScaledMetric(relativeTo: .footnote) private var quoteSize: CGFloat = 14
    @ScaledMetric(relativeTo: .footnote) private var tableSize: CGFloat = 13

    private enum Block {
        case heading(level: Int, text: String)
        case paragraph(String)
        case unorderedItem(String)
        case orderedItem(number: String, text: String)
        case quote(String)
        case rule
        case media(alt: String, source: String)
        case table(headers: [String], rows: [[String]])
    }

    private func parseStandaloneMedia(_ line: String) -> (alt: String, source: String)? {
        guard line.hasPrefix("!["), line.hasSuffix(")") else { return nil }
        guard let mid = line.range(of: "](") else { return nil }
        let alt = String(line[line.index(line.startIndex, offsetBy: 2)..<mid.lowerBound])
        let rawSrc = String(line[mid.upperBound..<line.index(before: line.endIndex)]).trimmingCharacters(in: .whitespaces)
        guard !rawSrc.isEmpty else { return nil }
        return (alt, rawSrc)
    }

    private func rich(_ source: String, size: CGFloat, baseWeight: Font.Weight = .regular) -> AttributedString {
        var result = (try? AttributedString(
            markdown: source,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        )) ?? AttributedString(source)

        for run in result.runs {
            let range = run.range
            if let intent = run.inlinePresentationIntent {
                if intent.contains(.code) {
                    result[range].font = .system(size: min(codeSize, size - 1.2), design: .monospaced)
                    result[range].backgroundColor = Color.duskSurface
                    result[range].foregroundColor = Color.duskInk
                } else if intent.contains(.stronglyEmphasized) {
                    result[range].font = .system(size: size, weight: .semibold)
                } else if intent.contains(.emphasized) {
                    result[range].font = .system(size: size, weight: baseWeight).italic()
                }
            }
        }
        return result
    }

    private func splitTableRow(_ line: String) -> [String] {
        var trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("|") { trimmed.removeFirst() }
        if trimmed.hasSuffix("|") { trimmed.removeLast() }
        return trimmed.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private func isTableSeparator(_ line: String) -> Bool {
        let cells = splitTableRow(line)
        guard !cells.isEmpty else { return false }
        return cells.allSatisfy { cell in
            let cleaned = cell.trimmingCharacters(in: CharacterSet(charactersIn: ":- "))
            return cleaned.isEmpty && cell.contains("-")
        }
    }

    private func isHorizontalRule(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.count >= 3 else { return false }
        let chars = Set(trimmed.filter { !$0.isWhitespace })
        return chars.count == 1 && (chars.contains("-") || chars.contains("*") || chars.contains("_"))
    }

    private func parseOrderedPrefix(_ line: String) -> (number: String, rest: String)? {
        guard let dotIndex = line.firstIndex(of: ".") else { return nil }
        let prefix = line[..<dotIndex]
        guard !prefix.isEmpty, prefix.allSatisfy(\.isNumber) else { return nil }
        let afterDot = line.index(after: dotIndex)
        guard afterDot < line.endIndex, line[afterDot] == " " else { return nil }
        let rest = String(line[line.index(after: afterDot)...]).trimmingCharacters(in: .whitespaces)
        return (String(prefix), rest)
    }

    private func parseBlocks(_ raw: String) -> [Block] {
        let lines = raw.components(separatedBy: "\n")
        var blocks: [Block] = []
        var paragraphLines: [String] = []
        var quoteLines: [String] = []

        func flushParagraph() {
            let joined = paragraphLines.joined(separator: "\n").trimmingCharacters(in: .newlines)
            if !joined.isEmpty { blocks.append(.paragraph(joined)) }
            paragraphLines.removeAll(keepingCapacity: true)
        }

        func flushQuote() {
            let joined = quoteLines.joined(separator: "\n").trimmingCharacters(in: .newlines)
            if !joined.isEmpty { blocks.append(.quote(joined)) }
            quoteLines.removeAll(keepingCapacity: true)
        }

        var i = 0
        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.isEmpty {
                flushParagraph()
                flushQuote()
                i += 1
                continue
            }

            if isHorizontalRule(trimmed) {
                flushParagraph()
                flushQuote()
                blocks.append(.rule)
                i += 1
                continue
            }

            if let media = parseStandaloneMedia(trimmed) {
                flushParagraph()
                flushQuote()
                blocks.append(.media(alt: media.alt, source: media.source))
                i += 1
                continue
            }

            // Markdown table: header + separator + rows
            if trimmed.contains("|"), i + 1 < lines.count, isTableSeparator(lines[i + 1]) {
                flushParagraph()
                flushQuote()
                let headers = splitTableRow(trimmed)
                i += 2
                var rows: [[String]] = []
                while i < lines.count {
                    let rowLine = lines[i].trimmingCharacters(in: .whitespaces)
                    if rowLine.isEmpty || !rowLine.contains("|") { break }
                    rows.append(splitTableRow(rowLine))
                    i += 1
                }
                blocks.append(.table(headers: headers, rows: rows))
                continue
            }

            // Blockquote
            if trimmed.hasPrefix("> ") || trimmed == ">" {
                flushParagraph()
                let content = trimmed == ">" ? "" : String(trimmed.dropFirst(2))
                quoteLines.append(content)
                i += 1
                continue
            } else if !quoteLines.isEmpty {
                flushQuote()
            }

            // Headings (# to ######)
            let hashes = trimmed.prefix(while: { $0 == "#" }).count
            if (1...6).contains(hashes), trimmed.dropFirst(hashes).first == " " {
                flushParagraph()
                let title = String(trimmed.dropFirst(hashes + 1)).trimmingCharacters(in: .whitespaces)
                blocks.append(.heading(level: hashes, text: title))
                i += 1
                continue
            }

            // Unordered list item (- , * , • )
            if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("• ") {
                flushParagraph()
                let content = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                blocks.append(.unorderedItem(content))
                i += 1
                continue
            }

            // Ordered list item (1. , 2. )
            if let ordered = parseOrderedPrefix(trimmed) {
                flushParagraph()
                blocks.append(.orderedItem(number: ordered.number, text: ordered.rest))
                i += 1
                continue
            }

            paragraphLines.append(line)
            i += 1
        }

        flushParagraph()
        flushQuote()
        return blocks
    }

    private func spacing(before index: Int, in blocks: [Block]) -> CGFloat {
        guard index > 0 else { return 0 }
        let prev = blocks[index - 1]
        let curr = blocks[index]
        switch (prev, curr) {
        case (_, .heading(let level, _)):
            return level <= 2 ? 16 : 12
        case (.heading, _):
            return 5
        case (.unorderedItem, .unorderedItem), (.orderedItem, .orderedItem):
            return 5.5
        case (.rule, _), (_, .rule):
            return 10
        default:
            return 10
        }
    }

    var body: some View {
        let blocks = parseBlocks(text)
        VStack(alignment: .leading, spacing: 0) {
            ForEach(blocks.indices, id: \.self) { index in
                let topGap = spacing(before: index, in: blocks)
                blockView(blocks[index])
                    .padding(.top, topGap)
            }
        }
        .foregroundStyle(Color.duskText)
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func blockView(_ block: Block) -> some View {
        switch block {
        case .heading(let level, let title):
            Text(rich(title, size: level <= 2 ? h2Size : h3Size, baseWeight: .semibold))
                .font(.system(size: level <= 2 ? h2Size : h3Size, weight: .semibold))
                .tracking(level <= 2 ? -0.2 : -0.1)
                .lineSpacing(2.5)
                .foregroundStyle(Color.duskText)
        case .paragraph(let content):
            Text(rich(content, size: bodySize))
                .font(.system(size: bodySize))
                .lineSpacing(4.2)
                .foregroundStyle(Color.duskText)
        case .media(let alt, let source):
            WorkspaceMediaView(alt: alt, source: source, workspaceID: workspaceID)
        case .unorderedItem(let content):
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text("•")
                    .font(.system(size: bodySize, weight: .semibold))
                    .foregroundStyle(Color.duskInk.opacity(0.62))
                    .frame(width: 11, alignment: .center)
                Text(rich(content, size: bodySize))
                    .font(.system(size: bodySize))
                    .lineSpacing(4)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        case .orderedItem(let number, let content):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(number).")
                    .font(.system(size: bodySize - 1, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(Color.duskMuted)
                    .frame(minWidth: 18, alignment: .trailing)
                Text(rich(content, size: bodySize))
                    .font(.system(size: bodySize))
                    .lineSpacing(4)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        case .quote(let content):
            Text(rich(content, size: quoteSize))
                .font(.system(size: quoteSize))
                .lineSpacing(3.8)
                .foregroundStyle(Color.duskMuted)
                .padding(.vertical, 2)
                .padding(.leading, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .leading) {
                    Capsule()
                        .fill(Color.duskInk.opacity(0.32))
                        .frame(width: 2.5)
                }
                .padding(.vertical, 2)
        case .rule:
            Rectangle()
                .fill(Color.duskLine)
                .frame(height: 1)
                .padding(.vertical, 2)
        case .table(let headers, let rows):
            let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
            ScrollView(.horizontal, showsIndicators: false) {
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 0) {
                    GridRow {
                        ForEach(headers.indices, id: \.self) { col in
                            Text(rich(headers[col], size: tableSize, baseWeight: .semibold))
                                .font(.system(size: tableSize, weight: .semibold))
                                .foregroundStyle(Color.duskText)
                                .padding(.vertical, 8)
                        }
                    }
                    ForEach(rows.indices, id: \.self) { r in
                        GridRow {
                            ForEach(headers.indices, id: \.self) { col in
                                let value = col < rows[r].count ? rows[r][col] : ""
                                Text(rich(value, size: tableSize))
                                    .font(.system(size: tableSize))
                                    .foregroundStyle(Color.duskMuted)
                                    .padding(.vertical, 7)
                            }
                        }
                        .overlay(alignment: .top) {
                            Rectangle().fill(Color.duskLine).frame(height: 1)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 2)
            }
            .background(Color.duskSurface.opacity(0.65), in: shape)
            .overlay(shape.strokeBorder(Color.duskLine, lineWidth: 1))
        }
    }
}
