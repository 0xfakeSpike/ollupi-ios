import SwiftUI
import OllupiProtocol

/// Chat view for one thread: history, composer, and sheets for approvals
/// and parked questions.
struct ThreadDetailView: View {
    @Environment(GatewayController.self) private var controller
    let threadID: String
    @State private var activeApproval: PendingApproval?
    @State private var activeInput: PendingUserInput?

    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var following = true
    @State private var reading = false
    @State private var loadingOlder = false
    let detail: ThreadDetailStore

    private var isDraft: Bool {
        threadID == GatewayController.draftThreadID
    }

    private var isAgent: Bool {
        if detail === controller.agentDetail { return true }
        guard !isDraft, let thread = detail.thread else { return false }
        return controller.isHub(thread.workspaceId)
    }

    var body: some View {
        let approval = isDraft ? nil : controller.approvals(forThreadId: threadID).first
        let input = isDraft ? nil : controller.pendingInputs(forThreadId: threadID).first
        let pinned = Set([approval?.itemId, input?.itemId].compactMap { $0 })
        let entries = isDraft ? [] : ConversationEntry.timeline(detail.items)
        let empty = isDraft || (entries.isEmpty && !detail.hasMore && detail.activeTurn == nil && pinned.isEmpty)
        VStack(spacing: 0) {
            if detail === controller.agentDetail {
                HStack(spacing: 8) {
                    OllupiMark(size: 32)
                    Text("Super Agent").font(.headline).foregroundStyle(Color.duskText)
                        .lineLimit(1).layoutPriority(1)
                    Spacer(minLength: 0)
                    modelMenu
                }
                .padding(.horizontal, 14).frame(minHeight: 42)
            }
            if detail.isLoading && !empty {
                SyncHint(detail.showingCache ? "正在同步最新消息…" : "正在更新对话…")
                    .padding(.horizontal, 20)
            }
            if let error = detail.error {
                HStack {
                    Label(error, systemImage: "exclamationmark.circle").foregroundStyle(Color.duskAccent)
                    Spacer()
                    if controller.isConnected {
                        Button("重试") { Task { await controller.reloadDetail(detail) } }
                            .frame(minWidth: 44, minHeight: 44)
                    }
                }.font(.subheadline).padding(.horizontal, 20).padding(.vertical, 6)
            }
            if empty {
                if detail.isLoading {
                    SyncHint("正在加载对话内容…").padding(.horizontal, 20).frame(maxHeight: .infinity)
                } else if detail.error == nil {
                    if isDraft {
                        Spacer(minLength: 0)
                        draftContextBar
                    } else {
                        VStack(spacing: 10) {
                            Image(systemName: "bubble.left.and.bubble.right")
                                .font(.system(size: 30, weight: .light))
                                .foregroundStyle(Color.duskMuted.opacity(0.65))
                            Text("想做点什么？")
                                .font(.title3.weight(.bold))
                                .foregroundStyle(Color.duskText)
                            Text("写下你的想法，或直接提问。")
                                .font(.subheadline)
                                .foregroundStyle(Color.duskMuted)
                        }
                        .frame(maxHeight: .infinity)
                    }
                } else { Spacer() }
            } else { timeline(entries, pinned: pinned) }
            if !pinned.isEmpty || (detail.activeTurn != nil && !detail.showingCache) {
                HStack(spacing: 8) {
                    if let approval {
                        requestButton("查看审批", icon: "hand.raised") { activeApproval = approval }
                    }
                    if let input {
                        requestButton("回答问题", icon: "questionmark.bubble") { activeInput = input }
                    }
                    if let active = detail.activeTurn, !detail.showingCache {
                        if pinned.isEmpty {
                            ProgressView().controlSize(.small)
                            Text(active.status == .queued ? "排队中" : "正在处理…")
                                .foregroundStyle(Color.duskMuted).lineLimit(1)
                                .accessibilityValue("当前模型 \(active.model.name)")
                        }
                        Spacer(minLength: 0)
                        Button {
                            Task { await controller.interrupt(in: detail) }
                        } label: {
                            Label("停止", systemImage: "stop.fill")
                                .font(.footnote.weight(.medium)).frame(minHeight: 44)
                        }.disabled(!controller.isConnected)
                    }
                }.font(.subheadline).padding(.horizontal, 20).padding(.top, 4)
            }
            Composer(isAgent: isAgent, focus: $focused, text: Binding(get: { controller.drafts[threadID] ?? "" }, set: { controller.drafts[threadID] = $0 }),
                     sending: controller.isSending(threadID),
                     ready: controller.isConnected && (isDraft || (!detail.isLoading && detail.thread != nil))) {
                let text = controller.drafts[threadID] ?? ""
                following = true
                Task { await controller.send(text: text, threadId: threadID, in: detail) }
            }
        }
        .frame(maxWidth: 760)
        .frame(maxWidth: .infinity)
        .background(Color.duskCanvas.ignoresSafeArea())
        .toolbar {
            if detail !== controller.agentDetail {
                ToolbarItem(placement: .topBarTrailing) { modelMenu }
            }
        }
        .onAppear {
            detail.visible = true
            if detail.needsRefresh { Task { await controller.reloadDetail(detail) } }
        }
        .onDisappear { detail.visible = false }
        .sheet(item: $activeApproval) { approval in
            ApprovalSheet(approval: approval) { decision in
                Task { await controller.respond(to: approval, decision: decision) }
            }
        }
        .sheet(item: $activeInput) { input in
            UserInputSheet(
                request: input.request,
                onSubmit: { answers in
                    Task { await controller.respond(to: input, answers: answers) }
                },
                onSkip: {
                    Task { await controller.skipInput(input) }
                }
            )
        }
        .onChange(of: approval?.id) { _, _ in
            activeApproval = nil
        }
        .onChange(of: input?.id) { _, _ in
            activeInput = nil
        }
    }

    private var draftContextBar: some View {
        let workspaces = controller.threadList.workspaces.filter {
            $0.kind != .hub && ($0.archivedAt == nil || $0.archivedAt == .null)
        }
        let selectedName = controller.draftWorkspaceID.flatMap { id in
            workspaces.first(where: { $0.id == id })?.name
        } ?? "不选工作区"
        return VStack(alignment: .leading, spacing: 6) {
            Menu {
                Button {
                    controller.draftWorkspaceID = nil
                } label: {
                    if controller.draftWorkspaceID == nil {
                        Label("不选工作区", systemImage: "checkmark")
                    } else {
                        Text("不选工作区")
                    }
                }
                if !workspaces.isEmpty {
                    Divider()
                    ForEach(workspaces) { ws in
                        Button {
                            controller.draftWorkspaceID = ws.id
                        } label: {
                            if controller.draftWorkspaceID == ws.id {
                                Label(ws.name, systemImage: "checkmark")
                            } else {
                                Text(ws.name)
                            }
                        }
                    }
                }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: controller.draftWorkspaceID == nil ? "circle.slash" : "folder")
                        .font(.subheadline)
                        .foregroundStyle(Color.duskMuted)
                        .frame(width: 20)
                    Text(selectedName)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(controller.draftWorkspaceID == nil ? Color.duskMuted : Color.duskText)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.duskMuted.opacity(0.65))
                }
                .padding(.horizontal, 4)
                .frame(minHeight: 34)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if !controller.isConnected {
                Text("未连接桌面端，等待上线后即可发送")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(Color.duskAccent)
                    .padding(.horizontal, 4)
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 4)
    }

    private func requestButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(Color.duskAccent)
                .background(Color.duskPeach.opacity(0.4), in: RoundedRectangle(cornerRadius: 15))
        }
    }

    @ViewBuilder
    private var modelMenu: some View {
        let inherited = detail.inheritedConnection ?? controller.models?.default
        if (isDraft || detail.thread != nil), let connection = detail.chosenConnection ?? inherited, !connection.isEmpty {
            let choices = controller.models?.data ?? []
            let current = choices.first { $0.connection == connection }
            let name = current?.name ?? connection
            Menu {
                Text("下一轮模型 · \(name)")
                if let inherited {
                    Button("沿用对话模型 · \(inherited)") { detail.chosenConnection = nil }
                    Divider()
                }
                ForEach(choices, id: \.connection) { model in
                    Button {
                        detail.chosenConnection = model.connection
                    } label: {
                        if model.connection == connection {
                            Label(model.connection, systemImage: "checkmark")
                        } else {
                            Text(model.connection)
                        }
                    }
                }
            } label: {
                let missing = current == nil && controller.models != nil
                HStack(spacing: 5) {
                    if detail === controller.agentDetail {
                        Text(missing ? "模型不可用" : name).lineLimit(1).truncationMode(.middle)
                        Image(systemName: "chevron.down").font(.caption2.weight(.semibold))
                    } else {
                        Image(systemName: missing ? "exclamationmark.triangle" : "slider.horizontal.3")
                            .font(.body.weight(.medium))
                    }
                }.font(.subheadline.weight(.medium)).frame(minWidth: 44, minHeight: 44)
                    .accessibilityLabel("切换模型").accessibilityValue(missing ? "模型不可用" : name)
            }
            .disabled(choices.isEmpty || !controller.isConnected || detail.isLoading || controller.isSending(threadID))

        }
    }

    private func timeline(_ entries: [ConversationEntry], pinned: Set<String>) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 11) {
                    if detail.hasMore {
                        Button(loadingOlder ? "加载中…" : "加载更早的消息") {
                            loadingOlder = true
                            following = false
                            Task { await controller.loadOlderItems(in: detail); loadingOlder = false }
                        }.font(.footnote.weight(.medium)).frame(maxWidth: .infinity, minHeight: 44)
                            .disabled(loadingOlder || detail.isLoading)
                    }
                    ForEach(entries) { entry in
                        switch entry {
                        case .message(let item):
                            if !pinned.contains(item.id) {
                                ItemRowView(item: item, isAgent: isAgent, workspaceID: detail.thread?.workspaceId)
                            }
                        case .activity(let slice):
                            ActivityFoldRow(items: Array(slice))
                        }
                    }
                    Color.clear.frame(height: 1).id("timeline-bottom")
                }.padding(.horizontal, 12).padding(.top, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollDismissesKeyboard(.interactively)
            .defaultScrollAnchor(.bottom, for: .initialOffset)
            .onScrollPhaseChange { _, phase in
                reading = phase == .interacting || phase == .decelerating || phase == .tracking
            }
            .onScrollGeometryChange(for: Bool.self) { geo in
                geo.contentSize.height - geo.visibleRect.maxY < 65
            } action: { _, nearBottom in
                if reading || nearBottom { following = nearBottom }
            }
            .onChange(of: focused) { _, editing in
                if editing && following { proxy.scrollTo("timeline-bottom", anchor: .bottom) }
            }
            .onChange(of: entries.last?.id) { _, _ in
                if following && !reading { proxy.scrollTo("timeline-bottom", anchor: .bottom) }
            }
            .onChange(of: detail.items.last?.type == .agentMessage ? detail.items.last?.text?.utf8.count : nil) { _, _ in
                if following && !reading { proxy.scrollTo("timeline-bottom", anchor: .bottom) }
            }
            .overlay(alignment: .bottomTrailing) {
                if !following {
                    Button {
                        following = true
                        withAnimation(reduceMotion ? nil : .snappy) { proxy.scrollTo("timeline-bottom", anchor: .bottom) }
                    } label: {
                        Image(systemName: "arrow.down").frame(width: 44, height: 44)
                            .background(.regularMaterial, in: Circle()).shadow(color: .black.opacity(0.12), radius: 5)
                    }
                    .accessibilityLabel("回到最新消息")
                    .padding()
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.85).combined(with: .opacity))
                }
            }
            .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: following)
        }
    }
}

struct Composer: View {
    let isAgent: Bool
    let focus: FocusState<Bool>.Binding
    @Binding var text: String
    let sending: Bool
    let ready: Bool
    let onSend: () -> Void
    private var canSend: Bool { ready && !sending && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        HStack(alignment: .bottom, spacing: 6) {
            TextField(isAgent ? "给 Super Agent 发消息" : "描述你要做什么…", text: $text, axis: .vertical)
                .focused(focus)
                .font(.subheadline)
                .foregroundStyle(Color.duskText)
                .lineLimit(1...5)
                .padding(.leading, 14)
                .padding(.vertical, 9)
                .frame(minHeight: 38)
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                onSend()
            } label: {
                Group {
                    if sending {
                        ProgressView().controlSize(.mini).tint(Color.duskOnInk)
                    } else {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(canSend ? Color.duskOnInk : Color.duskMuted)
                    }
                }
                .frame(width: 32, height: 32)
                .background(canSend ? Color.duskInk : Color.duskSurface, in: Circle())
                .scaleEffect(canSend ? 1 : 0.94)
                .animation(.snappy(duration: 0.18), value: canSend)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("发送消息")
            .disabled(!canSend)
        }
        .background(Color.duskCard, in: shape)
        .overlay(shape.strokeBorder(focus.wrappedValue ? Color.duskInk.opacity(0.38) : Color.duskLine, lineWidth: 1))
        .shadow(color: .black.opacity(0.05), radius: 8, y: 2)
        .padding(.horizontal, 12)
        .padding(.top, 4)
        .padding(.bottom, 6)
    }
}
