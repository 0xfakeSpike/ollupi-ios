import SwiftUI
import OllupiProtocol

/// TabView keeps each navigation stack alive. The visible bar is SwiftUI so
/// the center control can host a live, interactive rig instead of a tab image.
struct AppTabs: View {
    private enum Page: String, CaseIterable {
        case inbox = "对话"
        case agent = "Super Agent"
        case settings = "设置"
    }

    @Environment(GatewayController.self) private var controller
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var page = Page.inbox
    @State private var keyboardVisible = false
    @State private var greeted: Date?
    @Namespace private var selection

    var body: some View {
        TabView(selection: $page) {
            Tab(value: Page.inbox) {
                ConversationTab().toolbar(.hidden, for: .tabBar)
            } label: { Text(Page.inbox.rawValue) }
            Tab(value: Page.agent) {
                AgentHome().toolbar(.hidden, for: .tabBar)
            } label: { Text(Page.agent.rawValue) }
            Tab(value: Page.settings) {
                SettingsTab().toolbar(.hidden, for: .tabBar)
            } label: { Text(Page.settings.rawValue) }
        }
        .tabViewStyle(.tabBarOnly)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !keyboardVisible && !(page == .inbox && width == .compact && !controller.path.isEmpty) {
                bar.padding(.horizontal, 22).padding(.vertical, 6)
            }
        }
        .onGeometryChange(for: Bool.self) { $0.safeAreaInsets.bottom > 100 } action: {
            keyboardVisible = $0
        }
        .sensoryFeedback(.selection, trigger: page)
    }

    private var bar: some View {
        HStack(spacing: 0) {
            ForEach(Page.allCases, id: \.self) { item in
                let selected = page == item
                let count = item == .inbox ? controller.threadList.waitingCount : 0
                Button {
                    if item == .agent { greeted = Date() }
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.28)) { page = item }
                } label: {
                    VStack(spacing: 1) {
                        Group {
                            if item == .agent {
                                DuskWolf(thinking: controller.startingAgent || controller.agentDetail.activeTurn != nil,
                                         greeted: greeted)
                                    .frame(width: 38, height: 38)
                                    .offset(y: -2)
                            } else {
                                Image(systemName: item == .inbox ? "bubble.left.and.bubble.right" : "gearshape")
                                    .font(.system(size: 21, weight: .medium))
                                    .symbolVariant(selected ? .fill : .none)
                                    .overlay(alignment: .topTrailing) {
                                        if count > 0 {
                                            Text(count > 99 ? "99+" : String(count))
                                                .font(.system(size: 10, weight: .bold))
                                                .foregroundStyle(Color.duskCanvas)
                                                .padding(.horizontal, 4).frame(minWidth: 16, minHeight: 16)
                                                .background(Color.duskAccent, in: Capsule())
                                                .fixedSize().offset(x: 12, y: -6)
                                        }
                                    }
                            }
                        }
                        .frame(height: 30)
                        Text(item.rawValue)
                            .font(.caption2.weight(.semibold))
                            .lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .dynamicTypeSize(...DynamicTypeSize.xLarge)
                    .foregroundStyle(selected ? Color.duskInk : Color.duskMuted)
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .contentShape(Capsule())
                    .background {
                        if selected {
                            Capsule().fill(Color.duskInk.opacity(0.12))
                                .matchedGeometryEffect(id: "selected", in: selection)
                        }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.rawValue)
                .accessibilityValue(count == 0 ? "" : "\(count) 项待处理")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(4)
        .frame(maxWidth: 386)
        .glassEffect(.regular, in: Capsule())
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isTabBar)
    }
}
