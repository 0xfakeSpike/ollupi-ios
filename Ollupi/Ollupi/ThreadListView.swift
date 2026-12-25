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

    var body: some View {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let (names, sections) = list.inbox(matching: query)
        ZStack(alignment: .top) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    Color.clear.frame(height: 50)
                    if let phase = list.phase, sections.isEmpty { SyncHint(phase.rawValue) }
                    if let error = list.error {
                        Text(error).font(.subheadline).foregroundStyle(.red)
                        Button("重新加载") { Task { await controller.refresh() } }.frame(minHeight: 38)
                    }
                    ForEach(ThreadListStore.Grouping.allCases, id: \.self) { section in
                        if let threads = sections[section] {
                            Text(section.rawValue)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(section == .waiting ? Color.duskAccent : .duskMuted)
                                .padding(.top, 10).padding(.bottom, 2)
                                .accessibilityAddTraits(.isHeader)
                            ForEach(threads) { thread in
                                Button { Task { await controller.openThread(thread.id) } } label: {
                                    ThreadRowView(thread: thread, workspace: names[thread.workspaceId] ?? "工作区",
                                                  showWorkspace: list.selectedWorkspaceId == nil,
                                                  hasDraft: !(controller.drafts[thread.id] ?? "").isEmpty)
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    Button("复制标题", systemImage: "doc.on.doc") { UIPasteboard.general.string = thread.title }
                                }
                                if thread.id != threads.last?.id {
                                    Rectangle().fill(Color.duskLine).frame(height: 0.5).padding(.leading, 32)
                                }
                            }
                        }
                    }
                    Color.clear.frame(height: 70)
                }
                .frame(maxWidth: 720, alignment: .leading)
                .padding(.horizontal, 14)
            }
            .overlay {
                if sections.isEmpty && list.error == nil && !list.isLoading {
                    VStack(spacing: 12) {
                        Image(systemName: term.isEmpty ? "bubble.left.and.bubble.right" : "magnifyingglass")
                            .font(.system(size: 32, weight: .light))
                            .foregroundStyle(Color.duskMuted.opacity(0.7))
                            .padding(.bottom, 4)
                        Text(term.isEmpty ? "还没有对话" : "没有匹配的对话")
                            .font(.title3.weight(.bold))
                            .foregroundStyle(Color.duskText)
                        Text(term.isEmpty ? "随时向你的电脑下发任务，或查看正在运行的进展。" : "换个关键词，或切换工作区。")
                            .font(.subheadline)
                            .foregroundStyle(Color.duskMuted)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 260)
                        if term.isEmpty {
                            Button(action: create) {
                                Text("新建对话")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(Color.duskOnInk)
                                    .padding(.horizontal, 22)
                                    .frame(minHeight: 42)
                                    .background(Color.duskInk, in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .padding(.top, 6)
                            .disabled(!controller.isConnected || creating)
                        } else {
                            Button("清空搜索") { query = "" }
                                .font(.subheadline.weight(.medium))
                                .padding(.top, 4)
                        }
                    }
                    .padding(.horizontal, 32)
                }
            }
            .scrollDismissesKeyboard(.immediately)
            .refreshable { await controller.refresh() }

            // Soft top fade prevents scrolled text from colliding behind floating glass pills
            VStack(spacing: 0) {
                conversationBar(list.selectedWorkspaceId.flatMap { names[$0] } ?? "全部对话")
                Spacer()
            }
            .background(alignment: .top) {
                TopFadeWash(height: 62)
                    .ignoresSafeArea(edges: .top)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if !searchOpen {
                Button(action: create) {
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Color.duskOnInk)
                        .frame(width: 46, height: 46)
                        .background(Color.duskInk, in: Circle())
                        .shadow(color: .black.opacity(0.16), radius: 10, y: 4)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("新建对话")
                .disabled(!controller.isConnected || creating)
                .opacity(controller.isConnected ? 1 : 0.45)
                .padding(.trailing, 14)
                .padding(.bottom, 10)
            }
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
        controller.newThread()
    }

    private func conversationBar(_ name: String) -> some View {
        HStack(spacing: 10) {
            if searchOpen {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(Color.duskMuted)
                    TextField("搜索对话或工作区", text: $query)
                        .foregroundStyle(Color.duskText)
                        .focused($searching).submitLabel(.search)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                        .onSubmit { searching = false }
                        .onAppear { searching = true }
                    if !query.isEmpty {
                        Button { query = ""; searching = true } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(Color.duskMuted)
                                .frame(width: 36, height: 36)
                        }.accessibilityLabel("清空搜索")
                    }
                }
                .padding(.leading, 12)
                .padding(.trailing, 4)
                .frame(minHeight: 36)
                .duskGlassChrome()
                Button("取消") { searchOpen = false; query = "" }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Color.duskText)
                    .frame(minWidth: 40, minHeight: 36)
            } else {
                Button { workspacesOpen = true } label: {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(controller.isConnected ? Color.green.opacity(0.85) : Color.duskAccent)
                            .frame(width: 7, height: 7)
                        Text(name)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(Color.duskText)
                        Image(systemName: "chevron.down")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(Color.duskMuted)
                    }
                    .padding(.horizontal, 12)
                    .frame(minHeight: 36)
                    .duskGlassChrome()
                }
                .accessibilityLabel("切换工作区")
                .accessibilityValue(name)
                Spacer(minLength: 0)
                HStack(spacing: 0) {
                    Button { workspacesOpen = true } label: {
                        Image(systemName: "line.3.horizontal")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Color.duskText)
                            .frame(width: 36, height: 34)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("工作区列表")
                    Button { searchOpen = true } label: {
                        Image(systemName: "magnifyingglass")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Color.duskText)
                            .frame(width: 36, height: 34)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("搜索对话")
                }
                .padding(.horizontal, 3)
                .frame(minHeight: 36)
                .duskGlassChrome()
            }
        }
        .buttonStyle(.plain)
        .frame(maxWidth: 720)
        .padding(.horizontal, 14)
        .padding(.top, 4)
        .padding(.bottom, 4)
    }
}

private struct ThreadRowView: View {
    let thread: ThreadRow
    let workspace: String
    let showWorkspace: Bool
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
        let fill: Color = waiting ? .duskPeach : thread.status == .active ? .duskLilac : radar ? .duskRadar : .duskSurface
        HStack(alignment: .center, spacing: 12) {
            if thread.status == .idle && !radar {
                Circle()
                    .fill(Color.duskLilac)
                    .overlay(Circle().strokeBorder(Color.duskInk.opacity(0.18), lineWidth: 1))
                    .frame(width: 10, height: 10)
                    .frame(width: 28, height: 28)
                    .accessibilityHidden(true)
            } else {
                symbol.font(.footnote.weight(.semibold))
                    .foregroundStyle(waiting ? Color.duskAccent : .duskInk)
                    .frame(width: 28, height: 28)
                    .background(fill, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .accessibilityHidden(true)
            }
        let hasMeta = showWorkspace || hasDraft || waiting
        VStack(alignment: .leading, spacing: 2) {
            if hasMeta {
                Text(thread.title.isEmpty ? "新对话" : thread.title)
                    .foregroundStyle(Color.duskText).font(.body.weight(waiting ? .semibold : .medium))
                    .lineLimit(2).lineSpacing(2).multilineTextAlignment(.leading)
                HStack(spacing: 6) {
                    if hasDraft { Text("草稿").fontWeight(.semibold).foregroundStyle(Color.duskAccent) }
                    switch thread.status {
                    case .waitingOnApproval: Text("待审批").fontWeight(.semibold).foregroundStyle(Color.duskAccent)
                    case .waitingOnUserInput: Text("待回答").fontWeight(.semibold).foregroundStyle(Color.duskAccent)
                    case .waitingOnClient: Text("等待设备").fontWeight(.semibold).foregroundStyle(Color.duskAccent)
                    case .active, .idle: EmptyView()
                    }
                    if showWorkspace {
                        Text(workspace).truncationMode(.middle)
                    }
                    Spacer(minLength: 0)
                    Text(thread.updatedAt, format: .relative(presentation: .named, unitsStyle: .abbreviated))
                        .monospacedDigit().layoutPriority(1)
                }.font(.footnote).foregroundStyle(Color.duskMuted).lineLimit(1)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(thread.title.isEmpty ? "新对话" : thread.title)
                        .foregroundStyle(Color.duskText).font(.body.weight(.medium))
                        .lineLimit(2).lineSpacing(2).multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    Text(thread.updatedAt, format: .relative(presentation: .named, unitsStyle: .abbreviated))
                        .font(.footnote).foregroundStyle(Color.duskMuted)
                        .monospacedDigit().layoutPriority(1)
                }
            }
        }
        }
        .padding(.vertical, 8.5).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
    }
}

struct ConversationTab: View {
    @Environment(GatewayController.self) private var controller
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        @Bindable var controller = controller
        Group {
            if sizeClass == .regular {
                NavigationSplitView {
                    ThreadListView()
                        .navigationSplitViewColumnWidth(min: 300, ideal: 340, max: 420)
                } detail: {
                    if let id = controller.path.last {
                        detailView(for: id)
                    } else {
                        ContentUnavailableView {
                            Image(decorative: "Wolf-rest")
                                .resizable().scaledToFit().frame(width: 96, height: 96)
                            Text("选择一个对话").font(.title3.weight(.semibold))
                        } description: {
                            Text("从左侧列表打开对话，或点击右上角新建。")
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color.duskCanvas.ignoresSafeArea())
                    }
                }
            } else {
                NavigationStack(path: $controller.path) {
                    ThreadListView()
                        .navigationDestination(for: String.self) { id in
                            detailView(for: id)
                                .toolbar(.hidden, for: .tabBar)
                        }
                }
            }
        }
        .onChange(of: controller.path) { _, path in
            if path.isEmpty { controller.threadDetail.reset() }
        }
    }

    private func detailView(for id: String) -> some View {
        let current = controller.threadDetail.thread
        let title = (current?.id == id ? current?.title : controller.threadList.threads.first { $0.id == id }?.title) ?? ""
        return ThreadDetailView(threadID: id, detail: controller.threadDetail)
            .toolbar(.visible, for: .navigationBar)
            .navigationTitle(title.isEmpty ? "新对话" : title)
            .navigationBarTitleDisplayMode(.inline)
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
            HStack(spacing: 8) {
                OllupiMark(size: 22)
                Text("Super Agent").font(.subheadline.weight(.semibold)).foregroundStyle(Color.duskText)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: 500)
            .padding(.horizontal, 14)
            .padding(.top, 4)
            .frame(minHeight: 38)
            Spacer(minLength: 12)
            VStack(spacing: 16) {
                VStack(spacing: 6) {
                    Text("今天想做点什么？")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(Color.duskText)
                    Text("我可以帮你跟进各个工作区的任务。")
                        .font(.subheadline)
                        .foregroundStyle(Color.duskMuted)
                }
                .multilineTextAlignment(.center)
                VStack(spacing: 6) {
                    suggestion("汇总各项目的最新进展", "chart.bar")
                    suggestion("整理需要我确认的事项", "checklist")
                    suggestion("安排接下来的工作", "calendar")
                }
                .padding(.horizontal, 14)
            }
            .frame(maxWidth: 500)
            Spacer(minLength: 12)
            if let phase = controller.threadList.phase, phase == .workspaces {
                SyncHint(phase.rawValue).padding(.horizontal, 20)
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
            }
            .disabled(controller.startingAgent)
            .padding(.bottom, 10)
        }
        .background(Color.duskCanvas.ignoresSafeArea())
    }

    private func suggestion(_ title: String, _ icon: String) -> some View {
        Button {
            controller.agentDraft = title
            focused = true
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.subheadline)
                    .foregroundStyle(Color.duskMuted)
                    .frame(width: 24)
                Text(title)
                    .foregroundStyle(Color.duskText)
                    .font(.subheadline.weight(.medium))
                    .multilineTextAlignment(.leading)
                Spacer()
                Image(systemName: "arrow.up.left")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Color.duskMuted.opacity(0.65))
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 42)
            .background(Color.duskSurface.opacity(0.75), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(controller.startingAgent || !controller.agentDraft.isEmpty)
    }
}

/// Clean borderless Settings tab inspired by calm native iOS hierarchy.
struct SettingsTab: View {
    @Environment(GatewayController.self) private var controller
    @State private var diagnostics = false
    @State private var confirmDisconnect = false

    private var appVersion: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
        return build.isEmpty ? short : "\(short) (\(build))"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    // Header connection card-free summary
                VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 8) {
                            Circle()
                                .fill(controller.isConnected ? Color.green.opacity(0.85) : Color.duskAccent)
                                .frame(width: 9, height: 9)
                            Text(controller.isConnected ? "已连接桌面端" : "未连接")
                                .font(.title3.weight(.bold))
                                .foregroundStyle(Color.duskText)
                        }
                        Text(controller.connectionLabel)
                            .font(.subheadline)
                            .foregroundStyle(Color.duskMuted)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .padding(.top, 8)

                    settingsSection("连接与诊断") {
                        settingsRow(icon: "arrow.clockwise", title: "刷新对话与状态") {
                            Task { await controller.refresh() }
                        }
                        settingsRow(icon: "waveform.path.ecg", title: "网络诊断",
                                    trailing: controller.probeMS.map { "\($0) ms" }) {
                            diagnostics = true
                        }
                        settingsRow(icon: "rectangle.portrait.and.arrow.right", title: "断开连接",
                                    tint: Color.duskAccent) {
                            confirmDisconnect = true
                        }
                    }

                    settingsSection("关于") {
                        HStack(spacing: 14) {
                            Image(systemName: "info.circle")
                                .font(.body)
                                .foregroundStyle(Color.duskMuted)
                                .frame(width: 24)
                            Text("版本")
                                .font(.body.weight(.medium))
                                .foregroundStyle(Color.duskText)
                            Spacer()
                            Text(appVersion)
                                .font(.subheadline)
                                .monospacedDigit()
                                .foregroundStyle(Color.duskMuted)
                        }
                        .frame(minHeight: 40)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
                .frame(maxWidth: 640, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .background(Color.duskCanvas.ignoresSafeArea())
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $diagnostics) { ConnectionDiagnostics() }
            .confirmationDialog("断开服务器连接？", isPresented: $confirmDisconnect, titleVisibility: .visible) {
                Button("断开连接", role: .destructive) { Task { await controller.disconnect() } }
                Button("取消", role: .cancel) {}
            } message: { Text("登录信息、草稿和已缓存的对话仍保存在本机。") }
        }
    }

    private func settingsSection<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Color.duskMuted)
                .padding(.bottom, 4)
            content()
        }
    }

    private func settingsRow(icon: String, title: String, trailing: String? = nil, tint: Color? = nil,
                             action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .font(.body)
                    .foregroundStyle(tint ?? Color.duskMuted)
                    .frame(width: 24)
                Text(title)
                    .font(.body.weight(.medium))
                    .foregroundStyle(tint ?? Color.duskText)
                Spacer()
                if let trailing {
                    Text(trailing)
                        .font(.subheadline)
                        .monospacedDigit()
                        .foregroundStyle(Color.duskMuted)
                }
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.duskMuted.opacity(0.6))
            }
            .frame(minHeight: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
