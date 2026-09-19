import SwiftUI
import CoreData

enum OutfitItemTypeSegment: String, CaseIterable {
    case wishlist = "Wishlist"
    case closet = "Closet"

    init(pairSourceSegment: PairItemSelectionView.PairSourceSegment) {
        self = pairSourceSegment == .wishlist ? .wishlist : .closet
    }
}

/// Top-level sheet mode when an outfit already has canvas items.
enum OutfitItemsSheetTab: String, CaseIterable {
    case added = "Added"
    case wardrobe = "Wardrobe"
}

struct OutfitItemSelectionView: View {
    let wardrobeType: String
    let lockWardrobeSource: Bool
    var initialWardrobe: Wardrobe?
    @Binding var itemTypeSegment: OutfitItemTypeSegment
    let isOnCanvas: (Item) -> Bool
    var canvasItemCount: Int = 0
    /// Canvas items for the Added tab (order preserved). Empty → Wardrobe-only chrome.
    var canvasItems: [Item] = []
    let onAddItem: (Item) -> Void
    let onRemoveFromCanvas: (Item) -> Void
    var onSelectCanvasItem: ((Item) -> Void)? = nil
    /// When non-nil and canvas has items, open on Added (default) or Wardrobe.
    var initialSheetTab: OutfitItemsSheetTab? = .added

    @Environment(\.managedObjectContext) private var viewContext
    @EnvironmentObject private var authSession: AuthSession

    @FetchRequest(
        entity: Wardrobe.entity(),
        sortDescriptors: [NSSortDescriptor(keyPath: \Wardrobe.name, ascending: true)]
    ) private var allWardrobes: FetchedResults<Wardrobe>

    @StateObject private var filterModel = ItemFilterModel()
    @StateObject private var tabBarHideState = TabBarHideState()
    @State private var selectedWardrobe: Wardrobe?
    @State private var closetItems: [Item] = []
    @State private var showWardrobeSelection = false
    @State private var showFilter = false
    @State private var isSearchActive = false
    @State private var didInitializeSession = false
    @State private var sheetTab: OutfitItemsSheetTab = .wardrobe
    @State private var itemToRemove: Item?
    @State private var showRemoveConfirmation = false
    @FocusState private var isSearchFocused: Bool
    @State private var searchDebounceTask: Task<Void, Never>?

    private static let searchDebounceNanos: UInt64 = 250_000_000

    private let gridColumns = [
        GridItem(.flexible(), spacing: 1),
        GridItem(.flexible(), spacing: 1),
        GridItem(.flexible(), spacing: 1)
    ]

    private var currentUserId: String? { authSession.userId?.uuidString }

    private var wardrobes: [Wardrobe] {
        allWardrobes.filter {
            $0.type == wardrobeType &&
            $0.isSoftDeleted != true &&
            (currentUserId == nil || $0.userId == currentUserId)
        }
    }

    private var itemsSheetWardrobeType: String {
        if let selected = selectedWardrobe {
            return (selected.type ?? "").lowercased() == "wishlist" ? "wishlist" : "closet"
        }
        return itemTypeSegment == .wishlist ? "wishlist" : "closet"
    }

    private var filterKey: String {
        var key = ""
        key += filterModel.selectedColors.sorted().joined(separator: ",")
        key += filterModel.selectedSeasons.sorted().joined(separator: ",")
        key += filterModel.selectedBrandName ?? ""
        key += filterModel.selectedTags.map { $0.objectID.uriRepresentation().absoluteString }.sorted().joined(separator: ",")
        key += filterModel.minPrice?.description ?? ""
        key += filterModel.maxPrice?.description ?? ""
        key += filterModel.selectedCategoryName ?? ""
        key += filterModel.selectedSubcategoryName ?? ""
        key += filterModel.selectedSizeValue ?? ""
        key += filterModel.selectedLocation?.objectID.uriRepresentation().absoluteString ?? ""
        key += filterModel.filterLocationNotSet ? "locationNotSet" : ""
        key += filterModel.filterTagsNotSet ? "tagsNotSet" : ""
        key += filterModel.selectedWardrobes.map { $0.objectID.uriRepresentation().absoluteString }.sorted().joined(separator: ",")
        key += filterModel.favoritesOnly ? "favoritesOnly" : ""
        key += filterModel.filterByWeight ? "filterByWeight" : ""
        key += filterModel.sortOrder.sortAscending ? "sortAsc" : "sortDesc"
        key += selectedWardrobe?.objectID.uriRepresentation().absoluteString ?? ""
        return key
    }

    private var wardrobeTitle: String {
        selectedWardrobe?.name
            ?? (itemsSheetWardrobeType == "wishlist" ? "Select Wishlist" : "Select Closet")
    }

    private var wardrobeTitleTap: (() -> Void)? {
        lockWardrobeSource ? nil : { showWardrobeSelection = true }
    }

    /// Curated tab only when there are already-added items and this sheet can add more.
    private var showsSheetTabPicker: Bool {
        !canvasItems.isEmpty
    }

    private var isBrowsingWardrobe: Bool {
        !showsSheetTabPicker || sheetTab == .wardrobe
    }

    var body: some View {
        VStack(spacing: 0) {
            if showsSheetTabPicker {
                sheetTabPicker
            }

            if isBrowsingWardrobe {
                selectionHeader
                selectionActionsBar
                wardrobeBrowseContent
            } else {
                addedItemsContent
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onAppear {
            guard !didInitializeSession else { return }
            didInitializeSession = true
            resetFiltersForNewSession()
            bootstrapWardrobeIfNeeded()
            applyInitialSheetTab()
            fetchClosetItems()
        }
        .onChange(of: canvasItems.map(\.objectID)) { _, ids in
            if ids.isEmpty {
                sheetTab = .wardrobe
            }
        }
        .onChange(of: showFilter) { _, isShowing in
            if !isShowing {
                fetchClosetItems()
            }
        }
        .onChange(of: selectedWardrobe) { _, wardrobe in
            if let wardrobe {
                let segment: OutfitItemTypeSegment =
                    (wardrobe.type ?? "").lowercased() == "wishlist" ? .wishlist : .closet
                if itemTypeSegment != segment {
                    itemTypeSegment = segment
                }
            }
            if wardrobe?.isDefault != true {
                filterModel.selectedWardrobes.removeAll()
            }
            fetchClosetItems()
        }
        .onChange(of: filterKey) { _, _ in
            fetchClosetItems()
        }
        .onChange(of: filterModel.sortOrder) { _, _ in
            fetchClosetItems()
        }
        .onChange(of: filterModel.searchQuery) { _, _ in
            scheduleDebouncedFetch()
        }
        .onChange(of: itemTypeSegment) { _, _ in
            if !lockWardrobeSource {
                syncSelectedWardrobeToItemTypeSegment()
            }
            fetchClosetItems()
        }
        .onChange(of: canvasItemCount) { _, _ in
            fetchClosetItems()
        }
        // Sheets (not nested `navigationDestination(isPresented:)`) — this view already lives
        // inside Outfit Add / Edit Outfit’s sheet `NavigationStack`; nested isPresented orphans
        // Filter (Apply/back blank-pop) the same way wardrobe selection used to freeze.
        .sheet(isPresented: $showFilter) {
            NavigationStack {
                ItemFilterView(
                    filterModel: filterModel,
                    tabBarHideState: tabBarHideState,
                    wardrobeType: itemsSheetWardrobeType,
                    selectedWardrobe: selectedWardrobe
                )
            }
        }
        .sheet(isPresented: $showWardrobeSelection) {
            SingleWardrobeSelectionView(
                selectedWardrobe: $selectedWardrobe,
                wardrobeType: itemsSheetWardrobeType,
                showsClosetWishlistPicker: true
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .alert("Remove Item", isPresented: $showRemoveConfirmation) {
            Button("Cancel", role: .cancel) {
                itemToRemove = nil
            }
            Button("Remove", role: .destructive) {
                if let itemToRemove {
                    onRemoveFromCanvas(itemToRemove)
                    self.itemToRemove = nil
                }
            }
        } message: {
            if let itemToRemove {
                Text("Remove \"\(itemDisplayName(itemToRemove))\" from this outfit?")
            }
        }
    }

    private var sheetTabPicker: some View {
        Picker("", selection: $sheetTab) {
            ForEach(OutfitItemsSheetTab.allCases, id: \.self) { tab in
                Text(tab.rawValue).tag(tab)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .padding(.horizontal)
        .padding(.top, 20)
        .padding(.bottom)
        .background(Color(UIColor.secondarySystemBackground))
    }

    private var hasActiveItemFilters: Bool {
        filterModel.activeFilterCount > 0 || !filterModel.trimmedSearchQuery.isEmpty
    }

    @ViewBuilder
    private var wardrobeBrowseContent: some View {
        ScrollView {
            if selectedWardrobe == nil {
                Text("Please select a wardrobe")
                    .foregroundColor(.secondary)
                    .padding()
                    .frame(maxWidth: .infinity)
            } else if closetItems.isEmpty {
                emptyItemsState
                    .frame(maxWidth: .infinity)
            } else {
                LazyVGrid(columns: gridColumns, spacing: 1) {
                    ForEach(closetItems, id: \.objectID) { item in
                        let selected = isOnCanvas(item)
                        ZStack(alignment: .topTrailing) {
                            Button {
                                toggleCanvasMembership(item)
                            } label: {
                                ItemView(item: item)
                                    .border(selected ? Color.blue : Color.clear, width: 2)
                            }
                            .buttonStyle(.plain)

                            if selected {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundColor(.blue)
                                    .font(.system(size: 20))
                                    .padding(4)
                            }
                        }
                        // Re-evaluate selection chrome when canvas membership changes.
                        .id("\(item.objectID.uriRepresentation().absoluteString)-\(selected)-\(canvasItemCount)")
                    }
                }
            }
        }
        .frame(maxHeight: .infinity)
    }

    @ViewBuilder
    private var addedItemsContent: some View {
        if canvasItems.isEmpty {
            addedEmptyState
        } else {
            ScrollView {
                LazyVGrid(columns: gridColumns, spacing: 1) {
                    ForEach(canvasItems, id: \.objectID) { canvasItem in
                        ZStack(alignment: .topTrailing) {
                            Button {
                                onSelectCanvasItem?(canvasItem)
                            } label: {
                                ItemView(item: canvasItem)
                            }
                            .buttonStyle(.plain)

                            GridItemRemoveButton(
                                accessibilityLabel: "Remove item from outfit"
                            ) {
                                itemToRemove = canvasItem
                                showRemoveConfirmation = true
                            }
                        }
                    }
                }
            }
            .frame(maxHeight: .infinity)
        }
    }

    private var emptyItemsState: some View {
        VStack(spacing: 12) {
            Image(systemName: "tshirt")
                .font(.system(size: 40))
                .foregroundColor(.secondary)
            Text(hasActiveItemFilters ? "No matching items" : "No items")
                .font(.headline)
                .foregroundColor(.secondary)
            Text(
                hasActiveItemFilters
                    ? "Try adjusting your filters or search."
                    : "This wardrobe doesn’t have any items yet."
            )
            .font(.subheadline)
            .foregroundColor(.secondary)
            .multilineTextAlignment(.center)
        }
        .padding()
    }

    private var addedEmptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "tshirt")
                .font(.system(size: 40))
                .foregroundColor(.secondary)
            Text("No added items")
                .font(.headline)
                .foregroundColor(.secondary)
            Text("Switch to Wardrobe to add items to this outfit.")
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var selectionHeader: some View {
        SelectionPanelHeader(
            title: wardrobeTitle,
            onTitleTap: wardrobeTitleTap
        )
    }

    private var selectionActionsBar: some View {
        ItemFilterSortSearchBar(
            sortOrder: $filterModel.sortOrder,
            searchQuery: $filterModel.searchQuery,
            isSearchActive: $isSearchActive,
            isSearchFocused: $isSearchFocused,
            onFilter: { showFilter = true },
            onDismissSearch: { dismissSearch(clearQueries: true) },
            activeFilterCount: filterModel.activeFilterCount,
            backgroundColor: Color(UIColor.secondarySystemBackground)
        )
    }

    private func applyInitialSheetTab() {
        guard showsSheetTabPicker else {
            sheetTab = .wardrobe
            return
        }
        sheetTab = initialSheetTab ?? .added
    }

    private func itemDisplayName(_ item: Item) -> String {
        let trimmed = (item.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Untitled Item" : trimmed
    }

    private func bootstrapWardrobeIfNeeded() {
        if selectedWardrobe == nil, let initialWardrobe {
            selectedWardrobe = initialWardrobe
        }
        guard selectedWardrobe == nil else { return }

        guard let userId = currentUserId else { return }

        if wardrobeType == "wishlist" {
            let wish = allWardrobes.filter {
                $0.type == "wishlist" &&
                $0.isSoftDeleted != true &&
                $0.userId == userId
            }
            selectedWardrobe = WardrobeBootstrap.primaryWardrobe(in: wish)
        } else {
            selectedWardrobe = WardrobeBootstrap.primaryWardrobe(in: wardrobes)
        }
    }

    private func resetFiltersForNewSession() {
        searchDebounceTask?.cancel()
        filterModel.clearAll()
        isSearchActive = false
        isSearchFocused = false
    }

    private func scheduleDebouncedFetch() {
        searchDebounceTask?.cancel()
        searchDebounceTask = Task {
            try? await Task.sleep(nanoseconds: Self.searchDebounceNanos)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                fetchClosetItems()
            }
        }
    }

    private func dismissSearch(clearQueries: Bool) {
        searchDebounceTask?.cancel()
        if clearQueries {
            filterModel.searchQuery = ""
            fetchClosetItems()
        }
        isSearchActive = false
        isSearchFocused = false
    }

    private func syncSelectedWardrobeToItemTypeSegment() {
        let targetType = itemTypeSegment == .wishlist ? "wishlist" : "closet"
        if let selected = selectedWardrobe,
           (selected.type ?? "").lowercased() == targetType {
            return
        }
        let targetWardrobes = allWardrobes.filter {
            ($0.type ?? "").lowercased() == targetType &&
            $0.isSoftDeleted != true &&
            (currentUserId == nil || $0.userId == currentUserId)
        }
        selectedWardrobe = WardrobeBootstrap.primaryWardrobe(in: targetWardrobes)
    }

    private func fetchClosetItems() {
        guard let userId = currentUserId, !userId.isEmpty else {
            closetItems = []
            return
        }

        let targetWardrobeType: String
        if let selected = selectedWardrobe {
            targetWardrobeType = (selected.type ?? "").lowercased() == "wishlist" ? "wishlist" : "closet"
        } else if wardrobeType == "wishlist" {
            targetWardrobeType = itemTypeSegment == .wishlist ? "wishlist" : "closet"
        } else {
            targetWardrobeType = itemTypeSegment == .wishlist ? "wishlist" : "closet"
        }

        let targetWardrobes = allWardrobes.filter {
            ($0.type ?? "").lowercased() == targetWardrobeType &&
            $0.isSoftDeleted != true &&
            $0.userId == userId
        }

        guard !targetWardrobes.isEmpty else {
            closetItems = []
            return
        }

        let wardrobe: Wardrobe
        if let selected = selectedWardrobe,
           targetWardrobes.contains(where: { $0.objectID == selected.objectID }) {
            wardrobe = selected
        } else if let primary = WardrobeBootstrap.primaryWardrobe(in: targetWardrobes) {
            wardrobe = primary
            selectedWardrobe = primary
        } else {
            closetItems = []
            return
        }

        let request: NSFetchRequest<Item> = Item.fetchRequest()
        request.sortDescriptors = [NSSortDescriptor(keyPath: \Item.createdAt, ascending: filterModel.sortOrder.sortAscending)]
        request.fetchBatchSize = 0

        var subpredicates: [NSPredicate] = [
            NSPredicate(format: "userId == %@", userId),
            ItemFilterModel.wardrobeMembershipPredicate(
                viewingWardrobe: wardrobe,
                wardrobeType: targetWardrobeType,
                filterModel: filterModel
            ),
            NSPredicate(format: "isSoftDeleted != YES OR isSoftDeleted == nil"),
            NSPredicate(format: "isDraft != YES"),
        ]

        if let filter = makePredicate(for: filterModel, context: viewContext) {
            subpredicates.append(filter)
        }

        if let searchPredicate = ItemFilterModel.itemSearchPredicate(query: filterModel.searchQuery) {
            subpredicates.append(searchPredicate)
        }

        request.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: subpredicates)

        do {
            let results = try viewContext.fetch(request)
            closetItems = results
        } catch {
            print("❌ Failed to fetch items: \(error)")
            closetItems = []
        }
    }

    private func toggleCanvasMembership(_ item: Item) {
        if isOnCanvas(item) {
            onRemoveFromCanvas(item)
        } else {
            onAddItem(item)
        }
    }
}
