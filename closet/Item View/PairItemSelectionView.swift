//
//  PairItemSelectionView.swift
//  closet
//
//  Created by Dan Warner on 12/19/25.
//

import SwiftUI
import CoreData

/// Top-level sheet mode when an item already has pairs.
enum PairItemsSheetTab: String, CaseIterable {
    case paired = "Paired"
    case wardrobe = "Wardrobe"
}

struct PairItemSelectionView: View {
    @ObservedObject var item: Item
    @Binding var pairSourceSegment: PairSourceSegment
    var dismissesSheetOnSuccess: Bool = true
    var allowsUnpair: Bool = true
    var onUnpairComplete: (() -> Void)? = nil
    var onPairSuccess: (() -> Void)? = nil
    var onSelectPairedItem: ((Item) -> Void)? = nil
    /// When non-nil and item has pairs, open on Paired (default) or Wardrobe.
    var initialSheetTab: PairItemsSheetTab? = .paired

    @Environment(\.managedObjectContext) private var viewContext
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var authSession: AuthSession

    @StateObject private var filterModel = ItemFilterModel()
    @StateObject private var tabBarHideState = TabBarHideState()
    @State private var pairableItems: [Item] = []
    @State private var selectedWardrobe: Wardrobe?
    @State private var showPairConfirmation = false
    @State private var itemToPair: Item?
    @State private var showFilter = false
    @State private var showWardrobeSelection = false
    @State private var isSearchActive = false
    @State private var didInitializeSession = false
    @State private var sheetTab: PairItemsSheetTab = .wardrobe
    @State private var itemToUnpair: Item?
    @State private var showUnpairConfirmation = false
    @FocusState private var isSearchFocused: Bool
    @State private var searchDebounceTask: Task<Void, Never>?

    enum PairSourceSegment: String, CaseIterable {
        case closet = "Closet"
        case wishlist = "Wishlist"
    }

    private static let searchDebounceNanos: UInt64 = 250_000_000

    private let gridColumns = [
        GridItem(.flexible(), spacing: 2),
        GridItem(.flexible(), spacing: 2),
        GridItem(.flexible(), spacing: 2)
    ]

    private var targetWardrobeType: String {
        if let selected = selectedWardrobe {
            return (selected.type ?? "").lowercased() == "wishlist" ? "wishlist" : "closet"
        }
        return pairSourceSegment == .wishlist ? "wishlist" : "closet"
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
        key += filterModel.sortOrder.sortAscending ? "sortAsc" : "sortDesc"
        key += selectedWardrobe?.objectID.uriRepresentation().absoluteString ?? ""
        return key
    }

    private var emptyStateTitle: String {
        if hasActiveItemFilters {
            return "No matching items"
        }
        if isSelectedWardrobeEmpty {
            return "No items"
        }
        if visiblePairedItemCount > 0 && pairableItems.isEmpty {
            return "No more items to pair"
        }
        return targetWardrobeType == "wishlist" ? "No wishlist items yet" : "No closet items yet"
    }

    private var emptyStateMessage: String {
        if hasActiveItemFilters {
            return "Try adjusting your filters or search."
        }
        if isSelectedWardrobeEmpty {
            return "This wardrobe doesn’t have any items yet."
        }
        if visiblePairedItemCount > 0 && pairableItems.isEmpty {
            return "Switch to Paired to manage existing pairs."
        }
        return targetWardrobeType == "wishlist"
            ? "Add items to your wishlist to pair them."
            : "Add items to your closet to pair them."
    }

    /// True when the selected wardrobe has no non-draft items (ignores pair/filter results).
    private var isSelectedWardrobeEmpty: Bool {
        guard let wardrobe = selectedWardrobe,
              let userId = authSession.userId?.uuidString else { return false }
        let set = wardrobe.items as? Set<Item> ?? []
        return !set.contains { candidate in
            candidate.userId == userId
                && candidate.value(forKey: "isDraft") as? Bool != true
                && candidate.value(forKey: "isSoftDeleted") as? Bool != true
        }
    }

    private var hasActiveItemFilters: Bool {
        if !filterModel.trimmedSearchQuery.isEmpty { return true }
        return filterModel.selectedCategoryName != nil
            || filterModel.selectedSubcategoryName != nil
            || filterModel.selectedBrandName != nil
            || filterModel.selectedSizeValue != nil
            || !filterModel.selectedColors.isEmpty
            || !filterModel.selectedSeasons.isEmpty
            || filterModel.selectedLocation != nil
            || filterModel.filterLocationNotSet
            || filterModel.minPrice != nil
            || filterModel.maxPrice != nil
            || !filterModel.selectedTags.isEmpty
            || filterModel.filterTagsNotSet
            || filterModel.filterByWeight
            || filterModel.favoritesOnly
            || !filterModel.selectedWardrobes.isEmpty
    }

    private var visiblePairedItemCount: Int {
        sortedPairedItems.count
    }

    private var sortedPairedItems: [Item] {
        guard let pairedItemsSet = item.pairedItems as? Set<Item> else { return [] }
        let visible = pairedItemsSet.filter { $0.isSoftDeleted != true }
        return Array(visible).sorted { item1, item2 in
            let date1 = item1.updatedAt ?? Date.distantPast
            let date2 = item2.updatedAt ?? Date.distantPast
            if date1 != date2 { return date1 < date2 }
            let created1 = item1.createdAt ?? Date.distantPast
            let created2 = item2.createdAt ?? Date.distantPast
            if created1 != created2 { return created1 < created2 }
            let id1 = item1.id?.uuidString ?? ""
            let id2 = item2.id?.uuidString ?? ""
            return id1 < id2
        }
    }

    private var pairedItemObjectIDs: Set<NSManagedObjectID> {
        Set(sortedPairedItems.map(\.objectID))
    }

    /// Curated tab only when there are already-paired items and this sheet can add more.
    private var showsSheetTabPicker: Bool {
        visiblePairedItemCount > 0
    }

    private var isBrowsingWardrobe: Bool {
        !showsSheetTabPicker || sheetTab == .wardrobe
    }

    var body: some View {
        Group {
            if dismissesSheetOnSuccess {
                NavigationStack {
                    pairSelectionContent
                }
            } else {
                pairSelectionContent
            }
        }
        .onAppear {
            guard !didInitializeSession else { return }
            didInitializeSession = true
            resetFiltersForNewSession()
            applyInitialSheetTab()
            fetchPairableItems()
        }
        .onChange(of: visiblePairedItemCount) { _, count in
            if count == 0 {
                sheetTab = .wardrobe
            }
            fetchPairableItems()
        }
        .onChange(of: pairSourceSegment) { _, _ in
            let targetType = pairSourceSegment == .wishlist ? "wishlist" : "closet"
            if let selected = selectedWardrobe,
               (selected.type ?? "").lowercased() == targetType {
                // Keep the wardrobe chosen in the picker for this segment.
            } else {
                selectedWardrobe = nil
            }
            fetchPairableItems()
        }
        .onChange(of: filterKey) { _, _ in
            fetchPairableItems()
        }
        .onChange(of: filterModel.sortOrder) { _, _ in
            fetchPairableItems()
        }
        .onChange(of: filterModel.searchQuery) { _, _ in
            scheduleDebouncedFetch()
        }
        .onChange(of: selectedWardrobe) { _, wardrobe in
            if let wardrobe {
                let segment: PairSourceSegment =
                    (wardrobe.type ?? "").lowercased() == "wishlist" ? .wishlist : .closet
                if pairSourceSegment != segment {
                    pairSourceSegment = segment
                }
            }
            fetchPairableItems()
        }
        .modifier(PairItemSelectionPresentationModifier(appliesDetents: dismissesSheetOnSuccess))
        .alert("Pair Item", isPresented: $showPairConfirmation) {
            Button("Cancel", role: .cancel) {
                itemToPair = nil
            }
            Button("Pair") {
                if let itemToPair {
                    confirmPair(with: itemToPair)
                }
            }
        } message: {
            if let itemToPair {
                Text(pairConfirmationMessage(with: itemToPair))
            }
        }
        .alert("Unpair Item", isPresented: $showUnpairConfirmation) {
            Button("Cancel", role: .cancel) {
                itemToUnpair = nil
            }
            Button("Unpair", role: .destructive) {
                if let itemToUnpair {
                    unpairItem(itemToUnpair)
                }
            }
        } message: {
            if let itemToUnpair {
                Text(
                    "Remove the pairing between \"\(itemDisplayName(item))\" and \"\(itemDisplayName(itemToUnpair))\"?"
                )
            }
        }
    }

    private var pairSelectionContent: some View {
        VStack(spacing: 0) {
            if showsSheetTabPicker {
                sheetTabPicker
            }

            if isBrowsingWardrobe {
                pairSelectionHeader
                pairSelectionActionsBar
                wardrobeBrowseContent
            } else {
                pairedItemsContent
            }
        }
        // Sheets (not nested `navigationDestination(isPresented:)`) — Pair lives in a
        // `NavigationStack` / sheet; nested isPresented freezes wardrobe/filter (same as Outfit items).
        .sheet(isPresented: $showFilter) {
            NavigationStack {
                ItemFilterView(
                    filterModel: filterModel,
                    tabBarHideState: tabBarHideState,
                    wardrobeType: targetWardrobeType,
                    selectedWardrobe: selectedWardrobe
                )
            }
        }
        .sheet(isPresented: $showWardrobeSelection) {
            SingleWardrobeSelectionView(
                selectedWardrobe: $selectedWardrobe,
                wardrobeType: targetWardrobeType,
                showsClosetWishlistPicker: true
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .onChange(of: showFilter) { _, isShowing in
            if !isShowing {
                fetchPairableItems()
            }
        }
    }

    private var sheetTabPicker: some View {
        Picker("", selection: $sheetTab) {
            ForEach(PairItemsSheetTab.allCases, id: \.self) { tab in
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

    private var pairSheetWardrobeTitle: String {
        selectedWardrobe?.name ?? (targetWardrobeType == "wishlist" ? "Select Wishlist" : "Select Closet")
    }

    private var pairSelectionHeader: some View {
        SelectionPanelHeader(
            title: pairSheetWardrobeTitle,
            onTitleTap: { showWardrobeSelection = true }
        )
    }

    private var pairSelectionActionsBar: some View {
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

    @ViewBuilder
    private var wardrobeBrowseContent: some View {
        if pairableItems.isEmpty {
            VStack(spacing: 12) {
                Image(systemName: "tshirt")
                    .font(.system(size: 40))
                    .foregroundColor(.secondary)
                Text(emptyStateTitle)
                    .font(.headline)
                    .foregroundColor(.secondary)
                Text(emptyStateMessage)
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding()
            Spacer()
        } else {
            ScrollView {
                LazyVGrid(columns: gridColumns, spacing: 2) {
                    ForEach(pairableItems, id: \.objectID) { candidate in
                        if candidate.objectID != item.objectID {
                            Button {
                                itemToPair = candidate
                                showPairConfirmation = true
                            } label: {
                                ItemView(item: candidate)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, 2)
            }
        }
    }

    @ViewBuilder
    private var pairedItemsContent: some View {
        if sortedPairedItems.isEmpty {
            VStack(spacing: 12) {
                Image(systemName: "link")
                    .font(.system(size: 40))
                    .foregroundColor(.secondary)
                Text("No paired items")
                    .font(.headline)
                    .foregroundColor(.secondary)
                Text("Switch to Wardrobe to pair items.")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVGrid(columns: gridColumns, spacing: 2) {
                    ForEach(sortedPairedItems, id: \.objectID) { pairedItem in
                        ZStack(alignment: .topTrailing) {
                            Button {
                                onSelectPairedItem?(pairedItem)
                            } label: {
                                ItemView(item: pairedItem, showsFavoriteOverlay: allowsUnpair)
                            }
                            .buttonStyle(.plain)

                            if allowsUnpair {
                                GridItemRemoveButton(
                                    accessibilityLabel: "Unpair item"
                                ) {
                                    itemToUnpair = pairedItem
                                    showUnpairConfirmation = true
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 2)
            }
        }
    }

    private func applyInitialSheetTab() {
        guard showsSheetTabPicker else {
            sheetTab = .wardrobe
            return
        }
        sheetTab = initialSheetTab ?? .paired
    }

    private func scheduleDebouncedFetch() {
        searchDebounceTask?.cancel()
        searchDebounceTask = Task {
            try? await Task.sleep(nanoseconds: Self.searchDebounceNanos)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                fetchPairableItems()
            }
        }
    }

    private func dismissSearch(clearQueries: Bool) {
        searchDebounceTask?.cancel()
        if clearQueries {
            filterModel.searchQuery = ""
            fetchPairableItems()
        }
        isSearchActive = false
        isSearchFocused = false
    }

    private func resetFiltersForNewSession() {
        searchDebounceTask?.cancel()
        filterModel.clearAll()
        isSearchActive = false
        isSearchFocused = false
    }

    private func trimmedItemName(_ item: Item) -> String {
        (item.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func itemDisplayName(_ item: Item) -> String {
        let trimmed = trimmedItemName(item)
        return trimmed.isEmpty ? "Untitled Item" : trimmed
    }

    private func pairConfirmationMessage(with other: Item) -> String {
        let sourceName = trimmedItemName(item)
        let otherName = trimmedItemName(other)
        let sourceNamed = !sourceName.isEmpty
        let otherNamed = !otherName.isEmpty

        switch (sourceNamed, otherNamed) {
        case (false, false):
            return "Pair these items?"
        case (false, true):
            return "Pair this item with \(otherName)?"
        case (true, false):
            return "Pair this item with \(sourceName)?"
        case (true, true):
            return "Pair \"\(sourceName)\" with \"\(otherName)\"?"
        }
    }

    private func confirmPair(with pairedItem: Item) {
        var currentPairedItems = item.pairedItems as? Set<Item> ?? []
        currentPairedItems.insert(pairedItem)
        item.pairedItems = currentPairedItems as NSSet

        var pairedItemSet = pairedItem.pairedItems as? Set<Item> ?? []
        pairedItemSet.insert(item)
        pairedItem.pairedItems = pairedItemSet as NSSet

        do {
            setUpdatedAt(item)
            setUpdatedAt(pairedItem)

            try viewContext.save()

            SyncService.shared.syncItemIfNeeded(item)
            SyncService.shared.syncItemIfNeeded(pairedItem)

            itemToPair = nil
            onPairSuccess?()
            if dismissesSheetOnSuccess {
                dismiss()
            } else {
                fetchPairableItems()
            }
        } catch {
            print("❌ Failed to save paired item: \(error)")
        }
    }

    private func unpairItem(_ itemToRemove: Item) {
        var currentPairedItems = item.pairedItems as? Set<Item> ?? []
        currentPairedItems.remove(itemToRemove)
        item.pairedItems = currentPairedItems as NSSet

        var otherItemPairedItems = itemToRemove.pairedItems as? Set<Item> ?? []
        otherItemPairedItems.remove(item)
        itemToRemove.pairedItems = otherItemPairedItems as NSSet

        do {
            setUpdatedAt(item)
            setUpdatedAt(itemToRemove)

            try viewContext.save()

            SyncService.shared.syncItemIfNeeded(item)
            SyncService.shared.syncItemIfNeeded(itemToRemove)

            itemToUnpair = nil
            onUnpairComplete?()
        } catch {
            print("❌ Failed to un-pair item: \(error)")
        }
    }

    private func fetchPairableItems() {
        guard let userId = authSession.userId?.uuidString, !userId.isEmpty else {
            pairableItems = []
            selectedWardrobe = nil
            return
        }

        let wardrobeType = targetWardrobeType

        let wardrobe: Wardrobe?
        if let selected = selectedWardrobe,
           (selected.type ?? "").lowercased() == wardrobeType,
           selected.userId == userId,
           selected.isSoftDeleted != true {
            wardrobe = selected
        } else {
            let matchingWardrobes = (item.wardrobes as? Set<Wardrobe>)?
                .filter {
                    ($0.type ?? "").lowercased() == wardrobeType &&
                    $0.userId == userId &&
                    $0.isSoftDeleted != true
                } ?? []

            if !matchingWardrobes.isEmpty {
                wardrobe = WardrobeBootstrap.primaryWardrobe(in: matchingWardrobes) ?? matchingWardrobes.first
            } else {
                wardrobe = try? WardrobeBootstrap.fetchPrimaryWardrobe(
                    forType: wardrobeType,
                    userIdString: userId,
                    in: viewContext
                )
            }
            selectedWardrobe = wardrobe
        }

        guard let wardrobe else {
            pairableItems = []
            return
        }

        let request: NSFetchRequest<Item> = Item.fetchRequest()
        request.sortDescriptors = [NSSortDescriptor(keyPath: \Item.createdAt, ascending: filterModel.sortOrder.sortAscending)]

        var subpredicates: [NSPredicate] = [
            NSPredicate(format: "userId == %@", userId),
            ItemFilterModel.wardrobeMembershipPredicate(
                viewingWardrobe: wardrobe,
                wardrobeType: wardrobeType,
                filterModel: filterModel
            ),
            NSPredicate(format: "isDraft != YES"),
            NSPredicate(format: "isSoftDeleted != YES OR isSoftDeleted == nil"),
            NSPredicate(format: "SELF != %@", item)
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
            let wardrobeID = wardrobe.objectID
            pairableItems = results.filter { candidate in
                guard let wardrobes = candidate.wardrobes as? Set<Wardrobe> else { return false }
                return wardrobes.contains { $0.objectID == wardrobeID }
                    && !pairedItemObjectIDs.contains(candidate.objectID)
            }
        } catch {
            print("❌ Failed to fetch pairable items: \(error)")
            pairableItems = []
        }
    }
}

private struct PairItemSelectionPresentationModifier: ViewModifier {
    let appliesDetents: Bool

    func body(content: Content) -> some View {
        Group {
            if appliesDetents {
                content
                    .presentationDetents([.medium, .large])
            } else {
                content
            }
        }
        .presentationDragIndicator(.visible)
    }
}
