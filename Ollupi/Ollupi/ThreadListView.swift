import SwiftUI
import OllupiProtocol

struct ThreadListView: View {
    @Environment(GatewayController.self) private var controller
    @State private var query = ""
    @Binding var sidebar: Bool
    @State private var creating = false
    @FocusState private var searching: Bool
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
        VStack(spacing: 0) {
            conversationBar
            conversations
        }
        .background(Color.duskCanvas.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .onChange(of: list.selectedWorkspaceId) { _, _ in query = "" }
    }

    private var conversationBar: some View {
        let name = list.selectedWorkspaceId.map(workspace) ?? "全部对话"
        return HStack(spacing: 10) {
            Button {
                sidebar = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "sidebar.left").font(.title3)
                    Text(name).font(.subheadline.weight(.semibold))
                        .lineLimit(1).truncationMode(.middle).frame(maxWidth: 86, alignment: .leading)
                        .fixedSize(horizontal: true, vertical: false)
                }
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("切换工作区")
            .accessibilityValue(name)

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("搜索对话", text: $query)
                    .textFieldStyle(.plain)
                    .focused($searching)
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .onSubmit { searching = false }
                if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel("清空搜索")
                }
            }
            .font(.subheadline)
            .foregroundStyle(Color.duskText)
            .padding(.leading, 12)
            .padding(.trailing, query.isEmpty ? 12 : 0)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(Color.duskSurface, in: Capsule())
            .contentShape(Capsule())
            .onTapGesture { searching = true }

            Button {
                searching = false
                creating = true
                Task { await controller.newThread(); creating = false }
            } label: {
                Group {
                    if creating { ProgressView() } else { Image(systemName: "square.and.pencil").font(.title2) }
                }
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("新建对话")
            .disabled(!controller.isConnected || creating)
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.duskInk)
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .padding(.vertical, 6)
    }

    private var conversations: some View {
        let rows = visible
        return List {
            if let phase = list.phase, rows.isEmpty {
                SyncHint(phase.rawValue).listRowSeparator(.hidden).listRowBackground(Color.clear)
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
                .listRowBackground(Color.clear)
                .contextMenu {
                    Button("复制标题", systemImage: "doc.on.doc") { UIPasteboard.general.string = thread.title }
                }
            }
            if rows.isEmpty && list.error == nil && !list.isLoading {
                ContentUnavailableView {
                    Image(decorative: query.isEmpty ? "Wolf-rest" : "Wolf-sniff")
                        .resizable().scaledToFit().frame(width: 96, height: 96)
                    Text(query.isEmpty ? "开始新对话" : "没有匹配的对话").foregroundStyle(Color.duskText)
                } description: {
                    Text(query.isEmpty ? "点右上角的写作按钮，向 Ollupi 描述任务。" : "试试其他关键词或工作区。")
                }.listRowSeparator(.hidden).listRowBackground(Color.clear)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.immediately)
        .refreshable { await controller.refresh() }
    }

}

private struct ThreadRowView: View {
    let thread: ThreadRow
    let workspace: String
    let hasDraft: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(thread.title.isEmpty ? "新对话" : thread.title).foregroundStyle(Color.duskText)
                .font(.body.weight(.medium)).lineLimit(2).lineSpacing(3)
                .multilineTextAlignment(.leading)
            HStack(spacing: 8) {
                if hasDraft { Text("草稿").foregroundStyle(.orange) }
                switch thread.status {
                case .active: Label("进行中", systemImage: "waveform").foregroundStyle(Color.duskInk)
                case .waitingOnApproval: Label("待审批", systemImage: "hand.raised").foregroundStyle(.orange)
                case .waitingOnUserInput: Label("待回答", systemImage: "questionmark.bubble").foregroundStyle(Color.duskAccent)
                case .waitingOnClient: Label("等待客户端", systemImage: "desktopcomputer").foregroundStyle(Color.duskInk)
                case .idle: EmptyView()
                }
                if thread.role == .radarMainAgent || thread.title.hasPrefix("Radar · @") {
                    Image(systemName: "dot.radiowaves.left.and.right").foregroundStyle(Color.duskInk)
                        .accessibilityLabel("Radar")
                }
                Text(workspace).foregroundStyle(workspace == "Super Agent" ? Color.duskInk : Color.secondary).lineLimit(1).truncationMode(.middle)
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

    private func title(for id: String) -> String {
        if let thread = controller.threadDetail.thread, thread.id == id, !thread.title.isEmpty {
            return thread.title
        }
        return controller.threadList.threads.first { $0.id == id && !$0.title.isEmpty }?.title ?? "新对话"
    }

    var body: some View {
        @Bindable var controller = controller
        ZStack(alignment: .leading) {
            NavigationStack(path: $controller.path) {
                ThreadListView(sidebar: $sidebar)
                    .navigationDestination(for: String.self) { id in
                        ThreadDetailView(threadID: id, detail: controller.threadDetail)
                            .toolbar(.visible, for: .navigationBar)
                            .navigationTitle(title(for: id))
                            .navigationBarTitleDisplayMode(.inline)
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
                        .background { DuskGround() }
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
    @State private var diagnostics = false
    private var list: ThreadListStore { controller.threadList }

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                OllupiWordmark(width: 88)
                Image(decorative: "Dragonfly").resizable().scaledToFit().frame(width: 36, height: 32)
                Spacer()
                Button { sidebar = false } label: {
                    Image(systemName: "xmark").frame(width: 44, height: 44)
                }.accessibilityLabel("关闭侧边栏")
            }.padding(.horizontal, 18)
            HStack {
                Image(systemName: "magnifyingglass")
                TextField("查找工作区", text: $query).autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
            }.padding(11).background(Color.duskCanvas, in: RoundedRectangle(cornerRadius: 13))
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
            Button {
                diagnostics = true
            } label: {
                HStack {
                    Label("网络诊断", systemImage: "waveform.path.ecg")
                    Spacer()
                    if let ms = controller.probeMS { Text("\(ms) ms").monospacedDigit() }
                    Image(systemName: "chevron.right").font(.caption)
                }.frame(minHeight: 38).padding(.horizontal, 20)
            }.sheet(isPresented: $diagnostics) { ConnectionDiagnostics() }
            HStack {
                Circle().fill(controller.isConnected ? Color.duskInk : Color.orange).frame(width: 8, height: 8)
                Text(controller.connectionLabel).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                Spacer()
                Button("断开") { confirm = true }.frame(minHeight: 44)
            }.padding(.horizontal, 20)
        }
        .confirmationDialog("断开服务器连接？", isPresented: $confirm, titleVisibility: .visible) {
            Button("断开连接", role: .destructive) { Task { await controller.disconnect() } }
            Button("取消", role: .cancel) {}
        } message: { Text("登录信息、草稿和已缓存的对话仍保存在本机。") }
    }

    private func workspaceButton(_ id: String?, _ title: String) -> some View {
        let selected = list.selectedWorkspaceId == id
        let radar = list.workspaces.contains { $0.id == id && $0.kind == .radar }
        return Button {
            controller.selectWorkspace(id)
            sidebar = false
        } label: {
            HStack(spacing: 12) {
                Image(systemName: id == nil ? "square.grid.2x2" : radar ? "dot.radiowaves.left.and.right" : "folder").frame(width: 22)
                Text(title).lineLimit(2).multilineTextAlignment(.leading)
                Spacer()
                if selected { Image(systemName: "checkmark").font(.footnote.bold()) }
            }
            .font(.body.weight(selected ? .semibold : .regular))
            .padding(.horizontal, 14).frame(minHeight: 50)
            .foregroundStyle(selected ? Color.duskInk : Color.duskText)
            .background(selected ? Color.duskInk.opacity(0.11) : .clear, in: RoundedRectangle(cornerRadius: 14))
            .contentShape(Rectangle())
        }.accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct AgentHome: View {
    @Environment(GatewayController.self) private var controller
    @FocusState private var focused: Bool

    var body: some View {
        Group {
            if let id = controller.agentDetail.threadId {
                ThreadDetailView(threadID: id, detail: controller.agentDetail).id(id)
            } else {
                welcome
            }
        }
        .onChange(of: controller.agentDraft) { _, text in
            if text.isEmpty && !controller.startingAgent && controller.agentDetail.threadId == nil {
                Task { await controller.syncAgent() }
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
                        VStack(spacing: 8) {
                            Image(decorative: "Wolf-listen").resizable().scaledToFit().frame(width: 110, height: 110)
                            Text("今天想让我做什么？").font(.title2.bold()).foregroundStyle(Color.duskText)
                            Text("我可以跨工作区安排任务、跟进进展。")
                                .font(.subheadline).foregroundStyle(Color.duskMuted)
                        }.multilineTextAlignment(.center).frame(maxWidth: .infinity)
                        VStack(spacing: 8) {
                            suggestion("汇总各项目的最新进展", "chart.bar")
                            suggestion("整理需要我确认的事项", "checklist")
                            suggestion("安排接下来的工作", "calendar")
                        }.padding(.top, 14)
                        Spacer(minLength: 16)
                    }.frame(minHeight: geo.size.height, alignment: .leading).padding(.horizontal, 22)
                }.scrollDismissesKeyboard(.interactively)
            }
            if let phase = controller.threadList.phase, phase == .workspaces {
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
        }.background(Color.duskCanvas.ignoresSafeArea())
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
                .background(Color.duskSurface, in: RoundedRectangle(cornerRadius: 16))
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

private struct ConnectionDiagnostics: View {
    @Environment(GatewayController.self) private var controller
    @Environment(\.dismiss) private var dismiss
    private func ms(_ value: Int?) -> String { value.map { "\($0) ms" } ?? "暂无" }
    private var measurements: [(String,String)] {
        [
            ("网络", controller.networkType),
            ("建连与初始化", ms(controller.connectionMS)),
            ("网关往返", ms(controller.probeMS)),
            ("工作区列表", ms(controller.threadList.lastWorkspaceMS)),
            ("工作区首屏", ms(controller.threadList.lastListMS)),
            ("对话详情", ms(controller.threadDetail.lastLoadMS)),
            ("Super Agent", ms(controller.agentDetail.lastLoadMS)),
            ("发送确认", ms(controller.sendMS)),
            ("本次会话重连", "\(controller.reconnects) 次")
        ]
    }
    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(measurements, id: \.0) { name, value in
                        LabeledContent(name, value: value).monospacedDigit()
                    }
                    Button(controller.checking ? "检测中…" : "检测并刷新") { controller.verifyConnection() }
                        .disabled(controller.checking)
                } footer: {
                    Text("网关往返包含服务器处理时间。发送确认不含模型生成时间。")
                }
                Section("本地同步") {
                    LabeledContent("工作区", value: "\(controller.threadList.workspaces.count)")
                    LabeledContent("未归档对话", value: "\(controller.threadList.threads.count)")
                    if let error = controller.threadList.cacheError ?? controller.threadDetail.cacheError ?? controller.agentDetail.cacheError {
                        Text(error).foregroundStyle(.red)
                    }
                    Text(controller.threadList.allowHistory ? "优先更新最近对话，空闲时补齐历史。" : "当前网络仅优先更新近期对话，旧消息按需加载。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section("近期连接事件") {
                    ForEach(Array(controller.timeline.enumerated()), id: \.offset) { event in
                        Text(event.element).font(.footnote).monospacedDigit()
                    }
                    ShareLink(item: (measurements.map { $0.0 + " " + $0.1 } + controller.timeline).joined(separator: "\n")) {
                        Label("分享诊断记录", systemImage: "square.and.arrow.up")
                    }
                }
            }
            .scrollContentBackground(.hidden).background(Color.duskCanvas)
            .navigationTitle("网络诊断").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("完成") { dismiss() } }
        }
    }
}
