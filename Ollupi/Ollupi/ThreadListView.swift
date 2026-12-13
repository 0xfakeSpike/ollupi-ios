import SwiftUI
import OllupiProtocol

struct ThreadListView: View {
    @Environment(GatewayController.self) private var controller
    @State private var query = ""
    @Binding var sidebar: Bool
    @State private var creating = false
    private var list: ThreadListStore { controller.threadList }
    private func workspace(_ id: String) -> String {
        if controller.isHub(id) { return "Super Agent" }
        return list.workspaces.first { $0.id == id }?.name ?? "工作区"
    }
    private var visible: [ThreadRow] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return list.threads.filter {
            !controller.isHub($0.workspaceId) && $0.role != .hubMainAgent &&
            (list.selectedWorkspaceId == nil || list.selectedWorkspaceId == $0.workspaceId) &&
            (term.isEmpty || $0.title.localizedCaseInsensitiveContains(term)
                || workspace($0.workspaceId).localizedCaseInsensitiveContains(term))
        }
    }

    var body: some View {
        let rows = visible
        List {
            if let phase = list.phase, phase != .older {
                SyncHint(phase.rawValue).listRowSeparator(.hidden)
            }
            if let error = list.error {
                VStack(alignment: .leading, spacing: 8) {
                    Text(error).font(.subheadline).foregroundStyle(.red)
                    Button("重新加载") { Task { await controller.refresh() } }
                }
            }
            ForEach(rows) { thread in
                Button {
                    Task { await controller.openThread(thread.id) }
                } label: {
                    ThreadRowView(thread: thread, workspace: workspace(thread.workspaceId),
                                  hasDraft: !(controller.drafts[thread.id] ?? "").isEmpty)
                }
                .buttonStyle(.plain)
                .disabled(!controller.isConnected)
                .contextMenu {
                    Button("复制标题", systemImage: "doc.on.doc") { UIPasteboard.general.string = thread.title }
                }
            }
            if list.phase == .older {
                SyncHint("正在加载更早的对话…").listRowSeparator(.hidden)
            } else if rows.isEmpty && list.error == nil && !list.isLoading && !list.hasMore {
                ContentUnavailableView(
                    !query.isEmpty ? "没有匹配的对话" : "开始新对话",
                    systemImage: !query.isEmpty ? "magnifyingglass" : "bubble.left.and.bubble.right",
                    description: Text(list.hasMore ? "可继续加载更早的对话" : query.isEmpty ? "点右上角的写作按钮，向 Ollupi 描述任务。" : "试试其他关键词或工作区。")
                ).listRowSeparator(.hidden)
            }
            if list.hasMore && !list.isLoading {
                Button("加载更早的对话") { Task { await controller.loadMoreThreads() } }
                    .frame(maxWidth: .infinity).listRowSeparator(.hidden)

            }
        }
        .listStyle(.plain)
        .navigationTitle(list.selectedWorkspaceId.map(workspace) ?? "全部对话")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜索对话")
        .onChange(of: list.selectedWorkspaceId) { _, _ in query = "" }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    sidebar = true
                } label: { Image(systemName: "sidebar.left") }
                .accessibilityLabel("工作区")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    creating = true
                    Task { await controller.newThread(); creating = false }
                } label: {
                    if creating { ProgressView() } else { Image(systemName: "square.and.pencil") }
                }
                .accessibilityLabel("新建对话")
                .disabled(!controller.isConnected || creating)
            }
        }
        .refreshable { await controller.refresh() }
    }

}

private struct ThreadRowView: View {
    let thread: ThreadRow
    let workspace: String
    let hasDraft: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(thread.title.isEmpty ? "新对话" : thread.title)
                .font(.body.weight(.medium)).lineLimit(2).lineSpacing(3)
                .multilineTextAlignment(.leading)
            HStack(spacing: 8) {
                if hasDraft { Text("草稿").foregroundStyle(.orange) }
                switch thread.status {
                case .active: Label("进行中", systemImage: "waveform").foregroundStyle(Color.lagoon)
                case .waitingOnApproval: Label("待审批", systemImage: "hand.raised").foregroundStyle(.orange)
                case .waitingOnUserInput: Label("待回答", systemImage: "questionmark.bubble").foregroundStyle(.blue)
                case .waitingOnClient: Label("等待客户端", systemImage: "desktopcomputer").foregroundStyle(.purple)
                case .idle: EmptyView()
                }
                Text(workspace).foregroundStyle(workspace == "Super Agent" ? Color.lagoon : Color.secondary).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                Text(thread.updatedAt, format: .relative(presentation: .named, unitsStyle: .abbreviated))
                    .layoutPriority(1)
            }.font(.footnote).foregroundStyle(.secondary)
        }
        .padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
    }
}


struct ConversationTab: View {
    @Environment(GatewayController.self) private var controller
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var sidebar = false

    var body: some View {
        @Bindable var controller = controller
        ZStack(alignment: .leading) {
            NavigationStack(path: $controller.path) {
                ThreadListView(sidebar: $sidebar)
                    .navigationDestination(for: String.self) { id in
                        ThreadDetailView(threadID: id, detail: controller.threadDetail)
                    }
            }
            .onChange(of: controller.path) { _, path in
                if path.isEmpty { controller.threadDetail.reset() }
            }
            .accessibilityHidden(sidebar)
            .simultaneousGesture(DragGesture(minimumDistance: 25).onEnded { drag in
                if controller.path.isEmpty && drag.startLocation.x < 32 && drag.translation.width > 70
                    && abs(drag.translation.height) < drag.translation.width {
                    sidebar = true
                }
            })
            if sidebar {
                Color.black.opacity(0.27).ignoresSafeArea()
                    .onTapGesture { sidebar = false }
                    .accessibilityHidden(true)
                    .transition(.opacity)
                GeometryReader { geometry in
                    WorkspaceDrawer(sidebar: $sidebar)
                        .frame(width: min(geometry.size.width * 0.85, 370))
                        .frame(maxHeight: .infinity)
                        .background(Color(.systemBackground).ignoresSafeArea())
                        .simultaneousGesture(DragGesture(minimumDistance: 25).onEnded { drag in
                            if drag.translation.width < -60 && abs(drag.translation.height) < -drag.translation.width {
                                sidebar = false
                            }
                        })
                }.allowsHitTesting(true).transition(.move(edge: .leading))
            }
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: sidebar)
        .onChange(of: sidebar) { _, open in
            if open { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }
        }
        .onDisappear { sidebar = false }
    }
}

private struct WorkspaceDrawer: View {
    @Environment(GatewayController.self) private var controller
    @Binding var sidebar: Bool
    @State private var query = ""
    @State private var confirm = false
    private var list: ThreadListStore { controller.threadList }

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Text("工作区").font(.title2.bold())
                Spacer()
                Button { sidebar = false } label: {
                    Image(systemName: "xmark").frame(width: 44, height: 44)
                }.accessibilityLabel("关闭侧边栏")
            }.padding(.horizontal, 18)
            HStack {
                Image(systemName: "magnifyingglass")
                TextField("查找工作区", text: $query).autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
            }.padding(11).background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 13))
                .padding(.horizontal, 16)
            ScrollView {
                LazyVStack(spacing: 4) {
                    if list.phase == .workspaces { SyncHint("正在加载工作区…") }
                    if let error = list.error, list.workspaces.isEmpty {
                        Text(error).font(.footnote).foregroundStyle(.red)
                        Button("重试") { Task { await controller.refresh() } }
                    }
                    workspaceButton(nil, "全部对话")
                    Divider().padding(.vertical, 5)
                    ForEach(list.workspaces.filter {
                        $0.kind != .hub && ($0.archivedAt == nil || $0.archivedAt == .null)
                        && (query.isEmpty || $0.name.localizedCaseInsensitiveContains(query))
                    }) { workspace in
                        workspaceButton(workspace.id, workspace.name)
                    }
                }.padding(.horizontal, 12)
            }.scrollDismissesKeyboard(.interactively)
            Divider()
            HStack {
                Circle().fill(controller.isConnected ? Color.lagoon : Color.orange).frame(width: 8, height: 8)
                Text(controller.connectionLabel).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                Spacer()
                Button("断开") { confirm = true }.frame(minHeight: 44)
            }.padding(.horizontal, 20)
        }
        .confirmationDialog("断开服务器连接？", isPresented: $confirm, titleVisibility: .visible) {
            Button("断开连接", role: .destructive) { Task { await controller.disconnect() } }
            Button("取消", role: .cancel) {}
        } message: { Text("未发送的草稿会被清除，登录信息仍保存在本机。") }
    }

    private func workspaceButton(_ id: String?, _ title: String) -> some View {
        let selected = list.selectedWorkspaceId == id
        return Button {
            list.selectedWorkspaceId = id
            sidebar = false
        } label: {
            HStack(spacing: 12) {
                Image(systemName: id == nil ? "square.grid.2x2" : "folder").frame(width: 22)
                Text(title).lineLimit(2).multilineTextAlignment(.leading)
                Spacer()
                if selected { Image(systemName: "checkmark").font(.footnote.bold()) }
            }
            .font(.body.weight(selected ? .semibold : .regular))
            .padding(.horizontal, 14).frame(minHeight: 50)
            .foregroundStyle(selected ? Color.lagoon : Color.primary)
            .background(selected ? Color.lagoon.opacity(0.11) : .clear, in: RoundedRectangle(cornerRadius: 14))
            .contentShape(Rectangle())
        }.accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct AgentHome: View {
    @Environment(GatewayController.self) private var controller
    @State private var history = false
    @FocusState private var focused: Bool

    var body: some View {
        Group {
            if let id = controller.agentDetail.threadId {
                ThreadDetailView(threadID: id, detail: controller.agentDetail).id(id)
            } else {
                welcome
                    .navigationTitle("Super Agent")
                    .navigationBarTitleDisplayMode(.inline)
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button { history = true } label: { Image(systemName: "clock.arrow.circlepath") }
                    .accessibilityLabel("Super Agent 历史对话")
                    .disabled(controller.startingAgent)
            }
            if controller.agentDetail.threadId != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        controller.agentDetail.reset()
                        controller.agentError = nil
                    } label: { Image(systemName: "square.and.pencil") }
                    .accessibilityLabel("新建 Super Agent 对话")
                }
            }
        }
        .sheet(isPresented: $history) {
            NavigationStack {
                List {
                    if let phase = controller.threadList.phase {
                        SyncHint(phase.rawValue)
                    }
                    if let error = controller.threadList.error {
                        Text(error).foregroundStyle(.red)
                        Button("重试") { Task { await controller.refresh() } }
                    }
                    ForEach(controller.agentThreads) { row in
                        Button {
                            history = false
                            Task { await controller.openAgent(row.id) }
                        } label: {
                            ThreadRowView(thread: row, workspace: "Super Agent", hasDraft: !(controller.drafts[row.id] ?? "").isEmpty)
                        }.buttonStyle(.plain)
                    }
                }
                .overlay {
                    if controller.agentThreads.isEmpty && controller.threadList.error == nil {
                        if !controller.threadList.isLoading && !controller.threadList.hasMore {
                            ContentUnavailableView("还没有历史对话", systemImage: "clock")
                        }
                    }
                }
                .navigationTitle("历史对话").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("完成") { history = false } }
                }
            }
        }
    }

    private var welcome: some View {
        @Bindable var controller = controller
        return VStack(spacing: 0) {
            GeometryReader { geo in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Spacer(minLength: 12)
                        OllupiMark(size: 58)
                        Text("今天想让我做什么？").font(.title.bold()).padding(.top, 6)
                        Text("把事情交给我，我会跨项目安排和跟进。")
                            .font(.subheadline).foregroundStyle(.secondary)
                        VStack(spacing: 8) {
                            suggestion("汇总各项目的最新进展", "chart.bar")
                            suggestion("整理需要我确认的事项", "checklist")
                            suggestion("安排接下来的工作", "calendar")
                        }.padding(.top, 14)
                        Spacer(minLength: 16)
                        if let recent = controller.agentThreads.first {
                            Button {
                                Task { await controller.openAgent(recent.id) }
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: "clock.arrow.circlepath")
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text("继续上次对话").font(.caption).foregroundStyle(.secondary)
                                        Text(recent.title.isEmpty ? "未命名对话" : recent.title).foregroundStyle(.primary).lineLimit(1)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right").font(.caption)
                                }.padding(.vertical, 12).contentShape(Rectangle())
                            }.disabled(controller.startingAgent || !controller.isConnected)
                        }
                    }.frame(minHeight: geo.size.height, alignment: .leading).padding(.horizontal, 22)
                }.scrollDismissesKeyboard(.interactively)
            }
            if let phase = controller.threadList.phase, phase != .older {
                SyncHint(phase.rawValue).padding(.horizontal, 22)
            } else if let error = controller.threadList.error {
                HStack {
                    Text(error).font(.footnote).foregroundStyle(.red)
                    Button("重试") { Task { await controller.refresh() } }
                }.padding(.horizontal)
            }
            if let error = controller.agentError {
                Text(error).font(.footnote).foregroundStyle(.red).padding(.horizontal)
            }
            Composer(isAgent: true, text: $controller.agentDraft, sending: controller.startingAgent, ready: controller.isConnected) {
                Task { _ = await controller.sendToAgent() }
            }.focused($focused).disabled(controller.startingAgent)
        }.background(LinearGradient(colors: [Color.lagoon.opacity(0.09), Color(.systemBackground), Color(.systemBackground)], startPoint: .topTrailing, endPoint: .bottom))
    }

    private func suggestion(_ title: String, _ icon: String) -> some View {
        Button {
            controller.agentDraft = title
            focused = true
        } label: {
            HStack(spacing: 13) {
                Image(systemName: icon).frame(width: 22)
                Text(title).foregroundStyle(.primary).font(.subheadline.weight(.medium))
                Spacer()
                Image(systemName: "arrow.up.left").font(.caption)
            }.padding(.horizontal, 16).frame(minHeight: 52)
                .background(Color.lagoon.opacity(0.065), in: RoundedRectangle(cornerRadius: 16))
        }.disabled(controller.startingAgent || !controller.agentDraft.isEmpty)
    }
}

struct SyncHint: View {
    let message: String
    @State private var slow = false
    init(_ message: String) { self.message = message }

    var body: some View {
        HStack(spacing: 9) {
            ProgressView().controlSize(.small)
            Text(slow ? message + " 服务器响应较慢" : message)
                .font(.footnote).foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }.padding(.vertical, 6)
        .accessibilityElement(children: .combine)
        .task(id: message) {
            slow = false
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            slow = true
        }
    }
}
