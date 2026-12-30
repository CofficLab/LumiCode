import LumiUI
import ProviderPanelBottom
import SwiftUI

/// Bottom-panel tab container rendered inside `RootViewProviding.contentFooterView`.
///
/// Content views mount lazily on first activation and stay mounted in a ZStack so
/// interactive views (such as terminal sessions) keep their state when switching tabs.
@MainActor
struct PanelBottomView: View {
    @ObservedObject var provider: PanelBottomProvider
    let onCollapse: () -> Void

    @LumiTheme private var theme
    @State private var mountedIDs: Set<String> = []

    init(provider: PanelBottomProvider, onCollapse: @escaping () -> Void = {}) {
        self.provider = provider
        self.onCollapse = onCollapse
    }

    var body: some View {
        VStack(spacing: 0) {
            tabBar
            Divider()
            content
        }
        .background(theme.surface)
        .onAppear { mountActiveItem() }
        .onChange(of: provider.activeItemID) { _ in
            mountActiveItem()
        }
    }

    private var tabBar: some View {
        HStack(spacing: 0) {
            AppTabBar(
                tabs: provider.items.map {
                    AppTabBar.Tab(title: $0.title, icon: $0.systemImage, id: $0.id)
                },
                selectedTab: Binding(
                    get: { provider.activeItemID ?? provider.items.first?.id ?? "" },
                    set: { provider.selectItem(id: $0) }
                )
            )
            .padding(.horizontal, 8)
            .padding(.vertical, 4)

            AppIconButton(systemImage: "chevron.down") {
                onCollapse()
            }
            .accessibilityLabel("Hide Bottom Panel")
            .accessibilityIdentifier("lumicode.panel-bottom.collapse")
            .padding(.trailing, 8)
        }
    }

    private var content: some View {
        ZStack {
            ForEach(provider.items) { item in
                if mountedIDs.contains(item.id) {
                    let isActive = item.id == provider.activeItemID
                    item.makeView()
                        .opacity(isActive ? 1 : 0)
                        .allowsHitTesting(isActive)
                        .zIndex(isActive ? 1 : 0)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }

    private func mountActiveItem() {
        guard let active = provider.activeItemID else { return }
        guard !mountedIDs.contains(active) else { return }
        mountedIDs.insert(active)
    }
}
