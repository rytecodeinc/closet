//
//  CreateOutfitView.swift
//  closet
//
//  Created by Dan Warner on 8/5/25.
//

import SwiftUI
import CoreData
import Foundation
import UIKit

// MARK: - Smart Positioning System

enum ClothingZone {
    case headwear      // top center
    case jewelry       // top right
    case outerwear     // center right
    case top           // top left
    case bottom        // center left
    case shoes         // bottom center
    case accessories   // bottom right
    case bag           // middle right

    func basePosition(canvasSize: CGFloat) -> CGPoint {
        let third = canvasSize / 3
        let half = canvasSize / 2

        switch self {
        case .headwear:    return CGPoint(x: half,          y: third * 0.5)
        case .jewelry:     return CGPoint(x: third * 2.5,   y: third * 0.7)
        case .outerwear:   return CGPoint(x: third * 2.3,   y: half)
        case .top:         return CGPoint(x: third * 0.7,   y: third * 0.8)
        case .bottom:      return CGPoint(x: third * 0.7,   y: third * 1.8)
        case .shoes:       return CGPoint(x: half,          y: third * 2.5)
        case .accessories: return CGPoint(x: third * 2.3,   y: third * 2.3)
        case .bag:         return CGPoint(x: third * 2.5,   y: third * 1.5)
        }
    }
}

struct OutfitAddView: View {
    @Environment(\.managedObjectContext) private var viewContext
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var authSession: AuthSession

    // Optional outfit for editing
    let outfitToEdit: Outfit?

    // Wardrobe type to filter by (closet or wishlist)
    let wardrobeType: String

    /// When true, item source wardrobe is fixed (non-default closet context); no wardrobe picker sheet.
    let lockWardrobeSource: Bool

    /// When set (non-default edit context), Save prompts to add canvas items missing from this wardrobe.
    let wardrobeMembershipOnSave: Wardrobe?

    /// If provided, this item will be resolved and placed on the canvas on first appear.
    let preselectedItemURI: String?

    /// When set with `redressRecipient`, places this remote item on the Redress canvas on first appear.
    let preselectedRedressItem: VisibleWardrobeItem?
    /// Wardrobe type for `preselectedRedressItem` (`closet` / `wishlist`).
    let preselectedRedressWardrobeType: String
    /// Specific recipient wardrobe the user was browsing — Redress items sheet opens here.
    let preselectedRedressWardrobeId: UUID?

    /// When set, composes an outfit suggestion for another user (Redress mode).
    let redressRecipient: PublicUserProfile?
    /// When set with `redressRecipient`, Redress submit updates this pending suggestion.
    let editingSuggestionId: UUID?
    /// Loads canvas transforms from this suggestion without updating it on send (e.g. item-deleted recovery).
    let seedSuggestionId: UUID?
    /// Wardrobe used to load suggestion detail thumbs while editing a pending Redress.
    let editingSuggestionWardrobeId: UUID?
    /// Seeded from pending detail so Edit can push without waiting on network.
    let editingProposedName: String?
    let editingProposedNotes: String?
    let editingItemThumbnails: [VisibleOutfitItemThumb]
    /// Canvas layout from source outfit / pending suggestion seed.
    let editingItemTransforms: [SavedOutfitItem]
    var onRedressSent: (() -> Void)? = nil

    /// When set (Closet/Wishlist tab path), “View Existing” duplicate appends `.outfitDetail` instead of nested `item:`.
    var navigationPath: Binding<NavigationPath>? = nil

    /// Forces a unique view identity per creation session (prevents @State reuse).
    let sessionID: UUID

    private var isRedressMode: Bool { redressRecipient != nil }
    private static let canvasScrollID = "outfitCanvas"

    private var redressRecipientUsernameCaption: String {
        let raw = redressRecipient?.username
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !raw.isEmpty else { return "@user" }
        return raw.hasPrefix("@") ? raw : "@\(raw)"
    }

    @EnvironmentObject private var supabaseService: SupabaseService

    // Fetch all wardrobes (we'll filter by type)
    @FetchRequest(
        entity: Wardrobe.entity(),
        sortDescriptors: [NSSortDescriptor(keyPath: \Wardrobe.name, ascending: true)]
    ) private var allWardrobes: FetchedResults<Wardrobe>

    // Current user's id — used to filter wardrobe lists throughout this view
    private var currentUserId: String? { authSession.userId?.uuidString }

    // Filter wardrobes by type, excluding soft-deleted and unowned wardrobes
    private var wardrobes: [Wardrobe] {
        allWardrobes.filter {
            $0.type == wardrobeType &&
            $0.isSoftDeleted != true &&
            (currentUserId == nil || $0.userId == currentUserId)
        }
    }

    // Selected wardrobe for outfit context (drafts / initial selection)
    @State private var selectedWardrobe: Wardrobe?

    /// Shared non-Redress canvas editor (create/edit). Redress keeps local canvas state below.
    @StateObject private var canvasEditor = OutfitInlineCanvasController()

    @State private var isItemsSheetPresented = false
    @State private var itemsSheetSessionID = UUID()
    @State private var itemsSheetItemTypeSegment: OutfitItemTypeSegment = .closet
    @State private var itemsSheetDetent: PresentationDetent = .medium
    @State private var showViewAllOutfitItemsSheet = false
    @State private var viewAllOutfitItemsInitialSegment: PairItemSelectionView.PairSourceSegment = .closet
    @State private var viewAllOutfitItemsSheetDetent: PresentationDetent = .medium
    @State private var redressCanvasItems: [RedressCanvasItem] = []
    @State private var collageSize: CGFloat = 0
    @State private var draggedItem: OutfitItem?
    @State private var showingSaveAlert = false
    @State private var showingDraftSaveAlert = false
    @State private var showingSaveDraftConfirmation = false
    @State private var showingDiscardChangesConfirmation = false
    /// Selection id for Redress canvas only; standard mode uses `canvasEditor.selectedItemID`.
    @State private var selectedItemID: UUID?
    /// Lock list scroll only after scrolling canvas into view on select.
    @State private var canvasScrollLocked = false

    // Drafts folder — sheet-based to avoid navigation conflict
    @State private var showingDraftsSheet = false
    @State private var selectedDraftToEdit: Outfit? = nil
    @State private var showingDraftEditor = false

    // Manual override positions — when user drags, their position takes priority
    @State private var manualOverrides: [UUID: CGPoint] = [:]

    // Redress undo/redo (standard undo lives on `canvasEditor`)
    @State private var redressUndoStack: [RedressCanvasState] = []
    @State private var redressRedoStack: [RedressCanvasState] = []
    @State private var transformInProgress = false
    @State private var isFavoriteDraft = false
    @State private var canvasPinchBaseScale: CGFloat = 1.0
    @State private var canvasRotateBaseRotation: Double = 0.0

    @State private var didApplyPreselectedItem = false
    @State private var didLoadEditingSuggestion = false
    /// When set (new Redress seeded from an existing outfit), Send stays disabled until
    /// the item set differs — recipient closet rejects duplicate item combinations.
    @State private var redressBaselineItemIds: Set<UUID>?

    @State private var attributeOutfitDraft: Outfit?
    @State private var attributesSheet: OutfitAttributesSectionView.Sheet?
    @State private var isItemsSectionExpanded = false
    @State private var isAttributesSectionExpanded = true
    @State private var isSendingRedress = false
    @State private var showingRedressSentAlert = false
    @State private var showingClearRedressConfirm = false
    @State private var showingSendRedressConfirm = false
    @State private var redressSendError: String?
    @State private var duplicateOutfitConflict: RecipientDuplicateOutfit?
    @State private var localDuplicateOutfit: Outfit?
    @State private var existingDuplicateOutfitURI: String?
    @State private var showWardrobeMembershipAlert = false
    @State private var pendingMembershipAddCount = 0
    @State private var redressEventBinding: RedressEventBinding = .none
    @State private var showsRedressEventsSection = false
    @State private var isRedressEventsSheetPresented = false
    @State private var isEventsSectionExpanded = false
    @State private var didLoadRedressEventsAvailability = false

    init(
        outfitToEdit: Outfit? = nil,
        wardrobeType: String = "closet",
        initialWardrobe: Wardrobe? = nil,
        lockWardrobeSource: Bool = false,
        wardrobeMembershipOnSave: Wardrobe? = nil,
        sessionID: UUID = UUID(),
        navigationPath: Binding<NavigationPath>? = nil
    ) {
        self.outfitToEdit = outfitToEdit
        self.wardrobeType = wardrobeType
        self.lockWardrobeSource = lockWardrobeSource
        self.wardrobeMembershipOnSave = wardrobeMembershipOnSave
        self.redressRecipient = nil
        self.editingSuggestionId = nil
        self.seedSuggestionId = nil
        self.editingSuggestionWardrobeId = nil
        self.editingProposedName = nil
        self.editingProposedNotes = nil
        self.editingItemThumbnails = []
        self.editingItemTransforms = []
        _selectedWardrobe = State(initialValue: initialWardrobe)
        self.preselectedItemURI = nil
        self.preselectedRedressItem = nil
        self.preselectedRedressWardrobeType = "closet"
        self.preselectedRedressWardrobeId = nil
        self.sessionID = sessionID
        self.navigationPath = navigationPath
    }
    
    init(
        outfitToEdit: Outfit? = nil,
        wardrobeType: String = "closet",
        initialWardrobe: Wardrobe? = nil,
        lockWardrobeSource: Bool = false,
        wardrobeMembershipOnSave: Wardrobe? = nil,
        preselectedItemURI: String?,
        sessionID: UUID = UUID(),
        navigationPath: Binding<NavigationPath>? = nil
    ) {
        self.outfitToEdit = outfitToEdit
        self.wardrobeType = wardrobeType
        self.lockWardrobeSource = lockWardrobeSource
        self.wardrobeMembershipOnSave = wardrobeMembershipOnSave
        self.redressRecipient = nil
        self.editingSuggestionId = nil
        self.seedSuggestionId = nil
        self.editingSuggestionWardrobeId = nil
        self.editingProposedName = nil
        self.editingProposedNotes = nil
        self.editingItemThumbnails = []
        self.editingItemTransforms = []
        _selectedWardrobe = State(initialValue: initialWardrobe)
        self.preselectedItemURI = preselectedItemURI
        self.preselectedRedressItem = nil
        self.preselectedRedressWardrobeType = "closet"
        self.preselectedRedressWardrobeId = nil
        self.sessionID = sessionID
        self.navigationPath = navigationPath
    }

    init(
        redressRecipient: PublicUserProfile,
        preselectedItem: VisibleWardrobeItem? = nil,
        preselectedWardrobeType: String = "closet",
        preselectedWardrobeId: UUID? = nil,
        editingSuggestionId: UUID? = nil,
        seedSuggestionId: UUID? = nil,
        editingSuggestionWardrobeId: UUID? = nil,
        editingProposedName: String? = nil,
        editingProposedNotes: String? = nil,
        editingItemThumbnails: [VisibleOutfitItemThumb] = [],
        editingItemTransforms: [SavedOutfitItem] = [],
        preselectedEventBinding: RedressEventBinding? = nil,
        sessionID: UUID = UUID(),
        onRedressSent: (() -> Void)? = nil,
        navigationPath: Binding<NavigationPath>? = nil
    ) {
        self.outfitToEdit = nil
        self.wardrobeType = "closet"
        self.lockWardrobeSource = true
        self.wardrobeMembershipOnSave = nil
        self.redressRecipient = redressRecipient
        self.editingSuggestionId = editingSuggestionId
        self.seedSuggestionId = seedSuggestionId
        self.editingSuggestionWardrobeId = editingSuggestionWardrobeId
        self.editingProposedName = editingProposedName
        self.editingProposedNotes = editingProposedNotes
        self.editingItemThumbnails = editingItemThumbnails
        self.editingItemTransforms = editingItemTransforms
        self.onRedressSent = onRedressSent
        _selectedWardrobe = State(initialValue: nil)
        self.preselectedItemURI = nil
        self.preselectedRedressItem = preselectedItem
        self.preselectedRedressWardrobeType = preselectedWardrobeType.lowercased() == "wishlist" ? "wishlist" : "closet"
        self.preselectedRedressWardrobeId = preselectedWardrobeId ?? editingSuggestionWardrobeId
        self.sessionID = sessionID
        self.navigationPath = navigationPath
        _itemsSheetItemTypeSegment = State(
            initialValue: self.preselectedRedressWardrobeType == "wishlist" ? .wishlist : .closet
        )
        _isAttributesSectionExpanded = State(initialValue: false)
        _isEventsSectionExpanded = State(initialValue: false)
        _isItemsSectionExpanded = State(initialValue: false)
        if let preselectedEventBinding, preselectedEventBinding.isAttached {
            _redressEventBinding = State(initialValue: preselectedEventBinding)
            _showsRedressEventsSection = State(initialValue: true)
        }
    }

    private var squareSize: CGFloat {
        UIScreen.main.bounds.width
    }

    private func openItemsSheet() {
        if isRedressMode {
            itemsSheetSessionID = UUID()
            itemsSheetItemTypeSegment = preselectedRedressWardrobeType == "wishlist" ? .wishlist : .closet
            itemsSheetDetent = .medium
            isItemsSheetPresented = true
        } else {
            canvasEditor.openItemsSheet(wardrobeType: wardrobeType)
        }
    }

    private var itemsSheetPresentedBinding: Binding<Bool> {
        Binding(
            get: { isRedressMode ? isItemsSheetPresented : canvasEditor.isItemsSheetPresented },
            set: { newValue in
                if isRedressMode {
                    isItemsSheetPresented = newValue
                } else {
                    canvasEditor.isItemsSheetPresented = newValue
                }
            }
        )
    }

    private var itemsSheetDetentBinding: Binding<PresentationDetent> {
        Binding(
            get: { isRedressMode ? itemsSheetDetent : canvasEditor.itemsSheetDetent },
            set: { newValue in
                if isRedressMode {
                    itemsSheetDetent = newValue
                } else {
                    canvasEditor.itemsSheetDetent = newValue
                }
            }
        )
    }

    private var outfitCanvasItemSelection: some View {
        Group {
            if isRedressMode, let recipient = redressRecipient {
                RedressItemSelectionView(
                    recipientUserId: recipient.userId,
                    initialWardrobeId: preselectedRedressWardrobeId,
                    itemTypeSegment: $itemsSheetItemTypeSegment,
                    isOnCanvas: { item in
                        redressCanvasItems.contains(where: { $0.item.id == item.id })
                    },
                    canvasItemCount: redressCanvasItems.count,
                    onAddItem: addRedressItemToCanvas
                )
                .id(itemsSheetSessionID)
            } else {
                OutfitItemSelectionView(
                    wardrobeType: wardrobeType,
                    lockWardrobeSource: lockWardrobeSource,
                    initialWardrobe: selectedWardrobe,
                    itemTypeSegment: $canvasEditor.itemsSheetItemTypeSegment,
                    isOnCanvas: { item in
                        canvasEditor.outfitItems.contains(where: { $0.item.objectID == item.objectID })
                    },
                    canvasItemCount: canvasEditor.outfitItems.count,
                    canvasItems: canvasItemsOrdered,
                    onAddItem: { item in
                        canvasEditor.addItem(item) {
                            if !isItemsSectionExpanded {
                                withAnimation { isItemsSectionExpanded = true }
                            }
                        }
                    },
                    onRemoveFromCanvas: { item in
                        canvasEditor.removeItemFromCanvas(item)
                    },
                    onSelectCanvasItem: { item in
                        selectItemOnCanvas(item)
                    },
                    initialSheetTab: canvasItemsOrdered.isEmpty ? .wardrobe : .added
                )
                .id(canvasEditor.itemsSheetSessionID)
            }
        }
    }

    var body: some View {
        sheetsContent
            .onAppear {
                print("👗 [OutfitAddView] onAppear. sessionID=\(sessionID.uuidString) outfitToEdit=\(outfitToEdit != nil) wardrobeType=\(wardrobeType) preselectedItemURI=\(preselectedItemURI ?? "nil") redress=\(isRedressMode)")

                guard !isRedressMode else {
                    // Defer Core Data / network work until after the navigation push finishes.
                    Task { @MainActor in
                        let shouldSeedSuggestion = editingSuggestionId != nil
                            || seedSuggestionId != nil
                            || !editingItemThumbnails.isEmpty
                        if shouldSeedSuggestion, !didLoadEditingSuggestion {
                            didLoadEditingSuggestion = true
                            applyEditingSuggestionSeed()
                            await refineEditingSuggestionTransforms()
                        } else if !didApplyPreselectedItem, let item = preselectedRedressItem {
                            ensureAttributeOutfitDraft()
                            isItemsSectionExpanded = true
                            didApplyPreselectedItem = true
                            itemsSheetItemTypeSegment = preselectedRedressWardrobeType == "wishlist" ? .wishlist : .closet
                            addPreselectedRedressItemToCanvas(item)
                        } else {
                            ensureAttributeOutfitDraft()
                            isItemsSectionExpanded = false
                        }
                        await loadRedressEventsAvailabilityIfNeeded()
                    }
                    return
                }

                if selectedWardrobe == nil {
                    if wardrobeType == "wishlist" {
                        let wish = allWardrobes.filter {
                            $0.type == "wishlist" &&
                            $0.isSoftDeleted != true &&
                            (currentUserId == nil || $0.userId == currentUserId)
                        }
                        selectedWardrobe = WardrobeBootstrap.primaryWardrobe(in: wish)
                    } else {
                        selectedWardrobe = WardrobeBootstrap.primaryWardrobe(in: wardrobes)
                    }
                }

                loadOutfitIfEditing()

                if outfitToEdit == nil, !didApplyPreselectedItem, let uriString = preselectedItemURI {
                    didApplyPreselectedItem = true
                    print("👗 [OutfitAddView] Attempting to resolve preselected item. uri=\(uriString)")
                    if let url = URL(string: uriString),
                       let objectID = viewContext.persistentStoreCoordinator?.managedObjectID(forURIRepresentation: url) {
                        do {
                            if let resolvedItem = try viewContext.existingObject(with: objectID) as? Item {
                                print("👗 [OutfitAddView] Resolved preselected item. objectID=\(objectID) itemID=\(resolvedItem.id?.uuidString ?? "nil")")
                                canvasEditor.addItem(resolvedItem) {
                                    if !isItemsSectionExpanded {
                                        withAnimation { isItemsSectionExpanded = true }
                                    }
                                }
                                print("👗 [OutfitAddView] Added preselected item to canvas. outfitItemsCount=\(canvasEditor.outfitItems.count)")
                            } else {
                                print("❌ [OutfitAddView] Resolved object was not an Item. objectID=\(objectID)")
                            }
                        } catch {
                            print("❌ [OutfitAddView] Failed to resolve preselected item via existingObject. error=\(error)")
                        }
                    } else {
                        print("❌ [OutfitAddView] Invalid preselected item URI or could not create objectID. uri=\(uriString)")
                    }
                }

                ensureAttributeOutfitDraft()
                isItemsSectionExpanded = !canvasEditor.outfitItems.isEmpty
                print("👗 [OutfitAddView] Finished onAppear work. outfitItemsCount=\(canvasEditor.outfitItems.count)")
            }
            .onChange(of: canvasEditor.outfitItems.count) { oldCount, newCount in
                guard !isRedressMode else { return }
                if newCount == 0 {
                    isItemsSectionExpanded = true
                } else if oldCount == 0 && newCount > 0 {
                    isItemsSectionExpanded = true
                }
            }
            .onChange(of: redressCanvasItems.count) { oldCount, newCount in
                guard isRedressMode else { return }
                if newCount == 0 {
                    isItemsSectionExpanded = true
                } else if oldCount == 0 && newCount > 0 {
                    isItemsSectionExpanded = true
                }
            }
            .onChange(of: wardrobes) { newWardrobes in
                guard !lockWardrobeSource else { return }
                if let current = selectedWardrobe, !newWardrobes.contains(current) {
                    selectedWardrobe = WardrobeBootstrap.primaryWardrobe(in: newWardrobes)
                }
            }
    }

    // MARK: - Body Sub-expressions
    // Split to keep the type-checker happy (too many chained modifiers in one expression).

    private var sheetsContent: some View {
        alertsContent
            .sheet(isPresented: $showingDraftsSheet) {
                NavigationView {
                    OutfitDraftsView(
                        wardrobeType: wardrobeType,
                        selectedWardrobe: selectedWardrobe,
                        onSelectDraft: { draft in
                            showingDraftsSheet = false
                            selectedDraftToEdit = draft
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                                showingDraftEditor = true
                            }
                        }
                    )
                }
            }
            .sheet(isPresented: $showingDraftEditor, onDismiss: { selectedDraftToEdit = nil }) {
                if let draft = selectedDraftToEdit {
                    NavigationView {
                        OutfitAddView(
                            outfitToEdit: draft,
                            wardrobeType: wardrobeType,
                            initialWardrobe: selectedWardrobe,
                            lockWardrobeSource: lockWardrobeSource,
                            wardrobeMembershipOnSave: wardrobeMembershipOnSave
                        )
                    }
                }
            }
            .sheet(isPresented: itemsSheetPresentedBinding) {
                NavigationStack {
                    outfitCanvasItemSelection
                }
                .presentationDetents([.medium, .large], selection: itemsSheetDetentBinding)
                .presentationDragIndicator(.visible)
                .presentationContentInteraction(.scrolls)
            }
            .sheet(isPresented: $showViewAllOutfitItemsSheet) {
                OutfitCanvasItemsViewAllSheet(
                    items: canvasItemsOrdered,
                    showsWardrobePicker: shouldSplitCanvasItemsByWardrobeType,
                    initialSegment: viewAllOutfitItemsInitialSegment,
                    wardrobeType: wardrobeType,
                    lockWardrobeSource: lockWardrobeSource,
                    initialWardrobe: selectedWardrobe,
                    isOnCanvas: { item in
                        canvasEditor.outfitItems.contains(where: { $0.item.objectID == item.objectID })
                    },
                    onSelect: { item in
                        selectItemOnCanvas(item)
                        showViewAllOutfitItemsSheet = false
                    },
                    onRemove: { item in
                        canvasEditor.removeItemFromCanvas(item)
                    },
                    onAddItem: { item in
                        canvasEditor.addItem(item) {
                            if !isItemsSectionExpanded {
                                withAnimation { isItemsSectionExpanded = true }
                            }
                        }
                    },
                    onRemoveFromCanvas: { item in
                        canvasEditor.removeItemFromCanvas(item)
                    }
                )
                .id(viewAllOutfitItemsInitialSegment)
                .presentationDetents([.medium, .large], selection: $viewAllOutfitItemsSheetDetent)
                .presentationDragIndicator(.visible)
                .presentationContentInteraction(.scrolls)
            }
            .sheet(item: $attributesSheet) { sheet in
                if let outfit = activeOutfitForAttributes {
                    sheet.destination(for: outfit)
                }
            }
    }

    private var alertsContent: some View {
        outfitAddWithAlertsAndSheets
    }

    private var outfitAddMainColumn: some View {
        ScrollViewReader { proxy in
            List {
                Section {
                    outfitCollageArea
                        .frame(width: squareSize, height: squareSize)
                        .frame(maxWidth: .infinity)
                        .id(Self.canvasScrollID)
                }
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
                .listRowBackground(Color(.systemGray6))
                .listSectionSpacing(0)

                Section {
                    draftAndClearButtons
                }
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
                .listRowBackground(Color(.systemBackground))
                .listSectionSpacing(0)

                Section {
                    if isItemsSectionExpanded && !itemsSectionIsEmpty {
                        if isRedressMode {
                            redressFeaturedItemsSectionContent
                                .transition(.opacity.combined(with: .slide))
                        } else {
                            featuredItemsSectionContent
                                .transition(.opacity.combined(with: .slide))
                        }
                    }
                } header: {
                    HStack {
                        Text("ITEMS")
                            .fontWeight(.semibold)
                            .foregroundColor(Color.accentColor)
                        Spacer()
                        Image(systemName: itemsSectionHeaderIconName)
                            .foregroundColor(Color.accentColor)
                            .font(.caption)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture {
                        handleItemsSectionHeaderTap()
                    }
                }
                .listRowInsets(EdgeInsets(.zero))
                .listSectionSpacing(0)
                .padding(.horizontal)

                if let outfit = activeOutfitForAttributes {
                    Section {
                        if isAttributesSectionExpanded {
                            OutfitAttributesSectionView(
                                outfit: outfit,
                                activeSheet: $attributesSheet,
                                redressSuggestionMode: isRedressMode
                            )
                                .transition(.opacity.combined(with: .slide))
                                .listRowInsets(EdgeInsets(top: 5, leading: 20, bottom: 5, trailing: 20))
                        }
                        // Bottom pad stays on ATTRIBUTES when EVENTS is hidden (or non-Redress).
                        if !(isRedressMode && showsRedressEventsSection) {
                            attributesSectionBottomPad
                        }
                    } header: {
                        HStack {
                            Text("ATTRIBUTES")
                                .fontWeight(.semibold)
                                .foregroundColor(Color.accentColor)
                            Spacer()
                            Image(systemName: isAttributesSectionExpanded ? "minus" : "plus")
                                .foregroundColor(Color.accentColor)
                                .font(.caption)
                        }
                        .contentShape(Rectangle())
                        .onTapGesture {
                            withAnimation {
                                isAttributesSectionExpanded.toggle()
                            }
                        }
                    }
                }

                if isRedressMode, showsRedressEventsSection {
                    Section {
                        if isEventsSectionExpanded {
                            Button {
                                isRedressEventsSheetPresented = true
                            } label: {
                                HStack(alignment: .top, spacing: 8) {
                                    Text("Name")
                                        .foregroundColor(.primary)
                                        .lineLimit(1)
                                    Spacer(minLength: 8)
                                    Text(redressEventBinding.selectRowLabel)
                                        .foregroundColor(.gray)
                                        .multilineTextAlignment(.trailing)
                                        .lineLimit(1)
                                        .truncationMode(.tail)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .listRowInsets(EdgeInsets(top: 5, leading: 20, bottom: 5, trailing: 20))
                        }
                        attributesSectionBottomPad
                    } header: {
                        HStack {
                            Text("EVENTS")
                                .fontWeight(.semibold)
                                .foregroundColor(Color.accentColor)
                            Spacer()
                            Image(systemName: isEventsSectionExpanded ? "minus" : "plus")
                                .foregroundColor(Color.accentColor)
                                .font(.caption)
                        }
                        .contentShape(Rectangle())
                        .onTapGesture {
                            withAnimation {
                                isEventsSectionExpanded.toggle()
                            }
                        }
                    }
                    .listSectionSpacing(0)
                }
            }
            .listStyle(.plain)
            .scrollDisabled(canvasScrollLocked)
            .scrollContentBackground(.hidden)
            .background(Color(.systemBackground))
            .onChange(of: selectedItemID) { _, newValue in
                guard isRedressMode else { return }
                handleCanvasSelectionScroll(newValue, proxy: proxy)
            }
            .onChange(of: canvasEditor.selectedItemID) { _, newValue in
                guard !isRedressMode else { return }
                handleCanvasSelectionScroll(newValue, proxy: proxy)
            }
        }
    }

    private func handleCanvasSelectionScroll(
        _ newValue: UUID?,
        proxy: ScrollViewProxy
    ) {
        if newValue != nil {
            // Keep scrolling enabled briefly so scrollTo can run, then lock.
            canvasScrollLocked = false
            withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
                proxy.scrollTo(Self.canvasScrollID, anchor: .top)
            }
            DispatchQueue.main.async {
                let stillSelected = isRedressMode
                    ? selectedItemID != nil
                    : canvasEditor.selectedItemID != nil
                if stillSelected {
                    canvasScrollLocked = true
                }
            }
        } else {
            canvasScrollLocked = false
        }
    }

    /// Matches ItemDetailView history section bottom pad.
    private var attributesSectionBottomPad: some View {
        Color.clear
            .frame(height: 4)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
            .environment(\.defaultMinListRowHeight, 1)
    }

    private var outfitAddWithNavigationChrome: some View {
        outfitAddMainColumn
            .navigationTitle(isRedressMode ? "" : "Add Outfit")
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarBackButtonHidden(true)
            .toolbarBackground(Color(.systemBackground), for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    leadingToolbarBackButton
                }
                if isRedressMode {
                    ToolbarItem(placement: .principal) {
                        redressPrincipalTitle
                    }
                    if canShowSendRedressToolbarButton {
                        ToolbarItem(placement: .topBarTrailing) {
                            sendRedressToolbarButton
                        }
                    }
                } else {
                    ToolbarItem(placement: .topBarTrailing) {
                        outfitSaveToolbarButtons
                    }
                }
            }
            .overlay {
                if isSendingRedress {
                    redressSendingOverlay
                }
            }
    }

    private var redressPrincipalTitle: some View {
        VStack(spacing: 1) {
            Text("Redress")
                .font(.headline)
            Text(redressRecipientUsernameCaption)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private var outfitSaveToolbarButtons: some View {
        HStack(spacing: 16) {
            if outfitToEdit == nil {
                Button {
                    showingDraftsSheet = true
                } label: {
                    Image(systemName: "folder")
                }
            }
            Button("Save") {
                saveOutfit()
            }
            .disabled(canvasEditor.outfitItems.isEmpty)
        }
    }

    private var redressSendingOverlay: some View {
        ZStack {
            Color.black.opacity(0.2).ignoresSafeArea()
            ProgressView("Sending…")
                .padding()
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        }
    }

    private var outfitAddWithAlertsAndSheets: some View {
        withDuplicateOutfitDestination(outfitAddWithDraftAndDiscardAlerts)
            .alert("Duplicate Outfit", isPresented: localDuplicateAlertPresented) {
                Button("View Existing") {
                    if let outfit = localDuplicateOutfit {
                        openExistingDuplicateOutfit(outfit)
                    }
                    localDuplicateOutfit = nil
                }
                Button("OK", role: .cancel) {
                    localDuplicateOutfit = nil
                }
            } message: {
                Text("You already have an outfit with this combination of items.")
            }
    }

    /// Closet/Wishlist pass `navigationPath` and append `.outfitDetail`; other hosts keep nested `item:`.
    @ViewBuilder
    private func withDuplicateOutfitDestination<Content: View>(_ content: Content) -> some View {
        if navigationPath != nil {
            content
        } else {
            content
                .navigationDestination(item: $existingDuplicateOutfitURI) { uriString in
                    duplicateOutfitDestination(uriString: uriString)
                }
        }
    }

    private func openExistingDuplicateOutfit(_ outfit: Outfit) {
        let uri = outfit.objectID.uriRepresentation().absoluteString
        if let navigationPath {
            navigationPath.wrappedValue.append(ItemGridFilterRoute.outfitDetail(uri: uri))
        } else {
            existingDuplicateOutfitURI = uri
        }
    }

    private var outfitAddWithRedressAlerts: some View {
        outfitAddWithNavigationChrome
            .alert("Clear Canvas?", isPresented: $showingClearRedressConfirm) {
                Button("Cancel", role: .cancel) {}
                Button("Clear", role: .destructive) {
                    clearRedressItems()
                }
            } message: {
                Text("Remove all items?")
            }
            .alert("Send?", isPresented: $showingSendRedressConfirm) {
                Button("Cancel", role: .cancel) {}
                Button("Send") {
                    submitRedressSuggestion()
                }
            } message: {
                Text(sendRedressConfirmMessage)
            }
        .alert("Sent", isPresented: $showingRedressSentAlert) {
            Button("OK") {
                onRedressSent?()
                discardAttributeOutfitDraftIfNeeded()
                dismiss()
            }
        } message: {
            Text(
                editingSuggestionId == nil
                    ? "Sent to \(redressRecipient?.username ?? redressRecipient?.displayName ?? "this user")."
                    : "Updated for \(redressRecipient?.username ?? redressRecipient?.displayName ?? "this user")."
            )
        }
            .alert("Couldn't send", isPresented: redressSendErrorPresented) {
                Button("OK", role: .cancel) { redressSendError = nil }
            } message: {
                Text(redressSendError ?? "")
            }
            .sheet(item: $duplicateOutfitConflict) { duplicate in
                if let recipient = redressRecipient {
                    RedressDuplicateOutfitSheet(
                        recipient: recipient,
                        duplicate: duplicate,
                        onDismiss: { duplicateOutfitConflict = nil }
                    )
                    .environmentObject(supabaseService)
                }
            }
            .sheet(isPresented: $isRedressEventsSheetPresented) {
                if let recipient = redressRecipient {
                    RedressEventsPickerSheet(
                        recipientId: recipient.userId,
                        selectedBinding: redressEventBinding.isAttached ? redressEventBinding : nil
                    ) { binding in
                        // Changing event mid-compose must not clear canvas selection.
                        redressEventBinding = binding ?? .none
                    }
                    .environmentObject(supabaseService)
                }
            }
    }

    private var outfitAddWithDraftAndDiscardAlerts: some View {
        outfitAddWithRedressAlerts
            .alert("Outfit Saved", isPresented: $showingSaveAlert) {
                Button("OK") { dismiss() }
            }
            .alert("Draft Saved", isPresented: $showingDraftSaveAlert) {
                Button("OK") { dismiss() }
            }
            .alert("Save draft?", isPresented: $showingSaveDraftConfirmation) {
                Button("Yes") { saveDraft() }
                Button("No", role: .cancel) {
                    discardAttributeOutfitDraftIfNeeded()
                    dismiss()
                }
            } message: {
                Text("Saving this outfit to drafts will allow you to finish editing it later.")
            }
            .alert("Discard Changes?", isPresented: $showingDiscardChangesConfirmation) {
                Button("Discard", role: .destructive) {
                    if isRedressMode {
                        clearRedressItems(recordHistory: false)
                        discardAttributeOutfitDraftIfNeeded()
                        dismiss()
                    } else {
                        discardAttributeOutfitDraftIfNeeded()
                        dismiss()
                    }
                }
                Button("Keep Editing", role: .cancel) { }
            } message: {
                Text("Your changes to this outfit will not be saved.")
            }
            .alert("Add Items to Wardrobe?", isPresented: $showWardrobeMembershipAlert) {
                Button("Add & Save") {
                    addPendingItemsToMembershipWardrobeAndSave()
                }
                Button("Cancel", role: .cancel) {
                    pendingMembershipAddCount = 0
                }
            } message: {
                Text(wardrobeMembershipAlertMessage)
            }
    }

    private var wardrobeMembershipAlertMessage: String {
        let count = pendingMembershipAddCount
        let rawName = wardrobeMembershipOnSave?.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let wardrobeLabel = rawName.isEmpty ? "the current wardrobe" : "“\(rawName)”"
        let itemWord = count == 1 ? "item is" : "items are"
        let pronoun = count == 1 ? "it" : "them"
        return "\(count) \(itemWord) not in \(wardrobeLabel). Add \(pronoun) to save this outfit?"
    }

    @ViewBuilder
    private func duplicateOutfitDestination(uriString: String) -> some View {
        if let url = URL(string: uriString),
           let objectID = viewContext.persistentStoreCoordinator?.managedObjectID(forURIRepresentation: url),
           let outfit = try? viewContext.existingObject(with: objectID) as? Outfit {
            OutfitDetailView(outfit: outfit)
                .onAppear { existingDuplicateOutfitURI = nil }
        } else {
            EmptyView()
                .onAppear { existingDuplicateOutfitURI = nil }
        }
    }

    private var localDuplicateAlertPresented: Binding<Bool> {
        Binding(
            get: { localDuplicateOutfit != nil },
            set: { if !$0 { localDuplicateOutfit = nil } }
        )
    }

    // MARK: - Toolbar Items
    private var leadingToolbarBackButton: some View {
        OutfitEditCancelToolbarButton(title: outfitToEdit != nil ? "Cancel" : "Back") {
            handleLeadingToolbarBack()
        }
    }

    private func handleLeadingToolbarBack() {
        if isRedressMode {
            if !redressCanvasItems.isEmpty {
                showingDiscardChangesConfirmation = true
            } else {
                discardAttributeOutfitDraftIfNeeded()
                dismiss()
            }
        } else if outfitToEdit != nil && canvasEditor.hasUnsavedCanvasEdits {
            showingDiscardChangesConfirmation = true
        } else if !canvasEditor.outfitItems.isEmpty && outfitToEdit == nil {
            showingSaveDraftConfirmation = true
        } else {
            discardAttributeOutfitDraftIfNeeded()
            dismiss()
        }
    }

    // MARK: - Outfit Collage Area

    private var selectedRedressItemIndex: Int? {
        guard isRedressMode, let selectedItemID else { return nil }
        return redressCanvasItems.firstIndex(where: { $0.id == selectedItemID })
    }

    private var canvasTransformGesture: some Gesture {
        SimultaneousGesture(
            MagnificationGesture()
                .onChanged { value in
                    guard let index = selectedRedressItemIndex else { return }
                    if !transformInProgress {
                        canvasPinchBaseScale = redressCanvasItems[index].scale
                        canvasRotateBaseRotation = redressCanvasItems[index].rotation
                        onTransformStart()
                    }
                    applyRedressScale(max(0.3, min(4.0, canvasPinchBaseScale * value)), at: index)
                }
                .onEnded { value in
                    guard let index = selectedRedressItemIndex else { return }
                    applyRedressScale(max(0.3, min(4.0, canvasPinchBaseScale * value)), at: index)
                    onTransformEnd()
                },
            RotationGesture()
                .onChanged { value in
                    guard let index = selectedRedressItemIndex else { return }
                    if !transformInProgress {
                        canvasPinchBaseScale = redressCanvasItems[index].scale
                        canvasRotateBaseRotation = redressCanvasItems[index].rotation
                        onTransformStart()
                    }
                    applyRedressRotation(canvasRotateBaseRotation + value.degrees, at: index)
                }
                .onEnded { value in
                    guard let index = selectedRedressItemIndex else { return }
                    applyRedressRotation(canvasRotateBaseRotation + value.degrees, at: index)
                    onTransformEnd()
                }
        )
    }

    @ViewBuilder
    private var outfitCollageArea: some View {
        if isRedressMode {
            redressCollageArea
        } else {
            OutfitInlineCanvasView(editor: canvasEditor, wardrobeType: wardrobeType)
        }
    }

    private var collageEmptyPlaceholder: some View {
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
            openItemsSheet()
        }
        .accessibilityLabel("Add items")
        .accessibilityAddTraits(.isButton)
    }

    private var collageBackground: some View {
        RoundedRectangle(cornerRadius: 0)
            .fill(Color(.systemBackground))
            .frame(width: squareSize, height: squareSize)
            .onTapGesture {
                handleBlankCanvasTap()
            }
    }

    private func handleBlankCanvasTap() {
        if selectedItemID != nil {
            selectedItemID = nil
            return
        }
        if redressCanvasItems.isEmpty {
            openItemsSheet()
        }
    }

    @ViewBuilder
    private var redressCollageArea: some View {
        // Layout size is locked to the square; sticker content is clipped so
        // selected overhang never expands the List row.
        let canvas = Color.clear
            .frame(width: squareSize, height: squareSize)
            .overlay {
                redressCanvasStack
            }
            .clipped()
            .contentShape(Rectangle())
            .overlay(alignment: .trailing) {
                if selectedItemID != nil {
                    VStack(spacing: 0) {
                        redressCanvasSelectionMenu
                        Spacer(minLength: 0)
                    }
                    .padding(.top, 10)
                    .padding(.trailing, 10)
                }
            }

        if selectedItemID != nil {
            canvas
                .simultaneousGesture(canvasTransformGesture)
        } else {
            canvas
        }
    }

    private var redressCanvasSelectionMenu: some View {
        VStack(spacing: 4) {
            canvasMenuButton(
                systemName: "square.filled.on.square",
                accessibilityLabel: "Bring to front"
            ) {
                guard let item = selectedRedressCanvasItem else { return }
                bringRedressItemToFront(item)
            }
            canvasMenuButton(
                systemName: "square.on.square",
                accessibilityLabel: "Push to back"
            ) {
                guard let item = selectedRedressCanvasItem else { return }
                pushRedressItemToBack(item)
            }
            canvasMenuButton(
                systemName: "plus.magnifyingglass",
                accessibilityLabel: "Scale larger"
            ) {
                guard let item = selectedRedressCanvasItem else { return }
                scaleRedressItem(item, by: 1.15)
            }
            canvasMenuButton(
                systemName: "minus.magnifyingglass",
                accessibilityLabel: "Scale smaller"
            ) {
                guard let item = selectedRedressCanvasItem else { return }
                scaleRedressItem(item, by: 1 / 1.15)
            }
            canvasMenuButton(
                systemName: "trash",
                accessibilityLabel: "Remove from canvas",
                tint: .red
            ) {
                guard let item = selectedRedressCanvasItem else { return }
                removeRedressItem(item)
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

    private var selectedRedressCanvasItem: RedressCanvasItem? {
        guard let selectedItemID else { return nil }
        return redressCanvasItems.first(where: { $0.id == selectedItemID })
    }

    private func canvasMenuButton(
        systemName: String,
        accessibilityLabel: String,
        tint: Color = .primary,
        action: @escaping () -> Void
    ) -> some View {
        Image(systemName: systemName)
            .font(.body.weight(.medium))
            .foregroundStyle(tint)
            .frame(width: 36, height: 36)
            .contentShape(Rectangle())
            .onTapGesture(perform: action)
            .accessibilityLabel(accessibilityLabel)
            .accessibilityAddTraits(.isButton)
    }

    private var redressCanvasStack: some View {
        ZStack {
            collageBackground
            if redressCanvasItems.isEmpty {
                collageEmptyPlaceholder
            }
            ForEach(redressCanvasItems.sorted(by: { $0.zIndex < $1.zIndex })) { canvasItem in
                AdaptiveRedressCanvasItemView(
                    canvasItem: canvasItem,
                    canvasSize: squareSize,
                    isSelected: selectedItemID == canvasItem.id,
                    onPositionChanged: { newPosition in
                        updateRedressItemPosition(canvasItem, newPosition)
                    },
                    onScaleChanged: { newScale in
                        updateRedressItemScale(canvasItem, newScale)
                    },
                    onRotationChanged: { newRotation in
                        updateRedressItemRotation(canvasItem, newRotation)
                    },
                    onTransformStart: { onTransformStart() },
                    onTransformEnd: { onTransformEnd() },
                    onSelected: { selectedItemID = canvasItem.id },
                    onDelete: { removeRedressItem(canvasItem) }
                )
            }
        }
        .frame(width: squareSize, height: squareSize)
        .clipped()
        .contentShape(Rectangle())
    }

    // MARK: - Canvas Controls Bar
    private var draftAndClearButtons: some View {
        VStack(spacing: 0) {
            Divider()
            if isRedressMode {
                redressCanvasControls
                    .padding(.horizontal, 16)
                    .padding(.vertical)
            } else {
                OutfitInlineEditingToolsRow(
                    editor: canvasEditor,
                    viewContext: viewContext,
                    wardrobeType: wardrobeType,
                    userId: currentUserId,
                    isFavorite: $isFavoriteDraft
                )
            }
        }
    }

    private var redressCanvasControls: some View {
        ZStack {
            HStack(spacing: 16) {
                autoGridControl
                Spacer()
                undoRedoButtons
            }
            redressClearControl
        }
        .frame(height: 15)
    }

    private var isAutoGridDisabled: Bool {
        redressCanvasItems.isEmpty
    }

    /// Tap controls (not `Button`) avoid SwiftUI List/toolbar action mix-ups.
    private var autoGridControl: some View {
        Image(systemName: "square.grid.2x2")
            .foregroundStyle(isAutoGridDisabled ? Color.secondary : Color.accentColor)
            .opacity(isAutoGridDisabled ? 0.45 : 1)
            .contentShape(Rectangle())
            .onTapGesture {
                guard !isAutoGridDisabled else { return }
                autoGridRedressLayout()
            }
            .accessibilityLabel("Auto-Grid")
            .accessibilityAddTraits(.isButton)
            .disabled(isAutoGridDisabled)
    }

    private var redressClearControl: some View {
        Text("Clear")
            .foregroundStyle(redressCanvasItems.isEmpty || isSendingRedress ? Color.secondary : Color.red)
            .opacity(redressCanvasItems.isEmpty || isSendingRedress ? 0.45 : 1)
            .contentShape(Rectangle())
            .onTapGesture {
                guard !redressCanvasItems.isEmpty, !isSendingRedress else { return }
                showingClearRedressConfirm = true
            }
            .accessibilityLabel("Clear")
            .accessibilityAddTraits(.isButton)
    }

    private var sendRedressConfirmMessage: String {
        let name = redressRecipient?.username
            .trimmingCharacters(in: .whitespacesAndNewlines)
            ?? ""
        let display = name.isEmpty
            ? (redressRecipient?.displayName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "this user")
            : name
        let eventPart: String = {
            guard redressEventBinding.isAttached else { return "" }
            return " for \(redressEventBinding.displayName)"
        }()
        if editingSuggestionId == nil {
            return "Send to \(display)\(eventPart)?"
        }
        return "Update your pending request for \(display)\(eventPart)?"
    }

    /// Show Send whenever the canvas has items (may still be disabled until composition changes).
    private var canShowSendRedressToolbarButton: Bool {
        !redressCanvasItems.isEmpty
    }

    private var currentRedressItemIds: Set<UUID> {
        Set(redressCanvasItems.map(\.item.id))
    }

    /// New outfit-seeded Redress must change the item set before send (duplicate closet outfits blocked).
    private var hasRedressCompositionChangedFromBaseline: Bool {
        guard let baseline = redressBaselineItemIds else { return true }
        return currentRedressItemIds != baseline
    }

    private var canSendRedress: Bool {
        !redressCanvasItems.isEmpty
            && !isSendingRedress
            && hasRedressCompositionChangedFromBaseline
    }

    private var sendRedressToolbarButton: some View {
        Button("Send") {
            showingSendRedressConfirm = true
        }
        .disabled(!canSendRedress)
        .opacity(canSendRedress ? 1 : 0.5)
        .accessibilityLabel("Send")
        .accessibilityHint(
            hasRedressCompositionChangedFromBaseline
                ? "Sends this redress request"
                : "Change at least one item before sending"
        )
    }

    private var canUndoCanvas: Bool {
        !redressUndoStack.isEmpty
    }

    private var canRedoCanvas: Bool {
        !redressRedoStack.isEmpty
    }

    private var undoRedoButtons: some View {
        HStack(spacing: 16) {
            Image(systemName: "arrow.uturn.backward")
                .foregroundColor(canUndoCanvas ? .primary : .gray)
                .contentShape(Rectangle())
                .onTapGesture {
                    guard canUndoCanvas else { return }
                    undo()
                }
                .accessibilityLabel("Undo")
                .accessibilityAddTraits(.isButton)

            Image(systemName: "arrow.uturn.forward")
                .foregroundColor(canRedoCanvas ? .primary : .gray)
                .contentShape(Rectangle())
                .onTapGesture {
                    guard canRedoCanvas else { return }
                    redo()
                }
                .accessibilityLabel("Redo")
                .accessibilityAddTraits(.isButton)
        }
    }

    private var activeOutfitForAttributes: Outfit? {
        outfitToEdit ?? attributeOutfitDraft
    }

    private var redressSendErrorPresented: Binding<Bool> {
        Binding(
            get: { redressSendError != nil },
            set: { if !$0 { redressSendError = nil } }
        )
    }

    private var canvasItemsOrdered: [Item] {
        canvasEditor.orderedItems
    }

    private func itemIsWishlistMember(_ item: Item) -> Bool {
        (item.wardrobes as? Set<Wardrobe>)?.contains { $0.type?.lowercased() == "wishlist" } ?? false
    }

    private var canvasWishlistItems: [Item] {
        canvasItemsOrdered.filter { itemIsWishlistMember($0) }
    }

    private var canvasClosetItems: [Item] {
        canvasItemsOrdered.filter { !itemIsWishlistMember($0) }
    }

    private var shouldSplitCanvasItemsByWardrobeType: Bool {
        !canvasWishlistItems.isEmpty && !canvasClosetItems.isEmpty
    }

    private var itemsSectionIsEmpty: Bool {
        if isRedressMode {
            return redressCanvasItemsOrdered.isEmpty
        }
        return canvasItemsOrdered.isEmpty
    }

    private var itemsSectionHeaderIconName: String {
        if itemsSectionIsEmpty { return "plus" }
        return isItemsSectionExpanded ? "minus" : "plus"
    }

    private func handleItemsSectionHeaderTap() {
        if itemsSectionIsEmpty {
            openItemsSheet()
            return
        }
        withAnimation {
            isItemsSectionExpanded.toggle()
        }
    }

    private func presentViewAllOutfitItemsSheet(segment: PairItemSelectionView.PairSourceSegment = .closet) {
        viewAllOutfitItemsInitialSegment = segment
        viewAllOutfitItemsSheetDetent = .medium
        showViewAllOutfitItemsSheet = true
    }

    private func selectItemOnCanvas(_ item: Item) {
        if let outfitItem = canvasEditor.outfitItems.first(where: { $0.item.objectID == item.objectID }) {
            canvasEditor.selectItem(outfitItem)
        }
    }

    @ViewBuilder
    private var redressFeaturedItemsSectionContent: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !redressCanvasItemsOrdered.isEmpty {
                RedressFeaturedItemsSubsectionRow(
                    pairedItems: redressCanvasItemsOrdered,
                    wardrobeSections: redressNamedWardrobeSections,
                    showsWardrobeLabels: shouldSplitRedressCanvasByWardrobe,
                    onSelectItem: { selectRedressItemOnCanvas($0) },
                    onViewAll: { openItemsSheet() }
                )
            }
        }
        .listRowInsets(EdgeInsets(.zero))
    }

    private var redressCanvasItemsOrdered: [VisibleWardrobeItem] {
        // Insertion order — independent of canvas z-order (bring front / send back).
        redressCanvasItems.map(\.item)
    }

    /// Split ITEMS when canvas items come from more than one wardrobe.
    private var shouldSplitRedressCanvasByWardrobe: Bool {
        redressNamedWardrobeSections.count >= 2
    }

    /// Named wardrobe groups; source wardrobe first, then any other wardrobes underneath.
    private var redressNamedWardrobeSections: [RedressWardrobeItemsSection] {
        let sourceId = preselectedRedressWardrobeId

        struct Acc {
            var name: String
            var type: String
            var items: [VisibleWardrobeItem]
        }
        var grouped: [UUID: Acc] = [:]
        var orderKeys: [UUID] = []

        for canvasItem in redressCanvasItems {
            let key = canvasItem.sourceWardrobeId
                ?? (canvasItem.sourceWardrobeType == "wishlist"
                    ? UUID(uuidString: "00000000-0000-0000-0000-00000000FFFF")!
                    : UUID(uuidString: "00000000-0000-0000-0000-00000000FFFE")!)
            if grouped[key] == nil {
                grouped[key] = Acc(
                    name: canvasItem.displayWardrobeName,
                    type: canvasItem.sourceWardrobeType,
                    items: []
                )
                orderKeys.append(key)
            }
            grouped[key]?.items.append(canvasItem.item)
        }

        let sections = orderKeys.compactMap { key -> RedressWardrobeItemsSection? in
            guard let acc = grouped[key], !acc.items.isEmpty else { return nil }
            return RedressWardrobeItemsSection(
                id: key,
                name: acc.name,
                wardrobeType: acc.type,
                items: acc.items
            )
        }

        guard sections.count >= 2 else { return sections }

        return sections.sorted { a, b in
            // Source wardrobe first when present.
            if let sourceId {
                if a.id == sourceId && b.id != sourceId { return true }
                if b.id == sourceId && a.id != sourceId { return false }
            }
            // Prefer matching source type next, then name.
            let sourceType = preselectedRedressWardrobeType
            let ra = a.wardrobeType == sourceType ? 0 : 1
            let rb = b.wardrobeType == sourceType ? 0 : 1
            if ra != rb { return ra < rb }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }

    private func selectRedressItemOnCanvas(_ item: VisibleWardrobeItem) {
        if let canvasItem = redressCanvasItems.first(where: { $0.item.id == item.id }) {
            selectedItemID = canvasItem.id
        }
    }

    @ViewBuilder
    private var featuredItemsSectionContent: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !canvasItemsOrdered.isEmpty {
                FeaturedItemsSubsectionRow(
                    pairedItems: canvasItemsOrdered,
                    wishlistItems: canvasWishlistItems,
                    closetItems: canvasClosetItems,
                    showsWardrobeLabels: shouldSplitCanvasItemsByWardrobeType,
                    onSelectPairedItem: { selectItemOnCanvas($0) },
                    onViewAll: { presentViewAllOutfitItemsSheet(segment: .closet) }
                )
            }
        }
        .listRowInsets(EdgeInsets(.zero))
    }

    private func ensureAttributeOutfitDraft() {
        guard outfitToEdit == nil, attributeOutfitDraft == nil else { return }
        let outfit = Outfit(context: viewContext)
        outfit.id = UUID()
        outfit.userId = authSession.userId?.uuidString
        outfit.isDraft = true
        let now = Date()
        outfit.timestamp = now
        attributeOutfitDraft = outfit
    }

    private func discardAttributeOutfitDraftIfNeeded() {
        guard outfitToEdit == nil, let draft = attributeOutfitDraft else { return }
        viewContext.delete(draft)
        attributeOutfitDraft = nil
        try? viewContext.save()
    }

    // MARK: - Load Outfit for Editing
    private func loadOutfitIfEditing() {
        print("🔍 loadOutfitIfEditing called")
        if let outfit = outfitToEdit {
            print("🔍 outfitToEdit id=\(outfit.id?.uuidString ?? "nil"), items count=\((outfit.items?.count ?? 0))")
            canvasEditor.beginEditing(outfit: outfit, wardrobeType: wardrobeType)
            isFavoriteDraft = outfit.isFavorite
            print("🔍 Loaded \(canvasEditor.outfitItems.count) outfitItems onto canvas")
        } else {
            print("🔍 No outfit to edit — begin creating")
            canvasEditor.beginCreating(wardrobeType: wardrobeType)
            isFavoriteDraft = false
        }
    }

    // MARK: - Redress Undo/Redo
    private func saveState() {
        saveRedressState()
    }

    private func saveRedressState() {
        let snapshots = redressCanvasItems.map { canvasItem -> RedressCanvasStateSnapshot in
            RedressCanvasStateSnapshot(
                canvasItemID: canvasItem.id,
                itemID: canvasItem.item.id,
                sourceWardrobeType: canvasItem.sourceWardrobeType,
                sourceWardrobeId: canvasItem.sourceWardrobeId,
                sourceWardrobeName: canvasItem.sourceWardrobeName,
                name: canvasItem.item.name,
                thumbnailUrl: canvasItem.item.thumbnailUrl,
                imageUrl: canvasItem.item.imageUrl,
                positionX: canvasItem.position.x,
                positionY: canvasItem.position.y,
                displayWidth: canvasItem.displaySize.width,
                displayHeight: canvasItem.displaySize.height,
                scale: canvasItem.scale,
                rotation: canvasItem.rotation,
                zIndex: canvasItem.zIndex
            )
        }
        redressUndoStack.append(RedressCanvasState(snapshots: snapshots))
        redressRedoStack.removeAll()
    }

    private func currentRedressSnapshots() -> [RedressCanvasStateSnapshot] {
        redressCanvasItems.map { canvasItem in
            RedressCanvasStateSnapshot(
                canvasItemID: canvasItem.id,
                itemID: canvasItem.item.id,
                sourceWardrobeType: canvasItem.sourceWardrobeType,
                sourceWardrobeId: canvasItem.sourceWardrobeId,
                sourceWardrobeName: canvasItem.sourceWardrobeName,
                name: canvasItem.item.name,
                thumbnailUrl: canvasItem.item.thumbnailUrl,
                imageUrl: canvasItem.item.imageUrl,
                positionX: canvasItem.position.x,
                positionY: canvasItem.position.y,
                displayWidth: canvasItem.displaySize.width,
                displayHeight: canvasItem.displaySize.height,
                scale: canvasItem.scale,
                rotation: canvasItem.rotation,
                zIndex: canvasItem.zIndex
            )
        }
    }

    private func undo() {
        undoRedress()
    }

    private func undoRedress() {
        guard !redressUndoStack.isEmpty else { return }
        redressRedoStack.append(RedressCanvasState(snapshots: currentRedressSnapshots()))
        let previousState = redressUndoStack.removeLast()
        restoreRedressState(previousState)
    }

    private func redo() {
        redoRedress()
    }

    private func redoRedress() {
        guard !redressRedoStack.isEmpty else { return }
        redressUndoStack.append(RedressCanvasState(snapshots: currentRedressSnapshots()))
        let nextState = redressRedoStack.removeLast()
        restoreRedressState(nextState)
    }

    private func restoreRedressState(_ state: RedressCanvasState) {
        let previousSelection = selectedItemID
        let existingByCanvasID = Dictionary(
            uniqueKeysWithValues: redressCanvasItems.map { ($0.id, $0) }
        )
        let existingByItemID = Dictionary(
            uniqueKeysWithValues: redressCanvasItems.map { ($0.item.id, $0) }
        )

        withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
            redressCanvasItems = state.snapshots.map { snapshot in
                let reused = existingByCanvasID[snapshot.canvasItemID]
                    ?? existingByItemID[snapshot.itemID]
                return RedressCanvasItem(
                    id: snapshot.canvasItemID,
                    item: reused?.item ?? VisibleWardrobeItem(
                        id: snapshot.itemID,
                        name: snapshot.name,
                        thumbnailUrl: snapshot.thumbnailUrl,
                        imageUrl: snapshot.imageUrl
                    ),
                    sourceWardrobeType: snapshot.sourceWardrobeType,
                    sourceWardrobeId: snapshot.sourceWardrobeId ?? reused?.sourceWardrobeId,
                    sourceWardrobeName: snapshot.sourceWardrobeName ?? reused?.sourceWardrobeName,
                    position: CGPoint(x: snapshot.positionX, y: snapshot.positionY),
                    displaySize: reused.map(\.displaySize)
                        ?? CGSize(width: snapshot.displayWidth, height: snapshot.displayHeight),
                    scale: snapshot.scale,
                    rotation: snapshot.rotation,
                    zIndex: snapshot.zIndex
                )
            }

            if let previousSelection,
               redressCanvasItems.contains(where: { $0.id == previousSelection }) {
                selectedItemID = previousSelection
            } else {
                selectedItemID = nil
            }
            if redressCanvasItems.isEmpty {
                isItemsSectionExpanded = false
            }
        }
    }

    // MARK: - Helper Functions

    // MARK: - Redress canvas

    /// Places seeded pending-detail thumbs on the canvas immediately (no network).
    @MainActor
    private func applyEditingSuggestionSeed() {
        ensureAttributeOutfitDraft()
        if let name = editingProposedName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            attributeOutfitDraft?.name = name
        }
        if let notes = editingProposedNotes?.trimmingCharacters(in: .whitespacesAndNewlines), !notes.isEmpty {
            attributeOutfitDraft?.notes = notes
        }

        guard redressCanvasItems.isEmpty else {
            isItemsSectionExpanded = true
            return
        }

        let center = CGPoint(x: squareSize / 2, y: squareSize / 2)
        let thumbs = editingItemThumbnails
        if thumbs.isEmpty {
            isItemsSectionExpanded = false
            return
        }

        var transformsByItemId: [UUID: SavedOutfitItem] = [:]
        for saved in editingItemTransforms {
            guard let id = UUID(uuidString: saved.itemID) else { continue }
            transformsByItemId[id] = saved
        }
        let seedType = preselectedRedressWardrobeType
        let seedWardrobeId = preselectedRedressWardrobeId ?? editingSuggestionWardrobeId
        redressCanvasItems = thumbs.enumerated().map { index, thumb in
            let saved = transformsByItemId[thumb.id]
            let type: String = {
                if let raw = saved?.sourceWardrobeType?.lowercased() {
                    return raw == "wishlist" ? "wishlist" : "closet"
                }
                return seedType
            }()
            return RedressCanvasItem(
                item: VisibleWardrobeItem(
                    id: thumb.id,
                    name: thumb.name,
                    thumbnailUrl: thumb.thumbnailUrl,
                    imageUrl: thumb.thumbnailUrl
                ),
                sourceWardrobeType: type,
                sourceWardrobeId: saved?.sourceWardrobeId.flatMap(UUID.init(uuidString:)) ?? seedWardrobeId,
                sourceWardrobeName: saved?.sourceWardrobeName,
                position: saved.map { CGPoint(x: $0.positionX, y: $0.positionY) } ?? center,
                displaySize: RedressCanvasItem.defaultDisplaySize(canvasSize: squareSize),
                scale: saved?.scale ?? 1,
                rotation: saved?.rotation ?? 0,
                zIndex: saved?.zIndex ?? index
            )
        }
        // New compose from an existing outfit — require item-set change before Send.
        if editingSuggestionId == nil, seedSuggestionId == nil {
            redressBaselineItemIds = Set(thumbs.map(\.id))
        } else {
            redressBaselineItemIds = nil
        }
        isItemsSectionExpanded = true
    }

    /// Applies saved canvas transforms after seed is visible.
    private func refineEditingSuggestionTransforms() async {
        guard let suggestionId = editingSuggestionId ?? seedSuggestionId else { return }

        do {
            let record = try await supabaseService.fetchOutfitSuggestionForMaterialization(
                suggestionId: suggestionId
            )
            var transformsByItemId: [UUID: SavedOutfitItem] = [:]
            for saved in record.transformationSavedItems() {
                guard let id = UUID(uuidString: saved.itemID) else { continue }
                transformsByItemId[id] = saved
            }
            guard !transformsByItemId.isEmpty else { return }

            await MainActor.run {
                let center = CGPoint(x: squareSize / 2, y: squareSize / 2)
                // Apply transforms + wardrobe metadata onto seeded canvas items.
                for index in redressCanvasItems.indices {
                    let itemId = redressCanvasItems[index].item.id
                    guard let saved = transformsByItemId[itemId] else { continue }
                    let existing = redressCanvasItems[index]
                    let type: String = {
                        if let raw = saved.sourceWardrobeType?.lowercased() {
                            return raw == "wishlist" ? "wishlist" : "closet"
                        }
                        return existing.sourceWardrobeType
                    }()
                    redressCanvasItems[index] = RedressCanvasItem(
                        id: existing.id,
                        item: existing.item,
                        sourceWardrobeType: type,
                        sourceWardrobeId: saved.sourceWardrobeId.flatMap(UUID.init(uuidString:)) ?? existing.sourceWardrobeId,
                        sourceWardrobeName: saved.sourceWardrobeName ?? existing.sourceWardrobeName,
                        position: CGPoint(x: saved.positionX, y: saved.positionY),
                        displaySize: existing.displaySize,
                        scale: saved.scale,
                        rotation: saved.rotation,
                        zIndex: saved.zIndex
                    )
                }

                // If seed was empty, build from transforms + record item ids.
                // Skip for item-deleted recovery (`seedSuggestionId` only) — remaining thumbs
                // already define the canvas; deleted items must not be re-added.
                if redressCanvasItems.isEmpty,
                   editingSuggestionId != nil || seedSuggestionId == nil {
                    let fromTransforms = record.transformationSavedItems().compactMap { UUID(uuidString: $0.itemID) }
                    let orderedIds = fromTransforms.isEmpty ? record.itemIds : fromTransforms
                    redressCanvasItems = orderedIds.enumerated().map { index, itemId in
                        let saved = transformsByItemId[itemId]
                        let savedType = saved?.sourceWardrobeType?.lowercased() == "wishlist" ? "wishlist" : "closet"
                        return RedressCanvasItem(
                            item: VisibleWardrobeItem(
                                id: itemId,
                                name: nil,
                                thumbnailUrl: nil,
                                imageUrl: nil
                            ),
                            sourceWardrobeType: saved?.sourceWardrobeType != nil ? savedType : (preselectedRedressWardrobeType),
                            sourceWardrobeId: saved?.sourceWardrobeId.flatMap(UUID.init(uuidString:))
                                ?? preselectedRedressWardrobeId
                                ?? editingSuggestionWardrobeId,
                            sourceWardrobeName: saved?.sourceWardrobeName,
                            position: CGPoint(
                                x: saved?.positionX ?? center.x,
                                y: saved?.positionY ?? center.y
                            ),
                            displaySize: RedressCanvasItem.defaultDisplaySize(canvasSize: squareSize),
                            scale: saved?.scale ?? 1,
                            rotation: saved?.rotation ?? 0,
                            zIndex: saved?.zIndex ?? index
                        )
                    }
                    isItemsSectionExpanded = true
                }
            }
        } catch {
            print("❌ [OutfitAddView] Failed to refine edit transforms: \(error.localizedDescription)")
        }
    }

    private func addPreselectedRedressItemToCanvas(_ item: VisibleWardrobeItem) {
        guard isRedressMode else { return }
        guard !redressCanvasItems.contains(where: { $0.item.id == item.id }) else { return }
        saveState()

        let center = CGPoint(x: squareSize / 2, y: squareSize / 2)
        let canvasItem = RedressCanvasItem(
            item: item,
            sourceWardrobeType: preselectedRedressWardrobeType,
            sourceWardrobeId: preselectedRedressWardrobeId,
            sourceWardrobeName: nil,
            position: center,
            displaySize: RedressCanvasItem.defaultDisplaySize(canvasSize: squareSize),
            scale: 1.0,
            rotation: 0.0,
            zIndex: redressCanvasItems.count
        )
        redressCanvasItems.append(canvasItem)
        selectedItemID = canvasItem.id
        if !isItemsSectionExpanded {
            withAnimation {
                isItemsSectionExpanded = true
            }
        }
    }

    private func addRedressItemToCanvas(_ item: VisibleWardrobeItem, wardrobe: VisibleWardrobe) {
        guard isRedressMode else { return }
        guard !redressCanvasItems.contains(where: { $0.item.id == item.id }) else { return }
        saveState()

        let center = CGPoint(x: squareSize / 2, y: squareSize / 2)
        let sourceType = wardrobe.wardrobeType == "wishlist" ? "wishlist" : "closet"
        let canvasItem = RedressCanvasItem(
            item: item,
            sourceWardrobeType: sourceType,
            sourceWardrobeId: wardrobe.id,
            sourceWardrobeName: wardrobe.name,
            position: center,
            displaySize: RedressCanvasItem.defaultDisplaySize(canvasSize: squareSize),
            scale: 1.0,
            rotation: 0.0,
            zIndex: redressCanvasItems.count
        )
        redressCanvasItems.append(canvasItem)
        selectedItemID = canvasItem.id
        if !isItemsSectionExpanded {
            withAnimation {
                isItemsSectionExpanded = true
            }
        }
    }

    private func applyRedressScale(_ scale: CGFloat, at index: Int) {
        updateRedressCanvasWithoutAnimation {
            var item = redressCanvasItems[index]
            item.scale = scale
            redressCanvasItems[index] = item
        }
    }

    private func applyRedressRotation(_ rotation: Double, at index: Int) {
        updateRedressCanvasWithoutAnimation {
            var item = redressCanvasItems[index]
            item.rotation = rotation
            redressCanvasItems[index] = item
        }
    }

    private func updateRedressItemPosition(_ canvasItem: RedressCanvasItem, _ newPosition: CGPoint) {
        updateRedressCanvasWithoutAnimation {
            if let index = redressCanvasItems.firstIndex(where: { $0.id == canvasItem.id }) {
                redressCanvasItems[index].position = newPosition
            }
        }
    }

    private func updateRedressItemScale(_ canvasItem: RedressCanvasItem, _ newScale: CGFloat) {
        updateRedressCanvasWithoutAnimation {
            if let index = redressCanvasItems.firstIndex(where: { $0.id == canvasItem.id }) {
                redressCanvasItems[index].scale = newScale
            }
        }
    }

    private func updateRedressItemRotation(_ canvasItem: RedressCanvasItem, _ newRotation: Double) {
        updateRedressCanvasWithoutAnimation {
            if let index = redressCanvasItems.firstIndex(where: { $0.id == canvasItem.id }) {
                redressCanvasItems[index].rotation = newRotation
            }
        }
    }

    /// Gesture-driven canvas edits should snap immediately; spring is reserved for undo/redo.
    private func updateRedressCanvasWithoutAnimation(_ updates: () -> Void) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction, updates)
    }

    private func bringRedressItemToFront(_ canvasItem: RedressCanvasItem) {
        saveState()
        let maxZIndex = redressCanvasItems.map(\.zIndex).max() ?? 0
        if let index = redressCanvasItems.firstIndex(where: { $0.id == canvasItem.id }) {
            redressCanvasItems[index].zIndex = maxZIndex + 1
        }
        selectedItemID = canvasItem.id
    }

    private func pushRedressItemToBack(_ canvasItem: RedressCanvasItem) {
        saveState()
        let minZIndex = redressCanvasItems.map(\.zIndex).min() ?? 0
        if let index = redressCanvasItems.firstIndex(where: { $0.id == canvasItem.id }) {
            redressCanvasItems[index].zIndex = minZIndex - 1
        }
        selectedItemID = canvasItem.id
    }

    private func scaleRedressItem(_ canvasItem: RedressCanvasItem, by factor: CGFloat) {
        guard let index = redressCanvasItems.firstIndex(where: { $0.id == canvasItem.id }) else { return }
        let next = max(0.3, min(4.0, redressCanvasItems[index].scale * factor))
        guard abs(next - redressCanvasItems[index].scale) > 0.0001 else { return }
        saveState()
        updateRedressCanvasWithoutAnimation {
            redressCanvasItems[index].scale = next
        }
        selectedItemID = canvasItem.id
    }

    private func removeRedressItem(_ canvasItem: RedressCanvasItem) {
        saveState()
        redressCanvasItems.removeAll { $0.id == canvasItem.id }
        if selectedItemID == canvasItem.id {
            selectedItemID = nil
        }
    }

    private func loadRedressEventsAvailabilityIfNeeded() async {
        guard isRedressMode, let recipient = redressRecipient, !didLoadRedressEventsAvailability else { return }
        didLoadRedressEventsAvailability = true
        do {
            let targets = try await supabaseService.fetchRedressTargetEvents(recipientId: recipient.userId)
            // Sheet is useful when there is at least one real event or the synthetic OOTD row.
            let hasTargets = !targets.isEmpty
            await MainActor.run {
                showsRedressEventsSection = hasTargets || redressEventBinding.isAttached
            }
        } catch {
            await MainActor.run {
                // Keep section if already pre-bound from upcoming row.
                showsRedressEventsSection = redressEventBinding.isAttached
            }
        }
    }

    private func clearRedressItems(recordHistory: Bool = true) {
        if recordHistory {
            saveState()
        }
        selectedItemID = nil
        withAnimation(.spring()) {
            redressCanvasItems.removeAll()
        }
    }

    private func autoGridRedressLayout() {
        guard !redressCanvasItems.isEmpty else { return }
        saveState()
        selectedItemID = nil

        let count = redressCanvasItems.count
        let columns: Int
        let rows: Int
        switch count {
        case 1: columns = 1; rows = 1
        case 2: columns = 2; rows = 1
        case 3, 4: columns = 2; rows = 2
        case 5, 6: columns = 3; rows = 2
        default: columns = 3; rows = Int(ceil(Double(count) / 3.0))
        }

        let cellWidth = squareSize / CGFloat(columns)
        let cellHeight = squareSize / CGFloat(rows)
        let sortedIndices = redressCanvasItems.indices.sorted {
            redressCanvasItems[$0].zIndex < redressCanvasItems[$1].zIndex
        }

        for (gridIndex, itemIndex) in sortedIndices.enumerated() {
            let col = gridIndex % columns
            let row = gridIndex / columns
            let center = CGPoint(
                x: cellWidth * (CGFloat(col) + 0.5),
                y: cellHeight * (CGFloat(row) + 0.5)
            )
            let fitScale = min(
                cellWidth * 0.85 / redressCanvasItems[itemIndex].displaySize.width,
                cellHeight * 0.85 / redressCanvasItems[itemIndex].displaySize.height
            )
            redressCanvasItems[itemIndex].position = center
            redressCanvasItems[itemIndex].scale = fitScale
            redressCanvasItems[itemIndex].rotation = 0
            redressCanvasItems[itemIndex].zIndex = gridIndex
        }
    }

    private func onTransformStart() {
        if !transformInProgress {
            transformInProgress = true
            saveState()
        }
    }

    private func onTransformEnd() {
        transformInProgress = false
    }

    private func saveOutfit() {
        ensureAttributeOutfitDraft()
        guard let outfit = outfitToEdit ?? attributeOutfitDraft else { return }
        outfit.isFavorite = isFavoriteDraft

        let outcome = canvasEditor.attemptSave(
            outfit: outfit,
            userId: authSession.userId?.uuidString,
            wardrobeMembershipOnSave: wardrobeMembershipOnSave,
            viewContext: viewContext
        )
        switch outcome {
        case .saved:
            attributeOutfitDraft = nil
            showingSaveAlert = true
        case .failedCapture:
            print("Failed to capture collage image")
        case .duplicate(let duplicate):
            localDuplicateOutfit = duplicate
        case .needsMembershipConfirmation(let count):
            pendingMembershipAddCount = count
            showWardrobeMembershipAlert = true
        }
    }

    private func addPendingItemsToMembershipWardrobeAndSave() {
        ensureAttributeOutfitDraft()
        guard let outfit = outfitToEdit ?? attributeOutfitDraft else { return }
        outfit.isFavorite = isFavoriteDraft
        canvasEditor.addPendingItemsToMembershipWardrobeAndSave(
            outfit: outfit,
            wardrobeMembershipOnSave: wardrobeMembershipOnSave,
            viewContext: viewContext
        )
        pendingMembershipAddCount = 0
        attributeOutfitDraft = nil
        showingSaveAlert = true
    }

    private func saveDraft() {
        ensureAttributeOutfitDraft()
        let draft = attributeOutfitDraft ?? Outfit(context: viewContext)
        guard canvasEditor.captureCollageAsImage() != nil else {
            print("Failed to capture collage image")
            return
        }
        draft.isFavorite = isFavoriteDraft
        canvasEditor.saveDraft(draft: draft, viewContext: viewContext) { outfit in
            outfit.isFavorite = isFavoriteDraft
            if outfit.id == nil {
                outfit.id = UUID()
            }
            if outfit.userId == nil {
                outfit.userId = authSession.userId?.uuidString
            }
            if outfit.timestamp == nil {
                outfit.timestamp = Date()
            }
        }
        attributeOutfitDraft = nil
        showingDraftSaveAlert = true
    }

    private func submitRedressSuggestion() {
        guard AppEnvironment.capabilities.enablesCloudSync,
              AppEnvironment.capabilities.enablesFriendsAndSharing else { return }
        guard let recipient = redressRecipient,
              let suggesterId = authSession.userId else { return }
        guard !redressCanvasItems.isEmpty else { return }

        selectedItemID = nil
        isSendingRedress = true

        Task {
            defer { Task { @MainActor in isSendingRedress = false } }
            do {
                let itemIds = redressCanvasItems.map(\.item.id)
                let eventBinding = await MainActor.run { redressEventBinding }

                if let duplicate = try await supabaseService.findRecipientDuplicateOutfit(
                    recipientId: recipient.userId,
                    itemIds: itemIds
                ) {
                    await MainActor.run {
                        duplicateOutfitConflict = duplicate
                    }
                    return
                }

                guard let collageImage = await captureRedressCollageAsImage(),
                      let imageData = collageImage.processForStorage() else {
                    throw NSError(domain: "OutfitAddView", code: -1,
                                  userInfo: [NSLocalizedDescriptionKey: "Failed to capture outfit collage"])
                }

                await MainActor.run { ensureAttributeOutfitDraft() }
                let draft = await MainActor.run { attributeOutfitDraft }
                let proposedName = draft?.name?.trimmingCharacters(in: .whitespacesAndNewlines)
                let proposedNotes = draft?.notes?.trimmingCharacters(in: .whitespacesAndNewlines)

                let savedItems = redressCanvasItems.map { canvasItem in
                    SavedOutfitItem(
                        itemID: canvasItem.item.id.uuidString,
                        positionX: canvasItem.position.x,
                        positionY: canvasItem.position.y,
                        scale: canvasItem.scale,
                        rotation: canvasItem.rotation,
                        zIndex: canvasItem.zIndex,
                        sourceWardrobeId: canvasItem.sourceWardrobeId?.uuidString,
                        sourceWardrobeName: canvasItem.sourceWardrobeName,
                        sourceWardrobeType: canvasItem.sourceWardrobeType
                    )
                }
                let transformationJSON = String(data: try JSONEncoder().encode(savedItems), encoding: .utf8) ?? "[]"
                let suggestionId = editingSuggestionId ?? UUID()
                let isEditingExisting = editingSuggestionId != nil

                let imageURL = try await supabaseService.uploadOutfitSuggestionImage(
                    imageData: imageData,
                    suggestionId: suggestionId,
                    userId: suggesterId
                )

                let payload = SupabaseService.CreateOutfitSuggestionPayload(
                    suggestionId: suggestionId,
                    recipientId: recipient.userId,
                    proposedName: proposedName?.isEmpty == true ? nil : proposedName,
                    proposedNotes: proposedNotes?.isEmpty == true ? nil : proposedNotes,
                    imageURL: imageURL,
                    transformationJSON: transformationJSON,
                    itemIds: itemIds,
                    eventId: eventBinding.isAttached ? eventBinding.eventId : nil,
                    proposedDate: eventBinding.isAttached ? eventBinding.proposedDateString : nil,
                    targetKind: eventBinding.isAttached ? eventBinding.targetKind : .none
                )
                if isEditingExisting {
                    _ = try await supabaseService.updatePendingOutfitSuggestion(payload)
                } else {
                    _ = try await supabaseService.createOutfitSuggestion(payload)
                }

                await MainActor.run {
                    clearRedressItems(recordHistory: false)
                    showingRedressSentAlert = true
                }
            } catch {
                let message = error.localizedDescription
                if message.localizedCaseInsensitiveContains("already has an outfit with these items"),
                   let duplicate = try? await supabaseService.findRecipientDuplicateOutfit(
                    recipientId: recipient.userId,
                    itemIds: redressCanvasItems.map(\.item.id)
                   ) {
                    await MainActor.run {
                        duplicateOutfitConflict = duplicate
                    }
                    return
                }
                await MainActor.run {
                    redressSendError = message
                }
            }
        }
    }

    private func captureRedressCollageAsImage() async -> UIImage? {
        let size = squareSize
        var imageByItemId: [UUID: UIImage] = [:]

        for canvasItem in redressCanvasItems {
            guard let url = canvasItem.item.displayImageURL else { continue }
            do {
                let (data, response) = try await URLSession.shared.data(from: url)
                guard let http = response as? HTTPURLResponse,
                      (200...299).contains(http.statusCode),
                      let image = UIImage(data: data) else { continue }
                imageByItemId[canvasItem.item.id] = image
            } catch {
                continue
            }
        }

        let sortedItems = redressCanvasItems.sorted { $0.zIndex < $1.zIndex }
        let captureView = Canvas { ctx, _ in
            for canvasItem in sortedItems {
                guard let uiImage = imageByItemId[canvasItem.item.id] else { continue }
                let center = canvasItem.position
                let scaledW = canvasItem.displaySize.width * canvasItem.scale
                let scaledH = canvasItem.displaySize.height * canvasItem.scale

                ctx.translateBy(x: center.x, y: center.y)
                ctx.rotate(by: Angle.degrees(canvasItem.rotation))

                let drawRect = CGRect(x: -scaledW / 2, y: -scaledH / 2, width: scaledW, height: scaledH)
                ctx.draw(Image(uiImage: uiImage).resizable(), in: drawRect)

                ctx.rotate(by: Angle.degrees(-canvasItem.rotation))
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

// MARK: - Saved Outfit Item Model (for JSON encoding)
struct SavedOutfitItem: Codable, Hashable {
    let itemID: String
    let positionX: CGFloat
    let positionY: CGFloat
    let scale: CGFloat
    let rotation: Double
    let zIndex: Int
    /// Wardrobe the item was picked from when composing Redress (optional for older payloads).
    let sourceWardrobeId: String?
    let sourceWardrobeName: String?
    let sourceWardrobeType: String?

    init(
        itemID: String,
        positionX: CGFloat,
        positionY: CGFloat,
        scale: CGFloat,
        rotation: Double,
        zIndex: Int,
        sourceWardrobeId: String? = nil,
        sourceWardrobeName: String? = nil,
        sourceWardrobeType: String? = nil
    ) {
        self.itemID = itemID
        self.positionX = positionX
        self.positionY = positionY
        self.scale = scale
        self.rotation = rotation
        self.zIndex = zIndex
        self.sourceWardrobeId = sourceWardrobeId
        self.sourceWardrobeName = sourceWardrobeName
        self.sourceWardrobeType = sourceWardrobeType
    }

    enum CodingKeys: String, CodingKey {
        case itemID, positionX, positionY, scale, rotation, zIndex
        case sourceWardrobeId, sourceWardrobeName, sourceWardrobeType
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        itemID = try c.decode(String.self, forKey: .itemID)
        positionX = try c.decode(CGFloat.self, forKey: .positionX)
        positionY = try c.decode(CGFloat.self, forKey: .positionY)
        scale = try c.decode(CGFloat.self, forKey: .scale)
        rotation = try c.decode(Double.self, forKey: .rotation)
        zIndex = try c.decode(Int.self, forKey: .zIndex)
        sourceWardrobeId = try c.decodeIfPresent(String.self, forKey: .sourceWardrobeId)
        sourceWardrobeName = try c.decodeIfPresent(String.self, forKey: .sourceWardrobeName)
        sourceWardrobeType = try c.decodeIfPresent(String.self, forKey: .sourceWardrobeType)
    }
}

// MARK: - Canvas State Snapshot (for undo/redo)
struct CanvasStateSnapshot: Codable {
    let itemID: String
    let outfitItemID: UUID
    let positionX: CGFloat
    let positionY: CGFloat
    let scale: CGFloat
    let rotation: Double
    let zIndex: Int
    var isPinned: Bool = false
}

struct CanvasState {
    let snapshots: [CanvasStateSnapshot]
}

// MARK: - Redress Canvas State Snapshot (for undo/redo)
struct RedressCanvasStateSnapshot {
    let canvasItemID: UUID
    let itemID: UUID
    let sourceWardrobeType: String
    let sourceWardrobeId: UUID?
    let sourceWardrobeName: String?
    let name: String?
    let thumbnailUrl: String?
    let imageUrl: String?
    let positionX: CGFloat
    let positionY: CGFloat
    let displayWidth: CGFloat
    let displayHeight: CGFloat
    let scale: CGFloat
    let rotation: Double
    let zIndex: Int
}

struct RedressCanvasState {
    let snapshots: [RedressCanvasStateSnapshot]
}

// MARK: - OutfitItem Model
struct OutfitItem: Identifiable {
    let id = UUID()
    let item: Item
    var position: CGPoint
    /// Tight cutout size at scale 1.0; position is the center point on canvas.
    let displaySize: CGSize
    var scale: CGFloat
    var rotation: Double
    var zIndex: Int
    let contentBounds: NormalizedContentBounds
    /// When true, Randomize keeps this item and only refreshes unpinned canvas items.
    var isPinned: Bool
    var contentAspect: CGFloat { contentBounds.aspectRatio }

    init(
        item: Item,
        position: CGPoint,
        displaySize: CGSize,
        scale: CGFloat,
        rotation: Double,
        zIndex: Int,
        contentBounds: NormalizedContentBounds? = nil,
        isPinned: Bool = false
    ) {
        self.item = item
        self.position = position
        self.displaySize = displaySize
        self.scale = scale
        self.rotation = rotation
        self.zIndex = zIndex
        self.contentBounds = contentBounds ?? PhotoContentBounds.contentBounds(for: item)
        self.isPinned = isPinned
    }

    /// Default on-canvas size for a new item (~45% of canvas long edge, tight to content aspect).
    static func defaultDisplaySize(canvasSize: CGFloat, contentAspect: CGFloat) -> CGSize {
        let maxSide = canvasSize * 0.45
        let aspect = max(contentAspect, 0.01)
        if aspect >= 1 {
            return CGSize(width: maxSide, height: maxSide / aspect)
        }
        return CGSize(width: maxSide * aspect, height: maxSide)
    }
}

// MARK: - Canvas item view
struct AdaptiveOutfitItemView: View {
    let outfitItem: OutfitItem
    let canvasSize: CGFloat
    let isSelected: Bool
    let onPositionChanged: (CGPoint) -> Void
    let onScaleChanged: (CGFloat) -> Void
    let onRotationChanged: (Double) -> Void
    let onTransformStart: () -> Void
    let onTransformEnd: () -> Void
    let onSelected: () -> Void
    let onLongPress: () -> Void
    let onDelete: () -> Void
    var onTogglePin: (() -> Void)? = nil

    // Local gesture state
    @State private var dragOffset: CGSize = .zero
    @State private var dragCenter: CGPoint
    @State private var rotation: Double
    @State private var baseRotation: Double
    @State private var scaleMultiplier: CGFloat = 1.0  // on top of layout size
    @State private var baseScaleMultiplier: CGFloat = 1.0
    /// While true, ignore the delete control so a long-press release cannot hit it.
    @State private var isLongPressing = false

    private let deleteButtonSize: CGFloat = 24
    private let deleteHitTargetSize: CGFloat = 44
    private let pinButtonSize: CGFloat = 22
    private let pinHitTargetSize: CGFloat = 44

    init(outfitItem: OutfitItem, canvasSize: CGFloat, isSelected: Bool,
         onPositionChanged: @escaping (CGPoint) -> Void,
         onScaleChanged: @escaping (CGFloat) -> Void,
         onRotationChanged: @escaping (Double) -> Void,
         onTransformStart: @escaping () -> Void,
         onTransformEnd: @escaping () -> Void,
         onSelected: @escaping () -> Void,
         onLongPress: @escaping () -> Void,
         onDelete: @escaping () -> Void,
         onTogglePin: (() -> Void)? = nil) {
        self.outfitItem = outfitItem
        self.canvasSize = canvasSize
        self.isSelected = isSelected
        self.onPositionChanged = onPositionChanged
        self.onScaleChanged = onScaleChanged
        self.onRotationChanged = onRotationChanged
        self.onTransformStart = onTransformStart
        self.onTransformEnd = onTransformEnd
        self.onSelected = onSelected
        self.onLongPress = onLongPress
        self.onDelete = onDelete
        self.onTogglePin = onTogglePin
        _rotation = State(initialValue: outfitItem.rotation)
        _baseRotation = State(initialValue: outfitItem.rotation)
        _dragCenter = State(initialValue: outfitItem.position)
        _scaleMultiplier = State(initialValue: outfitItem.scale)
        _baseScaleMultiplier = State(initialValue: outfitItem.scale)
    }

    private var effectiveCenter: CGPoint {
        CGPoint(x: dragCenter.x + dragOffset.width, y: dragCenter.y + dragOffset.height)
    }

    private var itemSize: CGSize { outfitItem.displaySize }

    private var deleteButtonPosition: CGPoint {
        cornerPosition(localX: 1, localY: -1)
    }

    private var pinButtonPosition: CGPoint {
        cornerPosition(localX: 1, localY: 1)
    }

    /// Corner in item-local space (±1, ±1), mapped through current rotation into canvas coords.
    private func cornerPosition(localX: CGFloat, localY: CGFloat) -> CGPoint {
        let halfW = (itemSize.width * scaleMultiplier) / 2
        let halfH = (itemSize.height * scaleMultiplier) / 2
        let rad = rotation * .pi / 180.0
        let x = (localX * halfW) * cos(rad) - (localY * halfH) * sin(rad)
        let y = (localX * halfW) * sin(rad) + (localY * halfH) * cos(rad)
        return CGPoint(x: effectiveCenter.x + x, y: effectiveCenter.y + y)
    }

    var body: some View {
        ZStack {
            itemImage
                .scaleEffect(scaleMultiplier)
                .rotationEffect(Angle.degrees(rotation))
                .position(effectiveCenter)
                .onTapGesture { onSelected() }
                .onLongPressGesture(minimumDuration: 0.35, maximumDistance: 10, pressing: { pressing in
                    isLongPressing = pressing
                }, perform: {
                    onLongPress()
                })
                .gesture(dragGesture)
                .onChange(of: outfitItem.position) { newValue in
                    dragCenter = newValue
                }
                .onChange(of: outfitItem.scale) { newValue in
                    scaleMultiplier = newValue
                    baseScaleMultiplier = newValue
                }
                .onChange(of: outfitItem.rotation) { newValue in
                    rotation = newValue
                    baseRotation = newValue
                }

            if isSelected {
                Button(action: onDelete) {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundColor(.red)
                        .background(Circle().fill(Color.white).frame(width: deleteButtonSize, height: deleteButtonSize))
                        .font(.system(size: deleteButtonSize))
                        .frame(width: deleteHitTargetSize, height: deleteHitTargetSize)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .frame(width: deleteHitTargetSize, height: deleteHitTargetSize)
                .position(deleteButtonPosition)
                .allowsHitTesting(!isLongPressing)

                if let onTogglePin {
                    Button(action: onTogglePin) {
                        Image(systemName: outfitItem.isPinned ? "pin.fill" : "pin")
                            .foregroundColor(.accentColor)
                            .background(
                                Circle()
                                    .fill(Color.white)
                                    .frame(width: pinButtonSize + 4, height: pinButtonSize + 4)
                            )
                            .font(.system(size: pinButtonSize, weight: .semibold))
                            .frame(width: pinHitTargetSize, height: pinHitTargetSize)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .frame(width: pinHitTargetSize, height: pinHitTargetSize)
                    .position(pinButtonPosition)
                    .allowsHitTesting(!isLongPressing)
                    .accessibilityLabel(outfitItem.isPinned ? "Unpin item" : "Pin item")
                }
            }
        }
        // Lock layout to the canvas square; parent/stack clipping handles sticker overhang.
        .frame(width: canvasSize, height: canvasSize)
        .clipped()
        .allowsHitTesting(true)
    }

    @ViewBuilder
    private var itemImage: some View {
        let selectionOverlay = RoundedRectangle(cornerRadius: 8)
            .stroke(Color.gray.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [5]))
        if let primaryPhoto = (outfitItem.item.photos as? Set<Photo>)?.first(where: { $0.isPrimary }),
           let photoData = primaryPhoto.data,
           let uiImage = UIImage(data: photoData) {
            OutfitTightContentImage(
                uiImage: uiImage,
                contentBounds: outfitItem.contentBounds,
                frameSize: itemSize
            )
            .overlay { if isSelected { selectionOverlay } }
        } else {
            RoundedRectangle(cornerRadius: 8)
                .fill(Color(.systemGray5))
                .frame(width: itemSize.width, height: itemSize.height)
                .overlay { Image(systemName: "photo").foregroundColor(.secondary) }
                .overlay { if isSelected { selectionOverlay } }
        }
    }

    private var dragGesture: some Gesture {
        DragGesture()
            .onChanged { value in
                guard isSelected else { return }
                if dragOffset == .zero && value.translation != .zero {
                    onTransformStart()
                }
                dragOffset = value.translation
            }
            .onEnded { value in
                guard isSelected else { return }
                let halfW = (itemSize.width * scaleMultiplier) / 2
                let halfH = (itemSize.height * scaleMultiplier) / 2
                let newX = max(halfW, min(canvasSize - halfW, dragCenter.x + value.translation.width))
                let newY = max(halfH, min(canvasSize - halfH, dragCenter.y + value.translation.height))
                dragCenter = CGPoint(x: newX, y: newY)
                dragOffset = .zero
                onPositionChanged(dragCenter)
                onTransformEnd()
            }
    }

}

// MARK: - Closet Item View
struct ClosetItemView: View {
    let item: Item
    let isOnCanvas: Bool
    let onTap: () -> Void
    let onRemove: () -> Void

    var body: some View {
        ZStack {
            Button(action: onTap) {
                if let primaryPhoto = (item.photos as? Set<Photo>)?.first(where: { $0.isPrimary }),
                   let photoData = primaryPhoto.data,
                   let uiImage = UIImage(data: photoData) {
                    Image(uiImage: uiImage)
                        .resizable()
                        .aspectRatio(1, contentMode: .fit)
                        .frame(height: 100)
                        .clipped()
                        .cornerRadius(8)
                        .colorMultiply(isOnCanvas ? .gray : .white)
                        .opacity(isOnCanvas ? 0.8 : 1.0)
                } else {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(Color(.systemGray5))
                        .frame(height: 100)
                        .overlay(Image(systemName: "photo").foregroundColor(.secondary))
                        .opacity(isOnCanvas ? 0.8 : 1.0)
                }
            }
            .buttonStyle(PlainButtonStyle())
            .disabled(isOnCanvas)

            if isOnCanvas {
                VStack {
                    HStack {
                        Spacer()
                        GridItemRemoveButton(
                            accessibilityLabel: "Remove item from outfit"
                        ) {
                            onRemove()
                        }
                    }
                    Spacer()
                }
            }
        }
    }
}

// MARK: - Tight content image (crop to stored bounds, no letterboxing)

/// Maps the normalized opaque region of the photo to exactly `frameSize` (layout tight box).
struct OutfitTightContentImage: View {
    let uiImage: UIImage
    let contentBounds: NormalizedContentBounds
    let frameSize: CGSize

    var body: some View {
        let bw = max(contentBounds.width, 0.001)
        let bh = max(contentBounds.height, 0.001)
        Image(uiImage: uiImage)
            .resizable()
            .scaledToFill()
            .frame(width: frameSize.width / bw, height: frameSize.height / bh)
            .offset(
                x: frameSize.width * (0.5 - contentBounds.midX) / bw,
                y: frameSize.height * (0.5 - contentBounds.midY) / bh
            )
            .frame(width: frameSize.width, height: frameSize.height)
            .clipped()
    }
}

// MARK: - Redress duplicate outfit

private struct RedressDuplicateOutfitSheet: View {
    let recipient: PublicUserProfile
    let duplicate: RecipientDuplicateOutfit
    let onDismiss: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selectedOutfitNavigation: RedressDuplicateOutfitNavigation?

    private struct RedressDuplicateOutfitNavigation: Hashable {
        let outfit: VisibleWardrobeOutfit
        let wardrobeId: UUID
    }

    private var recipientUsername: String {
        let username = recipient.username.trimmingCharacters(in: .whitespacesAndNewlines)
        if !username.isEmpty { return username }
        let displayName = recipient.displayName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !displayName.isEmpty { return displayName }
        return "This user"
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Text("\(recipientUsername) already has an outfit with these items")
                    .font(.headline)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)

                if duplicate.canNavigateToDetail, let wardrobeId = duplicate.wardrobeId {
                    Button {
                        selectedOutfitNavigation = RedressDuplicateOutfitNavigation(
                            outfit: VisibleWardrobeOutfit(
                                id: duplicate.outfitId,
                                name: duplicate.name,
                                imageUrl: duplicate.imageUrl,
                                wornImageUrl: nil
                            ),
                            wardrobeId: wardrobeId
                        )
                    } label: {
                        RedressDuplicateOutfitThumbnail(url: duplicate.collageImageURL)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("View existing outfit")
                } else {
                    RedressDuplicateOutfitThumbnail(url: duplicate.collageImageURL)
                }

                Button("OK") {
                    onDismiss()
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
            }
            .padding()
            .navigationTitle("Duplicate Outfit")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(item: $selectedOutfitNavigation) { navigation in
                ReadOnlyOutfitDetailView(
                    ownerUserId: recipient.userId,
                    wardrobeId: navigation.wardrobeId,
                    outfitSummary: navigation.outfit,
                    redressRecipientUserId: recipient.userId
                )
            }
        }
        .presentationDetents([.medium])
    }
}

private struct RedressDuplicateOutfitThumbnail: View {
    let url: URL?

    var body: some View {
        Group {
            if let url {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().scaledToFill()
                    default:
                        placeholder
                    }
                }
            } else {
                placeholder
            }
        }
        .frame(width: 120, height: 120)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(Color.secondary.opacity(0.25), lineWidth: 1)
        }
    }

    private var placeholder: some View {
        ZStack {
            Color(.systemGray5)
            Image(systemName: "photo")
                .foregroundStyle(.secondary)
        }
    }
}
