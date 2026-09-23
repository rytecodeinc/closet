//
//  OutfitInlineCanvasEditor.swift
//  closet
//
//  Inline collage editing for OutfitDetailView (standard outfits only; Redress stays on OutfitAddView).
//

import SwiftUI
import CoreData
import UIKit

@MainActor
final class OutfitInlineCanvasController: ObservableObject {
    @Published var outfitItems: [OutfitItem] = []
    @Published var selectedItemID: UUID?
    @Published var undoStack: [CanvasState] = []
    @Published var redoStack: [CanvasState] = []
    @Published var isItemsSheetPresented = false
    @Published var itemsSheetDetent: PresentationDetent = .medium
    @Published var itemsSheetItemTypeSegment: OutfitItemTypeSegment = .closet
    @Published var itemsSheetSessionID = UUID()
    @Published var pendingMembershipAddCount = 0
    @Published var showWardrobeMembershipAlert = false
    @Published var localDuplicateOutfit: Outfit?
    @Published var showDiscardChangesConfirmation = false

    private(set) var transformInProgress = false
    private var canvasPinchBaseScale: CGFloat = 1.0
    private var canvasRotateBaseRotation: Double = 0.0

    var canvasSize: CGFloat { UIScreen.main.bounds.width }

    var hasUnsavedCanvasEdits: Bool { !undoStack.isEmpty }

    /// ITEMS section order: selection/addition order (array order), not canvas z-index.
    var orderedItems: [Item] {
        outfitItems.map(\.item)
    }

    var selectedOutfitItemIndex: Int? {
        guard let selectedItemID else { return nil }
        return outfitItems.firstIndex(where: { $0.id == selectedItemID })
    }

    var selectedOutfitCanvasItem: OutfitItem? {
        guard let selectedItemID else { return nil }
        return outfitItems.first(where: { $0.id == selectedItemID })
    }

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    var isAutoGridDisabled: Bool { outfitItems.isEmpty }

    // MARK: - Session

    func beginEditing(outfit: Outfit, wardrobeType: String) {
        selectedItemID = nil
        undoStack.removeAll()
        redoStack.removeAll()
        transformInProgress = false
        itemsSheetItemTypeSegment = wardrobeType == "wishlist" ? .wishlist : .closet
        load(from: outfit)
    }

    func beginCreating(wardrobeType: String) {
        selectedItemID = nil
        outfitItems = []
        undoStack.removeAll()
        redoStack.removeAll()
        transformInProgress = false
        itemsSheetItemTypeSegment = wardrobeType == "wishlist" ? .wishlist : .closet
    }

    func cancelEditing() {
        selectedItemID = nil
        outfitItems = []
        undoStack.removeAll()
        redoStack.removeAll()
        transformInProgress = false
        isItemsSheetPresented = false
        localDuplicateOutfit = nil
        showWardrobeMembershipAlert = false
        pendingMembershipAddCount = 0
    }

    func requestCancel(onDiscard: () -> Void) {
        if hasUnsavedCanvasEdits {
            showDiscardChangesConfirmation = true
        } else {
            cancelEditing()
            onDiscard()
        }
    }

    func confirmDiscard(onDiscard: () -> Void) {
        cancelEditing()
        onDiscard()
    }

    func openItemsSheet(wardrobeType: String) {
        itemsSheetSessionID = UUID()
        itemsSheetItemTypeSegment = wardrobeType == "wishlist" ? .wishlist : .closet
        itemsSheetDetent = .medium
        isItemsSheetPresented = true
    }

    // MARK: - Load

    func load(from outfit: Outfit) {
        let size = canvasSize
        guard let transformationData = outfit.transformationData else {
            let items = outfit.items as? Set<Item> ?? []
            outfitItems = items.enumerated().map { i, item in
                let center = CGPoint(x: size / 2, y: size / 2)
                let bounds = PhotoContentBounds.contentBounds(for: item)
                return OutfitItem(
                    item: item,
                    position: center,
                    displaySize: OutfitItem.defaultDisplaySize(canvasSize: size, contentAspect: bounds.aspectRatio),
                    scale: 1.0,
                    rotation: 0.0,
                    zIndex: i,
                    contentBounds: bounds
                )
            }
            return
        }

        let decoder = JSONDecoder()
        guard let savedItems = try? decoder.decode([SavedOutfitItem].self, from: transformationData) else {
            outfitItems = []
            return
        }

        let items = outfit.items as? Set<Item> ?? []
        outfitItems = savedItems.compactMap { savedItem in
            guard let item = items.first(where: {
                $0.id?.uuidString == savedItem.itemID ||
                $0.objectID.uriRepresentation().absoluteString == savedItem.itemID
            }) else { return nil }
            let bounds = PhotoContentBounds.contentBounds(for: item)
            return OutfitItem(
                item: item,
                position: CGPoint(x: savedItem.positionX, y: savedItem.positionY),
                displaySize: OutfitItem.defaultDisplaySize(canvasSize: size, contentAspect: bounds.aspectRatio),
                scale: savedItem.scale,
                rotation: savedItem.rotation,
                zIndex: savedItem.zIndex,
                contentBounds: bounds
            )
        }
    }

    // MARK: - Undo / redo

    func saveState() {
        undoStack.append(CanvasState(snapshots: makeSnapshots()))
        redoStack.removeAll()
    }

    func undo(in viewContext: NSManagedObjectContext) {
        guard !undoStack.isEmpty else { return }
        redoStack.append(CanvasState(snapshots: makeSnapshots()))
        let previousState = undoStack.removeLast()
        restoreState(previousState, in: viewContext)
    }

    func redo(in viewContext: NSManagedObjectContext) {
        guard !redoStack.isEmpty else { return }
        undoStack.append(CanvasState(snapshots: makeSnapshots()))
        let nextState = redoStack.removeLast()
        restoreState(nextState, in: viewContext)
    }

    private func makeSnapshots() -> [CanvasStateSnapshot] {
        outfitItems.map { outfitItem in
            CanvasStateSnapshot(
                itemID: outfitItem.item.objectID.uriRepresentation().absoluteString,
                outfitItemID: outfitItem.id,
                positionX: outfitItem.position.x,
                positionY: outfitItem.position.y,
                scale: outfitItem.scale,
                rotation: outfitItem.rotation,
                zIndex: outfitItem.zIndex,
                isPinned: outfitItem.isPinned
            )
        }
    }

    private func restoreState(_ state: CanvasState, in viewContext: NSManagedObjectContext) {
        let size = canvasSize
        outfitItems = state.snapshots.compactMap { snapshot in
            guard let url = URL(string: snapshot.itemID),
                  let objectID = viewContext.persistentStoreCoordinator?.managedObjectID(forURIRepresentation: url),
                  let item = try? viewContext.existingObject(with: objectID) as? Item else { return nil }

            let bounds = PhotoContentBounds.contentBounds(for: item)
            return OutfitItem(
                item: item,
                position: CGPoint(x: snapshot.positionX, y: snapshot.positionY),
                displaySize: OutfitItem.defaultDisplaySize(canvasSize: size, contentAspect: bounds.aspectRatio),
                scale: snapshot.scale,
                rotation: snapshot.rotation,
                zIndex: snapshot.zIndex,
                contentBounds: bounds,
                isPinned: snapshot.isPinned
            )
        }
    }

    // MARK: - Mutations

    func addItem(_ item: Item, onExpandItemsSection: (() -> Void)? = nil) {
        guard !outfitItems.contains(where: { $0.item.objectID == item.objectID }) else { return }
        saveState()
        let size = canvasSize
        let center = CGPoint(x: size / 2, y: size / 2)
        let bounds = PhotoContentBounds.contentBounds(for: item)
        let outfitItem = OutfitItem(
            item: item,
            position: center,
            displaySize: OutfitItem.defaultDisplaySize(canvasSize: size, contentAspect: bounds.aspectRatio),
            scale: 1.0,
            rotation: 0.0,
            zIndex: outfitItems.count,
            contentBounds: bounds
        )
        outfitItems.append(outfitItem)
        selectedItemID = outfitItem.id
        onExpandItemsSection?()
    }

    func removeItem(_ outfitItem: OutfitItem) {
        saveState()
        outfitItems.removeAll { $0.id == outfitItem.id }
        if selectedItemID == outfitItem.id {
            selectedItemID = nil
        }
    }

    func togglePin(_ outfitItem: OutfitItem) {
        guard let index = outfitItems.firstIndex(where: { $0.id == outfitItem.id }) else { return }
        saveState()
        outfitItems[index].isPinned.toggle()
    }

    func removeItemFromCanvas(_ item: Item) {
        saveState()
        selectedItemID = nil
        withAnimation(.spring()) {
            outfitItems.removeAll { $0.item.objectID == item.objectID }
        }
    }

    func clearAllItems() {
        saveState()
        selectedItemID = nil
        withAnimation(.spring()) {
            outfitItems.removeAll()
        }
    }

    /// Replaces unpinned canvas items and fills empty outfit slots around pins.
    /// Templates: full-body (Dress or Suit) **or** Top+Bottom; optional Outerwear (0–1),
    /// Shoes (0–1), Accessories (0–3, distinct non-nil subcategories; max 1 Bags / 1 Belts).
    /// Swimwear / Activewear / Uncategorized excluded. Pinned items stay and reserve their slots.
    /// Wishlist outfits may mix closet items but always include ≥1 wishlist item when available.
    func randomizeOutfit(wardrobeType: String, userId: String?, in context: NSManagedObjectContext) {
        let pinned = outfitItems.filter(\.isPinned)
        let unpinnedCount = outfitItems.filter { !$0.isPinned }.count

        let excludeIDs = Set(pinned.map { $0.item.objectID })
        let occupied = Self.occupiedSlots(from: pinned.map(\.item))

        let picks = Self.pickRandomOutfitItems(
            wardrobeType: wardrobeType,
            userId: userId,
            in: context,
            excludingObjectIDs: excludeIDs,
            occupied: occupied,
            pinnedItems: pinned.map(\.item)
        )

        // Nothing new to place: leave canvas alone when there are also no unpinned items to clear.
        if picks.isEmpty {
            if pinned.isEmpty { return }
            if unpinnedCount == 0 { return }
        }

        saveState()
        selectedItemID = nil
        let size = canvasSize
        let newItems = picks.enumerated().map { index, item in
            let bounds = PhotoContentBounds.contentBounds(for: item)
            return OutfitItem(
                item: item,
                position: CGPoint(x: size / 2, y: size / 2),
                displaySize: OutfitItem.defaultDisplaySize(canvasSize: size, contentAspect: bounds.aspectRatio),
                scale: 1.0,
                rotation: 0.0,
                zIndex: pinned.count + index,
                contentBounds: bounds,
                isPinned: false
            )
        }
        outfitItems = pinned.enumerated().map { index, item in
            var kept = item
            kept.zIndex = index
            return kept
        } + newItems
        autoGridLayout(recordUndo: false)
    }

    private func categoryName(for item: Item) -> String? {
        Self.normalizedCategoryName(for: item)
    }

    // MARK: - Outfit randomize slots

    private static let diceExcludedCategories: Set<String> = [
        "swimwear", "activewear", "uncategorized"
    ]

    private enum OutfitSlotKind {
        case fullBody
        case top
        case bottom
        case outerwear
        case shoes
        case accessory
    }

    private struct OccupiedOutfitSlots {
        var hasFullBody = false
        var hasTop = false
        var hasBottom = false
        var hasOuterwear = false
        var hasShoes = false
        var accessoryCount = 0
        /// Lowercased accessory subcategory names already used (nil subcategories omitted).
        var usedAccessorySubcategoryKeys: Set<String> = []
        var hasBagAccessory = false
        var hasBeltAccessory = false
    }

    private static func normalizedCategoryName(for item: Item) -> String? {
        let raw = item.category?.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return raw.isEmpty ? nil : raw
    }

    private static func normalizedSubcategoryName(for item: Item) -> String? {
        let raw = item.subcategory?.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return raw.isEmpty ? nil : raw
    }

    private static func categoryKey(_ name: String) -> String {
        name.lowercased()
    }

    /// Maps category display names (incl. singular / aliases) onto dice slots.
    private static func slotKind(forCategoryKey key: String) -> OutfitSlotKind? {
        switch key {
        case "dresses", "dress",
             "jumpsuit", "jumpsuits",
             "romper", "rompers",
             "gown", "gowns",
             "suits", "suit":
            return .fullBody
        case "tops", "top":
            return .top
        case "bottoms", "bottom":
            return .bottom
        case "outerwear":
            return .outerwear
        case "shoes", "shoe":
            return .shoes
        case "accessories", "accessory":
            return .accessory
        default:
            return nil
        }
    }

    private static func slotKind(for item: Item) -> OutfitSlotKind? {
        guard let name = normalizedCategoryName(for: item) else { return nil }
        return slotKind(forCategoryKey: categoryKey(name))
    }

    private static func occupiedSlots(from items: [Item]) -> OccupiedOutfitSlots {
        var slots = OccupiedOutfitSlots()
        for item in items {
            switch slotKind(for: item) {
            case .fullBody:
                slots.hasFullBody = true
            case .top:
                slots.hasTop = true
            case .bottom:
                slots.hasBottom = true
            case .outerwear:
                slots.hasOuterwear = true
            case .shoes:
                slots.hasShoes = true
            case .accessory:
                recordAccessoryOccupation(item, into: &slots)
            case nil:
                continue
            }
        }
        return slots
    }

    private static func recordAccessoryOccupation(_ item: Item, into slots: inout OccupiedOutfitSlots) {
        slots.accessoryCount += 1
        if let sub = normalizedSubcategoryName(for: item) {
            let subKey = categoryKey(sub)
            slots.usedAccessorySubcategoryKeys.insert(subKey)
            if subKey == "bags" || subKey == "bag" { slots.hasBagAccessory = true }
            if subKey == "belts" || subKey == "belt" { slots.hasBeltAccessory = true }
        }
    }

    /// Whether `candidate` may join the accessory set given current occupation (pins + picks so far).
    private static func accessoryCandidateAllowed(_ candidate: Item, slots: OccupiedOutfitSlots) -> Bool {
        guard slots.accessoryCount < 3 else { return false }
        if let sub = normalizedSubcategoryName(for: candidate) {
            let subKey = categoryKey(sub)
            if slots.usedAccessorySubcategoryKeys.contains(subKey) { return false }
            if subKey == "bags" || subKey == "bag", slots.hasBagAccessory { return false }
            if subKey == "belts" || subKey == "belt", slots.hasBeltAccessory { return false }
        }
        return true
    }

    /// Drop picks that conflict with reserved (pinned) slots or with each other.
    private static func sanitizedPicks(_ picks: [Item], against occupied: OccupiedOutfitSlots) -> [Item] {
        var slots = occupied
        var result: [Item] = []

        for item in picks {
            switch slotKind(for: item) {
            case .fullBody:
                // Never with separates; never a second full-body.
                if slots.hasFullBody || slots.hasTop || slots.hasBottom { continue }
                slots.hasFullBody = true
                result.append(item)
            case .top:
                if slots.hasFullBody || slots.hasTop { continue }
                slots.hasTop = true
                result.append(item)
            case .bottom:
                if slots.hasFullBody || slots.hasBottom { continue }
                slots.hasBottom = true
                result.append(item)
            case .outerwear:
                if slots.hasOuterwear { continue }
                slots.hasOuterwear = true
                result.append(item)
            case .shoes:
                if slots.hasShoes { continue }
                slots.hasShoes = true
                result.append(item)
            case .accessory:
                guard accessoryCandidateAllowed(item, slots: slots) else { continue }
                recordAccessoryOccupation(item, into: &slots)
                result.append(item)
            case nil:
                // Unknown / excluded categories never enter the dice result.
                continue
            }
        }
        return result
    }

    private static func itemIsInWishlist(_ item: Item) -> Bool {
        guard let set = item.wardrobes as? Set<Wardrobe> else { return false }
        return set.contains {
            ($0.type ?? "").lowercased() == "wishlist"
                && ($0.isSoftDeleted != true)
        }
    }

    private static func pickRandomOutfitItems(
        wardrobeType: String,
        userId: String?,
        in context: NSManagedObjectContext,
        excludingObjectIDs: Set<NSManagedObjectID> = [],
        occupied: OccupiedOutfitSlots = OccupiedOutfitSlots(),
        pinnedItems: [Item] = []
    ) -> [Item] {
        guard let userId, !userId.isEmpty else { return [] }

        let isWishlistOutfit = wardrobeType.lowercased() == "wishlist"
        // Wishlist outfits: mix closet + wishlist, but require ≥1 wishlist piece (pins count).
        // Closet outfits: closet only.
        let wardrobeTypes: [String] = isWishlistOutfit ? ["wishlist", "closet"] : ["closet"]

        let wardrobePredicates = wardrobeTypes.map { type in
            NSPredicate(
                format: "SUBQUERY(wardrobes, $w, $w.type == %@ AND ($w.isSoftDeleted != YES OR $w.isSoftDeleted == nil)).@count > 0",
                type
            )
        }

        let request: NSFetchRequest<Item> = Item.fetchRequest()
        request.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            NSPredicate(format: "userId == %@", userId),
            NSPredicate(format: "isSoftDeleted != YES OR isSoftDeleted == nil"),
            NSPredicate(format: "isDraft != YES"),
            NSCompoundPredicate(orPredicateWithSubpredicates: wardrobePredicates),
        ])
        request.fetchBatchSize = 100

        let fetched: [Item]
        do {
            fetched = try context.fetch(request).filter { !excludingObjectIDs.contains($0.objectID) }
        } catch {
            print("❌ randomizeOutfit fetch failed: \(error.localizedDescription)")
            return []
        }

        var bySlot: [OutfitSlotKind: [Item]] = [:]
        for item in fetched {
            guard let name = normalizedCategoryName(for: item) else { continue }
            let key = categoryKey(name)
            guard !diceExcludedCategories.contains(key) else { continue }
            guard let kind = slotKind(forCategoryKey: key) else { continue }
            bySlot[kind, default: []].append(item)
        }

        func pool(_ kind: OutfitSlotKind) -> [Item] {
            bySlot[kind] ?? []
        }

        var hasWishlistPiece = pinnedItems.contains(where: itemIsInWishlist)

        func takeOne(_ kind: OutfitSlotKind, into picks: inout [Item]) -> Bool {
            let available = pool(kind).filter { candidate in
                !picks.contains(where: { $0.objectID == candidate.objectID })
            }
            // Until a wishlist piece is secured, prefer wishlist candidates for this slot.
            let preferred: [Item] = (isWishlistOutfit && !hasWishlistPiece)
                ? available.filter(itemIsInWishlist)
                : []
            let source = preferred.isEmpty ? available : preferred
            guard let pick = source.randomElement() else { return false }
            picks.append(pick)
            if itemIsInWishlist(pick) {
                hasWishlistPiece = true
            }
            return true
        }

        var picks: [Item] = []
        var slots = occupied

        // Core: full-body XOR separates. Pins decide the path when present.
        let fullBodyAvailable = !pool(.fullBody).isEmpty
        let separatesAvailable = !pool(.top).isEmpty || !pool(.bottom).isEmpty

        let useFullBody: Bool
        if slots.hasFullBody {
            useFullBody = true
        } else if slots.hasTop || slots.hasBottom {
            useFullBody = false
        } else if fullBodyAvailable && separatesAvailable {
            useFullBody = Bool.random()
        } else {
            useFullBody = fullBodyAvailable
        }

        if useFullBody {
            if !slots.hasFullBody, takeOne(.fullBody, into: &picks) {
                slots.hasFullBody = true
            }
        } else {
            // Separates path must never introduce a full-body piece.
            if !slots.hasTop, takeOne(.top, into: &picks) {
                slots.hasTop = true
            }
            if !slots.hasBottom, takeOne(.bottom, into: &picks) {
                slots.hasBottom = true
            }
        }

        // Optional Outerwear (0–1)
        if !slots.hasOuterwear, Bool.random(), takeOne(.outerwear, into: &picks) {
            slots.hasOuterwear = true
        }

        // Optional Shoes (0–1) — usually include when available
        if !slots.hasShoes, Double.random(in: 0...1) < 0.85, takeOne(.shoes, into: &picks) {
            slots.hasShoes = true
        }

        // Optional Accessories (0–3 total including pins): distinct non-nil subcategories; max 1 Bags / 1 Belts.
        let accessorySlotsLeft = max(0, 3 - slots.accessoryCount)
        if accessorySlotsLeft > 0 {
            let toAdd = Int.random(in: 0...accessorySlotsLeft)
            for _ in 0..<toAdd {
                let available = pool(.accessory).filter { candidate in
                    !picks.contains(where: { $0.objectID == candidate.objectID })
                        && accessoryCandidateAllowed(candidate, slots: slots)
                }
                let preferred: [Item] = (isWishlistOutfit && !hasWishlistPiece)
                    ? available.filter(itemIsInWishlist)
                    : []
                let source = preferred.isEmpty ? available : preferred
                guard let pick = source.randomElement() else { break }
                picks.append(pick)
                recordAccessoryOccupation(pick, into: &slots)
                if itemIsInWishlist(pick) {
                    hasWishlistPiece = true
                }
            }
        }

        var result = sanitizedPicks(picks, against: occupied)

        let pinsSatisfyWishlist = pinnedItems.contains(where: itemIsInWishlist)
        if isWishlistOutfit && !pinsSatisfyWishlist && !result.contains(where: itemIsInWishlist) {
            result = ensureWishlistItemInPicks(
                result,
                occupied: occupied,
                bySlot: bySlot,
                excludingObjectIDs: excludingObjectIDs
            )
        }

        return result
    }

    /// Best-effort: swap or append so wishlist outfits include ≥1 wishlist item.
    private static func ensureWishlistItemInPicks(
        _ picks: [Item],
        occupied: OccupiedOutfitSlots,
        bySlot: [OutfitSlotKind: [Item]],
        excludingObjectIDs: Set<NSManagedObjectID>
    ) -> [Item] {
        if picks.contains(where: itemIsInWishlist) { return picks }

        func wishlistCandidates(for kind: OutfitSlotKind) -> [Item] {
            (bySlot[kind] ?? []).filter { candidate in
                itemIsInWishlist(candidate)
                    && !excludingObjectIDs.contains(candidate.objectID)
                    && !picks.contains(where: { $0.objectID == candidate.objectID })
            }
        }

        // 1) Replace an existing pick with a same-slot wishlist item.
        for (index, pick) in picks.enumerated() {
            guard let kind = slotKind(for: pick) else { continue }
            let alts = wishlistCandidates(for: kind).filter { $0.objectID != pick.objectID }
            guard let alt = alts.randomElement() else { continue }
            var next = picks
            next[index] = alt
            let sanitized = sanitizedPicks(next, against: occupied)
            if sanitized.contains(where: itemIsInWishlist) {
                return sanitized
            }
        }

        // 2) Append a wishlist item into any still-open slot.
        let tryKinds: [OutfitSlotKind] = [.fullBody, .top, .bottom, .outerwear, .shoes, .accessory]
        for kind in tryKinds {
            for candidate in wishlistCandidates(for: kind).shuffled() {
                let sanitized = sanitizedPicks(picks + [candidate], against: occupied)
                if sanitized.contains(where: itemIsInWishlist) {
                    return sanitized
                }
            }
        }

        return picks
    }

    func autoGridLayout(recordUndo: Bool = true) {
        guard !outfitItems.isEmpty else { return }
        if recordUndo {
            saveState()
        }
        selectedItemID = nil

        let count = outfitItems.count
        let columns: Int
        let rows: Int
        switch count {
        case 1:
            columns = 1
            rows = 1
        case 2:
            columns = 2
            rows = 1
        case 3, 4:
            columns = 2
            rows = 2
        default:
            columns = Int(ceil(sqrt(Double(count))))
            rows = Int(ceil(Double(count) / Double(columns)))
        }

        let size = canvasSize
        let gap: CGFloat = 8
        let cellWidth = (size - gap * CGFloat(columns - 1)) / CGFloat(columns)
        let cellHeight = (size - gap * CGFloat(rows - 1)) / CGFloat(rows)
        let padding: CGFloat = 0.88

        let sortedIndices = outfitItems.indices.sorted {
            outfitItems[$0].zIndex < outfitItems[$1].zIndex
        }

        withAnimation(.spring()) {
            for (layoutIndex, itemIndex) in sortedIndices.enumerated() {
                let column = layoutIndex % columns
                let row = layoutIndex / columns
                let centerX = CGFloat(column) * (cellWidth + gap) + cellWidth / 2
                let centerY = CGFloat(row) * (cellHeight + gap) + cellHeight / 2

                var item = outfitItems[itemIndex]
                item.position = CGPoint(x: centerX, y: centerY)
                item.rotation = 0
                item.zIndex = layoutIndex

                let fitScale = min(
                    cellWidth * padding / max(item.displaySize.width, 1),
                    cellHeight * padding / max(item.displaySize.height, 1)
                )
                item.scale = max(0.3, min(4.0, fitScale))
                outfitItems[itemIndex] = item
            }
        }
    }

    func selectItem(_ outfitItem: OutfitItem) {
        selectedItemID = outfitItem.id
    }

    func bringToFront(_ outfitItem: OutfitItem) {
        saveState()
        let maxZIndex = outfitItems.map(\.zIndex).max() ?? 0
        if let index = outfitItems.firstIndex(where: { $0.id == outfitItem.id }) {
            outfitItems[index].zIndex = maxZIndex + 1
        }
        selectedItemID = outfitItem.id
    }

    func pushToBack(_ outfitItem: OutfitItem) {
        saveState()
        let minZIndex = outfitItems.map(\.zIndex).min() ?? 0
        if let index = outfitItems.firstIndex(where: { $0.id == outfitItem.id }) {
            outfitItems[index].zIndex = minZIndex - 1
        }
        selectedItemID = outfitItem.id
    }

    func scaleItem(_ outfitItem: OutfitItem, by factor: CGFloat) {
        guard let index = outfitItems.firstIndex(where: { $0.id == outfitItem.id }) else { return }
        let next = max(0.3, min(4.0, outfitItems[index].scale * factor))
        guard abs(next - outfitItems[index].scale) > 0.0001 else { return }
        saveState()
        updateItemScale(outfitItem, next)
        selectedItemID = outfitItem.id
    }

    func updateItemPosition(_ outfitItem: OutfitItem, _ newPosition: CGPoint) {
        if let index = outfitItems.firstIndex(where: { $0.id == outfitItem.id }) {
            outfitItems[index].position = newPosition
        }
    }

    func updateItemScale(_ outfitItem: OutfitItem, _ newScale: CGFloat) {
        if let index = outfitItems.firstIndex(where: { $0.id == outfitItem.id }) {
            outfitItems[index].scale = newScale
        }
    }

    func updateItemRotation(_ outfitItem: OutfitItem, _ newRotation: Double) {
        if let index = outfitItems.firstIndex(where: { $0.id == outfitItem.id }) {
            outfitItems[index].rotation = newRotation
        }
    }

    func onTransformStart() {
        if !transformInProgress {
            transformInProgress = true
            saveState()
        }
    }

    func onTransformEnd() {
        transformInProgress = false
    }

    func applyScale(_ scale: CGFloat, at index: Int) {
        var item = outfitItems[index]
        item.scale = scale
        outfitItems[index] = item
    }

    func applyRotation(_ rotation: Double, at index: Int) {
        var item = outfitItems[index]
        item.rotation = rotation
        outfitItems[index] = item
    }

    func handleBlankCanvasTap(wardrobeType: String) {
        if selectedItemID != nil {
            selectedItemID = nil
            return
        }
        if outfitItems.isEmpty {
            openItemsSheet(wardrobeType: wardrobeType)
        }
    }

    func notePinchBaseScaleIfNeeded() {
        guard let index = selectedOutfitItemIndex else { return }
        if !transformInProgress {
            canvasPinchBaseScale = outfitItems[index].scale
            canvasRotateBaseRotation = outfitItems[index].rotation
            onTransformStart()
        }
    }

    var pinchBaseScale: CGFloat { canvasPinchBaseScale }
    var rotateBaseRotation: Double { canvasRotateBaseRotation }

    // MARK: - Persist

    enum SaveOutcome {
        case saved
        case failedCapture
        case duplicate(Outfit)
        case needsMembershipConfirmation(count: Int)
    }

    func attemptSave(
        outfit: Outfit,
        userId: String?,
        wardrobeMembershipOnSave: Wardrobe?,
        viewContext: NSManagedObjectContext
    ) -> SaveOutcome {
        selectedItemID = nil
        guard captureCollageAsImage() != nil else {
            return .failedCapture
        }

        let canvasItemIds = outfitItems.compactMap { $0.item.id }
        if let userId,
           let duplicate = findDuplicateOutfit(
               matchingItemIds: canvasItemIds,
               userId: userId,
               excluding: [outfit],
               in: viewContext
           ) {
            localDuplicateOutfit = duplicate
            return .duplicate(duplicate)
        }

        let missing = itemsMissingFromMembershipWardrobe(wardrobeMembershipOnSave)
        if !missing.isEmpty {
            pendingMembershipAddCount = missing.count
            showWardrobeMembershipAlert = true
            return .needsMembershipConfirmation(count: missing.count)
        }

        performSave(
            outfit: outfit,
            viewContext: viewContext
        )
        return .saved
    }

    func addPendingItemsToMembershipWardrobeAndSave(
        outfit: Outfit,
        wardrobeMembershipOnSave: Wardrobe?,
        viewContext: NSManagedObjectContext
    ) {
        guard let wardrobe = wardrobeMembershipOnSave else {
            pendingMembershipAddCount = 0
            performSave(
                outfit: outfit,
                viewContext: viewContext
            )
            return
        }
        let missing = itemsMissingFromMembershipWardrobe(wardrobe)
        for item in missing {
            wardrobe.addToItems(item)
            setUpdatedAt(item)
        }
        pendingMembershipAddCount = 0
        performSave(
            outfit: outfit,
            viewContext: viewContext
        )
        for item in missing {
            SyncService.shared.syncItemIfNeeded(item)
        }
    }

    func performSave(
        outfit: Outfit,
        viewContext: NSManagedObjectContext
    ) {
        guard let collageImage = captureCollageAsImage() else { return }

        if let imageData = collageImage.processForStorage() {
            outfit.image = imageData
        }

        outfit.removeFromItems(outfit.items ?? NSSet())
        for outfitItem in outfitItems {
            outfit.addToItems(outfitItem.item)
        }

        let savedItems = outfitItems.map { outfitItem -> SavedOutfitItem in
            SavedOutfitItem(
                itemID: outfitItem.item.id?.uuidString ?? "",
                positionX: outfitItem.position.x,
                positionY: outfitItem.position.y,
                scale: outfitItem.scale,
                rotation: outfitItem.rotation,
                zIndex: outfitItem.zIndex
            )
        }

        if let transformationData = try? JSONEncoder().encode(savedItems) {
            outfit.transformationData = transformationData
        }

        outfit.isDraft = false
        if outfit.createdAt == nil {
            outfit.createdAt = Date()
        }
        setUpdatedAt(outfit)

        do {
            try viewContext.save()
            if let parent = viewContext.parent, parent.hasChanges {
                try parent.save()
            }
            SyncService.shared.syncOutfitIfNeeded(outfit)
            undoStack.removeAll()
            redoStack.removeAll()
        } catch {
            print("Error saving outfit inline: \(error)")
        }
    }

    /// Persists canvas onto an existing or newly created draft outfit (`isDraft = true`).
    func saveDraft(
        draft: Outfit,
        viewContext: NSManagedObjectContext,
        ensureIdentity: (Outfit) -> Void
    ) {
        selectedItemID = nil
        guard let collageImage = captureCollageAsImage() else { return }
        ensureIdentity(draft)
        draft.isDraft = true

        if let imageData = collageImage.processForStorage() {
            draft.image = imageData
        }

        draft.removeFromItems(draft.items ?? NSSet())
        for outfitItem in outfitItems {
            draft.addToItems(outfitItem.item)
        }

        let savedItems = outfitItems.map { outfitItem -> SavedOutfitItem in
            SavedOutfitItem(
                itemID: outfitItem.item.id?.uuidString ?? "",
                positionX: outfitItem.position.x,
                positionY: outfitItem.position.y,
                scale: outfitItem.scale,
                rotation: outfitItem.rotation,
                zIndex: outfitItem.zIndex
            )
        }
        if let transformationData = try? JSONEncoder().encode(savedItems) {
            draft.transformationData = transformationData
        }

        do {
            try viewContext.save()
            SyncService.shared.syncOutfitIfNeeded(draft)
            undoStack.removeAll()
            redoStack.removeAll()
        } catch {
            print("Error saving draft outfit: \(error)")
        }
    }

    func itemsMissingFromMembershipWardrobe(_ wardrobe: Wardrobe?) -> [Item] {
        guard let wardrobe else { return [] }
        let wardrobeID = wardrobe.objectID
        var seen = Set<NSManagedObjectID>()
        var missing: [Item] = []
        for outfitItem in outfitItems {
            let item = outfitItem.item
            guard seen.insert(item.objectID).inserted else { continue }
            let wardrobes = item.wardrobes as? Set<Wardrobe> ?? []
            if !wardrobes.contains(where: { $0.objectID == wardrobeID }) {
                missing.append(item)
            }
        }
        return missing
    }

    func captureCollageAsImage() -> UIImage? {
        let size = canvasSize
        let items = outfitItems
        let captureView = Canvas { ctx, _ in
            for outfitItem in items.sorted(by: { $0.zIndex < $1.zIndex }) {
                guard let primaryPhoto = (outfitItem.item.photos as? Set<Photo>)?.first(where: { $0.isPrimary }),
                      let photoData = primaryPhoto.data,
                      let uiImage = UIImage(data: photoData) else { continue }

                let center = outfitItem.position
                let scaledW = outfitItem.displaySize.width * outfitItem.scale
                let scaledH = outfitItem.displaySize.height * outfitItem.scale

                ctx.translateBy(x: center.x, y: center.y)
                ctx.rotate(by: Angle.degrees(outfitItem.rotation))

                let drawImage = uiImage.cropped(toNormalizedBounds: outfitItem.contentBounds) ?? uiImage
                let drawRect = CGRect(x: -scaledW / 2, y: -scaledH / 2, width: scaledW, height: scaledH)
                ctx.draw(Image(uiImage: drawImage).resizable(), in: drawRect)

                ctx.rotate(by: Angle.degrees(-outfitItem.rotation))
                ctx.translateBy(x: -center.x, y: -center.y)
            }
        }
        .background(Color(.systemBackground))
        .frame(width: size, height: size)

        let renderer = ImageRenderer(content: captureView)
        renderer.scale = UIScreen.main.scale
        return renderer.uiImage
    }
}

// MARK: - Canvas

struct OutfitInlineCanvasView: View {
    @ObservedObject var editor: OutfitInlineCanvasController
    let wardrobeType: String

    var body: some View {
        let size = editor.canvasSize
        let canvas = Color.clear
            .frame(width: size, height: size)
            .overlay { canvasStack }
            .clipped()
            .contentShape(Rectangle())
            .overlay(alignment: .trailing) {
                if editor.selectedItemID != nil {
                    VStack(spacing: 0) {
                        selectionMenu
                        Spacer(minLength: 0)
                    }
                    .padding(.top, 10)
                    .padding(.trailing, 10)
                }
            }

        Group {
            if editor.selectedItemID != nil {
                canvas.simultaneousGesture(canvasTransformGesture)
            } else {
                canvas
            }
        }
        .frame(width: size, height: size)
    }

    private var canvasTransformGesture: some Gesture {
        SimultaneousGesture(
            MagnificationGesture()
                .onChanged { value in
                    guard let index = editor.selectedOutfitItemIndex else { return }
                    editor.notePinchBaseScaleIfNeeded()
                    editor.applyScale(max(0.3, min(4.0, editor.pinchBaseScale * value)), at: index)
                }
                .onEnded { value in
                    guard let index = editor.selectedOutfitItemIndex else { return }
                    editor.applyScale(max(0.3, min(4.0, editor.pinchBaseScale * value)), at: index)
                    editor.onTransformEnd()
                },
            RotationGesture()
                .onChanged { value in
                    guard let index = editor.selectedOutfitItemIndex else { return }
                    editor.notePinchBaseScaleIfNeeded()
                    editor.applyRotation(editor.rotateBaseRotation + value.degrees, at: index)
                }
                .onEnded { value in
                    guard let index = editor.selectedOutfitItemIndex else { return }
                    editor.applyRotation(editor.rotateBaseRotation + value.degrees, at: index)
                    editor.onTransformEnd()
                }
        )
    }

    private var canvasStack: some View {
        let size = editor.canvasSize
        return ZStack {
            RoundedRectangle(cornerRadius: 0)
                .fill(Color(.systemBackground))
                .frame(width: size, height: size)
                .onTapGesture {
                    editor.handleBlankCanvasTap(wardrobeType: wardrobeType)
                }

            if editor.outfitItems.isEmpty {
                emptyPlaceholder
            }

            ForEach(editor.outfitItems.sorted(by: { $0.zIndex < $1.zIndex })) { outfitItem in
                AdaptiveOutfitItemView(
                    outfitItem: outfitItem,
                    canvasSize: size,
                    isSelected: editor.selectedItemID == outfitItem.id,
                    onPositionChanged: { editor.updateItemPosition(outfitItem, $0) },
                    onScaleChanged: { editor.updateItemScale(outfitItem, $0) },
                    onRotationChanged: { editor.updateItemRotation(outfitItem, $0) },
                    onTransformStart: { editor.onTransformStart() },
                    onTransformEnd: { editor.onTransformEnd() },
                    onSelected: { editor.selectItem(outfitItem) },
                    onLongPress: { editor.bringToFront(outfitItem) },
                    onDelete: { editor.removeItem(outfitItem) },
                    onTogglePin: { editor.togglePin(outfitItem) }
                )
            }
        }
        .frame(width: size, height: size)
        .clipped()
        .contentShape(Rectangle())
    }

    private var emptyPlaceholder: some View {
        VStack(spacing: 8) {
            Image(systemName: "plus")
                .font(.system(size: 40))
                .foregroundColor(.secondary)
            (
                Text("Tap ")
                    + Text("ITEMS").fontWeight(.bold)
                    + Text(" + to add items to canvas")
            )
            .font(.caption)
            .foregroundColor(.secondary)
            .multilineTextAlignment(.center)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            editor.openItemsSheet(wardrobeType: wardrobeType)
        }
        .accessibilityLabel("Add items")
        .accessibilityAddTraits(.isButton)
    }

    private var selectionMenu: some View {
        VStack(spacing: 4) {
            menuButton(
                systemName: editor.selectedOutfitCanvasItem?.isPinned == true ? "pin.fill" : "pin",
                label: editor.selectedOutfitCanvasItem?.isPinned == true ? "Unpin item" : "Pin item"
            ) {
                guard let item = editor.selectedOutfitCanvasItem else { return }
                editor.togglePin(item)
            }
            menuButton(systemName: "square.filled.on.square", label: "Bring to front") {
                guard let item = editor.selectedOutfitCanvasItem else { return }
                editor.bringToFront(item)
            }
            menuButton(systemName: "square.on.square", label: "Push to back") {
                guard let item = editor.selectedOutfitCanvasItem else { return }
                editor.pushToBack(item)
            }
            menuButton(systemName: "plus.magnifyingglass", label: "Scale larger") {
                guard let item = editor.selectedOutfitCanvasItem else { return }
                editor.scaleItem(item, by: 1.15)
            }
            menuButton(systemName: "minus.magnifyingglass", label: "Scale smaller") {
                guard let item = editor.selectedOutfitCanvasItem else { return }
                editor.scaleItem(item, by: 1 / 1.15)
            }
            menuButton(systemName: "trash", label: "Remove from canvas", tint: .red) {
                guard let item = editor.selectedOutfitCanvasItem else { return }
                editor.removeItem(item)
            }
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 4)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        }
    }

    private func menuButton(
        systemName: String,
        label: String,
        tint: Color = .primary,
        action: @escaping () -> Void
    ) -> some View {
        Image(systemName: systemName)
            .font(.body.weight(.medium))
            .foregroundStyle(tint)
            .frame(width: 36, height: 36)
            .contentShape(Rectangle())
            .onTapGesture(perform: action)
            .accessibilityLabel(label)
            .accessibilityAddTraits(.isButton)
    }
}

// MARK: - Editing tools row (replaces social engagement while editing)

struct OutfitInlineEditingToolsRow: View {
    @ObservedObject var editor: OutfitInlineCanvasController
    let viewContext: NSManagedObjectContext
    var wardrobeType: String = "closet"
    var userId: String? = nil
    var isFavorite: Binding<Bool>? = nil
    var onFavoriteToggle: (() -> Void)? = nil

    /// Matches `SocialEngagementActionsRow` heart / calendar icon size.
    private let actionIconWidth: CGFloat = 28

    var body: some View {
        HStack(spacing: 24) {
            if isFavorite != nil || onFavoriteToggle != nil {
                toolIcon(
                    systemName: (isFavorite?.wrappedValue ?? false) ? "heart.fill" : "heart",
                    label: (isFavorite?.wrappedValue ?? false) ? "Unfavorite" : "Favorite",
                    enabled: true
                ) {
                    if let onFavoriteToggle {
                        onFavoriteToggle()
                    } else {
                        isFavorite?.wrappedValue.toggle()
                    }
                }
            }

            toolIcon(
                systemName: "square.grid.2x2",
                label: "Auto-Grid",
                enabled: !editor.isAutoGridDisabled
            ) {
                editor.autoGridLayout()
            }

            toolIcon(
                systemName: "dice",
                label: "Randomize outfit",
                enabled: true
            ) {
                editor.randomizeOutfit(
                    wardrobeType: wardrobeType,
                    userId: userId,
                    in: viewContext
                )
            }

            Spacer(minLength: 0)

            Text("Clear")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(editor.outfitItems.isEmpty ? Color.secondary : Color.red)
                .opacity(editor.outfitItems.isEmpty ? 0.45 : 1)
                .contentShape(Rectangle())
                .onTapGesture {
                    guard !editor.outfitItems.isEmpty else { return }
                    editor.clearAllItems()
                }
                .accessibilityLabel("Clear")
                .accessibilityAddTraits(.isButton)
                .padding(.horizontal, 8)

            toolIcon(systemName: "arrow.uturn.backward", label: "Undo", enabled: editor.canUndo) {
                editor.undo(in: viewContext)
            }
            toolIcon(systemName: "arrow.uturn.forward", label: "Redo", enabled: editor.canRedo) {
                editor.redo(in: viewContext)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(Color(.systemBackground))
    }

    private func toolIcon(
        systemName: String,
        label: String,
        enabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Image(systemName: systemName)
            .imageScale(.large)
            .foregroundStyle(enabled ? Color.primary : Color.secondary)
            .opacity(enabled ? 1 : 0.45)
            .frame(width: actionIconWidth, alignment: .center)
            .contentShape(Rectangle())
            .onTapGesture {
                guard enabled else { return }
                action()
            }
            .accessibilityLabel(label)
            .accessibilityAddTraits(.isButton)
            .disabled(!enabled)
    }
}

// MARK: - Shared cancel toolbar control (chevron + Cancel; pair with `navigationBarBackButtonHidden`)

struct OutfitEditCancelToolbarButton: View {
    var title: String = "Cancel"
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: "chevron.left")
                Text(title)
            }
        }
        .accessibilityLabel(title)
    }
}
