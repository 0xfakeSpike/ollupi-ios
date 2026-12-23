import SwiftUI
import OllupiProtocol

struct ThreadListView: View {
    @Environment(GatewayController.self) private var controller
    @State private var query = ""
    @State private var searchOpen = false
    @State private var workspacesOpen = false
    @State private var creating = false
    @FocusState private var searching: Bool
    private var list: ThreadListStore { controller.threadList }

    private enum Grouping: String, CaseIterable {
        case waiting = "待处理", active = "进行中", today = "今天", yesterday = "昨天", earlier = "更早"
    }

    var body: some View {
        let names = Dictionary(list.workspaces.map { ($0.id, $0.name) }, uniquingKeysWith: { _, last in last })
        let hubs = Set(list.workspaces.filter { $0.kind == .hub }.map(\.id))
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let rows = list.threads.filter {
            !hubs.contains($0.workspaceId) && $0.role != .hubMainAgent &&
            (list.selectedWorkspaceId == nil || list.selectedWorkspaceId == $0.workspaceId) &&
            (term.isEmpty || $0.title.localizedCaseInsensitiveContains(term)
                || names[$0.workspaceId]?.localizedCaseInsensitiveContains(term) == true)
        }
        let calendar = Calendar.current
        let sections = Dictionary(grouping: rows) { thread -> Grouping in
            switch thread.status {
            case .waitingOnApproval, .waitingOnUserInput, .waitingOnClient: return .waiting
            case .active: return .active
            case .idle:
                if calendar.isDateInToday(thread.updatedAt) { return .today }
                if calendar.isDateInYesterday(thread.updatedAt) { return .yesterday }
                return .earlier
            }
        }
        VStack(spacing: 0) {
            conversationBar(list.selectedWorkspaceId.flatMap { names[$0] } ?? "全部对话")
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if let phase = list.phase, rows.isEmpty { SyncHint(phase.rawValue) }
                    if let error = list.error {
                        Text(error).font(.subheadline).foregroundStyle(.red)
                        Button("重新加载") { Task { await controller.refresh() } }.frame(minHeight: 44)
                    }
                    ForEach(Grouping.allCases, id: \.self) { section in
                        if let threads = sections[section] {
                            Text(section.rawValue)
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(section == .waiting ? Color.duskAccent : .duskMuted)
                                .padding(.top, 18).padding(.bottom, 4)
                                .accessibilityAddTraits(.isHeader)
                            ForEach(threads) { thread in
                                Button { Task { await controller.openThread(thread.id) } } label: {
                                    ThreadRowView(thread: thread, workspace: names[thread.workspaceId] ?? "工作区",
                                                  hasDraft: !(controller.drafts[thread.id] ?? "").isEmpty)
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    Button("复制标题", systemImage: "doc.on.doc") { UIPasteboard.general.string = thread.title }
                                }
                                if thread.id != threads.last?.id { Divider().padding(.leading, 52) }
                            }
                        }
                    }
                }
                .frame(maxWidth: 720, alignment: .leading)
                .padding(.horizontal, 20).padding(.bottom, 18)
            }
            .overlay {
                if rows.isEmpty && list.error == nil && !list.isLoading {
                    ContentUnavailableView {
                        Image(decorative: term.isEmpty ? "Wolf-rest" : "Wolf-sniff")
                            .resizable().scaledToFit().frame(width: 108, height: 108)
                        Text(term.isEmpty ? "还没有对话" : "没有匹配的对话").font(.title3.bold())
                    } description: {
                        Text(term.isEmpty ? "在这里开始一个新任务。" : "换个关键词，或切换工作区。")
                    } actions: {
                        if term.isEmpty {
                            Button("新建对话", systemImage: "square.and.pencil", action: create)
                                .buttonStyle(.borderedProminent).disabled(!controller.isConnected || creating)
                        } else {
                            Button("清空搜索") { query = "" }
                        }
                    }
                }
            }
            .scrollDismissesKeyboard(.immediately)
            .refreshable { await controller.refresh() }
        }
        .background(Color.duskCanvas.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $workspacesOpen) {
            WorkspacePicker().presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
        }
        .simultaneousGesture(DragGesture(minimumDistance: 25).onEnded { drag in
            if drag.startLocation.x < 32 && drag.translation.width > 70 && abs(drag.translation.height) < drag.translation.width {
                workspacesOpen = true
            }
        })
        .onChange(of: list.selectedWorkspaceId) { _, _ in query = ""; searchOpen = false }
    }

    private func create() {
        guard !creating, controller.isConnected else { return }
        searching = false
        creating = true
        Task { await controller.newThread(); creating = false }
    }

    private func conversationBar(_ name: String) -> some View {
        HStack(spacing: 8) {
            if searchOpen {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                    TextField("搜索对话或工作区", text: $query)
                        .foregroundStyle(Color.duskText)
                        .focused($searching).submitLabel(.search)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                        .onSubmit { searching = false }
                        .onAppear { searching = true }
                    if !query.isEmpty {
                        Button { query = ""; searching = true } label: {
                            Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                        }.accessibilityLabel("清空搜索")
                    }
                }
                .padding(.leading, 14).frame(minHeight: 44)
                .background(Color.duskSurface, in: Capsule())
                Button("取消") { searchOpen = false; query = "" }.frame(minWidth: 44, minHeight: 44)
            } else {
                Button { workspacesOpen = true } label: {
                    HStack(spacing: 8) {
                        Text(name).font(.title2.bold()).lineLimit(1).truncationMode(.middle)
                            .foregroundStyle(Color.duskText)
                        Image(systemName: "chevron.down").font(.caption.bold())
                            .frame(width: 23, height: 23).background(Color.duskSurface, in: Circle())
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }.accessibilityLabel("切换工作区").accessibilityValue(name)
                Spacer(minLength: 0)
                Button { searchOpen = true } label: {
                    Image(systemName: "magnifyingglass").font(.title3.weight(.medium)).frame(width: 44, height: 44)
                }.accessibilityLabel("搜索对话")
                Button(action: create) {
                    Group {
                        if creating { ProgressView().tint(.duskOnInk) }
                        else { Image(systemName: "square.and.pencil").font(.headline) }
                    }.foregroundStyle(Color.duskOnInk).frame(width: 42, height: 42)
                        .background(Color.duskInk, in: Circle()).frame(width: 44, height: 44)
                }.accessibilityLabel("新建对话").disabled(!controller.isConnected || creating)
            }
        }
        .buttonStyle(.plain).foregroundStyle(Color.duskInk)
        .frame(maxWidth: 720).padding(.horizontal, 20).padding(.vertical, 8)
    }
}

private struct ThreadRowView: View {
    let thread: ThreadRow
    let workspace: String
    let hasDraft: Bool

    private var radar: Bool { thread.role == .radarMainAgent || thread.title.hasPrefix("Radar · @") }

    @ViewBuilder private var symbol: some View {
        switch thread.status {
        case .waitingOnApproval: Image(systemName: "hand.raised.fill")
        case .waitingOnUserInput: Image(systemName: "questionmark.bubble.fill")
        case .waitingOnClient: Image(systemName: "desktopcomputer")
        case .active: Image(systemName: "waveform")
        case .idle:
            if radar {
                Image(systemName: "dot.radiowaves.left.and.right")
            } else if let initial = workspace.first {
                Text(String(initial).uppercased()).font(.headline).lineLimit(1).minimumScaleFactor(0.7)
            } else {
                Image(systemName: "bubble.left")
            }
        }
    }

    var body: some View {
        let waiting = thread.status != .active && thread.status != .idle
        let fill: Color = waiting ? .duskPeach : thread.status == .active ? .duskLilac : radar ? .duskRadar : .duskBubble
        HStack(alignment: .top, spacing: 12) {
            symbol.font(.body.weight(.medium))
                .foregroundStyle(waiting ? Color.duskAccent : .duskInk)
                .frame(width: 40, height: 40)
                .background(fill.opacity(thread.status == .idle ? 1 : 0.5), in: RoundedRectangle(cornerRadius: 14))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(thread.title.isEmpty ? "新对话" : thread.title)
                    .foregroundStyle(Color.duskText).font(.body.weight(.medium))
                    .lineLimit(2).lineSpacing(2).multilineTextAlignment(.leading)
                HStack(spacing: 7) {
                    if hasDraft { Text("草稿").foregroundStyle(Color.duskAccent) }
                    switch thread.status {
                    case .waitingOnApproval: Text("待审批").foregroundStyle(Color.duskAccent)
                    case .waitingOnUserInput: Text("待回答").foregroundStyle(Color.duskAccent)
                    case .waitingOnClient: Text("等待设备").foregroundStyle(Color.duskAccent)
                    case .active, .idle: EmptyView()
                    }
                    Text(workspace).truncationMode(.middle)
                    Spacer(minLength: 0)
                    Text(thread.updatedAt, format: .relative(presentation: .named, unitsStyle: .abbreviated))
                        .monospacedDigit().layoutPriority(1)
                }.font(.footnote).foregroundStyle(Color.duskMuted).lineLimit(1)
            }
        }
        .padding(.vertical, 14).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
    }
}

struct ConversationTab: View {
    @Environment(GatewayController.self) private var controller
    var body: some View {
        @Bindable var controller = controller
        NavigationStack(path: $controller.path) {
            ThreadListView()
                .navigationDestination(for: String.self) { id in
                    let current = controller.threadDetail.thread
                    let title = (current?.id == id ? current?.title : controller.threadList.threads.first { $0.id == id }?.title) ?? ""
                    ThreadDetailView(threadID: id, detail: controller.threadDetail)
                        .toolbar(.visible, for: .navigationBar)
                        .toolbar(.hidden, for: .tabBar)
                        .navigationTitle(title.isEmpty ? "新对话" : title)
                        .navigationBarTitleDisplayMode(.inline)
                }
        }
        .onChange(of: controller.path) { _, path in
            if path.isEmpty { controller.threadDetail.reset() }
        }
    }
}

private struct WorkspacePicker: View {
    @Environment(GatewayController.self) private var controller
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var confirm = false
    @State private var diagnostics = false
    private var list: ThreadListStore { controller.threadList }

    var body: some View {
        let matches = list.workspaces.filter {
            $0.kind != .hub && ($0.archivedAt == nil || $0.archivedAt == .null)
            && (query.isEmpty || $0.name.localizedCaseInsensitiveContains(query))
        }
        NavigationStack {
            List {
                Section {
                    workspaceButton(nil, "全部对话", icon: "square.grid.2x2")
                    ForEach(matches) { workspace in
                        workspaceButton(workspace.id, workspace.name,
                                        icon: workspace.kind == .radar ? "dot.radiowaves.left.and.right" : "folder")
                    }
                    if list.phase == .workspaces { SyncHint("正在加载工作区…") }
                    if let error = list.error, list.workspaces.isEmpty {
                        Text(error).font(.footnote).foregroundStyle(.red)
                        Button("重试") { Task { await controller.refresh() } }
                    } else if matches.isEmpty && !query.isEmpty {
                        Text("没有匹配的工作区").foregroundStyle(Color.duskMuted)
                    }
                }.listRowBackground(Color.duskCard)
                Section {
                    Button { diagnostics = true } label: {
                        HStack {
                            Label("网络诊断", systemImage: "waveform.path.ecg")
                            Spacer()
                            if let ms = controller.probeMS { Text("\(ms) ms").monospacedDigit() }
                            Image(systemName: "chevron.right").font(.caption)
                        }
                    }
                    HStack {
                        Text(controller.connectionLabel).font(.subheadline).foregroundStyle(Color.duskMuted)
                        Spacer()
                        Button("断开连接") { confirm = true }.foregroundStyle(Color.duskAccent)
                    }
                }.listRowBackground(Color.duskCard)
            }
            .scrollContentBackground(.hidden).background(Color.duskCanvas)
            .navigationTitle("工作区").navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "查找工作区")
            .toolbar { Button("完成") { dismiss() } }
            .sheet(isPresented: $diagnostics) { ConnectionDiagnostics() }
            .confirmationDialog("断开服务器连接？", isPresented: $confirm, titleVisibility: .visible) {
                Button("断开连接", role: .destructive) { Task { await controller.disconnect() } }
                Button("取消", role: .cancel) {}
            } message: { Text("登录信息、草稿和已缓存的对话仍保存在本机。") }
        }
    }

    private func workspaceButton(_ id: String?, _ title: String, icon: String) -> some View {
        let selected = list.selectedWorkspaceId == id
        return Button {
            controller.selectWorkspace(id)
            dismiss()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon).frame(width: 22)
                Text(title).lineLimit(2).multilineTextAlignment(.leading)
                Spacer()
                if selected { Image(systemName: "checkmark").font(.footnote.bold()) }
            }
            .font(.body.weight(selected ? .semibold : .regular))
            .foregroundStyle(selected ? Color.duskInk : Color.duskText)
            .frame(minHeight: 36).contentShape(Rectangle())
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
            ScrollView {
                VStack(spacing: 28) {
                    VStack(spacing: 10) {
                        Image(decorative: "Horizon").resizable().scaledToFit()
                            .overlay(alignment: .bottom) {
                                Image(decorative: "Wolf-listen").resizable().scaledToFit()
                                    .padding(.bottom, 5).offset(x: -32)
                            }
                            .frame(maxWidth: 440)
                        Text("今天想做点什么？").font(.title.bold()).foregroundStyle(Color.duskText)
                        Text("我可以帮你跟进各个工作区的任务。")
                            .font(.subheadline).foregroundStyle(Color.duskMuted)
                    }.multilineTextAlignment(.center)
                    VStack(spacing: 0) {
                        suggestion("汇总各项目的最新进展", "chart.bar")
                        Divider().padding(.leading, 46)
                        suggestion("整理需要我确认的事项", "checklist")
                        Divider().padding(.leading, 46)
                        suggestion("安排接下来的工作", "calendar")
                    }
                    .padding(.horizontal, 16).padding(.vertical, 4)
                    .background(Color.duskCard, in: RoundedRectangle(cornerRadius: 22))
                    .overlay(RoundedRectangle(cornerRadius: 22).stroke(Color.duskInk.opacity(0.06)))
                }
                .frame(maxWidth: 500).padding(.horizontal, 22).padding(.vertical, 24)
                .frame(maxWidth: .infinity)
            }.defaultScrollAnchor(.center, for: .alignment)
                .scrollBounceBehavior(.basedOnSize).scrollDismissesKeyboard(.interactively)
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
            Composer(isAgent: true, focus: $focused, text: $controller.agentDraft, sending: controller.startingAgent, ready: controller.isConnected) {
                Task { _ = await controller.sendToAgent() }
            }.disabled(controller.startingAgent)
        }.background {
            Color.duskCanvas.ignoresSafeArea()
            DuskGround().opacity(0.46)
        }
    }

    private func suggestion(_ title: String, _ icon: String) -> some View {
        Button {
            controller.agentDraft = title
            focused = true
        } label: {
            HStack(spacing: 13) {
                Image(systemName: icon).frame(width: 32, height: 32)
                    .background(Color.duskBubble, in: Circle())
                Text(title).foregroundStyle(Color.duskText).font(.subheadline.weight(.medium))
                    .multilineTextAlignment(.leading)
                Spacer()
                Image(systemName: "arrow.up.left").font(.caption.weight(.medium)).foregroundStyle(Color.duskMuted)
            }.frame(minHeight: 58).contentShape(Rectangle())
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
