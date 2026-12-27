import AppKit
import DiscountReminderCore
import SwiftUI

private final class SidebarUIState: ObservableObject {
    @Published var viewModeOverride: Bool? = nil
    @Published var isFavoritesExpanded: Bool = true
    @Published var collapsedGroupIds: Set<Int64> = []
    @Published var isFavoritesDropTargeted: Bool = false
    @Published var targetedGroupId: Int64? = nil
    @Published var targetedItemId: Int64? = nil
    @Published var isUngroupedDropTargeted: Bool = false

    @Published var isCreatingGroup: Bool = false
    @Published var newGroupName: String = ""
    @Published var newGroupColorHex: String = ItemGroup.paletteHexes[0]
    @Published var newGroupExcludeFromTotal: Bool = false

    @Published var renamingGroupId: Int64? = nil
    @Published var renameGroupDraft: String = ""

    func isGroupExpanded(_ groupId: Int64) -> Bool {
        !collapsedGroupIds.contains(groupId)
    }

    func toggleGroupExpanded(_ groupId: Int64) {
        if collapsedGroupIds.contains(groupId) {
            collapsedGroupIds.remove(groupId)
        } else {
            collapsedGroupIds.insert(groupId)
        }
    }

    func resetNewGroupDraft() {
        if !newGroupName.isEmpty { newGroupName = "" }
        if newGroupColorHex != ItemGroup.paletteHexes[0] { newGroupColorHex = ItemGroup.paletteHexes[0] }
        if newGroupExcludeFromTotal { newGroupExcludeFromTotal = false }
        if isCreatingGroup { isCreatingGroup = false }
    }

    func cancelRename() {
        if renamingGroupId != nil { renamingGroupId = nil }
        if !renameGroupDraft.isEmpty { renameGroupDraft = "" }
    }
}

public struct SidebarView: View {
    @ObservedObject var viewModel: DashboardViewModel
    @StateObject private var uiState = SidebarUIState()
    @Environment(\.accentPalette) private var accent
    @FocusState private var isSearchFocused: Bool
    @FocusState private var isNewGroupNameFocused: Bool
    @FocusState private var focusedRenameGroupId: Int64?

    public init(viewModel: DashboardViewModel) {
        self.viewModel = viewModel
    }

    private var isGroupedViewEnabled: Bool {
        uiState.viewModeOverride ?? !viewModel.groups.isEmpty
    }

    private var isSearching: Bool {
        !viewModel.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var shouldRenderFolders: Bool {
        isGroupedViewEnabled && viewModel.filterMode == .all
    }

    public var body: some View {
        let visibleItems = viewModel.filteredItems
        let renderFolders = shouldRenderFolders

        VStack(spacing: 0) {
            // Search & Quick Controls
            VStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .scaledFont(size: 12)
                        .foregroundStyle(Color.secondary)
                    TextField("Search wishlist…", text: $viewModel.searchQuery)
                        .textFieldStyle(.plain)
                        .scaledFont(size: 12.5)
                        .focused($isSearchFocused)
                    if !viewModel.searchQuery.isEmpty {
                        Button {
                            viewModel.searchQuery = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .scaledFont(size: 11)
                                .foregroundStyle(Color.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.primary.opacity(0.08))
                        .allowsHitTesting(false)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.75)
                        .allowsHitTesting(false)
                )

                // Sort + Select + View Toggle + Groups Row
                HStack(spacing: 5) {
                    Menu {
                        ForEach(WishlistSortOption.allCases) { opt in
                            Button {
                                viewModel.updateSettings { $0.sortOption = opt }
                            } label: {
                                if viewModel.settings.sortOption == opt {
                                    Label(opt.displayName, systemImage: "checkmark")
                                } else {
                                    Text(opt.displayName)
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.up.arrow.down")
                            Text("Sort")
                        }
                        .scaledFont(size: 11, weight: .medium)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Color.primary.opacity(0.08)))
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()

                    Button {
                        viewModel.isMultiSelectMode.toggle()
                        if !viewModel.isMultiSelectMode {
                            viewModel.clearBulkSelection()
                        }
                    } label: {
                        Image(systemName: viewModel.isMultiSelectMode ? "checklist.checked" : "checklist")
                            .scaledFont(size: 11.5)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(
                                Capsule().fill(
                                    viewModel.isMultiSelectMode
                                        ? accent.soft
                                        : Color.primary.opacity(0.08)
                                )
                            )
                            .foregroundStyle(viewModel.isMultiSelectMode ? accent.primary : Color.primary)
                    }
                    .buttonStyle(.plain)
                    .help("Multi-select bulk actions")

                    Spacer(minLength: 4)

                    // Folder / List view switch
                    HStack(spacing: 2) {
                        Button {
                            if uiState.viewModeOverride != true {
                                withAnimation(.easeInOut(duration: 0.16)) {
                                    uiState.viewModeOverride = true
                                }
                            }
                        } label: {
                            Image(systemName: "folder.fill")
                                .scaledFont(size: 10.5)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(
                                    Capsule().fill(
                                        isGroupedViewEnabled
                                            ? accent.primary
                                            : Color.clear
                                    )
                                )
                                .foregroundStyle(isGroupedViewEnabled ? accent.buttonForeground : Color.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("Grouped folder view")

                        Button {
                            if uiState.viewModeOverride != false {
                                withAnimation(.easeInOut(duration: 0.16)) {
                                    uiState.viewModeOverride = false
                                }
                            }
                        } label: {
                            Image(systemName: "list.bullet")
                                .scaledFont(size: 10.5)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(
                                    Capsule().fill(
                                        !isGroupedViewEnabled
                                            ? accent.primary
                                            : Color.clear
                                    )
                                )
                                .foregroundStyle(!isGroupedViewEnabled ? accent.buttonForeground : Color.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("Flat list view")
                    }
                    .padding(2)
                    .background(Capsule().fill(Color.primary.opacity(0.08)))

                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            uiState.isCreatingGroup.toggle()
                        }
                        if uiState.isCreatingGroup {
                            DispatchQueue.main.async {
                                isNewGroupNameFocused = true
                            }
                        }
                    } label: {
                        Image(systemName: "folder.badge.plus")
                            .scaledFont(size: 11.5)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 4)
                            .background(
                                Capsule().fill(
                                    uiState.isCreatingGroup
                                        ? accent.soft
                                        : Color.primary.opacity(0.08)
                                )
                            )
                            .foregroundStyle(uiState.isCreatingGroup ? accent.primary : Color.primary)
                    }
                    .buttonStyle(.plain)
                    .help("Quick-create new group")

                    Button {
                        viewModel.isGroupEditorOpen = true
                    } label: {
                        Image(systemName: "folder.badge.gearshape")
                            .scaledFont(size: 11.5)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(Color.primary.opacity(0.08)))
                    }
                    .buttonStyle(.plain)
                    .help("Manage groups")
                }

                // Inline Quick New Group Creator
                if uiState.isCreatingGroup {
                    inlineNewGroupCreator
                }

                // Filter Pills Bar
                if viewModel.viewLayout.showSidebarFilterBar {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 5) {
                            filterPill("All", isActive: viewModel.filterMode == .all) {
                                if viewModel.filterMode != .all { viewModel.filterMode = .all }
                            }
                            filterPill("Favorites", symbol: "star.fill", isActive: viewModel.filterMode == .favorites) {
                                if viewModel.filterMode != .favorites { viewModel.filterMode = .favorites }
                            }
                            filterPill("On Sale", symbol: "tag.fill", isActive: viewModel.filterMode == .onSale) {
                                if viewModel.filterMode != .onSale { viewModel.filterMode = .onSale }
                            }
                            ForEach(ProductCategory.allCases.filter { $0 != .all }) { cat in
                                filterPill(cat.displayName, isActive: viewModel.filterMode == .category(cat)) {
                                    if viewModel.filterMode != .category(cat) { viewModel.filterMode = .category(cat) }
                                }
                            }
                            ForEach(viewModel.groups) { group in
                                filterPill(
                                    group.name,
                                    dotHex: group.colorHex,
                                    isActive: viewModel.filterMode == .group(group.id)
                                ) {
                                    if viewModel.filterMode != .group(group.id) { viewModel.filterMode = .group(group.id) }
                                }
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
            .padding(10)

            // Complete Multi-Select Bulk Actions Bar
            if viewModel.isMultiSelectMode {
                bulkActionsBar
            }

            Divider().overlay(Color.primary.opacity(0.08))

            // Tracked Items List (Grouped Folders or Flat List)
            if visibleItems.isEmpty && (!renderFolders || isSearching || viewModel.groups.isEmpty) {
                emptyListView
            } else if renderFolders {
                groupedFoldersList(items: visibleItems)
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(visibleItems) { item in
                            sidebarItemRow(item)
                        }
                    }
                    .padding(8)
                }
            }

            // Bottom Total Footer
            if viewModel.viewLayout.showBottomTotalFooter {
                Divider().overlay(Color.primary.opacity(0.08))
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("TRACKED TOTAL")
                            .scaledFont(size: 9.5, weight: .semibold)
                            .foregroundStyle(Color.secondary)
                        Text("\(visibleItems.count) item(s)")
                            .scaledFont(size: 10.5)
                            .foregroundStyle(Color.secondary.opacity(0.75))
                    }
                    Spacer()
                    Text(viewModel.totalWishlistValueFormatted)
                        .scaledFont(size: 14, weight: .bold, design: .rounded)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(Color.primary.opacity(0.04))
            }
        }
        .background(Color.black.opacity(0.10))
        .onChange(of: viewModel.shouldFocusSearchTrigger) { _, _ in
            isSearchFocused = true
        }
    }

    // MARK: - Inline New Group Creator

    private var inlineNewGroupCreator: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "folder.badge.plus")
                    .scaledFont(size: 11)
                    .foregroundStyle(Color(hex: uiState.newGroupColorHex))
                TextField("New group name…", text: $uiState.newGroupName)
                    .textFieldStyle(.plain)
                    .scaledFont(size: 12)
                    .focused($isNewGroupNameFocused)
                    .onSubmit(commitNewGroup)
                Button("Add", action: commitNewGroup)
                    .buttonStyle(ApplePrimaryPillButtonStyle())
                    .controlSize(.small)
                    .disabled(uiState.newGroupName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        uiState.resetNewGroupDraft()
                    }
                } label: {
                    Image(systemName: "xmark")
                        .scaledFont(size: 10, weight: .semibold)
                        .foregroundStyle(Color.secondary)
                        .padding(3)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Cancel")
            }

            HStack(spacing: 6) {
                ForEach(ItemGroup.paletteHexes, id: \.self) { hex in
                    Circle()
                        .fill(Color(hex: hex))
                        .frame(width: 13, height: 13)
                        .overlay(
                            Circle()
                                .strokeBorder(
                                    uiState.newGroupColorHex == hex ? Color.white : Color.clear,
                                    lineWidth: 1.5
                                )
                        )
                        .contentShape(Circle())
                        .onTapGesture { uiState.newGroupColorHex = hex }
                }
                Spacer()
                Button {
                    uiState.newGroupExcludeFromTotal.toggle()
                } label: {
                    Text(uiState.newGroupExcludeFromTotal ? "Excl. Total" : "Incl. Total")
                        .scaledFont(size: 9.5, weight: .semibold)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            Capsule().fill(
                                uiState.newGroupExcludeFromTotal
                                    ? LiquidGlass.appleAmber.opacity(0.24)
                                    : Color.primary.opacity(0.08)
                            )
                        )
                        .foregroundStyle(uiState.newGroupExcludeFromTotal ? LiquidGlass.appleAmber : Color.secondary)
                }
                .buttonStyle(.plain)
                .help("Toggle excluding this group's items from the tracked total")
            }
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.07))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(accent.primary.opacity(0.42), lineWidth: 0.75)
        )
    }

    private func commitNewGroup() {
        let trimmed = uiState.newGroupName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        viewModel.createGroup(
            name: trimmed,
            colorHex: uiState.newGroupColorHex,
            excludeFromTotal: uiState.newGroupExcludeFromTotal
        )
        withAnimation(.easeInOut(duration: 0.16)) {
            uiState.resetNewGroupDraft()
            if uiState.viewModeOverride == false {
                uiState.viewModeOverride = true
            }
        }
    }

    // MARK: - Complete Multi-Select Bulk Actions Bar

    private var bulkActionsBar: some View {
        let hasSelection = !viewModel.selectedBulkIds.isEmpty
        return VStack(spacing: 6) {
            HStack(spacing: 6) {
                Text("\(viewModel.selectedBulkIds.count) selected")
                    .scaledFont(size: 11, weight: .semibold)
                    .foregroundStyle(Color.primary)
                Spacer()
                Button("Select All") {
                    viewModel.selectAllVisible()
                }
                .scaledFont(size: 10.5, weight: .medium)
                .buttonStyle(.plain)
                .foregroundStyle(accent.primary)

                Text("·")
                    .foregroundStyle(Color.secondary)

                Button("Clear") {
                    viewModel.clearBulkSelection()
                }
                .scaledFont(size: 10.5, weight: .medium)
                .buttonStyle(.plain)
                .foregroundStyle(hasSelection ? Color.primary : Color.secondary)
                .disabled(!hasSelection)
            }

            HStack(spacing: 6) {
                Menu {
                    ForEach(ProductCategory.allCases) { cat in
                        Button {
                            viewModel.bulkSetCategory(cat)
                        } label: {
                            Label(cat.displayName, systemImage: cat.sfSymbol)
                        }
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "tag")
                        Text("Category")
                    }
                    .scaledFont(size: 10, weight: .medium)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.primary.opacity(0.10)))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .disabled(!hasSelection)
                .help("Set category for selected items")

                if !viewModel.groups.isEmpty {
                    Menu {
                        ForEach(viewModel.groups) { g in
                            Button(g.name) {
                                viewModel.bulkAssignGroup(g.id)
                            }
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "folder.badge.plus")
                            Text("Group")
                        }
                        .scaledFont(size: 10, weight: .medium)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.primary.opacity(0.10)))
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .disabled(!hasSelection)
                    .help("Assign selected items to group")
                }

                Menu {
                    Button("Clear Priority") { viewModel.bulkSetPriority(0) }
                    Divider()
                    Button("1 — Low") { viewModel.bulkSetPriority(1) }
                    Button("2 — Normal") { viewModel.bulkSetPriority(2) }
                    Button("3 — Medium") { viewModel.bulkSetPriority(3) }
                    Button("4 — High") { viewModel.bulkSetPriority(4) }
                    Button("5 — Urgent") { viewModel.bulkSetPriority(5) }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "flag")
                        Text("Priority")
                    }
                    .scaledFont(size: 10, weight: .medium)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.primary.opacity(0.10)))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .disabled(!hasSelection)
                .help("Set priority for selected items")

                Button {
                    viewModel.bulkToggleMute()
                } label: {
                    Image(systemName: "bell.slash")
                        .scaledFont(size: 11)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.primary.opacity(0.10)))
                        .foregroundStyle(hasSelection ? Color.primary : Color.secondary)
                }
                .buttonStyle(.plain)
                .disabled(!hasSelection)
                .help("Toggle mute alerts for selected items")

                Spacer()

                Button {
                    viewModel.bulkDeleteSelected()
                } label: {
                    Image(systemName: "trash")
                        .scaledFont(size: 11)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(LiquidGlass.appleRed.opacity(hasSelection ? 0.20 : 0.08)))
                        .foregroundStyle(hasSelection ? LiquidGlass.appleRed : Color.secondary)
                }
                .buttonStyle(.plain)
                .disabled(!hasSelection)
                .help("Delete selected items")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(accent.soft)
    }

    // MARK: - Empty State

    private var emptyListView: some View {
        VStack(spacing: 10) {
            Image(systemName: "shippingbox")
                .scaledFont(size: 28)
                .foregroundStyle(Color.secondary.opacity(0.6))
            Text(viewModel.allItems.isEmpty ? "No tracked items yet" : "No matches")
                .scaledFont(size: 12.5, weight: .medium)
                .foregroundStyle(Color.secondary)
            if viewModel.allItems.isEmpty {
                Button("Add First Item") {
                    viewModel.isAddBarVisible = true
                }
                .buttonStyle(ApplePrimaryPillButtonStyle())
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }

    // MARK: - Grouped Folders List

    private func groupedFoldersList(items: [TrackedItem]) -> some View {
        let knownGroupIds = Set(viewModel.groups.map(\.id))
        var favoriteItems: [TrackedItem] = []
        var ungroupedItems: [TrackedItem] = []
        var itemsByGroupId: [Int64: [TrackedItem]] = [:]

        for item in items {
            if item.isFavorite {
                favoriteItems.append(item)
            }
            let memberIds = viewModel.groupMemberships[item.id] ?? []
            var matchedGroup = false
            for gid in memberIds where knownGroupIds.contains(gid) {
                itemsByGroupId[gid, default: []].append(item)
                matchedGroup = true
            }
            if !item.isFavorite && !matchedGroup {
                ungroupedItems.append(item)
            }
        }

        let searching = isSearching

        return ScrollView {
            LazyVStack(spacing: 6) {
                // Collapsible Favorites Folder / Drop Target
                if !searching || !favoriteItems.isEmpty {
                    favoritesFolderHeader(favoriteItems)
                    if uiState.isFavoritesExpanded && !favoriteItems.isEmpty {
                        ForEach(favoriteItems) { item in
                            sidebarItemRow(item, sourceGroupId: nil)
                                .padding(.leading, 10)
                                .id("fav-\(item.id)")
                        }
                    }
                }

                // Collapsible Custom Group Folders
                ForEach(viewModel.groups) { group in
                    let groupItems = itemsByGroupId[group.id] ?? []
                    if !searching || !groupItems.isEmpty {
                        let isExpanded = uiState.isGroupExpanded(group.id)
                        let isTargeted = uiState.targetedGroupId == group.id
                        let groupColor = Color(hex: group.colorHex)

                        groupFolderHeader(group, items: groupItems, isExpanded: isExpanded, isTargeted: isTargeted, groupColor: groupColor)

                        if isExpanded {
                            if groupItems.isEmpty {
                                Text(isTargeted ? "Release to add to \(group.name)" : "Drag items here")
                                    .scaledFont(size: 10, weight: isTargeted ? .semibold : .regular)
                                    .foregroundStyle(isTargeted ? groupColor : Color.secondary.opacity(0.75))
                                    .frame(maxWidth: .infinity, alignment: .center)
                                    .padding(.vertical, 6)
                                    .padding(.leading, 10)
                                    .dropDestination(for: String.self) { dropped, _ in
                                        handleGroupDrop(dropped, toGroupId: group.id)
                                    } isTargeted: { targeted in
                                        if targeted {
                                            if uiState.targetedGroupId != group.id { uiState.targetedGroupId = group.id }
                                        } else if uiState.targetedGroupId == group.id {
                                            uiState.targetedGroupId = nil
                                        }
                                    }
                            } else {
                                ForEach(groupItems) { item in
                                    sidebarItemRow(item, sourceGroupId: group.id)
                                        .padding(.leading, 10)
                                        .id("grp-\(group.id)-\(item.id)")
                                }
                            }
                        }
                    }
                }

                // Ungrouped Items Section / Drop Target to remove from group
                if !ungroupedItems.isEmpty || (!searching && !viewModel.groups.isEmpty) {
                    let isUngroupedTargeted = uiState.isUngroupedDropTargeted
                    HStack(spacing: 6) {
                        Image(systemName: "tray")
                            .scaledFont(size: 10, weight: .semibold)
                            .foregroundStyle(isUngroupedTargeted ? accent.primary : Color.secondary)
                        Text("UNGROUPED")
                            .scaledFont(size: 9.5, weight: .bold)
                            .foregroundStyle(isUngroupedTargeted ? accent.primary : Color.secondary)
                        countBadge(ungroupedItems.count)
                        Spacer()
                        if isUngroupedTargeted {
                            Text("Drop to ungroup")
                                .scaledFont(size: 9.5, weight: .semibold)
                                .foregroundStyle(accent.primary)
                        }
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(isUngroupedTargeted ? accent.soft.opacity(0.6) : Color.clear)
                            .allowsHitTesting(false)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(
                                isUngroupedTargeted ? accent.primary : Color.clear,
                                style: StrokeStyle(lineWidth: 1.2, dash: [4, 3])
                            )
                            .allowsHitTesting(false)
                    )
                    .contentShape(Rectangle())
                    .dropDestination(for: String.self) { dropped, _ in
                        handleUngroupedDrop(dropped)
                    } isTargeted: { targeted in
                        if uiState.isUngroupedDropTargeted != targeted {
                            uiState.isUngroupedDropTargeted = targeted
                        }
                    }

                    if ungroupedItems.isEmpty {
                        Text(isUngroupedTargeted ? "Release to remove from group" : "Drop item here to ungroup")
                            .scaledFont(size: 10, weight: isUngroupedTargeted ? .semibold : .regular)
                            .foregroundStyle(isUngroupedTargeted ? accent.primary : Color.secondary.opacity(0.70))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(isUngroupedTargeted ? accent.soft : Color.primary.opacity(0.03))
                                    .allowsHitTesting(false)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .strokeBorder(
                                        isUngroupedTargeted ? accent.primary : Color.primary.opacity(0.10),
                                        style: StrokeStyle(lineWidth: isUngroupedTargeted ? 1.4 : 0.75, dash: [4, 3])
                                    )
                                    .allowsHitTesting(false)
                            )
                            .dropDestination(for: String.self) { dropped, _ in
                                handleUngroupedDrop(dropped)
                            } isTargeted: { targeted in
                                if uiState.isUngroupedDropTargeted != targeted {
                                    uiState.isUngroupedDropTargeted = targeted
                                }
                            }
                    } else {
                        ForEach(ungroupedItems) { item in
                            sidebarItemRow(item, sourceGroupId: nil)
                                .id("ung-\(item.id)")
                        }
                    }
                }
            }
            .padding(8)
        }
    }

    private func favoritesFolderHeader(_ favoriteItems: [TrackedItem]) -> some View {
        let isTargeted = uiState.isFavoritesDropTargeted
        return HStack(spacing: 6) {
            Image(systemName: uiState.isFavoritesExpanded && !favoriteItems.isEmpty ? "chevron.down" : "chevron.right")
                .scaledFont(size: 9, weight: .bold)
                .foregroundStyle(Color.secondary)
                .frame(width: 10)
            Image(systemName: "star.fill")
                .scaledFont(size: 11)
                .foregroundStyle(LiquidGlass.appleAmber)
            Text("Favorites")
                .scaledFont(size: 11.5, weight: .semibold)
                .foregroundStyle(Color.primary)
            countBadge(favoriteItems.count)
            Spacer()
            if favoriteItems.isEmpty {
                Text(isTargeted ? "Drop to star!" : "Drop to favorite")
                    .scaledFont(size: 9.5, weight: isTargeted ? .semibold : .regular)
                    .foregroundStyle(isTargeted ? LiquidGlass.appleAmber : Color.secondary)
            } else {
                Text(formattedTotal(for: favoriteItems))
                    .scaledFont(size: 10.5, weight: .semibold, design: .rounded)
                    .foregroundStyle(Color.secondary)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(
                    isTargeted
                        ? LiquidGlass.appleAmber.opacity(0.22)
                        : Color.primary.opacity(0.06)
                )
                .allowsHitTesting(false)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(
                    isTargeted ? LiquidGlass.appleAmber : Color.primary.opacity(0.10),
                    style: StrokeStyle(
                        lineWidth: isTargeted ? 1.4 : 0.75,
                        dash: favoriteItems.isEmpty && !isTargeted ? [4, 3] : []
                    )
                )
                .allowsHitTesting(false)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            if !favoriteItems.isEmpty {
                withAnimation(.easeInOut(duration: 0.16)) {
                    uiState.isFavoritesExpanded.toggle()
                }
            }
        }
        .dropDestination(for: String.self) { dropped, _ in
            handleFavoriteDrop(dropped)
        } isTargeted: { targeted in
            if uiState.isFavoritesDropTargeted != targeted {
                uiState.isFavoritesDropTargeted = targeted
            }
        }
    }

    private func groupFolderHeader(
        _ group: ItemGroup,
        items: [TrackedItem],
        isExpanded: Bool,
        isTargeted: Bool,
        groupColor: Color
    ) -> some View {
        let isRenaming = uiState.renamingGroupId == group.id

        return HStack(spacing: 6) {
            if isRenaming {
                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                    .scaledFont(size: 9, weight: .bold)
                    .foregroundStyle(Color.secondary)
                    .frame(width: 10)

                Circle()
                    .fill(groupColor)
                    .frame(width: 8, height: 8)

                TextField("Group name", text: $uiState.renameGroupDraft)
                    .textFieldStyle(.plain)
                    .scaledFont(size: 11.5, weight: .semibold)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(Color.primary.opacity(0.12))
                    )
                    .focused($focusedRenameGroupId, equals: group.id)
                    .onSubmit {
                        commitRename(group)
                    }
                Button {
                    commitRename(group)
                } label: {
                    Image(systemName: "checkmark")
                        .scaledFont(size: 9.5, weight: .bold)
                        .foregroundStyle(LiquidGlass.appleGreen)
                        .padding(4)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Button {
                    uiState.cancelRename()
                } label: {
                    Image(systemName: "xmark")
                        .scaledFont(size: 9.5, weight: .bold)
                        .foregroundStyle(Color.secondary)
                        .padding(4)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                HStack(spacing: 6) {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .scaledFont(size: 9, weight: .bold)
                        .foregroundStyle(Color.secondary)
                        .frame(width: 10)

                    Circle()
                        .fill(groupColor)
                        .frame(width: 8, height: 8)

                    Text(group.name)
                        .scaledFont(size: 11.5, weight: .semibold)
                        .foregroundStyle(Color.primary)
                        .lineLimit(1)

                    countBadge(items.count)

                    if group.excludeFromTotal {
                        Text("excl")
                            .scaledFont(size: 8.5, weight: .bold)
                            .foregroundStyle(LiquidGlass.appleAmber)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(LiquidGlass.appleAmber.opacity(0.18)))
                    }

                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
                .draggable(makeGroupDragPayload(groupId: group.id))
                .onTapGesture {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        uiState.toggleGroupExpanded(group.id)
                    }
                }

                Button {
                    viewModel.updateGroup(
                        group,
                        name: group.name,
                        colorHex: group.colorHex,
                        excludeFromTotal: !group.excludeFromTotal
                    )
                } label: {
                    Image(systemName: group.excludeFromTotal ? "eye.slash" : "eye")
                        .scaledFont(size: 10, weight: .medium)
                        .foregroundStyle(group.excludeFromTotal ? LiquidGlass.appleAmber : Color.secondary.opacity(0.75))
                        .padding(4)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(group.excludeFromTotal ? "Excluded from bottom total — click to include" : "Included in bottom total — click to exclude")

                Text(formattedTotal(for: items))
                    .scaledFont(size: 10.5, weight: .semibold, design: .rounded)
                    .foregroundStyle(isTargeted ? groupColor : Color.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(isTargeted ? groupColor.opacity(0.22) : Color.primary.opacity(0.06))
                .allowsHitTesting(false)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(
                    isTargeted ? groupColor : Color.primary.opacity(0.10),
                    lineWidth: isTargeted ? 1.4 : 0.75
                )
                .allowsHitTesting(false)
        )
        .dropDestination(for: String.self) { dropped, _ in
            handleGroupDrop(dropped, toGroupId: group.id)
        } isTargeted: { targeted in
            if targeted {
                if uiState.targetedGroupId != group.id { uiState.targetedGroupId = group.id }
            } else if uiState.targetedGroupId == group.id {
                uiState.targetedGroupId = nil
            }
        }
        .contextMenu {
            Button {
                uiState.renamingGroupId = group.id
                uiState.renameGroupDraft = group.name
                DispatchQueue.main.async {
                    focusedRenameGroupId = group.id
                }
            } label: {
                Label("Rename", systemImage: "pencil")
            }

            Button {
                viewModel.cycleGroupColor(group)
            } label: {
                Label("Cycle Color", systemImage: "paintpalette")
            }

            Button {
                viewModel.updateGroup(
                    group,
                    name: group.name,
                    colorHex: group.colorHex,
                    excludeFromTotal: !group.excludeFromTotal
                )
            } label: {
                Label(
                    group.excludeFromTotal ? "Include in Total" : "Exclude from Total",
                    systemImage: group.excludeFromTotal ? "plus.circle" : "minus.circle"
                )
            }

            Button {
                let safe = group.name.replacingOccurrences(of: " ", with: "-")
                viewModel.exportJSONBackup(
                    onlyGroupId: group.id,
                    suggestedName: "WishPal-\(safe).json"
                )
            } label: {
                Label("Export Group JSON", systemImage: "square.and.arrow.up")
            }

            Divider()

            Button(role: .destructive) {
                viewModel.deleteGroup(group)
            } label: {
                Label("Delete Group", systemImage: "trash")
            }
        }
    }

    private func commitRename(_ group: ItemGroup) {
        let trimmed = uiState.renameGroupDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty && trimmed != group.name {
            viewModel.updateGroup(
                group,
                name: trimmed,
                colorHex: group.colorHex,
                excludeFromTotal: group.excludeFromTotal
            )
        }
        uiState.cancelRename()
    }

    // MARK: - Typed Drag & Drop Payloads

    private enum SidebarDragPayload {
        case item(id: Int64, sourceGroupId: Int64?)
        case group(id: Int64)
    }

    private func makeItemDragPayload(itemId: Int64, sourceGroupId: Int64?) -> String {
        "item:\(itemId):\(sourceGroupId.map(String.init) ?? "none")"
    }

    private func makeGroupDragPayload(groupId: Int64) -> String {
        "group:\(groupId)"
    }

    private func parseDragPayload(_ raw: String) -> SidebarDragPayload? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("item:") {
            let parts = trimmed.split(separator: ":", omittingEmptySubsequences: false)
            if parts.count >= 2, let id = Int64(parts[1]) {
                let srcGroup: Int64? = (parts.count >= 3 && parts[2] != "none") ? Int64(parts[2]) : nil
                return .item(id: id, sourceGroupId: srcGroup)
            }
            return nil
        }
        if trimmed.hasPrefix("group:") {
            let idStr = trimmed.dropFirst("group:".count)
            if let gid = Int64(idStr) {
                return .group(id: gid)
            }
            return nil
        }
        if let legacyId = Int64(trimmed) {
            return .item(id: legacyId, sourceGroupId: nil)
        }
        return nil
    }

    private func handleFavoriteDrop(_ dropped: [String]) -> Bool {
        var handled = false
        for raw in dropped {
            guard case .item(let itemId, _) = parseDragPayload(raw) else { continue }
            viewModel.favoriteItemByDrop(itemId: itemId)
            handled = true
        }
        if handled {
            uiState.isFavoritesExpanded = true
        }
        return handled
    }

    private func handleGroupDrop(_ dropped: [String], toGroupId groupId: Int64) -> Bool {
        var handled = false
        var shouldExpand = false
        for raw in dropped {
            guard let payload = parseDragPayload(raw) else { continue }
            switch payload {
            case .group(let draggedGroupId):
                if draggedGroupId != groupId {
                    viewModel.reorderGroup(draggedGroupId: draggedGroupId, targetGroupId: groupId)
                    handled = true
                }
            case .item(let itemId, let sourceGroupId):
                viewModel.assignItemByDrop(itemId: itemId, toGroupId: groupId, sourceGroupId: sourceGroupId)
                handled = true
                shouldExpand = true
            }
        }
        if shouldExpand {
            uiState.collapsedGroupIds.remove(groupId)
        }
        return handled
    }

    private func handleUngroupedDrop(_ dropped: [String]) -> Bool {
        var handled = false
        for raw in dropped {
            guard case .item(let itemId, let sourceGroupId) = parseDragPayload(raw),
                  let gid = sourceGroupId else { continue }
            viewModel.removeItemFromGroup(itemId: itemId, groupId: gid)
            handled = true
        }
        return handled
    }

    private func handleItemRowDrop(_ dropped: [String], onto targetItem: TrackedItem, targetGroupId: Int64?) -> Bool {
        var handled = false
        for raw in dropped {
            guard case .item(let draggedItemId, let sourceGroupId) = parseDragPayload(raw) else { continue }
            guard draggedItemId != targetItem.id else { continue }
            viewModel.reorderItem(
                draggedItemId: draggedItemId,
                targetItemId: targetItem.id,
                sourceGroupId: sourceGroupId,
                targetGroupId: targetGroupId
            )
            handled = true
        }
        return handled
    }

    private func formattedTotal(for items: [TrackedItem]) -> String {
        let totalCents = items.reduce(0) { sum, item in
            sum + (viewModel.normalizedDisplayCents(item) ?? 0)
        }
        return CurrencyFormatter.formatCents(totalCents, currency: viewModel.settings.displayCurrency)
    }

    private func countBadge(_ count: Int) -> some View {
        Text("\(count)")
            .scaledFont(size: 9.5, weight: .bold, design: .rounded)
            .foregroundStyle(Color.secondary)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(Capsule().fill(Color.primary.opacity(0.08)))
    }

    // MARK: - Filter Pill

    private func filterPill(
        _ title: String,
        symbol: String? = nil,
        dotHex: String? = nil,
        isActive: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let dotHex {
                    Circle()
                        .fill(Color(hex: dotHex))
                        .frame(width: 6, height: 6)
                } else if let symbol {
                    Image(systemName: symbol)
                        .scaledFont(size: 9)
                }
                Text(title)
                    .scaledFont(size: 10.5, weight: isActive ? .semibold : .medium)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                Capsule().fill(isActive ? accent.primary : Color.primary.opacity(0.07))
            )
            .overlay(
                Capsule().strokeBorder(isActive ? accent.primary.opacity(0.85) : Color.primary.opacity(0.10), lineWidth: 0.75)
            )
            .foregroundStyle(isActive ? accent.buttonForeground : Color.primary)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Sidebar Item Row

    private func sidebarItemRow(_ item: TrackedItem, sourceGroupId: Int64? = nil) -> some View {
        let isSelected = viewModel.selectedItemId == item.id
        let isBulkChecked = viewModel.selectedBulkIds.contains(item.id)
        let isDropTarget = uiState.targetedItemId == item.id
        let isMultiSelect = viewModel.isMultiSelectMode

        return SidebarItemRowView(
            item: item,
            isSelected: isSelected,
            isMultiSelectMode: isMultiSelect,
            isBulkChecked: isBulkChecked,
            isDropTarget: isDropTarget,
            showPriorityBars: viewModel.viewLayout.showSidebarPriorityBars,
            showQuickActionsAlways: viewModel.viewLayout.showSidebarItemQuickActions,
            dragPayload: makeItemDragPayload(itemId: item.id, sourceGroupId: sourceGroupId),
            onTap: {
                if viewModel.isMultiSelectMode {
                    viewModel.toggleBulkSelection(item.id)
                } else {
                    viewModel.selectItem(id: item.id)
                }
            },
            onToggleFavorite: { viewModel.toggleFavorite(item) },
            onToggleMute: { viewModel.toggleMute(item) },
            onOpenInBrowser: { viewModel.openInBrowser(item.url) },
            onCopyURL: { viewModel.copyToClipboard(item.url, label: "URL copied") },
            onRefresh: { viewModel.refreshItem(item) },
            onDelete: { viewModel.deleteItem(item) },
            onDropPayloads: { dropped in
                handleItemRowDrop(dropped, onto: item, targetGroupId: sourceGroupId)
            },
            onDropTargetedChanged: { targeted in
                if targeted {
                    if uiState.targetedItemId != item.id {
                        uiState.targetedItemId = item.id
                    }
                } else if uiState.targetedItemId == item.id {
                    uiState.targetedItemId = nil
                }
            }
        )
    }
}

private final class SidebarRowHoverState: ObservableObject {
    @Published var isHovered: Bool = false
}

private struct SidebarItemRowView: View {
    let item: TrackedItem
    let isSelected: Bool
    let isMultiSelectMode: Bool
    let isBulkChecked: Bool
    let isDropTarget: Bool
    let showPriorityBars: Bool
    let showQuickActionsAlways: Bool
    let dragPayload: String
    let onTap: () -> Void
    let onToggleFavorite: () -> Void
    let onToggleMute: () -> Void
    let onOpenInBrowser: () -> Void
    let onCopyURL: () -> Void
    let onRefresh: () -> Void
    let onDelete: () -> Void
    let onDropPayloads: ([String]) -> Bool
    let onDropTargetedChanged: (Bool) -> Void

    @StateObject private var hoverState = SidebarRowHoverState()
    @Environment(\.accentPalette) private var accent
    @Environment(\.colorScheme) private var colorScheme

    private static let darkHoverPillFill = Color(hex: "#1C212E").opacity(0.95)
    private static let lightHoverPillFill = Color.white.opacity(0.96)

    var body: some View {
        let priorityColor = item.hasPriority ? Color(hex: item.priorityColorHex) : Color.primary

        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 9) {
                if isMultiSelectMode {
                    Image(systemName: isBulkChecked ? "checkmark.circle.fill" : "circle")
                        .scaledFont(size: 15)
                        .foregroundStyle(isBulkChecked ? accent.primary : Color.secondary)
                }

                // Downsampled & memory-cached thumbnail
                CachedProductImage(
                    urlString: item.imageUrl,
                    maxPixelSize: 80,
                    contentMode: .fill
                ) {
                    Image(systemName: item.category.sfSymbol)
                        .scaledFont(size: 15)
                        .foregroundStyle(Color.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color.primary.opacity(0.06))
                }
                .frame(width: 40, height: 40)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
                        .allowsHitTesting(false)
                )

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 4) {
                        Text(item.title)
                            .scaledFont(size: 12, weight: .semibold)
                            .lineLimit(1)
                        if item.isFavorite {
                            Image(systemName: "star.fill")
                                .scaledFont(size: 9)
                                .foregroundStyle(LiquidGlass.appleAmber)
                        }
                        if item.isMuted {
                            Image(systemName: "bell.slash.fill")
                                .scaledFont(size: 9)
                                .foregroundStyle(Color.secondary)
                        }
                    }

                    HStack(spacing: 5) {
                        Text(item.formattedCurrentPrice)
                            .scaledFont(size: 12, weight: .bold, design: .rounded)
                            .foregroundStyle(item.isOutOfStock ? Color.secondary : Color.primary)

                        if let pct = item.discountPercent, pct > 0 {
                            Text("-\(pct)%")
                                .scaledFont(size: 9.5, weight: .bold)
                                .foregroundStyle(LiquidGlass.appleGreen)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(LiquidGlass.appleGreen.opacity(0.18)))
                        }

                        if item.isTargetHit {
                            Image(systemName: "target")
                                .scaledFont(size: 9.5, weight: .bold)
                                .foregroundStyle(LiquidGlass.appleGreen)
                        }

                        if item.isOutOfStock {
                            Text("OOS")
                                .scaledFont(size: 9, weight: .bold)
                                .foregroundStyle(LiquidGlass.appleRed)
                        }
                    }

                    HStack(spacing: 6) {
                        Text(item.shopId)
                            .scaledFont(size: 10)
                            .foregroundStyle(Color.secondary.opacity(0.75))
                            .lineLimit(1)
                        Spacer()
                        if showPriorityBars && item.hasPriority {
                            HStack(spacing: 1.5) {
                                ForEach(1...5, id: \.self) { level in
                                    RoundedRectangle(cornerRadius: 1)
                                        .fill(level <= item.priority ? priorityColor : Color.primary.opacity(0.16))
                                        .frame(width: 3, height: CGFloat(5 + level))
                                }
                            }
                        }
                    }
                }
            }
            .contentShape(Rectangle())
            .draggable(dragPayload)
            .onTapGesture(perform: onTap)

            if !isMultiSelectMode && showQuickActionsAlways {
                quickActionButtonsRow
                    .padding(.top, 1)
                    .padding(.leading, 49)
            }
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(isSelected ? accent.soft : (hoverState.isHovered ? Color.primary.opacity(0.065) : Color.primary.opacity(0.04)))
                .allowsHitTesting(false)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(
                    isDropTarget
                        ? accent.primary
                        : (isSelected ? accent.primary.opacity(0.72) : Color.primary.opacity(0.08)),
                    lineWidth: isDropTarget ? 1.5 : (isSelected ? 1.1 : 0.75)
                )
                .allowsHitTesting(false)
        )
        .overlay(alignment: .leading) {
            if isSelected {
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(accent.primary)
                    .frame(width: 3)
                    .padding(.vertical, 6)
                    .padding(.leading, 1.5)
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .top) {
            if isDropTarget {
                Capsule()
                    .fill(accent.primary)
                    .frame(height: 2.5)
                    .padding(.horizontal, 6)
                    .offset(y: -2)
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if !isMultiSelectMode && !showQuickActionsAlways && hoverState.isHovered {
                hoverQuickActionsPill
                    .padding(.trailing, 6)
                    .padding(.bottom, 5)
            }
        }
        .dropDestination(for: String.self) { dropped, _ in
            onDropPayloads(dropped)
        } isTargeted: { targeted in
            onDropTargetedChanged(targeted)
        }
        .onHover { hovering in
            if hoverState.isHovered != hovering {
                hoverState.isHovered = hovering
            }
        }
        .contextMenu {
            Button("Open in Browser", action: onOpenInBrowser)
            Button("Copy URL", action: onCopyURL)
            Button("Refresh Price", action: onRefresh)
            Divider()
            Button(item.isFavorite ? "Remove Favorite" : "Add to Favorites", action: onToggleFavorite)
            Button(item.isMuted ? "Unmute Alerts" : "Mute Alerts", action: onToggleMute)
            Divider()
            Button("Delete", role: .destructive, action: onDelete)
        }
    }

    private var quickActionButtonsRow: some View {
        HStack(spacing: 6) {
            Button(action: onToggleFavorite) {
                Image(systemName: item.isFavorite ? "star.fill" : "star")
                    .scaledFont(size: 10.5)
                    .foregroundStyle(item.isFavorite ? LiquidGlass.appleAmber : Color.secondary)
                    .frame(width: 22, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(item.isFavorite ? "Remove favorite" : "Add to favorites")

            Button(action: onOpenInBrowser) {
                Image(systemName: "arrow.up.right.square")
                    .scaledFont(size: 10.5)
                    .foregroundStyle(Color.secondary)
                    .frame(width: 22, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Open in store")

            Button(action: onRefresh) {
                Image(systemName: "arrow.clockwise")
                    .scaledFont(size: 10.5)
                    .foregroundStyle(Color.secondary)
                    .frame(width: 22, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Refresh price")

            Spacer(minLength: 4)

            Button(action: onDelete) {
                Image(systemName: "trash")
                    .scaledFont(size: 10.5)
                    .foregroundStyle(LiquidGlass.appleRed)
                    .frame(width: 24, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Delete \(item.title)")
        }
    }

    private var hoverQuickActionsPill: some View {
        HStack(spacing: 2) {
            Button(action: onToggleFavorite) {
                Image(systemName: item.isFavorite ? "star.fill" : "star")
                    .scaledFont(size: 10)
                    .foregroundStyle(item.isFavorite ? LiquidGlass.appleAmber : Color.secondary)
                    .frame(width: 20, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(item.isFavorite ? "Remove favorite" : "Add to favorites")

            Button(action: onOpenInBrowser) {
                Image(systemName: "arrow.up.right.square")
                    .scaledFont(size: 10)
                    .foregroundStyle(Color.secondary)
                    .frame(width: 20, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Open in store")

            Button(action: onRefresh) {
                Image(systemName: "arrow.clockwise")
                    .scaledFont(size: 10)
                    .foregroundStyle(Color.secondary)
                    .frame(width: 20, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Refresh price")

            Button(action: onDelete) {
                Image(systemName: "trash")
                    .scaledFont(size: 10)
                    .foregroundStyle(LiquidGlass.appleRed)
                    .frame(width: 20, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Delete \(item.title)")
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 2)
        .background(
            Capsule()
                .fill(colorScheme == .dark ? Self.darkHoverPillFill : Self.lightHoverPillFill)
                .allowsHitTesting(false)
        )
        .overlay(
            Capsule()
                .strokeBorder(LiquidGlass.adaptiveBorder(for: colorScheme), lineWidth: 0.6)
                .allowsHitTesting(false)
        )
        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.30 : 0.10), radius: 4, y: 1.5)
    }
}
