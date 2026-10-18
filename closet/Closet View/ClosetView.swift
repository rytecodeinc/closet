//
//  ClosetViewTest.swift
//  closet
//
//  Created by Dan Warner on 7/20/25.
//


import SwiftUI
import CoreData

struct ClosetView: View {
    @Environment(\.managedObjectContext) private var viewContext
    @Environment(\.appCapabilities) private var appCapabilities
    @EnvironmentObject private var authSession: AuthSession
    @EnvironmentObject private var deepLinkRouter: DeepLinkRouter
    @StateObject var filterModel = ItemFilterModel()
    @StateObject var outfitFilterModel = OutfitFilterModel()
    @StateObject private var tabBarHideState = TabBarHideState()
    
    @FetchRequest(
        sortDescriptors: [NSSortDescriptor(keyPath: \Wardrobe.createdAt, ascending: true)],
        predicate: NSPredicate(format: "type == %@ AND (isSoftDeleted != YES OR isSoftDeleted == nil)", "closet")
    ) private var allClosetsOfType: FetchedResults<Wardrobe>

    private var currentUserId: String? {
        authSession.userId?.uuidString
    }

    /// Closets belonging to the signed-in user only (same-store multi-account safe).
    private var userClosets: [Wardrobe] {
        guard let uid = currentUserId else { return [] }
        return allClosetsOfType.filter { $0.userId == uid }
    }

    private func wardrobeItemCountLabel(for wardrobe: Wardrobe) -> String {
        let n = nonDraftItemCount(for: wardrobe)
        return n == 1 ? "1 item" : "\(n) items"
    }

    private func nonDraftItemCount(for wardrobe: Wardrobe) -> Int {
        guard let uid = currentUserId else { return 0 }
        guard let set = wardrobe.items as? Set<Item> else { return 0 }
        return set.filter { item in
            item.userId == uid
                && item.value(forKey: "isDraft") as? Bool != true
                && item.value(forKey: "isSoftDeleted") as? Bool != true
        }.count
    }
    
    @State private var selectedWardrobe: Wardrobe?
    @State private var showClosetSheet = false
    @State private var newClosetName: String = ""
    @State private var newClosetNameError: String?
    @State private var isCreatingNewCloset = false
    /// Set when + dismisses the wardrobe sheet; the name dialog opens in `onDismiss`.
    @State private var openCreateNameAfterSheetDismiss = false
    @State private var showRenameWardrobeAlert = false
    @State private var renameTargetWardrobe: Wardrobe?
    @State private var renameDraft: String = ""
    @State private var isItemGridInSelectionMode = false
    @State private var isItemGridReplacingNavTitle = false
    @State private var wardrobePendingDelete: Wardrobe?
    @State private var showDeleteWardrobeConfirmation = false
    @State private var navigationPath = NavigationPath()
    /// Path count after `.packing` is pushed. Cleared only when Pack is popped — not when Checklist covers it.
    @State private var packingPathDepth: Int?
    @StateObject private var itemAddQueueCoordinator = ImageQueueCoordinator()

    private var newClosetNameValidation: WardrobeNaming.Validation {
        WardrobeNaming.validate(newClosetName, type: "closet", existing: userClosets)
    }

    private var renameClosetNameValidation: WardrobeNaming.Validation {
        WardrobeNaming.validate(
            renameDraft,
            type: "closet",
            existing: userClosets,
            excluding: renameTargetWardrobe?.objectID
        )
    }
    
    var body: some View {
        NavigationStack(path: $navigationPath) {
            mainContent()
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { navigationBarToolbar() }
                .navigationDestination(for: ItemGridFilterRoute.self) { route in
                    switch route {
                    case .itemFilter:
                        ItemFilterView(
                            filterModel: filterModel,
                            tabBarHideState: tabBarHideState,
                            wardrobeType: "closet",
                            selectedWardrobe: selectedWardrobe
                        )
                    case .outfitFilter:
                        OutfitFilterView(
                            filterModel: outfitFilterModel,
                            wardrobeType: "closet",
                            selectedWardrobe: selectedWardrobe
                        )
                    case .addItem:
                        itemAddPathDestination(queued: false)
                    case .addItemQueued:
                        itemAddPathDestination(queued: true)
                    case .addItemFromShare:
                        itemAddFromSharePathDestination()
                    case .addOutfit(let sessionID):
                        outfitAddPathDestination(sessionID: sessionID)
                    case .itemDetail(let uri):
                        itemDetailPathDestination(uri: uri)
                    case .outfitDetail(let uri):
                        outfitDetailPathDestination(uri: uri)
                    case .createOutfitFromItem(let itemURI, let sessionID):
                        createOutfitFromItemPathDestination(itemURI: itemURI, sessionID: sessionID)
                    case .packing:
                        packingPathDestination()
                    case .packingChecklist:
                        packingChecklistPathDestination()
                    }
                }
                .onAppear {
                    if let uid = authSession.userId {
                        try? WardrobeBootstrap.ensureDefaultWardrobes(for: uid, in: viewContext)
                    }
                    setInitialCloset()
                    consumePendingShareAddIfNeeded()
                }
                .onChange(of: deepLinkRouter.pendingShareAddTab) { _, tab in
                    guard tab == .closet else { return }
                    consumePendingShareAddIfNeeded()
                }
                .onChange(of: newClosetName) { _, value in
                    let limited = WardrobeNaming.limitingTyping(value)
                    if limited != value {
                        newClosetName = limited
                        return
                    }
                    if newClosetNameError != nil {
                        newClosetNameError = WardrobeNaming.validate(
                            limited,
                            type: "closet",
                            existing: userClosets
                        ).rejectionMessage
                    }
                }
                .onChange(of: renameDraft) { _, value in
                    let limited = WardrobeNaming.limitingTyping(value)
                    if limited != value { renameDraft = limited }
                }
                .sheet(isPresented: $showClosetSheet, onDismiss: {
                    guard openCreateNameAfterSheetDismiss else { return }
                    openCreateNameAfterSheetDismiss = false
                    isCreatingNewCloset = true
                }) {
                    closetSelectionSheet()
                }
        }
        .overlay {
            if isCreatingNewCloset {
                newClosetNameDialog()
            }
        }
    }
}

// MARK: - Body Subviews
private extension ClosetView {
    
    @ViewBuilder
    func mainContent() -> some View {
        ZStack(alignment: .bottom) {
            if let selected = selectedWardrobe {
                ItemGridView(
                    filterModel: filterModel,
                    outfitFilterModel: outfitFilterModel,
                    wardrobeType: "closet",
                    selectedWardrobe: selected,
                    isInSelectionMode: $isItemGridInSelectionMode,
                    isReplacingNavigationTitle: $isItemGridReplacingNavTitle,
                    onOpenItemFilter: {
                        tabBarHideState.shouldHideTabBar = true
                        navigationPath.append(ItemGridFilterRoute.itemFilter)
                    },
                    onOpenOutfitFilter: {
                        tabBarHideState.shouldHideTabBar = true
                        navigationPath.append(ItemGridFilterRoute.outfitFilter)
                    },
                    onOpenAddItem: { queued in
                        tabBarHideState.shouldHideTabBar = true
                        navigationPath.append(queued ? ItemGridFilterRoute.addItemQueued : .addItem)
                    },
                    onOpenAddOutfit: { sessionID in
                        tabBarHideState.shouldHideTabBar = true
                        navigationPath.append(ItemGridFilterRoute.addOutfit(sessionID: sessionID))
                    },
                    onOpenItemDetail: { uri in
                        tabBarHideState.shouldHideTabBar = true
                        navigationPath.append(ItemGridFilterRoute.itemDetail(uri: uri))
                    },
                    onOpenOutfitDetail: { uri in
                        tabBarHideState.shouldHideTabBar = true
                        navigationPath.append(ItemGridFilterRoute.outfitDetail(uri: uri))
                    },
                    onOpenPacking: {
                        tabBarHideState.shouldHideTabBar = true
                        navigationPath.append(ItemGridFilterRoute.packing)
                        packingPathDepth = navigationPath.count
                    },
                    tabBarHideState: tabBarHideState,
                    queueCoordinator: itemAddQueueCoordinator
                )
                .id(selected.objectID)
            } else {
                Text("No Closet Selected")
                    .foregroundColor(.secondary)
            }
            BulkImportProgressOverlay()
        }
        .onChange(of: navigationPath.count) { _, count in
            // Pack `onDisappear` also fires when Checklist is pushed on top — only clear
            // `isPackingOnPath` when Pack itself leaves the stack.
            if let depth = packingPathDepth, count < depth {
                packingPathDepth = nil
                tabBarHideState.notePackingDismissed()
            }
        }
    }

    @ViewBuilder
    func itemAddPathDestination(queued: Bool) -> some View {
        Group {
            if queued {
                ItemAddView(
                    parentContext: viewContext,
                    selectedWardrobe: selectedWardrobe,
                    queueCoordinator: itemAddQueueCoordinator,
                    sessionAccountId: authSession.userId?.uuidString
                )
            } else {
                ItemAddView(
                    parentContext: viewContext,
                    selectedWardrobe: selectedWardrobe,
                    sessionAccountId: authSession.userId?.uuidString
                )
            }
        }
        .toolbar(.hidden, for: .tabBar)
        .onAppear { tabBarHideState.shouldHideTabBar = true }
        .onDisappear { itemAddQueueCoordinator.noteAddViewDismissed() }
    }

    @ViewBuilder
    func itemAddFromSharePathDestination() -> some View {
        let shareImage = deepLinkRouter.navigationIntent?.image
        let shareURL = deepLinkRouter.navigationIntent?.url
        let shareTitle = deepLinkRouter.navigationIntent?.title
        let wardrobe = primaryClosetForShareAdd ?? selectedWardrobe
        ItemAddView(
            parentContext: viewContext,
            selectedWardrobe: wardrobe,
            initialURL: shareURL,
            initialImage: shareImage,
            initialTitle: shareTitle,
            sessionAccountId: authSession.userId?.uuidString,
            appliesBackgroundRemovalToShareImages: true
        )
        .toolbar(.hidden, for: .tabBar)
        .onAppear { tabBarHideState.shouldHideTabBar = true }
        .onDisappear {
            itemAddQueueCoordinator.noteAddViewDismissed()
            deepLinkRouter.clearIntent()
        }
    }

    private var primaryClosetForShareAdd: Wardrobe? {
        guard let uid = currentUserId else { return nil }
        return try? WardrobeBootstrap.fetchPrimaryWardrobe(
            forType: "closet",
            userIdString: uid,
            in: viewContext
        )
    }

    private func consumePendingShareAddIfNeeded() {
        guard deepLinkRouter.pendingShareAddTab == .closet else { return }
        guard deepLinkRouter.navigationIntent != nil else {
            _ = deepLinkRouter.consumePendingShareAddTab()
            return
        }
        _ = deepLinkRouter.consumePendingShareAddTab()
        if let primary = primaryClosetForShareAdd {
            selectedWardrobe = primary
        }
        tabBarHideState.shouldHideTabBar = true
        navigationPath.append(ItemGridFilterRoute.addItemFromShare)
    }

    @ViewBuilder
    func outfitAddPathDestination(sessionID: UUID) -> some View {
        OutfitAddView(
            wardrobeType: "closet",
            initialWardrobe: selectedWardrobe,
            lockWardrobeSource: false,
            wardrobeMembershipOnSave: (selectedWardrobe?.isDefault != true) ? selectedWardrobe : nil,
            sessionID: sessionID,
            navigationPath: $navigationPath
        )
        .id(sessionID)
        .toolbar(.hidden, for: .tabBar)
        .onAppear { tabBarHideState.shouldHideTabBar = true }
        .onDisappear { tabBarHideState.noteOutfitAddDismissed() }
    }

    @ViewBuilder
    func itemDetailPathDestination(uri: String) -> some View {
        if let item = managedItem(forURI: uri) {
            ItemDetailView(item: item, isReadOnly: false, navigationPath: $navigationPath)
                .id(item.objectID)
                .toolbar(.hidden, for: .tabBar)
                .onAppear { tabBarHideState.shouldHideTabBar = true }
        } else {
            Text("This item is no longer available.")
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    func outfitDetailPathDestination(uri: String) -> some View {
        if let outfit = managedOutfit(forURI: uri) {
            OutfitDetailView(
                outfit: outfit,
                isReadOnly: false,
                navigationPath: $navigationPath,
                initialWardrobe: selectedWardrobe,
                lockWardrobeSource: selectedWardrobe?.isDefault != true
            )
                .id(outfit.objectID)
                .toolbar(.hidden, for: .tabBar)
                .onAppear { tabBarHideState.shouldHideTabBar = true }
        } else {
            Text("This outfit is no longer available.")
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    func createOutfitFromItemPathDestination(itemURI: String, sessionID: UUID) -> some View {
        let item = managedItem(forURI: itemURI)
        let wardrobe = preferredWardrobeForNewOutfit(from: item) ?? selectedWardrobe
        OutfitAddView(
            outfitToEdit: nil,
            wardrobeType: wardrobe?.type ?? "closet",
            initialWardrobe: wardrobe,
            lockWardrobeSource: false,
            wardrobeMembershipOnSave: (wardrobe?.isDefault != true) ? wardrobe : nil,
            preselectedItemURI: itemURI,
            sessionID: sessionID,
            navigationPath: $navigationPath
        )
        .id(sessionID)
        .toolbar(.hidden, for: .tabBar)
        .onAppear { tabBarHideState.shouldHideTabBar = true }
    }

    @ViewBuilder
    func packingPathDestination() -> some View {
        if let selected = selectedWardrobe {
            ItemPackView(
                selectedWardrobe: selected,
                wardrobeType: "closet",
                tabBarHideState: tabBarHideState,
                navigationPath: $navigationPath
            )
            .toolbar(.hidden, for: .tabBar)
            .onAppear { tabBarHideState.shouldHideTabBar = true }
        } else {
            Text("No Closet Selected")
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    func packingChecklistPathDestination() -> some View {
        if let selected = selectedWardrobe {
            PackingChecklistView(
                selectedWardrobe: selected,
                tabBarHideState: tabBarHideState
            )
            .toolbar(.hidden, for: .tabBar)
            .onAppear { tabBarHideState.shouldHideTabBar = true }
        } else {
            Text("No Closet Selected")
                .foregroundStyle(.secondary)
        }
    }

    private func managedItem(forURI uriString: String) -> Item? {
        guard let url = URL(string: uriString),
              let objectID = viewContext.persistentStoreCoordinator?.managedObjectID(forURIRepresentation: url),
              let item = try? viewContext.existingObject(with: objectID) as? Item,
              item.isSoftDeleted != true else {
            return nil
        }
        return item
    }

    private func managedOutfit(forURI uriString: String) -> Outfit? {
        guard let url = URL(string: uriString),
              let objectID = viewContext.persistentStoreCoordinator?.managedObjectID(forURIRepresentation: url),
              let outfit = try? viewContext.existingObject(with: objectID) as? Outfit,
              outfit.isSoftDeleted != true else {
            return nil
        }
        return outfit
    }

    private func preferredWardrobeForNewOutfit(from item: Item?) -> Wardrobe? {
        guard let set = item?.wardrobes as? Set<Wardrobe> else { return nil }
        let closets = set.filter { ($0.type ?? "").lowercased() == "closet" }
        return closets.first ?? set.first
    }
    
    @ToolbarContentBuilder
    func navigationBarToolbar() -> some ToolbarContent {
        ToolbarItem(placement: .principal) {
            if isItemGridReplacingNavTitle {
                EmptyView()
            } else if isItemGridInSelectionMode {
                Text(selectedWardrobe?.name ?? "Select Closet")
                    .font(.headline)
            } else {
                closetSelectionButton()
            }
        }
     /*   ToolbarItem(placement: .navigationBarTrailing) {
            addItemButton()
        }*/
        
    }
    
    func closetSelectionButton() -> some View {
        Button {
            showClosetSheet = true
            isCreatingNewCloset = false
            newClosetNameError = nil
        } label: {
            HStack(spacing: 4) {
                Text(selectedWardrobe?.name ?? "Select Closet")
                    .font(.headline)
                Image(systemName: "chevron.down")
                    .font(.caption)
            }
        }
    }
    
    @ViewBuilder
    func addItemButton() -> some View {
        if let selectedWardrobe = selectedWardrobe {
            NavigationLink(
                destination: ItemAddView(
                    parentContext: viewContext,
                    selectedWardrobe: selectedWardrobe,
                    sessionAccountId: authSession.userId?.uuidString
                )
            ) {
                Image(systemName: "plus")
            }
        }
    }
    
    /// Ensure the default "Closet" (seeded) is always used first
    func setInitialCloset() {
        guard currentUserId != nil else { return }

        if let selected = selectedWardrobe,
           !userClosets.contains(where: { $0.objectID == selected.objectID }) {
            selectedWardrobe = nil
        }
        if selectedWardrobe == nil {
            if userClosets.isEmpty {
                isCreatingNewCloset = true   // force first-time creation
            } else {
                selectedWardrobe = WardrobeBootstrap.primaryWardrobe(in: userClosets)
            }
        }
    }

    
    func newClosetNameDialog() -> some View {
        WardrobeNameEntryAlert(
            title: "New Wardrobe",
            placeholder: "i.e. Vacation, Business Trip",
            name: $newClosetName,
            errorMessage: newClosetNameError,
            onCancel: cancelNewClosetNameDialog,
            onSave: saveNewClosetFromNameDialog
        )
    }

    func cancelNewClosetNameDialog() {
        isCreatingNewCloset = false
        newClosetNameError = nil
        newClosetName = ""
    }

    func saveNewClosetFromNameDialog() {
        if let message = newClosetNameValidation.rejectionMessage {
            newClosetNameError = message
            return
        }
        guard let newCloset = createNewCloset(named: newClosetName) else {
            newClosetNameError = "Couldn’t save this wardrobe."
            return
        }
        selectedWardrobe = newCloset
        isCreatingNewCloset = false
        newClosetNameError = nil
        newClosetName = ""
        showClosetSheet = false
    }
    
    @ViewBuilder
    func closetSelectionSheet() -> some View {
        NavigationView {
            List {
                ForEach(userClosets, id: \.objectID) { closet in
                    HStack(spacing: 8) {
                        HStack(spacing: 6) {
                            Image(systemName: closet.wardrobeVisibility.iconName)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .accessibilityLabel(closet.wardrobeVisibility.menuLabel)

                            Text(closet.name ?? "Untitled")
                                .foregroundColor(.primary)
                                .lineLimit(1)

                            if closet.isDefault == true {
                                Button {
                                    renameTargetWardrobe = closet
                                    renameDraft = WardrobeNaming.normalizedUserName(closet.name ?? "")
                                    showRenameWardrobeAlert = true
                                } label: {
                                    Image(systemName: "pencil")
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Rename default wardrobe")
                            }
                        }

                        Spacer(minLength: 8)

                        if closet.isDefault == true {
                            Text("Default")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(
                                    Capsule()
                                        .fill(Color(UIColor.secondarySystemBackground))
                                )
                        }

                        Text(wardrobeItemCountLabel(for: closet))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)

                        if closet == selectedWardrobe {
                            Image(systemName: "checkmark")
                                .foregroundColor(.blue)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if selectedWardrobe?.objectID != closet.objectID {
                            filterModel.clearAll()
                            outfitFilterModel.clearAll()
                            navigationPath = NavigationPath()
                        }
                        selectedWardrobe = closet
                        showClosetSheet = false
                    }
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                    // Prevent swipe-to-delete on the default closet
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        if closet.isDefault != true {
                            Button {
                                renameTargetWardrobe = closet
                                renameDraft = WardrobeNaming.normalizedUserName(closet.name ?? "")
                                showRenameWardrobeAlert = true
                            } label: {
                                Label("Rename", systemImage: "pencil")
                            }
                            .tint(.blue)

                            Button(role: .destructive) {
                                wardrobePendingDelete = closet
                                showDeleteWardrobeConfirmation = true
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                    }
                }
            }
            .listStyle(.plain)
            .navigationTitle("Wardrobes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Color(UIColor.secondarySystemBackground), for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        newClosetName = ""
                        newClosetNameError = nil
                        openCreateNameAfterSheetDismiss = true
                        showClosetSheet = false
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .alert("Rename Wardrobe", isPresented: $showRenameWardrobeAlert) {
            TextField("Wardrobe name", text: $renameDraft)
                .textInputAutocapitalization(.words)
            Button("Save") {
                if let wardrobe = renameTargetWardrobe {
                    updateWardrobeName(wardrobe, to: renameDraft)
                    selectedWardrobe = wardrobe
                }
                renameTargetWardrobe = nil
                renameDraft = ""
            }
            .disabled(!renameClosetNameValidation.isValid)
            Button("Cancel", role: .cancel) {
                renameTargetWardrobe = nil
                renameDraft = ""
            }
        } message: {
            Text(renameClosetNameValidation.alertMessage(emptyPrompt: "Enter a new name for this wardrobe"))
        }
        .alert(
            wardrobeDeleteAlertTitle(pendingDelete: wardrobePendingDelete, fallbackTitle: "Delete Closet?"),
            isPresented: $showDeleteWardrobeConfirmation
        ) {
            Button("Delete", role: .destructive) {
                if let wardrobe = wardrobePendingDelete {
                    deleteCloset(wardrobe)
                }
                wardrobePendingDelete = nil
            }
            Button("Cancel", role: .cancel) {
                wardrobePendingDelete = nil
            }
        } message: {
            Text(
                wardrobeDeleteConfirmationMessage(
                    pendingDelete: wardrobePendingDelete,
                    userWardrobesSameKind: userClosets,
                    fallbackDefaultDisplayName: "Closet"
                )
            )
        }
    }

    private func createNewCloset(named name: String) -> Wardrobe? {
        guard case .valid(let normalized) = WardrobeNaming.validate(
            name,
            type: "closet",
            existing: userClosets
        ) else { return nil }

        let newCloset = Wardrobe(context: viewContext)
        newCloset.id = UUID()
        newCloset.type = "closet"
        newCloset.name = normalized
        // Public only when cloud sync can surface wardrobes; TestFlight stays private.
        newCloset.wardrobeVisibility = appCapabilities.enablesCloudSync ? .public : .private
        
        // Set userId for sync
        if let userId = authSession.userId?.uuidString {
            newCloset.userId = userId
        }
        
        // Set timestamps using helper
        setCreatedAndUpdatedAt(newCloset)
        let now = Date()
        newCloset.timestamp = now
        
        do {
            try viewContext.save()
            
            // Trigger automatic sync for the new wardrobe
            SyncService.shared.syncWardrobeIfNeeded(newCloset)
            
            return newCloset
        } catch {
            print("❌ Failed to save new closet: \(error.localizedDescription)")
            return nil
        }
    }
    
    private func deleteCloset(_ closet: Wardrobe) {
        // Store the wardrobe ID before deletion (for sync)
        guard let wardrobeId = closet.id else {
            print("⚠️ Cannot delete wardrobe without ID")
            return
        }
        
        // Ensure userId is set if missing (needed for sync)
        if closet.userId == nil || closet.userId?.isEmpty == true,
           let userId = authSession.userId?.uuidString {
            closet.userId = userId
        }
        
        // Soft delete the wardrobe (for sync) - this also sets updatedAt
        softDelete(closet)
        
        // Reset selectedCloset if the deleted one was selected (before save)
        if selectedWardrobe == closet {
            selectedWardrobe = WardrobeBootstrap.primaryWardrobe(in: userClosets)
        }
        
        do {
            try viewContext.save()
            print("✅ Soft deleted wardrobe: \(closet.name ?? "unnamed") (isSoftDeleted: \(closet.isSoftDeleted))")
            
            // Trigger automatic sync for the deleted wardrobe
            // Use the objectID to ensure we're syncing the correct wardrobe even after it's filtered out
            SyncService.shared.syncWardrobeIfNeeded(closet)
        } catch {
            print("❌ Failed to delete closet: \(error.localizedDescription)")
        }
    }
    
    private func updateWardrobeName(_ wardrobe: Wardrobe, to newName: String) {
        guard case .valid(let normalized) = WardrobeNaming.validate(
            newName,
            type: "closet",
            existing: userClosets,
            excluding: wardrobe.objectID
        ) else { return }

        wardrobe.name = normalized
        
        // Set updatedAt for sync
        setUpdatedAt(wardrobe)
        
        // Ensure userId is set if missing
        if wardrobe.userId == nil || wardrobe.userId?.isEmpty == true,
           let userId = authSession.userId?.uuidString {
            wardrobe.userId = userId
        }
        
        do {
            try viewContext.save()
            
            // Trigger automatic sync for the updated wardrobe
            SyncService.shared.syncWardrobeIfNeeded(wardrobe)
        } catch {
            print("❌ Failed to update wardrobe name: \(error.localizedDescription)")
        }
    }

}





