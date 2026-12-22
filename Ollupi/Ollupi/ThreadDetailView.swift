import SwiftUI
import OllupiProtocol

/// Chat view for one thread: history, composer, and sheets for approvals
/// and parked questions.
struct ThreadDetailView: View {
    @Environment(GatewayController.self) private var controller
    let threadID: String
    @State private var activeApproval: PendingApproval?
    @State private var activeInput: PendingUserInput?

    @State private var following = true
    @State private var reading = false
    @State private var loadingOlder = false
    let detail: ThreadDetailStore

    private var isRadar: Bool {
        detail.thread?.role == .radarMainAgent
    }

    private var isAgent: Bool {
        if detail === controller.agentDetail { return true }
        guard let thread = detail.thread else { return false }
        return controller.isHub(thread.workspaceId)
    }

    var body: some View {
        let approval = controller.approvals(forThreadId: threadID).first
        let input = controller.pendingInputs(forThreadId: threadID).first
        let pinned = Set([approval?.itemId, input?.itemId].compactMap { $0 })
        let messages = ConversationEntry.visibleItems(detail.items, pinnedRequestIDs: pinned)
        let empty = messages.isEmpty && !detail.hasMore && detail.activeTurn == nil && pinned.isEmpty
        VStack(spacing: 0) {
            if detail.isLoading && !empty {
                SyncHint(detail.showingCache ? "已显示缓存，正在同步最新消息…" : "正在更新对话…")
                    .padding(.horizontal, 20)
            }
            if let error = detail.error {
                Text(error).foregroundStyle(.red)
                Button("重试") { Task { await controller.reloadDetail(detail) } }
            }
            if empty {
                if detail.isLoading {
                    SyncHint("正在加载对话内容…").padding(.horizontal, 20).frame(maxHeight: .infinity)
                } else if detail.error == nil {
                    ContentUnavailableView {
                        Image(decorative: "Horizon").resizable().scaledToFit().frame(maxWidth: 310)
                        Text("想完成什么任务？").font(.title2.bold())
                    } description: {
                        Text("描述目标和要求，Ollupi 会在这里回复。")
                    }
                } else { Spacer() }
            } else { timeline(messages) }
            if let approval {
                Button("查看审批请求", systemImage: "hand.raised") { activeApproval = approval }
                    .buttonStyle(.bordered).tint(.orange)
            }
            if let input {
                Button("回答问题", systemImage: "questionmark.bubble") { activeInput = input }
                    .buttonStyle(.bordered)
            }
            HStack(spacing: 10) {
                if detail.thread != nil { modelMenu }
                Spacer(minLength: 0)
                if let active = detail.activeTurn, !detail.showingCache {
                    HStack {
                        if pinned.isEmpty {
                            ProgressView().controlSize(.small)
                            Text(active.status == .queued ? "排队中" : "处理中")
                                .foregroundStyle(.secondary).lineLimit(1)
                                .accessibilityValue("当前模型 \(active.model.name)")
                        }
                        Button("停止", systemImage: "stop.circle.fill") { Task { await controller.interrupt(in: detail) } }
                            .labelStyle(.iconOnly).font(.title2).tint(.red)
                            .frame(minWidth: 44, minHeight: 44)
                            .disabled(!controller.isConnected)
                    }.font(.subheadline).layoutPriority(1)
                }
            }.padding(.leading, 20).padding(.trailing, 12)
            Composer(isAgent: isAgent, text: Binding(get: { controller.drafts[threadID] ?? "" }, set: { controller.drafts[threadID] = $0 }),
                     sending: controller.isSending(threadID),
                     ready: controller.isConnected && !detail.isLoading && detail.thread != nil) {
                let text = controller.drafts[threadID] ?? ""
                following = true
                Task { await controller.send(text: text, threadId: threadID, in: detail) }
            }
        }
        .background(Color.duskCanvas.ignoresSafeArea())
        .onAppear {
            detail.visible = true
            if detail.needsRefresh { Task { await controller.reloadDetail(detail) } }
        }
        .onDisappear { detail.visible = false }
        .navigationTitle(detail.thread?.title.nonEmptyTitle ?? controller.threadList.threads.first(where: { $0.id == threadID })?.title.nonEmptyTitle ?? "新对话")
        .navigationBarTitleDisplayMode(.inline)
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

    @ViewBuilder
    private var modelMenu: some View {
        let inherited = detail.inheritedConnection ?? controller.models?.default
        if let connection = detail.chosenConnection ?? inherited, !connection.isEmpty {
            let choices = controller.models?.data ?? []
            let current = choices.first { $0.connection == connection }
            Menu {
                if let inherited {
                    Button("沿用会话模型 · \(inherited)") { detail.chosenConnection = nil }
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
                HStack(spacing: 5) {
                    Image(systemName: "sparkles")
                    Text(current?.name ?? connection).lineLimit(1)
                    if current == nil && controller.models != nil { Text("不可用") }
                    Image(systemName: "chevron.down")
                }.font(.subheadline).frame(minHeight: 44).accessibilityLabel("下一轮模型 \(current?.name ?? connection)")
            }
            .disabled(choices.isEmpty || !controller.isConnected || detail.isLoading || controller.isSending(threadID))

        }
    }

    private func timeline(_ messages: [ItemRow]) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if detail.hasMore {
                        Button(loadingOlder ? "加载中…" : "加载更早的消息") {
                            loadingOlder = true
                            following = false
                            Task { await controller.loadOlderItems(in: detail); loadingOlder = false }
                        }.font(.subheadline).frame(maxWidth: .infinity).disabled(loadingOlder || detail.isLoading)
                    }
                    ForEach(messages) { item in
                        ItemRowView(item: item, isAgent: isAgent, isRadar: isRadar)
                    }
                    Color.clear.frame(height: 1).id("timeline-bottom")
                }.padding(.horizontal, 18).padding(.top, 16)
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
            .onChange(of: messages.last?.id) { _, _ in
                if following && !reading { proxy.scrollTo("timeline-bottom", anchor: .bottom) }
            }
            .onChange(of: messages.last?.type == .agentMessage ? messages.last?.text?.utf8.count : nil) { _, _ in
                if following && !reading { proxy.scrollTo("timeline-bottom", anchor: .bottom) }
            }
            .overlay(alignment: .bottomTrailing) {
                if !following {
                    Button {
                        following = true
                        withAnimation { proxy.scrollTo("timeline-bottom", anchor: .bottom) }
                    } label: {
                        Image(systemName: "arrow.down").frame(width: 44, height: 44)
                            .background(.regularMaterial, in: Circle()).shadow(color: .black.opacity(0.12), radius: 5)
                    }.accessibilityLabel("回到最新消息").padding()
                }
            }
        }
    }
}

private extension String {
    var nonEmptyTitle: String? { isEmpty ? nil : self }
}

struct Composer: View {
    let isAgent: Bool
    @Binding var text: String
    let sending: Bool
    let ready: Bool
    let onSend: () -> Void
    private var canSend: Bool { ready && !sending && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        HStack(alignment: .bottom, spacing: 6) {
            TextField(isAgent ? "给 Super Agent 发消息" : "给 Ollupi 发消息", text: $text, axis: .vertical)
                .lineLimit(1...5).padding(.leading, 14).padding(.vertical, 12)
            Button(action: onSend) {
                Group {
                    if sending { ProgressView() }
                    else {
                        Image(systemName: "arrow.up").font(.body.weight(.semibold))
                            .foregroundStyle(Color.duskOnInk)
                            .frame(width: 36, height: 36)
                            .background(Color.duskInk, in: Circle())
                            .opacity(canSend ? 1 : 0.4)
                    }
                }.frame(width: 44, height: 44)
            }
            .accessibilityLabel("发送消息")
            .disabled(!canSend)
        }
        .padding(5)
        .background(Color.duskSurface, in: RoundedRectangle(cornerRadius: 27))
        .overlay(RoundedRectangle(cornerRadius: 27).stroke(Color.duskText.opacity(0.06)))
        .padding(.horizontal, 16).padding(.top, 2).padding(.bottom, 8)
    }
}
