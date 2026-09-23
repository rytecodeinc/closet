//
//  ItemGridView.swift
//  closet
//
//  Created by Dan Warner on 7/30/25.
//


import SwiftUI
import UIKit
import CoreData

struct ProfileView: View {
    /// When set, shows another user's public profile. `nil` = signed-in user's own profile tab.
    var viewedProfile: PublicUserProfile? = nil
    /// When this profile is pushed from Friends/Users, reuse the root Profile tab's hide flag
    /// so the tab bar stays hidden for the full push path.
    var sharedTabBarHideState: TabBarHideState? = nil
    /// Nested other-user profiles append onto the Profile tab stack (no second `NavigationStack`).
    var sharedNavigationPath: Binding<NavigationPath>? = nil

    @Environment(\.managedObjectContext) private var viewContext
    @Environment(\.appCapabilities) private var appCapabilities
    @EnvironmentObject var supabaseService: SupabaseService
    @EnvironmentObject var authSession: AuthSession
    @EnvironmentObject private var deepLinkRouter: DeepLinkRouter
    
    /// All active wardrobes; scoped to the signed-in user via computed properties (FetchRequest cannot use dynamic `userId`).
    @FetchRequest(
        sortDescriptors: [NSSortDescriptor(keyPath: \Wardrobe.createdAt, ascending: true)],
        predicate: NSPredicate(format: "isSoftDeleted != YES OR isSoftDeleted == nil")
    ) private var allActiveWardrobes: FetchedResults<Wardrobe>
    
    /// Matches `ItemGridView` tab pattern: segmented control + paged `TabView` for swiping.
    @State private var selectedProfileWardrobeTab: String = "Closet"
    @State private var selectedProfileWardrobe: Wardrobe?
    @State private var showWardrobesSheet = false
    @State private var isProfileItemGridInSelectionMode = false
    @State private var isProfileGridDetailNavigationActive = false
    @State private var isProfileFilterActionsVisible = true
    @StateObject private var profileFilterModel = ItemFilterModel()
    @StateObject private var profileOutfitFilterModel = OutfitFilterModel()
    @StateObject private var profileEventItemsDraft = EventItemsSelectionDraft()
    @StateObject private var ownedTabBarHideState = TabBarHideState()
    @StateObject private var itemAddQueueCoordinator = ImageQueueCoordinator()
    @State private var profileHowToPage = 0
    @State private var navigationPath = NavigationPath()

    private var tabBarHideState: TabBarHideState {
        sharedTabBarHideState ?? ownedTabBarHideState
    }
    
    @FetchRequest(
        entity: Item.entity(),
        sortDescriptors: []
    ) private var allItems: FetchedResults<Item>
    
    // Fetch user profile to observe changes
    @FetchRequest(
        entity: UserProfile.entity(),
        sortDescriptors: []
    ) private var allUserProfiles: FetchedResults<UserProfile>
    
    @State private var isProfilePhotoActionDialogPresented = false
    @State private var isProfileLibraryPickerPresented = false
    @State private var profilePickerImage: UIImage?
    @State private var profileImagePickerSource: UIImagePickerController.SourceType = .photoLibrary
    @State private var isAvatarUploading = false
    @State private var avatarUploadError: String?
    /// Prevents `getUsername` + `refreshAllObjects` on every navigation back (was reloading the avatar / AsyncImage).
    @State private var didBootstrapProfileFromServerForUserId: String?

    /// Diameter of the profile photo in the header.
    private static let profileHeaderAvatarSize: CGFloat = 104
    /// Space above the profile image.
    private static let profileHeaderTopPadding: CGFloat = 8
    /// Matches the default vertical padding formerly on the wardrobe bar’s top edge.
    private static let wardrobeBarEdgePadding: CGFloat = 16
    /// Clear space under the WARDROBE/CALENDAR underline before the wardrobe picker (wardrobe tab only).
    private static let wardrobeTabUnderlineSpacing: CGFloat = 16
    /// Bottom padding under avatar/actions before the calendar section.
    private static let profileHeaderBottomPadding: CGFloat = 24
    /// Gap between avatar row and display name.
    private static let profileHeaderNameTopPadding: CGFloat = 8
    private static let profileHeaderActionIconSize: CGFloat = 20
    /// Matches navigation-bar toolbar SF Symbol size (UIBarButtonItem ~22pt).
    private static let profileHeaderToolbarIconSize: CGFloat = 22
    /// Full header template (bio/tags/location/socials/Sizes flanking) — see `.cursor/rules/profile-header-full-template-deferred.mdc`.

    @State private var refreshToken = UUID()

    @State private var remoteWardrobes: [VisibleWardrobe] = []
    @State private var selectedRemoteWardrobe: VisibleWardrobe?
    @State private var isLoadingRemoteWardrobes = false
    @State private var remoteWardrobesError: String?
    @State private var showRemoteWardrobesSheet = false
    @State private var selectedRemoteWardrobeTab: String = "Closet"
    @State private var viewedUserFollowingCount: Int?
    @State private var viewedUserFollowersCount: Int?
    @State private var isFriendWithViewedUser = false
    /// Accepted outgoing edge: current user → viewed user.
    @State private var isFollowingViewedUser = false
    /// Reciprocal accepted edges both ways.
    @State private var isMutualFriendWithViewedUser = false
    @State private var showRemoveFriendAlert = false
    @State private var isUpdatingFriendship = false
    @State private var showOtherUserProfileOptionsDialog = false
    @State private var canShowRedress = false
    @State private var isRedressOutfitPresented = false
    @State private var redressPreselectedEventBinding: RedressEventBinding? = nil
    /// Bumps other-user upcoming schedule reload after Redress send.
    @State private var remoteUpcomingRefreshID = UUID()
    /// Reloads own-profile pending event invites after accept/decline.
    @State private var pendingInvitesRefreshID = UUID()
    /// Optimistic pending flags until `get_redress_target_events` returns.
    @State private var optimisticPendingRedressEventIds: Set<UUID> = []
    @State private var remoteGridRefreshToken = UUID()
    @State private var remoteGridPreferredTab = "Items"
    @State private var ownEmptyGridPreferredTab = "Items"
    /// Calendar nested scroll uses Items/Outfits pager API; only the Items page is shown.
    @State private var ownCalendarNestedTab = "Items"
    @State private var otherUserCalendarNestedTab = "Items"
    // Own / other-user section tabs (WARDROBE default).
    @State private var otherUserContentTab = "WARDROBE"
    @State private var ownProfileContentTab = "WARDROBE"
    /// Child context for OOTD “saved as items” preview draft (discarded on pop).
    @State private var ootdOutfitPreviewContext: NSManagedObjectContext?
    @State private var showProfileOotdFullScreen = false
    @State private var profileOotdFullscreenCollage: UIImage?
    @State private var profileOotdFullscreenWorn: UIImage?
    @State private var profileOotdFullscreenPage = 0
    @State private var lastOwnFriendshipRefreshAt: Date?

    private var isViewingOtherUser: Bool {
        guard let viewedProfile else { return false }
        return viewedProfile.userId != authSession.userId
    }

    private var remoteClosets: [VisibleWardrobe] {
        remoteWardrobes.filter { $0.wardrobeType == "closet" }
    }

    private var remoteWishlists: [VisibleWardrobe] {
        remoteWardrobes.filter { $0.wardrobeType == "wishlist" }
    }

    /// Closets a friend would see on this profile (public or friends) — earliest `createdAt` first via fetch order.
    private var friendVisibleUserClosets: [Wardrobe] {
        userClosets.filter { $0.wardrobeVisibility != .private }
    }

    /// Wishlists a friend would see on this profile (public or friends).
    private var friendVisibleUserWishlists: [Wardrobe] {
        userWishlists.filter { $0.wardrobeVisibility != .private }
    }

    /// Same order a friend sees: first public/friends closet, else first public/friends wishlist.
    private var preferredFriendVisibleProfileWardrobe: Wardrobe? {
        friendVisibleUserClosets.first ?? friendVisibleUserWishlists.first
    }

    /// First visible closet (public, or friends when RPC includes it), else first visible wishlist — earliest `createdAt`.
    private var preferredRemoteProfileWardrobe: VisibleWardrobe? {
        earliestCreatedRemoteWardrobe(in: remoteClosets)
            ?? earliestCreatedRemoteWardrobe(in: remoteWishlists)
    }

    private func earliestCreatedRemoteWardrobe(in wardrobes: [VisibleWardrobe]) -> VisibleWardrobe? {
        wardrobes.sorted { lhs, rhs in
            switch (lhs.createdAt, rhs.createdAt) {
            case let (l?, r?):
                if l != r { return l < r }
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            case (_?, nil):
                return true
            case (nil, _?):
                return false
            case (nil, nil):
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
        }.first
    }

    // Filter user profiles by current user (if authenticated)
    private var userProfiles: [UserProfile] {
        guard let userId = authSession.userId?.uuidString else {
            return []
        }
        return allUserProfiles.filter { $0.userId == userId }
    }
    
    // Get profile from fetched results (observes Core Data changes)
    private var userProfile: UserProfile? {
        userProfiles.first
    }

    private var currentUserId: String? {
        authSession.userId?.uuidString
    }

    private var userClosets: [Wardrobe] {
        guard let uid = currentUserId else { return [] }
        return allActiveWardrobes.filter { wardrobe in
            (wardrobe.type ?? "").lowercased() == "closet" && wardrobe.userId == uid
        }
    }

    private var userWishlists: [Wardrobe] {
        guard let uid = currentUserId else { return [] }
        return allActiveWardrobes.filter { wardrobe in
            (wardrobe.type ?? "").lowercased() == "wishlist" && wardrobe.userId == uid
        }
    }
    
    // MARK: - Helper Functions
    
    private func itemsForWardrobeType(_ wardrobeType: String) -> [Item] {
        // Same baseline inclusion as ItemGridView.fetchItems (no attribute filters): userId, not draft, not soft-deleted, wardrobe type match.
        var uniqueItems: [UUID: Item] = [:]
        guard let uid = currentUserId else { return [] }

        for item in allItems {
            guard item.userId == uid else { continue }
            guard itemIncludedLikeItemGrid(item) else { continue }

            guard let wardrobes = item.wardrobes as? Set<Wardrobe>,
                  wardrobes.contains(where: { ($0.type ?? "").lowercased() == wardrobeType.lowercased() }) else {
                continue
            }
            
            // Use item ID to ensure uniqueness (each item only counted once)
            if let itemId = item.id {
                uniqueItems[itemId] = item
            }
        }
        
        return Array(uniqueItems.values)
    }
    
    private func totalValueForWardrobeType(_ wardrobeType: String) -> Decimal {
        // Sum all items for the specified wardrobe type, treating items without prices as 0
        let items = itemsForWardrobeType(wardrobeType)
        return items.reduce(Decimal(0)) { total, item in
            guard let price = item.price,
                  let amount = price.amount else {
                return total // Items without prices contribute 0
            }
            // Convert NSDecimalNumber to Decimal
            let decimalAmount = amount as Decimal
            return total + decimalAmount
        }
    }
    
    private func formattedValueForWardrobeType(_ wardrobeType: String) -> String {
        let totalValue = totalValueForWardrobeType(wardrobeType)
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = "USD"
        formatter.maximumFractionDigits = 2
        return formatter.string(from: totalValue as NSDecimalNumber) ?? "$0.00"
    }
    
    // MARK: - Computed Properties
    
    private var totalClosetValue: Decimal {
        totalValueForWardrobeType("closet")
    }
    
    private var formattedTotalValue: String {
        formattedValueForWardrobeType("closet")
    }
    
    private var totalWishlistValue: Decimal {
        totalValueForWardrobeType("wishlist")
    }
    
    private var formattedWishlistValue: String {
        formattedValueForWardrobeType("wishlist")
    }
    
    // MARK: - User Profile Data from Core Data
    
    private var profileRepository: UserProfileRepository {
        UserProfileRepository(context: viewContext)
    }
    
    private var username: String? {
        userProfile?.username
    }
    
    private var currentDisplayName: String? {
        userProfile?.displayName
    }

    // TODO: Revisit profile style tags — UI removed for now; keep ProfileStyleTag model / sync for a later pass.
    // private var currentStyleTagLabels: [String] {
    //     userProfile?.profileStyleTags.map(\.rawValue) ?? []
    // }

    private var profileNavigationTitle: String {
        appCapabilities.tier == .testflight ? "Info" : "Profile"
    }

    private var profileUsernameText: String {
        if isViewingOtherUser, let viewedProfile {
            return sanitizeUsername(viewedProfile.username)
        }
        let raw = (username ?? supabaseService.cachedUsername ?? "username")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return sanitizeUsername(raw)
    }

    private func sanitizeUsername(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("@") {
            return String(trimmed.dropFirst())
        }
        return trimmed
    }

    private var profileScreenNavigationTitle: String {
        if isViewingOtherUser {
            return profileUsernameText
        }
        if appCapabilities.showsWishlistTab {
            return profileUsernameText
        }
        return profileNavigationTitle
    }

    /// Header avatar uses the same remote URL + initials pattern as friend lists.
    private var profileForAvatar: PublicUserProfile? {
        if isViewingOtherUser, let viewedProfile {
            return viewedProfile
        }
        guard let uid = authSession.userId else { return nil }
        return PublicUserProfile(
            userId: uid,
            username: username ?? supabaseService.cachedUsername ?? "",
            displayName: currentDisplayName,
            avatarUrl: userProfile?.storedProfileAvatarURL
        )
    }

    /// Stable identity for forcing image reload when the avatar URL changes (upload/remove).
    private var avatarHeaderViewIdentity: String {
        if isViewingOtherUser {
            return viewedProfile?.avatarUrl ?? viewedProfile?.userId.uuidString ?? "other"
        }
        return userProfile?.storedProfileAvatarURL ?? ""
    }
    
    private var followingCount: Int { supabaseService.cachedFollowingCount ?? 0 }
    private var followersCount: Int { supabaseService.cachedFollowersCount ?? 0 }

    private var displayedFollowingCount: Int {
        if isViewingOtherUser {
            return viewedUserFollowingCount ?? 0
        }
        return followingCount
    }

    private var displayedFollowersCount: Int {
        if isViewingOtherUser {
            return viewedUserFollowersCount ?? 0
        }
        return followersCount
    }

    private var displayedProfileUserId: UUID? {
        viewedProfile?.userId ?? authSession.userId
    }
    
    /// Items linked to this wardrobe that ItemGridView would show with no extra filters (userId, not draft, not soft-deleted).
    private func nonDraftItemCount(for wardrobe: Wardrobe) -> Int {
        guard let uid = currentUserId else { return 0 }
        guard let set = wardrobe.items as? Set<Item> else { return 0 }
        return set.filter { item in
            item.userId == uid && itemIncludedLikeItemGrid(item)
        }.count
    }

    /// Mirrors ItemGridView base predicates: `isDraft != YES`, `isSoftDeleted != YES OR nil`.
    private func itemIncludedLikeItemGrid(_ item: Item) -> Bool {
        if item.value(forKey: "isDraft") as? Bool == true { return false }
        if item.value(forKey: "isSoftDeleted") as? Bool == true { return false }
        return true
    }

    private var profileWardrobeNavigationTitle: String {
        selectedProfileWardrobe?.name ?? "Wardrobes"
    }

    private func setInitialProfileWardrobe() {
        guard currentUserId != nil else { return }

        if let selected = selectedProfileWardrobe {
            let stillValid = userClosets.contains(where: { $0.objectID == selected.objectID })
                || userWishlists.contains(where: { $0.objectID == selected.objectID })
            if !stillValid {
                selectedProfileWardrobe = nil
            }
        }

        if selectedProfileWardrobe == nil {
            selectedProfileWardrobe = preferredFriendVisibleProfileWardrobe
        }
    }

    private func presentNotificationsIfRequestedFromPush() {
        guard deepLinkRouter.shouldOpenNotifications, !isViewingOtherUser else { return }
        appendProfileRoute(.notifications)
        deepLinkRouter.consumeOpenNotifications()
        PushNotificationService.shared.clearBadge()
    }

    private func appendProfileRoute(_ route: ProfileRoute) {
        tabBarHideState.shouldHideTabBar = true
        if ownsNavigationStack {
            navigationPath.append(route)
        } else {
            sharedNavigationPath?.wrappedValue.append(route)
        }
    }

    /// Avoid hammering the server (and remounting UI) on every Profile tab return.
    private func refreshOwnFriendshipStateIfStale() async {
        let now = Date()
        if let last = lastOwnFriendshipRefreshAt, now.timeIntervalSince(last) < 30 {
            return
        }
        lastOwnFriendshipRefreshAt = now
        await supabaseService.refreshOwnFriendshipStateFromServer()
    }

    private func syncProfileWardrobeSheetTabToSelection() {
        if (selectedProfileWardrobe?.type ?? "").lowercased() == "wishlist" {
            selectedProfileWardrobeTab = "Wishlist"
        } else {
            selectedProfileWardrobeTab = "Closet"
        }
    }

    private func selectProfileWardrobe(_ wardrobe: Wardrobe) {
        if selectedProfileWardrobe?.objectID != wardrobe.objectID {
            profileFilterModel.clearAll()
            profileOutfitFilterModel.clearAll()
            navigationPath = NavigationPath()
        }
        selectedProfileWardrobe = wardrobe
        showWardrobesSheet = false
    }
    
    private func wardrobeItemCountLabel(for wardrobe: Wardrobe) -> String {
        let n = nonDraftItemCount(for: wardrobe)
        return n == 1 ? "1 item" : "\(n) items"
    }

    /// Closet / wishlist picker + lists — shown in the Wardrobes sheet (production only).
    /// Owner sees every wardrobe, including private; other-user profiles stay friend-visible only.
    private var profileWardrobesSheetContent: some View {
        VStack(spacing: 0) {
            SelectionPanelHeader(title: "Wardrobes") {
                Picker("", selection: $selectedProfileWardrobeTab) {
                    Text("Closet (\(userClosets.count))")
                        .tag("Closet")
                    Text("Wishlist (\(userWishlists.count))")
                        .tag("Wishlist")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            Group {
                if selectedProfileWardrobeTab == "Closet" {
                    profileWardrobePage(wardrobes: userClosets, emptyNoun: "closets")
                } else {
                    profileWardrobePage(wardrobes: userWishlists, emptyNoun: "wishlists")
                }
            }
        }
    }

    private var profileWardrobesSheet: some View {
        profileWardrobesSheetContent
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
    }
    
    @ViewBuilder
    private func profileWardrobePage(wardrobes: [Wardrobe], emptyNoun: String) -> some View {
        List {
            if wardrobes.isEmpty {
                Text("No \(emptyNoun) yet")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .listRowInsets(EdgeInsets(top: 12, leading: 20, bottom: 12, trailing: 20))
            } else {
                ForEach(wardrobes, id: \.objectID) { wardrobe in
                    Button {
                        selectProfileWardrobe(wardrobe)
                    } label: {
                        HStack(spacing: 8) {
                            HStack(spacing: 6) {
                                Image(systemName: wardrobe.wardrobeVisibility.iconName)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .accessibilityLabel(wardrobe.wardrobeVisibility.menuLabel)

                                Text(wardrobe.name ?? "Untitled")
                                    .fontWeight(selectedProfileWardrobe?.objectID == wardrobe.objectID ? .bold : .regular)
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                            }

                            Spacer(minLength: 8)

                            Text(wardrobeItemCountLabel(for: wardrobe))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)

                            if selectedProfileWardrobe?.objectID == wardrobe.objectID {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(.blue)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                }
            }
        }
        .listStyle(.plain)
    }

    private var shouldHideTabBar: Bool {
        isViewingOtherUser
            || isRedressOutfitPresented
            || isProfileItemGridInSelectionMode
            || isProfileGridDetailNavigationActive
            || (ownsNavigationStack && !navigationPath.isEmpty)
    }

    /// Own-profile tabbed root fills the screen and owns nav toolbar items (stable across WARDROBE/CALENDAR).
    private var profileItemGridOwnsNavigationToolbar: Bool {
        !isViewingOtherUser
            && appCapabilities.tier != .testflight
            && appCapabilities.showsWishlistTab
    }

    var body: some View {
        // Own profile tab owns the stack. Nested profiles (Friends / Users / Redress)
        // must join that stack — a second NavigationStack orphans Friends and makes
        // Back from item detail jump to the root profile.
        if ownsNavigationStack {
            // Single stack for the Profile tab. Nested other-user profiles join this
            // stack — do not wrap Profile content in another NavigationStack.
            NavigationStack(path: $navigationPath) {
                profileWithPresentations
                    .navigationDestination(for: ProfileRoute.self) { route in
                        profileRouteDestination(route)
                    }
            }
        } else {
            profileWithPresentations
        }
    }

    /// `true` only for the Profile tab root (`viewedProfile == nil`).
    private var ownsNavigationStack: Bool {
        viewedProfile == nil
    }

    private var profileWithPresentations: some View {
        profileWithLifecycle
            .alert("Photo", isPresented: avatarUploadErrorPresented) {
                Button("OK", role: .cancel) { avatarUploadError = nil }
            } message: {
                Text(avatarUploadError ?? "")
            }
            .sheet(isPresented: $isProfileLibraryPickerPresented) {
                profileLibraryPickerSheet
            }
            .fullScreenCover(isPresented: $showProfileOotdFullScreen) {
                OutfitFullScreenView(
                    collageImage: profileOotdFullscreenCollage,
                    wornImage: profileOotdFullscreenWorn,
                    selectedPageIndex: $profileOotdFullscreenPage,
                    isPresented: $showProfileOotdFullScreen
                )
            }
            .toolbar {
                if isViewingOtherUser {
                    otherUserProfileToolbar()
                } else if !profileItemGridOwnsNavigationToolbar {
                    profileNavigationToolbar()
                }
            }
            // Keyboard must not resize/push the nested profile scroll (Cancel jump).
            .ignoresSafeArea(isViewingOtherUser ? .keyboard : [])
            .toolbar(shouldHideTabBar ? .hidden : .automatic, for: .tabBar)
            .onAppear {
                tabBarHideState.shouldHideTabBar = shouldHideTabBar
            }
            .onChange(of: navigationPath.count) { _, count in
                if count == 0 {
                    isProfileGridDetailNavigationActive = false
                }
                tabBarHideState.shouldHideTabBar = shouldHideTabBar
                if !isViewingOtherUser {
                    refreshToken = UUID()
                }
            }
            .confirmationDialog(
                "Profile",
                isPresented: $showOtherUserProfileOptionsDialog,
                titleVisibility: .visible
            ) {
                Button("Block User", role: .destructive) {}
                Button("Report User", role: .destructive) {}
                Button("Cancel", role: .cancel) {}
            }
            .sheet(isPresented: wardrobesSheetPresented) {
                profileWardrobesSheet
            }
            .sheet(isPresented: $showRemoteWardrobesSheet) {
                remoteWardrobesSheet
            }
            .alert("Remove Friend?", isPresented: $showRemoveFriendAlert) {
                Button("Cancel", role: .cancel) {}
                Button("Remove Friend", role: .destructive) {
                    Task { await removeFriendshipWithViewedUser() }
                }
            } message: {
                Text("Are you sure you want to remove this friend?")
            }
    }

    private var profileWithLifecycle: some View {
        profileWithDestinations
            .task(id: authSession.userId) {
                guard !isViewingOtherUser else { return }
                await bootstrapProfileIfNeeded()
            }
            .task(id: viewedProfile?.userId) {
                guard isViewingOtherUser, appCapabilities.enablesCloudSync else { return }
                otherUserContentTab = "WARDROBE"
                hydrateOtherUserProfileFromCacheIfNeeded()
                async let wardrobes: Void = loadRemoteWardrobes()
                async let social: Void = loadViewedUserSocialMetadata()
                async let redress: Void = loadRedressAvailability()
                _ = await (wardrobes, social, redress)
            }
            .onAppear(perform: handleProfileAppear)
            .onChange(of: deepLinkRouter.shouldOpenNotifications) { _, open in
                guard open else { return }
                presentNotificationsIfRequestedFromPush()
            }
            .onChange(of: authSession.userId) { _, newId in
                handleAuthUserIdChange(newId)
            }
            .onChange(of: userProfiles.count) { _ in
                viewContext.refreshAllObjects()
            }
            .onChange(of: userProfile?.displayName) { _ in
                viewContext.refreshAllObjects()
            }
            .onChange(of: userProfile?.username) { _ in
                viewContext.refreshAllObjects()
            }
    }

    @ViewBuilder
    private func profileRouteDestination(_ route: ProfileRoute) -> some View {
        switch route {
        case .wardrobeStats:
            WardrobeStatsView()
        case .ownedItem(let uriString):
            if let item = managedProfileItem(forURI: uriString) {
                ItemDetailView(item: item, isReadOnly: false)
                    .environment(\.managedObjectContext, viewContext)
            } else {
                Text("Item unavailable")
            }
        case .ownedOutfit(let uriString):
            profileOwnedOutfitDestination(uriString: uriString)
        case .settings:
            SettingsView(navigationPath: $navigationPath)
        case .attributePreferences:
            AttributePreferencesView(navigationPath: $navigationPath)
        case .categoryVisibility:
            CategoryVisibilityView()
        case .colorVisibility:
            ColorVisibilityView()
        case .seasonVisibility:
            SeasonVisibilityView()
        case .developerSettings:
            DeveloperSettingsView(navigationPath: $navigationPath)
        case .developerSignIn:
            SignInView()
        case .developerRegister:
            RegisterView()
        case .eventDetailLayoutPrototype:
            EventDetailLayoutPrototypeView()
        case .notifications:
            NotificationsView(
                tabBarHideState: tabBarHideState,
                navigationPath: $navigationPath
            )
        case .eventInvite(let eventId):
            EventInviteeView(
                eventId: eventId,
                tabBarHideState: tabBarHideState,
                onResolved: {
                    pendingInvitesRefreshID = UUID()
                }
            )
        case .users:
            UsersView(tabBarHideState: tabBarHideState, navigationPath: $navigationPath)
        case .friends(let userId, let friendsCount, let followersCount, let followingCount, let initialSegment):
            FriendsView(
                userId: userId,
                friendsCount: friendsCount,
                followersCount: followersCount,
                followingCount: followingCount,
                initialSegment: initialSegment,
                tabBarHideState: tabBarHideState,
                navigationPath: $navigationPath
            )
        case .friendsList(let userId):
            FriendsView(
                userId: userId,
                friendsCount: displayedFriendsCount,
                followersCount: displayedFollowersCount,
                followingCount: displayedFollowingCount,
                initialSegment: .friends,
                tabBarHideState: tabBarHideState,
                navigationPath: $navigationPath
            )
        case .editProfile:
            EditProfileView()
        case .otherUser(let profile):
            ProfileView(
                viewedProfile: profile,
                sharedTabBarHideState: tabBarHideState,
                sharedNavigationPath: $navigationPath
            )
        case .readOnlyItem(let destination):
            ReadOnlyItemDetailView(
                ownerUserId: destination.ownerUserId,
                wardrobeId: destination.wardrobeId,
                itemSummary: destination.item,
                wardrobeType: destination.wardrobeType,
                ownerProfile: destination.ownerProfile ?? PublicUserProfile(
                    userId: destination.ownerUserId,
                    username: supabaseService.cachedUsername ?? "",
                    displayName: nil
                ),
                tabBarHideState: tabBarHideState,
                navigationPath: $navigationPath
            )
        case .readOnlyOutfit(let ownerUserId, let wardrobeId, let outfit, let wardrobeType, let ownerProfile):
            if outfit.isPendingSuggestion {
                RedressDetailView(
                    recipientUserId: ownerUserId,
                    wardrobeId: wardrobeId,
                    suggestionSummary: outfit,
                    viewerRole: .submitter,
                    onSuggestionResolved: {
                        supabaseService.invalidateWardrobeGridOutfitsCache(forUserId: ownerUserId)
                    },
                    counterpartUsername: ownerProfile?.username,
                    counterpartDisplayName: ownerProfile?.displayName,
                    backButtonTitle: ownerProfile?.username
                )
            } else {
                ReadOnlyOutfitDetailView(
                    ownerUserId: ownerUserId,
                    wardrobeId: wardrobeId,
                    outfitSummary: outfit,
                    wardrobeType: wardrobeType,
                    ownerProfile: ownerProfile,
                    tabBarHideState: tabBarHideState,
                    navigationPath: $navigationPath
                )
            }
        case .itemRedress(let destination):
            OutfitAddView(
                redressRecipient: destination.recipient,
                preselectedItem: destination.item,
                preselectedWardrobeType: destination.wardrobeType,
                preselectedWardrobeId: destination.wardrobeId,
                sessionID: destination.id
            )
            .id(destination.id)
        case .itemFilter:
            ItemFilterView(
                filterModel: profileFilterModel,
                tabBarHideState: tabBarHideState,
                wardrobeType: (selectedProfileWardrobe?.type ?? "closet").lowercased(),
                attributesReadOnly: true,
                selectedWardrobe: selectedProfileWardrobe
            )
        case .outfitFilter:
            OutfitFilterView(
                filterModel: profileOutfitFilterModel,
                wardrobeType: (selectedProfileWardrobe?.type ?? "closet").lowercased(),
                attributesReadOnly: true,
                selectedWardrobe: selectedProfileWardrobe
            )
        case .pendingRedress(let destination):
            RedressDetailView(
                recipientUserId: destination.recipientUserId,
                wardrobeId: destination.wardrobeId,
                suggestionSummary: destination.suggestionSummary,
                viewerRole: destination.viewerRole,
                onSuggestionResolved: {
                    NotificationCenter.default.post(
                        name: Notification.Name("Closet.PendingRedressResolved"),
                        object: nil
                    )
                },
                backButtonTitle: supabaseService.cachedUsername ?? "Profile"
            )
            .toolbar(.hidden, for: .tabBar)
            .onAppear { tabBarHideState.shouldHideTabBar = true }
        case .profileOotdItems(let uriString):
            if let event = managedProfileEvent(forURI: uriString) {
                EventIndividualItemSelection(
                    event: event,
                    navigationPath: $navigationPath,
                    initialWardrobe: nil,
                    deleteEmptyOotdDraftOnDismiss: !EventTripDayWardrobe.hasWardrobeContent(event),
                    onItemsFilter: {
                        navigationPath.append(ProfileRoute.profileOotdItemsFilter)
                    },
                    onOutfitsFilter: {
                        navigationPath.append(ProfileRoute.profileOotdOutfitsFilter)
                    }
                )
                .environment(\.managedObjectContext, viewContext)
                .environmentObject(profileEventItemsDraft)
                .id(event.objectID)
            } else {
                Text("Event unavailable")
            }
        case .profileOotdItemsFilter:
            ItemFilterView(
                filterModel: profileEventItemsDraft.itemFilterModel,
                tabBarHideState: profileEventItemsDraft.tabBarHideState,
                wardrobeType: "closet",
                selectedWardrobe: profileEventItemsDraft.selectedWardrobe
            )
        case .profileOotdOutfitsFilter:
            OutfitFilterView(
                filterModel: profileEventItemsDraft.outfitFilterModel,
                wardrobeType: "closet",
                selectedWardrobe: profileEventItemsDraft.selectedWardrobe
            )
        }
    }

    private func managedProfileEvent(forURI uriString: String) -> Event? {
        guard let url = URL(string: uriString),
              let objectID = viewContext.persistentStoreCoordinator?.managedObjectID(forURIRepresentation: url) else {
            return nil
        }
        return try? viewContext.existingObject(with: objectID) as? Event
    }

    private func managedProfileItem(forURI uriString: String) -> Item? {
        guard let url = URL(string: uriString),
              let objectID = viewContext.persistentStoreCoordinator?.managedObjectID(forURIRepresentation: url) else {
            return nil
        }
        return try? viewContext.existingObject(with: objectID) as? Item
    }

    private func quickAddProfileOotd(for date: Date) {
        let day = Calendar.current.startOfDay(for: date)
        let event = Event(context: viewContext)
        event.id = UUID()
        event.userId = authSession.userId?.uuidString
        event.eventVisibility = .private
        event.startDate = day
        event.endDate = day
        event.date = day
        event.name = Event.ootdDisplayName
        event.theme = Event.ootdThemeMarker
        event.timestamp = Date()
        setCreatedAndUpdatedAt(event)

        do {
            try viewContext.obtainPermanentIDs(for: [event])
            try viewContext.save()
        } catch {
            print("⚠️ Failed to create OOTD draft: \(error.localizedDescription)")
            return
        }

        appendProfileRoute(.profileOotdItems(eventURI: event.objectID.uriRepresentation().absoluteString))
        refreshToken = UUID()
    }

    /// Opens wardrobe selection for an existing day OOTD so the user can change what they’re wearing.
    private func replaceProfileOotd(_ event: Event) {
        guard event.isOutfitOfTheDay else { return }
        if event.objectID.isTemporaryID {
            do {
                try viewContext.obtainPermanentIDs(for: [event])
                try viewContext.save()
            } catch {
                print("⚠️ Failed to prepare OOTD for replace: \(error.localizedDescription)")
                return
            }
        }
        appendProfileRoute(.profileOotdItems(eventURI: event.objectID.uriRepresentation().absoluteString))
    }

    /// Upcoming schedule empty wardrobe: same items/outfit picker as OOTD replace / Event Add wearing.
    private func openUpcomingEventWardrobeSelection(_ event: Event, wardrobeDay: Date) {
        let target: Event
        if event.spansMultipleCalendarDays {
            guard let userId = event.userId ?? authSession.userId?.uuidString, !userId.isEmpty else { return }
            guard let dayEvent = EventTripDayWardrobe.dayOOTD(
                forParent: event,
                day: wardrobeDay,
                userId: userId,
                in: viewContext,
                createIfNeeded: true
            ) else { return }
            dayEvent.eventVisibility = event.eventVisibility
            target = dayEvent
        } else {
            target = event
        }

        if target.objectID.isTemporaryID {
            do {
                try viewContext.obtainPermanentIDs(for: [target])
                try viewContext.save()
            } catch {
                print("⚠️ Failed to prepare event for wardrobe selection: \(error.localizedDescription)")
                return
            }
        }

        appendProfileRoute(.profileOotdItems(eventURI: target.objectID.uriRepresentation().absoluteString))
    }

    /// OOTD cell “View Outfit”: full-screen collage/worn (same as Outfit Detail hero tap).
    @MainActor
    private func openProfileOotdOutfit(_ event: Event) {
        discardOotdOutfitPreviewContext()
        profileOotdFullscreenCollage = nil
        profileOotdFullscreenWorn = nil
        profileOotdFullscreenPage = 0

        var collage = event.ootdFullScreenCollageImage
        let worn = event.ootdFullScreenWornImage

        // Items-only OOTD: build a temporary auto-grid collage when no outfit image exists.
        if collage == nil || (event.primaryOotdOutfit?.image == nil && !EventTripDayWardrobe.looseItems(on: event).isEmpty) {
            let items = EventTripDayWardrobe.looseItems(on: event)
            if !items.isEmpty,
               let userId = event.userId ?? authSession.userId?.uuidString,
               !userId.isEmpty {
                let child = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
                child.parent = viewContext
                child.automaticallyMergesChangesFromParent = true
                let childItems = items.compactMap { item -> Item? in
                    try? child.existingObject(with: item.objectID) as? Item
                }
                if let draft = OutfitAutoGridMaterializer.draftAutoGridOutfit(
                    from: childItems,
                    userId: userId,
                    in: child
                ),
                   let data = draft.image,
                   let uiImage = UIImage(data: data) {
                    collage = uiImage
                }
                child.rollback()
            }
        }

        guard collage != nil || worn != nil else { return }
        profileOotdFullscreenCollage = collage
        profileOotdFullscreenWorn = worn
        showProfileOotdFullScreen = true
    }

    private func discardOotdOutfitPreviewContext() {
        guard let child = ootdOutfitPreviewContext else { return }
        child.rollback()
        ootdOutfitPreviewContext = nil
    }

    @ViewBuilder
    private func profileOwnedOutfitDestination(uriString: String) -> some View {
        let moc = ootdOutfitPreviewContext ?? viewContext
        if let outfit = managedProfileOutfit(forURI: uriString, in: moc) {
            OutfitDetailView(outfit: outfit, isReadOnly: false)
                .environment(\.managedObjectContext, moc)
                .id(outfit.objectID)
                .onDisappear {
                    guard let child = ootdOutfitPreviewContext else { return }
                    if outfit.isDraft == true {
                        child.rollback()
                    }
                    ootdOutfitPreviewContext = nil
                }
        } else {
            Text("Outfit unavailable")
                .onAppear { discardOotdOutfitPreviewContext() }
        }
    }

    private func managedProfileOutfit(
        forURI uriString: String,
        in context: NSManagedObjectContext
    ) -> Outfit? {
        guard let url = URL(string: uriString),
              let objectID = context.persistentStoreCoordinator?.managedObjectID(forURIRepresentation: url) else {
            return nil
        }
        return try? context.existingObject(with: objectID) as? Outfit
    }

    private var profileWithDestinations: some View {
        // Nested other-user profiles join the root NavigationStack — do not re-register
        // root path destinations or they fight Friends → profile.
        Group {
            if ownsNavigationStack {
                profileNavigationChrome
            } else {
                profileNavigationChrome
                    .navigationDestination(isPresented: $isRedressOutfitPresented) {
                        redressOutfitDestination
                    }
            }
        }
    }

    private var profileNavigationChrome: some View {
        profileRootStack
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(UIColor.systemBackground))
            .navigationTitle(profileScreenNavigationTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Color(UIColor.systemBackground), for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar(.visible, for: .navigationBar)
            .modifier(NavigationBarHairlineHidden(backgroundColor: UIColor.systemBackground))
    }

    @ViewBuilder
    private var redressOutfitDestination: some View {
        if let profile = viewedProfile {
            OutfitAddView(
                redressRecipient: profile,
                preselectedWardrobeType: selectedRemoteWardrobe?.wardrobeType ?? "closet",
                preselectedWardrobeId: selectedRemoteWardrobe?.id,
                preselectedEventBinding: redressPreselectedEventBinding
            ) {
                let sentBinding = redressPreselectedEventBinding
                if let eventId = sentBinding?.eventId {
                    optimisticPendingRedressEventIds.insert(eventId)
                }
                if let ownerId = viewedProfile?.userId {
                    supabaseService.invalidateWardrobeGridOutfitsCache(forUserId: ownerId)
                }
                remoteGridRefreshToken = UUID()
                remoteGridPreferredTab = "Outfits"
                remoteUpcomingRefreshID = UUID()
                redressPreselectedEventBinding = nil
            }
        }
    }

    private var profileLibraryPickerSheet: some View {
        ImagePicker(
            image: $profilePickerImage,
            sourceType: $profileImagePickerSource,
            allowsEditing: true,
            usesProfileCrop: true
        ) { image in
            isProfileLibraryPickerPresented = false
            guard let image else { return }
            Task { await uploadProfileAvatarFromLibrary(image) }
        }
    }

    private func handleProfileAppear() {
        if isViewingOtherUser {
            hydrateOtherUserProfileFromCacheIfNeeded()
        } else if appCapabilities.showsWishlistTab {
            if let uid = authSession.userId {
                try? WardrobeBootstrap.ensureDefaultWardrobes(for: uid, in: viewContext)
            }
            setInitialProfileWardrobe()
        } else {
            selectedProfileWardrobeTab = "Closet"
        }
        presentNotificationsIfRequestedFromPush()
        if !isViewingOtherUser, appCapabilities.enablesFriendsAndSharing {
            Task { await refreshOwnFriendshipStateIfStale() }
        }
    }

    private func handleAuthUserIdChange(_ newId: UUID?) {
        if newId == nil {
            didBootstrapProfileFromServerForUserId = nil
            selectedProfileWardrobe = nil
        } else if appCapabilities.showsWishlistTab {
            setInitialProfileWardrobe()
        }
    }

    @ViewBuilder
    private var profileRootStack: some View {
        if isViewingOtherUser {
            otherUserProfileContent
        } else if appCapabilities.tier == .testflight {
            HowToTipsCarousel(
                currentPage: $profileHowToPage,
                pages: HowToPage.testFlightPages(displayName: currentDisplayName)
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal)
        } else if appCapabilities.showsWishlistTab {
            ownProfileTabbedRoot
        } else {
            ownProfileTopChrome
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    private var avatarUploadErrorPresented: Binding<Bool> {
        Binding(
            get: { avatarUploadError != nil },
            set: { if !$0 { avatarUploadError = nil } }
        )
    }

    private var wardrobesSheetPresented: Binding<Bool> {
        Binding(
            get: { appCapabilities.showsWishlistTab && showWardrobesSheet },
            set: { showWardrobesSheet = $0 }
        )
    }

    @ViewBuilder
    private var profileHeaderSection: some View {
        VStack(spacing: 0) {
            if isViewingOtherUser {
                otherUserTopChrome
            } else {
                ownProfileTopChrome
            }
        }
    }

    /// Avatar/actions + WARDROBE/CALENDAR tabs.
    /// Keep height identical across tabs — wardrobe gap under the underline lives in sticky chrome
    /// so switching to CALENDAR doesn’t remasure/jump the collapsing header.
    private var ownProfileTopChrome: some View {
        VStack(spacing: 0) {
            ownProfileHeaderSection
            profileSectionTabBar(selectedTab: $ownProfileContentTab)
        }
    }

    /// Other-user: header (share + counts) → Redress → WARDROBE/CALENDAR tabs (parity with own).
    private var otherUserTopChrome: some View {
        VStack(spacing: 0) {
            otherUserProfileHeaderSection
            if appCapabilities.enablesFriendsAndSharing {
                otherUserRedressButton
                    .padding(.horizontal)
                    .padding(.bottom, Self.otherUserHeaderActionsVerticalSpacing)
            }
            profileSectionTabBar(selectedTab: $otherUserContentTab)
        }
    }

    /// Own profile: one nested-scroll leaf owns the toolbar. WARDROBE/CALENDAR only swaps
    /// sticky + under-tab content inside that leaf (collapsing header stays mounted).
    private var ownProfileTabbedRoot: some View {
        Group {
            if let selectedWardrobe = selectedProfileWardrobe {
                ItemGridView(
                    filterModel: profileFilterModel,
                    outfitFilterModel: profileOutfitFilterModel,
                    wardrobeType: (selectedWardrobe.type ?? "closet").lowercased(),
                    selectedWardrobe: selectedWardrobe,
                    isReadOnly: true,
                    showsProfilePendingRedressSuggestions: true,
                    isInSelectionMode: $isProfileItemGridInSelectionMode,
                    isDetailNavigationActive: $isProfileGridDetailNavigationActive,
                    isTabActionsBarVisible: $isProfileFilterActionsVisible,
                    onOpenItemFilter: {
                        appendProfileRoute(.itemFilter)
                    },
                    onOpenOutfitFilter: {
                        appendProfileRoute(.outfitFilter)
                    },
                    onOpenPendingRedress: { destination in
                        appendProfileRoute(.pendingRedress(destination))
                    },
                    onOpenProfileReadOnlyItem: { destination in
                        appendProfileRoute(.readOnlyItem(destination))
                    },
                    tabBarHideState: tabBarHideState,
                    queueCoordinator: itemAddQueueCoordinator,
                    profileCollapsingHeader: {
                        ownProfileTopChrome
                    },
                    profileStickyPrefix: {
                        // Spacer under tab underline so wardrobe button isn’t flush (sticky-only;
                        // must not live in collapsing header or CALENDAR remasure jumps).
                        VStack(spacing: 0) {
                            Color.clear
                                .frame(height: Self.wardrobeTabUnderlineSpacing)
                                .accessibilityHidden(true)
                            profileWardrobeBar
                        }
                    },
                    profileSectionContentTab: $ownProfileContentTab,
                    profileCalendarPage: {
                        ownProfileCalendarBody
                    }
                )
                .id(selectedWardrobe.objectID)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            } else {
                ownProfileEmptyPublicWardrobesContent
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // Leaf that fills the nav stack owns toolbar (nested UIKit scroll otherwise wins).
        .toolbar {
            if !isProfileItemGridInSelectionMode {
                profileNavigationToolbar()
            }
        }
    }

    /// Calendar tab body only (header/tabs live in the shared collapsing chrome).
    private var ownProfileCalendarBody: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 0) {
                profileCalendarSection
                ProfileUpcomingEventsSchedule(
                    ownerUserId: authSession.userId?.uuidString,
                    pendingInvitesRefreshID: pendingInvitesRefreshID,
                    onAddWardrobe: { event, day in
                        openUpcomingEventWardrobeSelection(event, wardrobeDay: day)
                    },
                    onOpenInvite: { eventId in
                        appendProfileRoute(.eventInvite(eventId: eventId))
                    }
                )
                .padding(.bottom, 24)
            }
        }
        .background(Color(.systemBackground))
    }

    /// Other-user calendar body only (header/tabs stay in shared collapsing chrome).
    private var otherUserCalendarBody: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 0) {
                profileCalendarSection
                ProfileUpcomingEventsSchedule(
                    ownerUserId: viewedProfile?.userId.uuidString,
                    remoteRecipientId: viewedProfile?.userId,
                    allowsRedress: isRedressHeaderActionEnabled,
                    remoteRefreshID: remoteUpcomingRefreshID,
                    optimisticPendingEventIds: optimisticPendingRedressEventIds,
                    onRedressEvent: { binding in
                        redressPreselectedEventBinding = binding
                        isRedressOutfitPresented = true
                    }
                )
                .padding(.bottom, 24)
            }
        }
        .background(Color(.systemBackground))
    }

    /// Slack-style section tabs: half-width each, blue selected + sliding underline.
    private func profileSectionTabBar(selectedTab: Binding<String>) -> some View {
        let tabs = ["WARDROBE", "CALENDAR"]
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(tabs, id: \.self) { tab in
                    let isSelected = selectedTab.wrappedValue == tab
                    Button {
                        // Avoid animating heavy wardrobe/calendar layer opacity; underline animates below.
                        selectedTab.wrappedValue = tab
                    } label: {
                        Text(tab)
                            .font(.caption.weight(.semibold))
                            .foregroundColor(isSelected ? .blue : .gray)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(tab)
                    .accessibilityAddTraits(isSelected ? [.isSelected] : [])
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)

            GeometryReader { geo in
                let tabWidth = geo.size.width / CGFloat(tabs.count)
                let selectedIndex = CGFloat(tabs.firstIndex(of: selectedTab.wrappedValue) ?? 0)
                Rectangle()
                    .fill(Color.blue)
                    .frame(width: tabWidth, height: 2)
                    .offset(x: tabWidth * selectedIndex)
                    .animation(.spring(response: 0.32, dampingFraction: 0.86), value: selectedTab.wrappedValue)
            }
            .frame(height: 2)
            .padding(.horizontal, 16)

            Divider()
        }
        .background(Color(.systemBackground))
    }

    private var profileCalendarSection: some View {
        ProfileCalendarStripView(
            onQuickAddOotd: quickAddProfileOotd,
            onViewOotd: openProfileOotdOutfit,
            onReplaceOotd: replaceProfileOotd,
            viewerIsOwner: !isViewingOtherUser,
            viewerIsFriend: isFriendWithViewedUser || isMutualFriendWithViewedUser || isFollowingViewedUser,
            calendarOwnerUserId: isViewingOtherUser
                ? viewedProfile?.userId.uuidString
                : authSession.userId?.uuidString,
            allowsRedress: isViewingOtherUser && isRedressHeaderActionEnabled,
            onRedressOotdDay: { date, existingOotd in
                redressPreselectedEventBinding = RedressEventBinding(
                    eventId: existingOotd?.id,
                    proposedDate: Calendar.current.startOfDay(for: date),
                    targetKind: .ootd,
                    displayName: Event.ootdDisplayName,
                    hasWearingWardrobe: false
                )
                isRedressOutfitPresented = true
            }
        )
        .id(refreshToken)
    }

    private var profileWardrobeSectionHeader: some View {
        profileStaticSectionHeader("WARDROBE", bottomPadding: 0)
    }

    private func profileStaticSectionHeader(_ title: String, bottomPadding: CGFloat = 4) -> some View {
        HStack {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundColor(.gray)
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, bottomPadding)
    }

    /// Own-profile header: avatar left; display name + edit; URL; Friends / birthday.
    /// Full template (bio/tags/location/socials/etc.) — `.cursor/rules/profile-header-full-template-deferred.mdc`.
    @ViewBuilder
    private var ownProfileHeaderSection: some View {
        HStack(alignment: .top, spacing: 16) {
            ownProfileAvatarWithPhotoTap

            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center, spacing: 8) {
                    Text(displayNameForHeader)
                        .font(.headline.weight(.semibold))
                        .multilineTextAlignment(.leading)

                    Spacer(minLength: 0)

                    Button {
                        appendProfileRoute(.editProfile)
                    } label: {
                        Image(systemName: "pencil")
                            .font(.system(size: Self.profileHeaderToolbarIconSize))
                            .foregroundStyle(.blue)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Edit profile")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 2)

                Text("redress.me/\(profileUsernameText)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 2)

                ownProfileHeaderActionsRow
                    .padding(.top, 10)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal)
        .padding(.top, Self.profileHeaderTopPadding)
        .padding(.bottom, Self.profileHeaderBottomPadding)
        .id(refreshToken)
    }

    /// Friends (own profile) and birthday — leading-aligned.
    private var ownProfileHeaderActionsRow: some View {
        HStack(alignment: .bottom, spacing: 16) {
            if appCapabilities.enablesFriendsAndSharing {
                Button {
                    openOwnFriendsList()
                } label: {
                    ownProfileHeaderCountLabelStack(title: "Friends", count: displayedFriendsCount)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Friends, \(displayedFriendsCount)")

                profileHeaderBirthdayStack
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var displayedFriendsCount: Int {
        if isViewingOtherUser {
            if let userId = viewedProfile?.userId,
               let cached = supabaseService.cachedViewedUserFriendCount(forUserId: userId) {
                return cached
            }
            // Same mutual-friend heuristic as own profile / fetchFollowCounts.
            return max(displayedFollowingCount, displayedFollowersCount)
        }
        return supabaseService.cachedFriendCount ?? 0
    }

    private func openOwnFriendsList() {
        guard let userId = authSession.userId else { return }
        appendProfileRoute(
            .friends(
                userId: userId,
                friendsCount: displayedFriendsCount,
                followersCount: displayedFollowersCount,
                followingCount: displayedFollowingCount,
                initialSegment: .friends
            )
        )
    }

    private func openViewedUserFriendsList() {
        guard let userId = viewedProfile?.userId else { return }
        appendProfileRoute(
            .friends(
                userId: userId,
                friendsCount: displayedFriendsCount,
                followersCount: displayedFollowersCount,
                followingCount: displayedFollowingCount,
                initialSegment: .friends
            )
        )
    }

    private func ownProfileHeaderCountLabelStack(title: String, count: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("\(count)")
                .font(.system(size: Self.profileHeaderActionIconSize, weight: .semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .frame(height: Self.profileHeaderActionIconSize, alignment: .leading)
            Text(title)
                .font(.caption2)
                .lineLimit(1)
        }
        .foregroundStyle(.primary)
        .padding(.vertical, 8)
    }

    /// Day number + full month name (e.g. 13 / June). Placeholder when birthday unset.
    private var profileHeaderBirthdayStack: some View {
        let parts = ProfileBirthdayFormatting.monthAndDay(from: profileHeaderBirthdayDate)
        let day = parts.day
        let month = ProfileBirthdayFormatting.monthSymbol(for: parts.month)
        return VStack(alignment: .leading, spacing: 6) {
            Text("\(day)")
                .font(.system(size: Self.profileHeaderActionIconSize, weight: .semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .frame(height: Self.profileHeaderActionIconSize, alignment: .leading)
            Text(month)
                .font(.caption2)
                .lineLimit(1)
        }
        .foregroundStyle(.primary)
        .padding(.vertical, 8)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(profileHeaderBirthdayAccessibilityLabel)
    }

    /// Own profile uses saved birthday; other users / unset → 13 Jun placeholder.
    private var profileHeaderBirthdayDate: Date {
        if !isViewingOtherUser, let birthday = userProfile?.birthday {
            return ProfileBirthdayFormatting.startOfDayUTC(for: birthday)
        }
        return Self.profileHeaderBirthdayPlaceholder
    }

    private var profileHeaderBirthdayAccessibilityLabel: String {
        let parts = ProfileBirthdayFormatting.monthAndDay(from: profileHeaderBirthdayDate)
        let month = ProfileBirthdayFormatting.monthSymbol(for: parts.month)
        if !isViewingOtherUser, userProfile?.birthday != nil {
            return "Birthday, \(month) \(parts.day)"
        }
        return "Birthday not set"
    }

    /// Default display when birthday is unset (13 June).
    private static var profileHeaderBirthdayPlaceholder: Date {
        ProfileBirthdayFormatting.date(month: 6, day: 13) ?? Date()
    }

    private func ownProfileHeaderIconLabelStack(
        title: String,
        systemImage: String,
        iconRotation: Double = 0
    ) -> some View {
        VStack(spacing: 6) {
            Image(systemName: systemImage)
                .font(.system(size: Self.profileHeaderActionIconSize, weight: .semibold))
                .rotationEffect(.degrees(iconRotation))
                .frame(
                    width: Self.profileHeaderActionIconSize,
                    height: Self.profileHeaderActionIconSize
                )
            Text(title)
                .font(.caption2)
                .lineLimit(1)
        }
        .foregroundStyle(.primary)
        .padding(.vertical, 8)
    }

    private var ownProfileAvatarWithPhotoTap: some View {
        ZStack {
            avatarImageContent(size: Self.profileHeaderAvatarSize)

            Button {
                isProfilePhotoActionDialogPresented = true
            } label: {
                Color.clear
                    .frame(
                        width: Self.profileHeaderAvatarSize,
                        height: Self.profileHeaderAvatarSize
                    )
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(isAvatarUploading)
            .confirmationDialog(
                "Profile Photo",
                isPresented: $isProfilePhotoActionDialogPresented,
                titleVisibility: .visible
            ) {
                Button("Take Photo") { }
                Button("Choose from Library") {
                    profileImagePickerSource = .photoLibrary
                    isProfileLibraryPickerPresented = true
                }
                Button("Remove Current Photo", role: .destructive) {
                    Task { await removeProfileAvatar() }
                }
                Button("Cancel", role: .cancel) { }
            }
        }
        .frame(width: Self.profileHeaderAvatarSize, height: Self.profileHeaderAvatarSize)
        .accessibilityLabel("Profile photo")
    }

    /// Shared corner radius for own / other-user header action buttons.
    private static let otherUserHeaderActionCornerRadius: CGFloat = 8
    /// Gap between display name ↔ action buttons, and action buttons ↔ wardrobe row.
    private static let otherUserHeaderActionsVerticalSpacing: CGFloat = 14

    // MARK: - Other-user header (matches own-profile chrome; Redress lives in top chrome above tabs)

    @ViewBuilder
    private var otherUserProfileHeaderSection: some View {
        HStack(alignment: .top, spacing: 16) {
            avatarImageContent(size: Self.profileHeaderAvatarSize)

            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center, spacing: 8) {
                    Text(displayNameForHeader)
                        .font(.headline.weight(.semibold))
                        .multilineTextAlignment(.leading)

                    Spacer(minLength: 0)

                    Button {
                        // Share sheet for other-user profile — wire later.
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                            .font(.body)
                            .foregroundStyle(.blue)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Share profile")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 2)

                Text("redress.me/\(profileUsernameText)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 2)

                if appCapabilities.enablesFriendsAndSharing {
                    otherUserHeaderActionsRow
                        .padding(.top, 10)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal)
        .padding(.top, Self.profileHeaderTopPadding)
        .padding(.bottom, Self.profileHeaderBottomPadding)
        .id(refreshToken)
    }

    /// Friends and birthday — leading-aligned (add/remove friend lives in the toolbar).
    private var otherUserHeaderActionsRow: some View {
        HStack(alignment: .bottom, spacing: 16) {
            Button {
                openViewedUserFriendsList()
            } label: {
                ownProfileHeaderCountLabelStack(title: "Friends", count: displayedFriendsCount)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Friends, \(displayedFriendsCount)")

            profileHeaderBirthdayStack
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var otherUserFriendshipToolbarButton: some View {
        let isConnected = isFollowingViewedUser || isMutualFriendWithViewedUser
        return Button {
            if isConnected {
                showRemoveFriendAlert = true
            } else {
                Task { await sendFriendRequestToViewedUser() }
            }
        } label: {
            Image(systemName: "plus")
        }
        .disabled(isUpdatingFriendship)
        .accessibilityLabel(isConnected ? "Remove friend" : "Add friend")
    }

    private var otherUserRedressButton: some View {
        let enabled = isRedressHeaderActionEnabled
        return Button {
            guard enabled else { return }
            redressPreselectedEventBinding = nil
            isRedressOutfitPresented = true
        } label: {
            otherUserOutlinedRedressHeaderButtonLabel(enabled: enabled)
        }
        .buttonStyle(.plain)
        .allowsHitTesting(enabled)
        .accessibilityLabel("Redress")
        .accessibilityHint(enabled ? "" : "Unavailable")
    }

    private func otherUserOutlinedRedressHeaderButtonLabel(enabled: Bool) -> some View {
        HStack(spacing: 8) {
            Image("Redress.SFSymbol")
                .resizable()
                .renderingMode(.template)
                .scaledToFit()
                .frame(width: 18, height: 18)
            Text("Redress")
                .font(.body.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .foregroundStyle(enabled ? Color.white : Color.white.opacity(0.7))
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: Self.otherUserHeaderActionCornerRadius, style: .continuous)
                .fill(enabled ? AnyShapeStyle(Color.cayenne.gradient) : AnyShapeStyle(Color.cayenne.opacity(0.45)))
        )
        .opacity(enabled ? 1 : 0.7)
    }

    private var isRedressHeaderActionEnabled: Bool {
        canShowRedress && !remoteWardrobes.isEmpty
    }

    private func avatarImageContent(size: CGFloat) -> some View {
        ZStack {
            if let p = profileForAvatar {
                PublicUserProfileAvatarView(profile: p, size: size)
                    // Identity = avatar URL only. Do not include @State UUIDs — those reset when
                    // ProfileView is recreated (tab switch) and would remount/reload the image.
                    .id(avatarHeaderViewIdentity)
            } else {
                Image(systemName: "person.circle.fill")
                    .resizable()
                    .scaledToFit()
                    .frame(width: size, height: size)
                    .foregroundColor(.gray)
            }
            if isAvatarUploading {
                Circle()
                    .fill(.ultraThinMaterial)
                ProgressView()
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .contentShape(Circle())
    }

    private var displayNameForHeader: String {
        if isViewingOtherUser, let viewedProfile {
            let name = viewedProfile.displayName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return name.isEmpty ? "Name" : name
        }
        return currentDisplayName ?? "Name"
    }

    @ViewBuilder
    private var profileWardrobeBar: some View {
        if !isProfileItemGridInSelectionMode {
            HStack {
                Spacer(minLength: 0)
                HStack(spacing: 4) {
                    if !isViewingOtherUser {
                        profileWardrobeVisibilityIcon
                    }
                    profileWardrobeSelectionButton()
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.bottom, Self.wardrobeBarEdgePadding)
            .background(Color(.systemBackground))
        }
    }

    private var selectedProfileWardrobeVisibility: WardrobeVisibility {
        selectedProfileWardrobe?.wardrobeVisibility ?? .public
    }

    private var profileWardrobeVisibilityIcon: some View {
        Image(systemName: selectedProfileWardrobeVisibility.iconName)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .accessibilityLabel(selectedProfileWardrobeVisibility.menuLabel)
    }

    @ToolbarContentBuilder
    private func otherUserProfileToolbar() -> some ToolbarContent {
        // Do not place a custom `.principal` title — it often collapses the system
        // back button to a bare chevron (losing "< Friends"). Title comes from
        // `.navigationTitle` on `profileNavigationChrome`.
        ToolbarItemGroup(placement: .navigationBarTrailing) {
            Button {
                showOtherUserProfileOptionsDialog = true
            } label: {
                Image(systemName: "exclamationmark.bubble")
                    .font(.subheadline)
            }
            .accessibilityLabel("More options")

            if appCapabilities.enablesFriendsAndSharing {
                otherUserFriendshipToolbarButton
            }
        }
    }

    @ToolbarContentBuilder
    private func profileNavigationToolbar() -> some ToolbarContent {
        ToolbarItemGroup(placement: .navigationBarLeading) {
            Button {
                appendProfileRoute(.settings)
            } label: {
                Image(systemName: "gearshape")
            }
            .accessibilityLabel("Settings")

            Button {
                appendProfileRoute(.wardrobeStats)
            } label: {
                Image(systemName: "chart.bar.xaxis")
            }
            .accessibilityLabel("Stats")
        }
        ToolbarItemGroup(placement: .navigationBarTrailing) {
            if appCapabilities.enablesFriendsAndSharing {
                NotificationsBellButton {
                    appendProfileRoute(.notifications)
                }
            }
            if appCapabilities.enablesCloudSync {
                Button {
                    appendProfileRoute(.users)
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("Add friend")
            }
        }
    }

    private func profileWardrobeSelectionButton() -> some View {
        Button {
            syncProfileWardrobeSheetTabToSelection()
            showWardrobesSheet = true
        } label: {
            HStack(spacing: 4) {
                Text(profileWardrobeNavigationTitle)
                    .font(.headline)
                Image(systemName: "chevron.down")
                    .font(.caption)
            }
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var otherUserProfileContent: some View {
        if !appCapabilities.enablesFriendsAndSharing {
            Text("Profile viewing is not available in this build.")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if !appCapabilities.enablesCloudSync {
            Text("Sign in with cloud sync to view profiles.")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if isLoadingRemoteWardrobes {
            ProgressView("Loading profile…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let remoteWardrobesError {
            Text(remoteWardrobesError)
                .foregroundStyle(.red)
                .multilineTextAlignment(.center)
                .padding()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            otherUserTabbedRoot
        }
    }

    /// Other-user: one nested-scroll leaf. WARDROBE/CALENDAR only swaps sticky + under-tab content.
    private var otherUserTabbedRoot: some View {
        Group {
            if preferredRemoteProfileWardrobe == nil {
                otherUserEmptyPublicWardrobesContent
            } else if let wardrobe = selectedRemoteWardrobe, let ownerId = viewedProfile?.userId {
                RemoteProfileView(
                    ownerUserId: ownerId,
                    wardrobe: wardrobe,
                    ownerProfile: viewedProfile,
                    refreshToken: remoteGridRefreshToken,
                    preferredTab: $remoteGridPreferredTab,
                    tabBarHideState: tabBarHideState,
                    navigationPath: sharedNavigationPath,
                    profileCollapsingHeader: {
                        otherUserTopChrome
                    },
                    profileStickyPrefix: {
                        VStack(spacing: 0) {
                            Color.clear
                                .frame(height: Self.wardrobeTabUnderlineSpacing)
                                .accessibilityHidden(true)
                            remoteProfileWardrobeBar(wardrobe: wardrobe)
                        }
                    },
                    profileSectionContentTab: $otherUserContentTab,
                    profileCalendarPage: {
                        otherUserCalendarBody
                    }
                )
                .id("\(wardrobe.id)-\(remoteGridRefreshToken.uuidString)")
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    /// Other-user profile with no public wardrobes: same UIKit nested chrome as a populated grid.
    /// CALENDAR keeps this container mounted and only swaps sticky + pager content.
    private var otherUserEmptyPublicWardrobesContent: some View {
        let showsCalendar = otherUserContentTab == "CALENDAR"
        return ProfileNestedScrollContainer(
            selectedTab: showsCalendar ? $otherUserCalendarNestedTab : $remoteGridPreferredTab,
            header: otherUserTopChrome,
            sticky: Group {
                if showsCalendar {
                    Color.clear.frame(height: 0).accessibilityHidden(true)
                } else {
                    VStack(spacing: 0) {
                        Color.clear
                            .frame(height: Self.wardrobeTabUnderlineSpacing)
                            .accessibilityHidden(true)
                        remoteLockedClosetWardrobeBar
                        Picker("", selection: $remoteGridPreferredTab) {
                            Text("Items (0)").tag("Items")
                            Text("Outfits (0)").tag("Outfits")
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .disabled(true)
                        .padding(.horizontal, 14)
                        .padding(.bottom, 8)
                        .background(Color(.systemBackground))
                    }
                    .background(Color(.systemBackground))
                }
            },
            itemsPage: Group {
                if showsCalendar {
                    otherUserCalendarBody
                } else {
                    emptyPublicWardrobeTabMessage
                }
            },
            outfitsPage: Group {
                if showsCalendar {
                    Color.clear.accessibilityHidden(true)
                } else {
                    emptyPublicWardrobeTabMessage
                }
            },
            onRefresh: {
                await loadRemoteWardrobes()
            },
            snapsHeaderCollapse: true,
            isPagingEnabled: !showsCalendar
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Own profile with no public wardrobes: same nested chrome; wardrobe bar still opens the picker.
    /// CALENDAR keeps this container mounted and only swaps sticky + pager content.
    private var ownProfileEmptyPublicWardrobesContent: some View {
        let showsCalendar = ownProfileContentTab == "CALENDAR"
        return ProfileNestedScrollContainer(
            selectedTab: showsCalendar ? $ownCalendarNestedTab : $ownEmptyGridPreferredTab,
            header: ownProfileTopChrome,
            sticky: Group {
                if showsCalendar {
                    Color.clear.frame(height: 0).accessibilityHidden(true)
                } else {
                    VStack(spacing: 0) {
                        Color.clear
                            .frame(height: Self.wardrobeTabUnderlineSpacing)
                            .accessibilityHidden(true)
                        profileWardrobeBar
                        Picker("", selection: $ownEmptyGridPreferredTab) {
                            Text("Items (0)").tag("Items")
                            Text("Outfits (0)").tag("Outfits")
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .disabled(true)
                        .padding(.horizontal, 14)
                        .padding(.bottom, 8)
                        .background(Color(.systemBackground))
                    }
                    .background(Color(.systemBackground))
                }
            },
            itemsPage: Group {
                if showsCalendar {
                    ownProfileCalendarBody
                } else {
                    emptyPublicWardrobeTabMessage
                }
            },
            outfitsPage: Group {
                if showsCalendar {
                    Color.clear.accessibilityHidden(true)
                } else {
                    emptyPublicWardrobeTabMessage
                }
            },
            snapsHeaderCollapse: true,
            isPagingEnabled: !showsCalendar
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyPublicWardrobeTabMessage: some View {
        ScrollView(showsIndicators: false) {
            Text("No public wardrobes")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .padding(.top, 24)
        }
    }

    private var remoteLockedClosetWardrobeBar: some View {
        HStack {
            Spacer(minLength: 0)
            HStack(spacing: 4) {
                Image(systemName: WardrobeVisibility.private.iconName)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(WardrobeVisibility.private.menuLabel)

                Text("Closet")
                    .font(.headline)
                    .foregroundStyle(.primary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.top, 0)
        .padding(.bottom, Self.wardrobeBarEdgePadding)
        .background(Color(.systemBackground))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Closet, private")
    }

    private func remoteProfileWardrobeBar(wardrobe: VisibleWardrobe) -> some View {
        HStack {
            Spacer(minLength: 0)
            HStack(spacing: 4) {
                Image(systemName: wardrobe.wardrobeVisibility.iconName)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(wardrobe.wardrobeVisibility.menuLabel)

                Button {
                    syncRemoteWardrobeSheetTabToSelection()
                    showRemoteWardrobesSheet = true
                } label: {
                    HStack(spacing: 4) {
                        Text(wardrobe.name)
                            .font(.headline)
                        Image(systemName: "chevron.down")
                            .font(.caption)
                    }
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.top, 0)
        .padding(.bottom, Self.wardrobeBarEdgePadding)
        .background(Color(.systemBackground))
    }

    private var remoteWardrobesSheet: some View {
        VStack(spacing: 0) {
            SelectionPanelHeader(title: "Wardrobes") {
                Picker("", selection: $selectedRemoteWardrobeTab) {
                    Text("Closet (\(remoteClosets.count))").tag("Closet")
                    Text("Wishlist (\(remoteWishlists.count))").tag("Wishlist")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            Group {
                if selectedRemoteWardrobeTab == "Closet" {
                    remoteWardrobePage(wardrobes: remoteClosets, emptyNoun: "closets")
                } else {
                    remoteWardrobePage(wardrobes: remoteWishlists, emptyNoun: "wishlists")
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    @ViewBuilder
    private func remoteWardrobePage(wardrobes: [VisibleWardrobe], emptyNoun: String) -> some View {
        List {
            if wardrobes.isEmpty {
                Text("No public \(emptyNoun)")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .listRowInsets(EdgeInsets(top: 12, leading: 20, bottom: 12, trailing: 20))
            } else {
                ForEach(wardrobes) { wardrobe in
                    Button {
                        selectedRemoteWardrobe = wardrobe
                        showRemoteWardrobesSheet = false
                    } label: {
                        HStack(spacing: 8) {
                            Text(wardrobe.name)
                                .fontWeight(selectedRemoteWardrobe?.id == wardrobe.id ? .bold : .regular)
                                .foregroundStyle(.primary)
                                .lineLimit(1)

                            Spacer(minLength: 8)

                            if selectedRemoteWardrobe?.id == wardrobe.id {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(.blue)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                }
            }
        }
        .listStyle(.plain)
    }

    private func syncRemoteWardrobeSheetTabToSelection() {
        if selectedRemoteWardrobe?.wardrobeType == "wishlist" {
            selectedRemoteWardrobeTab = "Wishlist"
        } else {
            selectedRemoteWardrobeTab = "Closet"
        }
    }

    private func setInitialRemoteWardrobe() {
        if let selected = selectedRemoteWardrobe,
           !remoteWardrobes.contains(where: { $0.id == selected.id }) {
            selectedRemoteWardrobe = nil
        }
        if selectedRemoteWardrobe == nil {
            selectedRemoteWardrobe = preferredRemoteProfileWardrobe
        }
    }

    private func loadRedressAvailability() async {
        guard let userId = viewedProfile?.userId else { return }
        do {
            let wardrobes = try await supabaseService.fetchRedressWardrobes(forUserId: userId)
            var hasItems = false
            for wardrobe in wardrobes {
                let items = try await supabaseService.fetchRedressWardrobeItems(
                    userId: userId,
                    wardrobeId: wardrobe.id
                )
                if !items.isEmpty {
                    hasItems = true
                    break
                }
            }
            await MainActor.run {
                canShowRedress = hasItems
            }
        } catch {
            print("⚠️ Failed to load Redress availability: \(error.localizedDescription)")
            await MainActor.run {
                canShowRedress = false
            }
        }
    }

    private func hydrateOtherUserProfileFromCacheIfNeeded() {
        guard let userId = viewedProfile?.userId else { return }

        if let cachedWardrobes = supabaseService.cachedVisibleWardrobes(forUserId: userId) {
            remoteWardrobes = cachedWardrobes
            setInitialRemoteWardrobe()
            isLoadingRemoteWardrobes = false
        }
        if let counts = supabaseService.cachedViewedUserFollowCounts(forUserId: userId) {
            viewedUserFollowingCount = counts.following
            viewedUserFollowersCount = counts.followers
        }
        if let details = supabaseService.cachedViewedUserFriendshipDetails(forUserId: userId) {
            applyViewedUserFriendshipDetails(details)
        } else if let isFriend = supabaseService.cachedViewedUserIsFriend(forUserId: userId) {
            isFriendWithViewedUser = isFriend
            isFollowingViewedUser = isFriend
            isMutualFriendWithViewedUser = false
        }
    }

    private func loadRemoteWardrobes() async {
        guard let userId = viewedProfile?.userId else { return }
        let hasCachedWardrobes = supabaseService.cachedVisibleWardrobes(forUserId: userId) != nil
        if !hasCachedWardrobes {
            await MainActor.run {
                isLoadingRemoteWardrobes = true
                remoteWardrobesError = nil
            }
        }
        do {
            let wardrobes = try await supabaseService.fetchVisibleWardrobes(forUserId: userId, forceRefresh: true)
            await MainActor.run {
                remoteWardrobes = wardrobes
                setInitialRemoteWardrobe()
                isLoadingRemoteWardrobes = false
            }
            // Warm caches in the background so later wardrobe switches stay snappy.
            Task {
                await prefetchRemoteWardrobeGrids(userId: userId, wardrobes: wardrobes)
            }
        } catch {
            await MainActor.run {
                if !hasCachedWardrobes {
                    remoteWardrobes = []
                    selectedRemoteWardrobe = nil
                }
                remoteWardrobesError = error.localizedDescription
                isLoadingRemoteWardrobes = false
            }
        }
    }

    /// Fetches visible item/outfit grids for each wardrobe into SupabaseService cache (no UI).
    private func prefetchRemoteWardrobeGrids(userId: UUID, wardrobes: [VisibleWardrobe]) async {
        guard !wardrobes.isEmpty else { return }
        // Prefetch the selected wardrobe first, then the rest in parallel.
        let ordered = wardrobes.sorted { lhs, rhs in
            if lhs.id == selectedRemoteWardrobe?.id { return true }
            if rhs.id == selectedRemoteWardrobe?.id { return false }
            return false
        }
        await withTaskGroup(of: Void.self) { group in
            for wardrobe in ordered {
                group.addTask { [supabaseService] in
                    async let items = supabaseService.fetchVisibleWardrobeItems(
                        userId: userId,
                        wardrobeId: wardrobe.id,
                        forceRefresh: false
                    )
                    async let outfits = supabaseService.fetchVisibleWardrobeOutfits(
                        userId: userId,
                        wardrobeId: wardrobe.id,
                        forceRefresh: false
                    )
                    _ = try? await items
                    _ = try? await outfits
                }
            }
        }
    }

    private func loadViewedUserSocialMetadata() async {
        guard let userId = viewedProfile?.userId else { return }
        let hasCachedCounts = supabaseService.cachedViewedUserFollowCounts(forUserId: userId) != nil
        let hasCachedFriendshipDetails = supabaseService.cachedViewedUserFriendshipDetails(forUserId: userId) != nil
        if hasCachedCounts || hasCachedFriendshipDetails || supabaseService.cachedViewedUserIsFriend(forUserId: userId) != nil {
            await MainActor.run {
                if let counts = supabaseService.cachedViewedUserFollowCounts(forUserId: userId) {
                    viewedUserFollowingCount = counts.following
                    viewedUserFollowersCount = counts.followers
                }
                if let details = supabaseService.cachedViewedUserFriendshipDetails(forUserId: userId) {
                    applyViewedUserFriendshipDetails(details)
                } else if let isFriend = supabaseService.cachedViewedUserIsFriend(forUserId: userId) {
                    isFriendWithViewedUser = isFriend
                    isFollowingViewedUser = isFriend
                    isMutualFriendWithViewedUser = false
                }
            }
        }
        do {
            async let friendshipsTask = supabaseService.fetchFriendshipsForCurrentUser()
            let counts: FollowCounts
            if hasCachedCounts, let cached = supabaseService.cachedViewedUserFollowCounts(forUserId: userId) {
                counts = cached
            } else {
                counts = try await supabaseService.fetchFollowCounts(forUserId: userId)
            }
            let friendships = try await friendshipsTask
            let details = Self.friendshipDetails(
                with: userId,
                currentUserId: authSession.userId,
                friendships: friendships
            )
            await MainActor.run {
                viewedUserFollowingCount = counts.following
                viewedUserFollowersCount = counts.followers
                applyViewedUserFriendshipDetails(details)
            }
            supabaseService.storeViewedUserFriendshipDetails(details, forUserId: userId)
        } catch {
            print("⚠️ Failed to load viewed user social metadata: \(error.localizedDescription)")
        }
    }

    private func applyViewedUserFriendshipDetails(_ details: ViewedUserFriendshipDetails) {
        isFriendWithViewedUser = details.isFriend
        isFollowingViewedUser = details.isFollowing
        isMutualFriendWithViewedUser = details.isMutual
    }

    private static func friendshipDetails(
        with userId: UUID,
        currentUserId: UUID?,
        friendships: [FriendshipRecord]
    ) -> ViewedUserFriendshipDetails {
        guard let currentId = currentUserId else {
            return ViewedUserFriendshipDetails(isFriend: false, isFollowing: false, isMutual: false)
        }
        let iFollow = friendships.contains {
            $0.status == "accepted" && $0.user_id == currentId && $0.friend_user_id == userId
        }
        let theyFollow = friendships.contains {
            $0.status == "accepted" && $0.user_id == userId && $0.friend_user_id == currentId
        }
        return ViewedUserFriendshipDetails(
            isFriend: iFollow || theyFollow,
            isFollowing: iFollow,
            isMutual: iFollow && theyFollow
        )
    }

    private func sendFriendRequestToViewedUser() async {
        guard let profile = viewedProfile else { return }
        await MainActor.run { isUpdatingFriendship = true }
        defer { Task { @MainActor in isUpdatingFriendship = false } }
        do {
            try await supabaseService.sendFriendRequest(
                toUserId: profile.userId,
                toUsername: profile.username,
                toDisplayName: profile.displayName
            )
        } catch {
            print("⚠️ Failed to send friend request: \(error.localizedDescription)")
        }
    }

    private func removeFriendshipWithViewedUser() async {
        guard let userId = viewedProfile?.userId else { return }
        await MainActor.run { isUpdatingFriendship = true }
        defer { Task { @MainActor in isUpdatingFriendship = false } }
        do {
            try await supabaseService.unfriend(userId: userId)
            await supabaseService.refreshOwnFriendshipStateFromServer()
            await MainActor.run {
                isFriendWithViewedUser = false
                isFollowingViewedUser = false
                isMutualFriendWithViewedUser = false
                viewedUserFollowingCount = nil
                viewedUserFollowersCount = nil
            }
            // Force a fresh fetch after cache invalidation from unfriend.
            do {
                let counts = try await supabaseService.fetchFollowCounts(forUserId: userId, forceRefresh: true)
                await MainActor.run {
                    viewedUserFollowingCount = counts.following
                    viewedUserFollowersCount = counts.followers
                }
            } catch {
                print("⚠️ Failed to refresh viewed user follow counts: \(error.localizedDescription)")
            }
        } catch {
            print("⚠️ Failed to unfriend: \(error.localizedDescription)")
        }
    }

    private func bootstrapProfileIfNeeded() async {
        guard authSession.isAuthenticated, let uid = authSession.userId else { return }
        try? profileRepository.restoreLocalAvatarIfNeeded(userId: uid.uuidString)
        // Production: drop any leftover local JPEG so it cannot shadow the CDN avatar.
        if appCapabilities.enablesCloudSync, let uuid = authSession.userId {
            ProfileAvatarLocalStorage.delete(userId: uuid)
        }
        if didBootstrapProfileFromServerForUserId != uid.uuidString {
            do {
                _ = try await supabaseService.getUsername(forceRefresh: true)
                try? await Task.sleep(nanoseconds: 100_000_000)
                viewContext.refreshAllObjects()
                didBootstrapProfileFromServerForUserId = uid.uuidString
            } catch {
                print("⚠️ Error loading profile in ProfileView: \(error.localizedDescription)")
            }
        }
    }
}

extension ProfileView {
    /// Square-crops, flattens to opaque JPEG. Production uploads to R2 + Supabase; TestFlight stores on device only.
    private func uploadProfileAvatarFromLibrary(_ image: UIImage) async {
        guard let userId = authSession.userId else { return }
        let prepared = image.profileAvatarImageForUpload()
        guard let data = prepared.encodeForR2Upload() else {
            await MainActor.run {
                avatarUploadError = "Could not process image."
            }
            return
        }

        await MainActor.run {
            isAvatarUploading = true
            avatarUploadError = nil
        }
        defer {
            Task { @MainActor in
                isAvatarUploading = false
            }
        }

        do {
            let previousAvatarURL = userProfile?.storedProfileAvatarURL
            if appCapabilities.enablesCloudSync {
                let url = try await supabaseService.uploadProfileAvatar(imageData: data, userId: userId)
                try await supabaseService.updateProfileAvatarURL(url)
                // Don't let a leftover local JPEG shadow the CDN URL in the header avatar.
                ProfileAvatarLocalStorage.delete(userId: userId)
            } else {
                _ = try ProfileAvatarLocalStorage.saveJPEG(userId: userId, data: data)
                let repository = UserProfileRepository(context: viewContext)
                try repository.updateAvatarUrl(
                    ProfileAvatarLocalStorage.canonicalStoredURLString(for: userId),
                    userId: userId.uuidString,
                    syncToCloud: false
                )
            }
            if let previousAvatarURL {
                ProfileAvatarImageCache.remove(for: previousAvatarURL)
            }
            await MainActor.run {
                viewContext.refreshAllObjects()
                refreshToken = UUID()
            }
        } catch {
            await MainActor.run {
                avatarUploadError = error.localizedDescription
            }
        }
    }

    private func removeProfileAvatar() async {
        guard let userId = authSession.userId else { return }
        let previousAvatarURL = userProfile?.storedProfileAvatarURL
        await MainActor.run {
            isAvatarUploading = true
            avatarUploadError = nil
        }
        defer {
            Task { @MainActor in
                isAvatarUploading = false
            }
        }
        do {
            if appCapabilities.enablesCloudSync {
                try? await supabaseService.deleteProfileAvatar(userId: userId)
                try await supabaseService.updateProfileAvatarURL(nil)
                ProfileAvatarLocalStorage.delete(userId: userId)
            } else {
                ProfileAvatarLocalStorage.delete(userId: userId)
                let repository = UserProfileRepository(context: viewContext)
                try repository.updateAvatarUrl(nil, userId: userId.uuidString, syncToCloud: false)
            }
            if let previousAvatarURL {
                ProfileAvatarImageCache.remove(for: previousAvatarURL)
            }
            await MainActor.run {
                viewContext.refreshAllObjects()
                refreshToken = UUID()
            }
        } catch {
            await MainActor.run {
                avatarUploadError = error.localizedDescription
            }
        }
    }

}

// MARK: - Own-profile Calendar tab: upcoming schedule

/// At-a-glance upcoming events (Event drawer–style rows with wardrobe thumbs when set).
/// Other-user profiles load visible remote events and can open Redress pre-bound to a row.
private struct ProfileUpcomingEventsSchedule: View {
    let ownerUserId: String?
    var remoteRecipientId: UUID? = nil
    var allowsRedress: Bool = false
    var remoteRefreshID: UUID = UUID()
    var pendingInvitesRefreshID: UUID = UUID()
    var optimisticPendingEventIds: Set<UUID> = []
    var onRedressEvent: ((RedressEventBinding) -> Void)? = nil
    /// Own profile: empty wardrobe → items/outfit picker for that event (or trip day).
    var onAddWardrobe: ((Event, Date) -> Void)? = nil
    /// Own profile: open pending event invite preview.
    var onOpenInvite: ((UUID) -> Void)? = nil

    @EnvironmentObject private var supabaseService: SupabaseService
    @FetchRequest private var events: FetchedResults<Event>

    @State private var remoteEvents: [RedressTargetEvent] = []
    @State private var isLoadingRemote = false
    @State private var remoteLoadError: String?
    @State private var pendingInvites: [EventInvitePreview] = []
    @State private var showPrivacyToast = false
    @State private var privacyToastMessage = ""

    private let calendar = Calendar.current
    private static let maxEvents = 30

    private let dayHeaderFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "EEEE, MMMM d"
        return formatter
    }()

    private var usesRemoteEvents: Bool { remoteRecipientId != nil }

    init(
        ownerUserId: String?,
        remoteRecipientId: UUID? = nil,
        allowsRedress: Bool = false,
        remoteRefreshID: UUID = UUID(),
        pendingInvitesRefreshID: UUID = UUID(),
        optimisticPendingEventIds: Set<UUID> = [],
        onRedressEvent: ((RedressEventBinding) -> Void)? = nil,
        onAddWardrobe: ((Event, Date) -> Void)? = nil,
        onOpenInvite: ((UUID) -> Void)? = nil
    ) {
        self.ownerUserId = ownerUserId
        self.remoteRecipientId = remoteRecipientId
        self.allowsRedress = allowsRedress
        self.remoteRefreshID = remoteRefreshID
        self.pendingInvitesRefreshID = pendingInvitesRefreshID
        self.optimisticPendingEventIds = optimisticPendingEventIds
        self.onRedressEvent = onRedressEvent
        self.onAddWardrobe = onAddWardrobe
        self.onOpenInvite = onOpenInvite

        let startOfToday = Calendar.current.startOfDay(for: Date())
        let request: NSFetchRequest<Event> = Event.fetchRequest()
        request.sortDescriptors = [NSSortDescriptor(keyPath: \Event.startDate, ascending: true)]
        request.fetchLimit = Self.maxEvents * 2

        let softDeleteFilter = NSPredicate(format: "isSoftDeleted != YES OR isSoftDeleted == nil")
        let upcomingFilter = NSCompoundPredicate(orPredicateWithSubpredicates: [
            NSPredicate(format: "endDate >= %@", startOfToday as NSDate),
            NSPredicate(format: "endDate == nil AND startDate >= %@", startOfToday as NSDate),
        ])
        let userPredicate: NSPredicate
        if remoteRecipientId != nil {
            // Remote path ignores local Core Data; keep fetch empty.
            userPredicate = NSPredicate(value: false)
        } else if let uid = ownerUserId, !uid.isEmpty {
            userPredicate = NSPredicate(format: "userId == %@", uid)
        } else {
            userPredicate = NSPredicate(value: false)
        }
        request.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            softDeleteFilter,
            upcomingFilter,
            userPredicate,
        ])

        _events = FetchRequest(fetchRequest: request)
    }

    /// Parent events only (trip day OOTDs fold into the parent row).
    private var upcomingEvents: [Event] {
        Array(
            events
                .filter { !$0.isTripLinkedDayOOTD }
                .filter { isUpcomingEvent(start: $0.startDate, end: $0.endDate) }
                .prefix(Self.maxEvents)
        )
    }

    private var remoteUpcomingEvents: [RedressTargetEvent] {
        Array(
            remoteEvents
                .filter { !$0.isSyntheticOotd }
                .filter { isUpcomingEvent(start: $0.startDate, end: $0.endDate) }
                .prefix(Self.maxEvents)
        )
    }

    /// Timed events drop out once `end` is past; all-day events stay through their end calendar day.
    private func isUpcomingEvent(start: Date?, end: Date?, now: Date = Date()) -> Bool {
        guard let start else { return false }
        let resolvedEnd = end ?? start
        if isAllDayEvent(start: start, end: resolvedEnd) {
            return calendar.startOfDay(for: resolvedEnd) >= calendar.startOfDay(for: now)
        }
        return resolvedEnd >= now
    }

    private func isAllDayEvent(start: Date, end: Date) -> Bool {
        let startParts = calendar.dateComponents([.hour, .minute], from: start)
        let endParts = calendar.dateComponents([.hour, .minute], from: end)
        return (startParts.hour == 0 && startParts.minute == 0)
            && (endParts.hour == 0 && endParts.minute == 0)
    }

    private var eventsByDay: [(day: Date, events: [Event])] {
        let today = calendar.startOfDay(for: Date())
        var grouped: [Date: [Event]] = [:]
        for event in upcomingEvents {
            let day = scheduleDay(for: event, today: today)
            grouped[day, default: []].append(event)
        }
        return grouped.keys.sorted().map { day in
            (day, grouped[day] ?? [])
        }
    }

    private var remoteEventsByDay: [(day: Date, events: [RedressTargetEvent])] {
        let today = calendar.startOfDay(for: Date())
        var grouped: [Date: [RedressTargetEvent]] = [:]
        for event in remoteUpcomingEvents {
            let day = calendar.startOfDay(for: event.proposedDate ?? event.startDate ?? today)
            grouped[day, default: []].append(event)
        }
        return grouped.keys.sorted().map { day in
            (day, grouped[day] ?? [])
        }
    }

    private var pendingInvitesByDay: [(day: Date, invites: [EventInvitePreview])] {
        let today = calendar.startOfDay(for: Date())
        var grouped: [Date: [EventInvitePreview]] = [:]
        for invite in pendingInvites {
            let day = calendar.startOfDay(for: invite.startDate ?? today)
            grouped[day, default: []].append(invite)
        }
        return grouped.keys.sorted().map { day in
            (day, grouped[day] ?? [])
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !usesRemoteEvents, !pendingInvites.isEmpty {
                invitationsSection
            }

            Text("UPCOMING")
                .font(.caption.weight(.semibold))
                .foregroundColor(.gray)
                .padding(.horizontal, 16)
                .padding(.top, pendingInvites.isEmpty || usesRemoteEvents ? 8 : 16)
                .padding(.bottom, 4)

            if usesRemoteEvents {
                remoteBody
            } else {
                localBody
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) {
            if showPrivacyToast {
                Text(privacyToastMessage)
                    .font(.subheadline)
                    .foregroundColor(.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(.black.opacity(0.8))
                    .clipShape(Capsule())
                    .padding(.top, 4)
                    .padding(.horizontal, 16)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .task(id: "\(remoteRecipientId?.uuidString ?? "nil")-\(remoteRefreshID.uuidString)") {
            guard let remoteRecipientId else { return }
            await loadRemoteEvents(recipientId: remoteRecipientId)
        }
        .task(id: pendingInvitesRefreshID) {
            guard !usesRemoteEvents else { return }
            await loadPendingInvites()
        }
    }

    @ViewBuilder
    private var invitationsSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("INVITATIONS")
                .font(.caption.weight(.semibold))
                .foregroundColor(.gray)
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 4)

            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(pendingInvitesByDay, id: \.day) { group in
                    dayHeader(group.day)

                    ForEach(group.invites) { invite in
                        Button {
                            onOpenInvite?(invite.eventId)
                        } label: {
                            ProfilePendingInviteRow(preview: invite)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)

                        if invite.id != group.invites.last?.id {
                            Divider()
                                .padding(.leading, 16)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var localBody: some View {
        if upcomingEvents.isEmpty {
            emptyUpcoming
        } else {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(eventsByDay, id: \.day) { group in
                    dayHeader(group.day)

                    ForEach(group.events, id: \.objectID) { event in
                        let day = wardrobeDay(for: event, scheduleDay: group.day)
                        EventRowView(
                            event: event,
                            wardrobeDay: day,
                            showsWornPicker: true,
                            onAddWardrobe: onAddWardrobe.map { handler in
                                { handler(event, day) }
                            },
                            allowsPrivacyEdit: true,
                            onPrivacyChanged: { visibility in
                                privacyToastMessage = "Privacy set to \(visibility.menuLabel)"
                                withAnimation(.easeInOut(duration: 0.18)) {
                                    showPrivacyToast = true
                                }
                                DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
                                    withAnimation(.easeInOut(duration: 0.22)) {
                                        showPrivacyToast = false
                                    }
                                }
                            }
                        )
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)

                        if event.objectID != group.events.last?.objectID {
                            Divider()
                                .padding(.leading, 16)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var remoteBody: some View {
        if isLoadingRemote {
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(.vertical, 28)
        } else if let remoteLoadError {
            Text(remoteLoadError)
                .font(.caption)
                .foregroundStyle(.red)
                .padding()
                .frame(maxWidth: .infinity)
        } else if remoteUpcomingEvents.isEmpty {
            emptyUpcoming
        } else {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(remoteEventsByDay, id: \.day) { group in
                    dayHeader(group.day)

                    ForEach(group.events) { event in
                        let showsPending = event.hasViewerPendingSuggestion
                            || (event.eventId.map { optimisticPendingEventIds.contains($0) } ?? false)
                        ProfileRemoteUpcomingEventRow(
                            event: event,
                            allowsRedress: allowsRedress,
                            showsPending: showsPending,
                            onRedress: {
                                onRedressEvent?(event.composeBinding)
                            }
                        )
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)

                        if event.id != group.events.last?.id {
                            Divider()
                                .padding(.leading, 16)
                        }
                    }
                }
            }
        }
    }

    private var emptyUpcoming: some View {
        VStack(spacing: 10) {
            Image(systemName: "calendar")
                .font(.system(size: 32))
                .foregroundStyle(.secondary)
            Text("No upcoming events")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
        .padding(.horizontal, 16)
    }

    private func dayHeader(_ day: Date) -> some View {
        Text(dayHeaderFormatter.string(from: day))
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.primary)
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 6)
    }

    /// Day bucket for the schedule list (ongoing multi-day trips land on today).
    private func scheduleDay(for event: Event, today: Date) -> Date {
        guard let start = event.startDate else { return today }
        let startDay = calendar.startOfDay(for: start)
        if event.spansMultipleCalendarDays,
           let end = event.endDate,
           startDay <= today,
           calendar.startOfDay(for: end) >= today {
            return today
        }
        return startDay
    }

    private func wardrobeDay(for event: Event, scheduleDay: Date) -> Date {
        if event.spansMultipleCalendarDays {
            return scheduleDay
        }
        return calendar.startOfDay(for: event.startDate ?? scheduleDay)
    }

    private func loadRemoteEvents(recipientId: UUID) async {
        await MainActor.run {
            isLoadingRemote = true
            remoteLoadError = nil
        }
        do {
            let fetched = try await supabaseService.fetchRedressTargetEvents(recipientId: recipientId)
            await MainActor.run {
                remoteEvents = fetched
                isLoadingRemote = false
            }
        } catch {
            await MainActor.run {
                remoteEvents = []
                remoteLoadError = error.localizedDescription
                isLoadingRemote = false
            }
        }
    }

    private func loadPendingInvites() async {
        do {
            let fetched = try await supabaseService.fetchMyPendingEventInvites()
            await MainActor.run {
                pendingInvites = fetched
            }
        } catch {
            await MainActor.run {
                pendingInvites = []
            }
        }
    }
}

private struct ProfilePendingInviteRow: View {
    let preview: EventInvitePreview

    private var isAllDay: Bool {
        guard let start = preview.startDate, let end = preview.endDate else { return false }
        let calendar = Calendar.current
        let startComponents = calendar.dateComponents([.hour, .minute], from: start)
        let endComponents = calendar.dateComponents([.hour, .minute], from: end)
        return (startComponents.hour == 0 && startComponents.minute == 0)
            && (endComponents.hour == 0 && endComponents.minute == 0)
    }

    private var compactStartLabel: String {
        if preview.startDate == nil { return " " }
        if isAllDay { return "ALL" }
        guard let start = preview.startDate else { return " " }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "ha"
        return formatter.string(from: start).uppercased()
    }

    private var eventTitle: String {
        let name = preview.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? "Untitled Event" : name
    }

    private var hostCaption: String {
        let display = preview.hostDisplayName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !display.isEmpty { return "Invited by \(display)" }
        let username = preview.hostUsername?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !username.isEmpty { return "Invited by \(username)" }
        return "Invitation pending"
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Text(compactStartLabel)
                .font(.headline)
                .foregroundStyle(.primary)
                .multilineTextAlignment(.trailing)
                .frame(width: 52, alignment: .trailing)
                .padding(.top, 5)
                .opacity(preview.startDate == nil ? 0 : 1)

            VStack(alignment: .leading, spacing: 4) {
                Text(eventTitle)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                HStack(spacing: 6) {
                    PublicUserProfileAvatarView(profile: preview.hostProfile, size: 18)
                    Text(hostCaption)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 5)

            Image(systemName: "envelope")
                .font(.body)
                .foregroundStyle(.secondary)
                .padding(.top, 6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(eventTitle), \(hostCaption)")
        .accessibilityHint("Opens this event invitation")
    }
}

private struct ProfileRemoteUpcomingEventRow: View {
    let event: RedressTargetEvent
    var allowsRedress: Bool = false
    var showsPending: Bool = false
    var onRedress: (() -> Void)? = nil

    private var showsRedressPlaceholder: Bool {
        allowsRedress && !event.hasWearingWardrobe && onRedress != nil
    }

    private var showsLeadingRedressButton: Bool {
        allowsRedress && event.hasWearingWardrobe && onRedress != nil
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            leadingTimeColumn

            VStack(alignment: .leading, spacing: 5) {
                titleBlock
                    .padding(.top, 5)

                if showsRedressPlaceholder {
                    Button {
                        onRedress?()
                    } label: {
                        Rectangle()
                            .fill(Color(.secondarySystemBackground))
                            .aspectRatio(1, contentMode: .fit)
                            .overlay {
                                VStack(spacing: 10) {
                                    Image("Redress.SFSymbol")
                                        .resizable()
                                        .renderingMode(.template)
                                        .scaledToFit()
                                        .frame(width: 28, height: 28)
                                        .foregroundStyle(Color.cayenne)
                                    Text("Tap to Redress for this event")
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(.secondary)
                                        .multilineTextAlignment(.center)
                                        .padding(.horizontal, 24)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Redress for this event")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var leadingTimeColumn: some View {
        VStack(alignment: .trailing, spacing: 0) {
            Group {
                if event.isOotd {
                    Image(systemName: "hanger")
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .accessibilityLabel("Outfit of the Day")
                } else {
                    Text(compactStartLabel)
                        .font(.headline)
                        .foregroundStyle(.primary)
                }
            }
            .multilineTextAlignment(.trailing)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.top, 5)

            Spacer(minLength: 8)

            if showsLeadingRedressButton {
                Button {
                    onRedress?()
                } label: {
                    Image("Redress.SFSymbol")
                        .resizable()
                        .renderingMode(.template)
                        .scaledToFit()
                        .frame(width: 14, height: 14)
                        .foregroundStyle(.white)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(Color.cayenne.gradient))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Redress \(event.displayName)")
                .padding(.bottom, 4)
            }
        }
        .frame(width: 52, alignment: .trailing)
    }

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .center, spacing: 8) {
                Text(event.displayName)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)

                if showsPending {
                    Text("Pending")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.cayenne)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.cayenne.opacity(0.12))
                        .clipShape(Capsule())
                        .accessibilityLabel("Pending Redress")
                }
            }

            if let visibility = event.visibility?.capitalized {
                Text(visibility)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var compactStartLabel: String {
        guard let start = event.startDate else { return " " }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "ha"
        if let tzName = event.recipientTimezone, let tz = TimeZone(identifier: tzName) {
            formatter.timeZone = tz
        }
        return formatter.string(from: start).uppercased()
    }
}

// MARK: - Profile OOTD strip (own / other-user calendar tab)

private enum ProfileCalendarResolver {
    /// Standalone OOTD for the day only (no trip-linked day OOTDs, no regular events).
    static func outfitOfTheDayEvent(
        for date: Date,
        events: [Event],
        viewerIsOwner: Bool,
        viewerIsFriend: Bool
    ) -> Event? {
        let calendar = Calendar.current
        let ootds = events.filter {
            $0.isOutfitOfTheDay
                && !$0.isTripLinkedDayOOTD
                && eventOccupies(date, event: $0, calendar: calendar)
                && $0.eventVisibility.isVisibleOnProfileCalendar(
                    viewerIsOwner: viewerIsOwner,
                    viewerIsFriend: viewerIsFriend
                )
        }
        return ootds.min { ($0.createdAt ?? .distantFuture) < ($1.createdAt ?? .distantFuture) }
    }

    /// OOTD with wardrobe content for the day square (nil when empty / missing).
    static func wardrobeEvent(
        for date: Date,
        events: [Event],
        viewerIsOwner: Bool,
        viewerIsFriend: Bool
    ) -> Event? {
        guard let ootd = outfitOfTheDayEvent(
            for: date,
            events: events,
            viewerIsOwner: viewerIsOwner,
            viewerIsFriend: viewerIsFriend
        ), EventTripDayWardrobe.hasWardrobeContent(ootd) else {
            return nil
        }
        return ootd
    }

    /// Fitting mosaic thumbnails for the OOTD cell (1 / 2 / 2×2 / √N).
    static func ootdThumbnails(
        for date: Date,
        events: [Event],
        viewerIsOwner: Bool,
        viewerIsFriend: Bool
    ) -> [EventSelectedThumbnail] {
        guard let ootd = wardrobeEvent(
            for: date,
            events: events,
            viewerIsOwner: viewerIsOwner,
            viewerIsFriend: viewerIsFriend
        ) else { return [] }
        return EventTripDayWardrobe.thumbnails(for: ootd)
    }

    private static func eventOccupies(_ date: Date, event: Event, calendar: Calendar) -> Bool {
        guard let start = event.startDate else { return false }
        let end = event.endDate ?? start
        let dayStart = calendar.startOfDay(for: date)
        guard let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) else { return false }

        if isAllDayEvent(start: start, end: end, calendar: calendar) {
            let startDay = calendar.startOfDay(for: start)
            let endDay = calendar.startOfDay(for: end)
            return dayStart >= startDay && dayStart <= endDay
        }
        return start < dayEnd && end > dayStart
    }

    private static func isAllDayEvent(start: Date, end: Date, calendar: Calendar) -> Bool {
        let startParts = calendar.dateComponents([.hour, .minute], from: start)
        let endParts = calendar.dateComponents([.hour, .minute], from: end)
        return (startParts.hour == 0 && startParts.minute == 0)
            && (endParts.hour == 0 && endParts.minute == 0)
    }
}

/// Seven-day window (today−2 … today+4), three visible at a time starting on today; arrows shift by two days.
private struct ProfileCalendarStripView: View {
    @Environment(\.managedObjectContext) private var viewContext
    @Environment(\.appCapabilities) private var appCapabilities
    @EnvironmentObject private var authSession: AuthSession

    var onQuickAddOotd: (Date) -> Void
    var onViewOotd: (Event) -> Void
    var onReplaceOotd: ((Event) -> Void)? = nil
    var viewerIsOwner: Bool
    var viewerIsFriend: Bool
    /// Whose events to show. Defaults to the signed-in user when `nil`.
    var calendarOwnerUserId: String? = nil
    /// Other-user empty day cells: Redress when the viewer can Redress this profile.
    var allowsRedress: Bool = false
    var onRedressOotdDay: ((Date, Event?) -> Void)? = nil

    @State private var events: [Event] = []
    @State private var visibleStartIndex = Self.defaultVisibleStartIndex
    @State private var showCalendarToast = false
    @State private var calendarToastMessage = ""

    private static let totalDayCount = 7
    private static let visibleDayCount = 3
    private static let scrollStep = 2
    private static let leadingDayOffset = -2
    /// Index of today within `calendarDays` (today−2 … today+4).
    private static let defaultVisibleStartIndex = 2

    private let calendar = Calendar.current

    private var resolvedCalendarOwnerUserId: String? {
        calendarOwnerUserId ?? authSession.userId?.uuidString
    }

    private var calendarDays: [Date] {
        let today = calendar.startOfDay(for: Date())
        return (0..<Self.totalDayCount).compactMap {
            calendar.date(byAdding: .day, value: Self.leadingDayOffset + $0, to: today)
        }
    }

    private var visibleDays: [Date] {
        let end = min(visibleStartIndex + Self.visibleDayCount, calendarDays.count)
        guard visibleStartIndex < end else { return [] }
        return Array(calendarDays[visibleStartIndex..<end])
    }

    private var canScrollLeft: Bool {
        visibleStartIndex > 0
    }

    private var canScrollRight: Bool {
        visibleStartIndex + Self.visibleDayCount < calendarDays.count
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Text("OOTD")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.gray)

                Spacer(minLength: 0)

                HStack(spacing: 4) {
                    stripChevron(systemName: "chevron.left", enabled: canScrollLeft) {
                        visibleStartIndex = max(0, visibleStartIndex - Self.scrollStep)
                    }
                    stripChevron(systemName: "chevron.right", enabled: canScrollRight) {
                        let maxStart = max(0, calendarDays.count - Self.visibleDayCount)
                        visibleStartIndex = min(maxStart, visibleStartIndex + Self.scrollStep)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 4)

            HStack(alignment: .top, spacing: 8) {
                ForEach(visibleDays, id: \.self) { date in
                    let ootdEvent = ProfileCalendarResolver.outfitOfTheDayEvent(
                        for: date,
                        events: events,
                        viewerIsOwner: viewerIsOwner,
                        viewerIsFriend: viewerIsFriend
                    )
                    let wardrobeEvent = ProfileCalendarResolver.wardrobeEvent(
                        for: date,
                        events: events,
                        viewerIsOwner: viewerIsOwner,
                        viewerIsFriend: viewerIsFriend
                    )
                    ProfileCalendarDayCell(
                        date: date,
                        thumbnails: ProfileCalendarResolver.ootdThumbnails(
                            for: date,
                            events: events,
                            viewerIsOwner: viewerIsOwner,
                            viewerIsFriend: viewerIsFriend
                        ),
                        wardrobeEvent: wardrobeEvent,
                        ootdEvent: ootdEvent,
                        showsPrivacyMenu: appCapabilities.enablesCloudSync && viewerIsOwner,
                        allowsQuickAdd: viewerIsOwner,
                        allowsRedress: allowsRedress,
                        onQuickAdd: { onQuickAddOotd(date) },
                        onPrivacyChange: { visibility in
                            setOotdPrivacy(visibility, for: date, existingEvent: ootdEvent)
                        },
                        onViewOutfit: {
                            guard let wardrobeEvent else { return }
                            onViewOotd(wardrobeEvent)
                        },
                        onReplaceOotd: viewerIsOwner
                            ? {
                                let event = ootdEvent ?? wardrobeEvent
                                guard let event, event.isOutfitOfTheDay else { return }
                                onReplaceOotd?(event)
                            }
                            : nil,
                        onRemoveOotd: viewerIsOwner
                            ? {
                                removeOotd(ootdEvent: ootdEvent, wardrobeEvent: wardrobeEvent)
                            }
                            : nil,
                        onRedress: {
                            onRedressOotdDay?(date, ootdEvent)
                        }
                    )
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 8)
        }
        .overlay(alignment: .top) {
            if showCalendarToast {
                Text(calendarToastMessage)
                    .font(.subheadline)
                    .foregroundColor(.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(.black.opacity(0.8))
                    .clipShape(Capsule())
                    .padding(.top, 4)
                    .padding(.horizontal, 16)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Outfit of the day")
        .task(id: resolvedCalendarOwnerUserId) {
            fetchEvents()
        }
    }

    private func stripChevron(
        systemName: String,
        enabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.caption2)
                .foregroundColor(.primary)
                .frame(width: 22, height: 22)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .accessibilityHidden(!enabled)
    }

    private func fetchEvents() {
        let request = NSFetchRequest<Event>(entityName: "Event")
        request.sortDescriptors = [NSSortDescriptor(keyPath: \Event.createdAt, ascending: false)]
        let notDeleted = NSPredicate(format: "isSoftDeleted != YES OR isSoftDeleted == nil")
        if let uid = resolvedCalendarOwnerUserId {
            request.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
                NSPredicate(format: "userId == %@", uid),
                notDeleted,
            ])
        } else {
            request.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
                NSPredicate(value: false),
                notDeleted,
            ])
        }
        do {
            events = try viewContext.fetch(request)
        } catch {
            events = []
        }
    }

    private func setOotdPrivacy(
        _ visibility: WardrobeVisibility,
        for date: Date,
        existingEvent: Event?
    ) {
        guard let event = existingEvent else { return }
        let previous = event.eventVisibility
        guard previous != visibility else { return }
        event.eventVisibility = visibility
        setUpdatedAt(event)
        do {
            try viewContext.save()
            SyncService.shared.syncEventIfNeeded(event)
            fetchEvents()
            showCalendarPrivacyToast(visibility)
        } catch {
            print("⚠️ Failed to update OOTD privacy: \(error.localizedDescription)")
        }
    }

    private func removeOotd(ootdEvent: Event?, wardrobeEvent: Event?) {
        let event = ootdEvent ?? wardrobeEvent
        guard let event, event.isOutfitOfTheDay else { return }
        softDelete(event)
        do {
            try viewContext.save()
            SyncService.shared.syncEventIfNeeded(event)
            fetchEvents()
        } catch {
            print("⚠️ Failed to remove OOTD: \(error.localizedDescription)")
        }
    }

    private func showCalendarPrivacyToast(_ visibility: WardrobeVisibility) {
        calendarToastMessage = "Privacy set to \(visibility.menuLabel)"
        withAnimation(.easeInOut(duration: 0.18)) {
            showCalendarToast = true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
            withAnimation(.easeInOut(duration: 0.22)) {
                showCalendarToast = false
            }
        }
    }
}

private struct ProfileCalendarDayCell: View {
    let date: Date
    let thumbnails: [EventSelectedThumbnail]
    let wardrobeEvent: Event?
    let ootdEvent: Event?
    var showsPrivacyMenu: Bool = true
    var allowsQuickAdd: Bool = true
    /// Other-user empty cells (today → future): menu with Redress.
    var allowsRedress: Bool = false
    var onQuickAdd: () -> Void
    var onPrivacyChange: (WardrobeVisibility) -> Void
    var onViewOutfit: () -> Void
    var onReplaceOotd: (() -> Void)? = nil
    var onRemoveOotd: (() -> Void)? = nil
    var onRedress: (() -> Void)? = nil

    private let calendar = Calendar.current

    private var dayLabel: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "EEE d"
        return formatter.string(from: date)
    }

    private var isToday: Bool {
        calendar.isDateInToday(date)
    }

    /// Past days are not redressable; today and future are.
    private var isRedressableDay: Bool {
        let today = calendar.startOfDay(for: Date())
        let day = calendar.startOfDay(for: date)
        return day >= today
    }

    private var showsEmptyRedressMenu: Bool {
        allowsRedress && isRedressableDay && onRedress != nil
    }

    private var hasWardrobeContent: Bool {
        !thumbnails.isEmpty
    }

    private var isOotdWardrobe: Bool {
        wardrobeEvent?.isOutfitOfTheDay == true
    }

    private var accessibilityDateText: String {
        let formatter = DateFormatter()
        formatter.locale = Locale.current
        formatter.dateStyle = .full
        return formatter.string(from: date)
    }

    var body: some View {
        VStack(spacing: 6) {
            dateLabelRow
            outfitSquare
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(
            hasWardrobeContent
                ? "\(accessibilityDateText), outfit of the day"
                : allowsQuickAdd
                    ? "\(accessibilityDateText), add outfit"
                    : showsEmptyRedressMenu
                        ? "\(accessibilityDateText), no outfit, Redress"
                        : "\(accessibilityDateText), no outfit"
        )
    }

    @ViewBuilder
    private var outfitSquare: some View {
        if hasWardrobeContent {
            Menu {
                Button(action: onViewOutfit) {
                    Label("View Outfit", systemImage: "eye")
                }
                if isOotdWardrobe {
                    Button {
                        onReplaceOotd?()
                    } label: {
                        Label("Replace OOTD", systemImage: "arrow.triangle.2.circlepath")
                    }
                    Button(role: .destructive) {
                        onRemoveOotd?()
                    } label: {
                        Label("Remove OOTD", systemImage: "trash")
                    }
                }
            } label: {
                outfitThumbnailSquare
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(accessibilityDateText), outfit actions")
        } else if allowsQuickAdd {
            Menu {
                Button(action: onQuickAdd) {
                    Label("Add OOTD", systemImage: "hanger")
                }
            } label: {
                Color(.systemBackground)
                    .aspectRatio(1, contentMode: .fit)
                    .overlay {
                        Image(systemName: "plus")
                            .font(.title2)
                            .foregroundStyle(.secondary)
                    }
                    .clipped()
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(accessibilityDateText), add outfit")
        } else if showsEmptyRedressMenu {
            Menu {
                Button {
                    onRedress?()
                } label: {
                    Label {
                        Text("Redress")
                    } icon: {
                        Image("Redress.SFSymbol")
                    }
                }
            } label: {
                emptyOtherUserSquare
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(accessibilityDateText), no outfit, Redress")
        } else {
            emptyOtherUserSquare
                .accessibilityLabel("\(accessibilityDateText), no outfit")
        }
    }

    private var emptyOtherUserSquare: some View {
        // Other-user empty day: white square + icon/message (not gray fill).
        Color(.systemBackground)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                VStack(spacing: 6) {
                    Image(systemName: "hanger")
                        .font(.body)
                        .foregroundStyle(.secondary)
                    Text("No outfit")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 4)
                }
            }
            .clipped()
    }

    private var outfitThumbnailSquare: some View {
        Color(.systemBackground)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                EventSelectedItemsDisplayArea(
                    thumbnails: thumbnails,
                    fillsEdgeToEdge: true
                )
            }
            .clipped()
    }

    @ViewBuilder
    private var dateLabelRow: some View {
        if isOotdWardrobe, showsPrivacyMenu, ootdEvent != nil {
            Menu {
                ForEach(WardrobeVisibility.allCases) { visibility in
                    Button {
                        onPrivacyChange(visibility)
                    } label: {
                        Label {
                            HStack {
                                Text(visibility.menuLabel)
                                if ootdEvent?.eventVisibility == visibility {
                                    Spacer()
                                    Image(systemName: "checkmark")
                                }
                            }
                        } icon: {
                            Image(systemName: visibility.iconName)
                        }
                    }
                }
            } label: {
                dateHeaderLabel
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(accessibilityDateText), outfit privacy")
        } else {
            dateHeaderLabel
        }
    }

    private var dateHeaderLabel: some View {
        HStack(spacing: 4) {
            if isOotdWardrobe, let ootdEvent {
                Image(systemName: ootdEvent.eventVisibility.iconName)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            dateLabelText
        }
    }

    private var dateLabelText: some View {
        Text(dayLabel)
            .font(.caption.weight(isToday ? .semibold : .regular))
            .foregroundStyle(isToday ? Color.primary : Color.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
    }
}

// MARK: - Outfit of the day (other-user profile header)

/// Calendar event-style day card: date number + weekday band, then outfit/placeholder square.
struct ProfileOutfitOfTheDayCard: View {
    let date: Date
    var allowsAddingPhoto: Bool = true

    @State private var showPhotoSourceDialog = false
    @State private var showImagePicker = false
    @State private var imagePickerSource: UIImagePickerController.SourceType = .photoLibrary
    @State private var pickerImage: UIImage?
    @State private var outfitImage: UIImage?

    private let cornerRadius: CGFloat = 10
    private let calendar = Calendar.current

    private var dayNumberText: String {
        String(calendar.component(.day, from: date))
    }

    private var weekdayText: String {
        let formatter = DateFormatter()
        formatter.locale = Locale.current
        formatter.setLocalizedDateFormatFromTemplate("EEE")
        return formatter.string(from: date).uppercased()
    }

    private var accessibilityDateText: String {
        let formatter = DateFormatter()
        formatter.locale = Locale.current
        formatter.dateStyle = .full
        return formatter.string(from: date)
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 2) {
                Text(dayNumberText)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.white)

                Text(weekdayText)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .padding(.horizontal, 4)
            .background(Color(UIColor.systemGray))

            outfitPhotoSquare
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(Color(UIColor.separator), lineWidth: 1)
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilityDateText)
        .confirmationDialog(
            "Add Outfit Photo",
            isPresented: $showPhotoSourceDialog,
            titleVisibility: .visible
        ) {
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                Button("Take Photo") {
                    imagePickerSource = .camera
                    showImagePicker = true
                }
            }
            Button("Choose from Library") {
                imagePickerSource = .photoLibrary
                showImagePicker = true
            }
            Button("Cancel", role: .cancel) {}
        }
        .sheet(isPresented: $showImagePicker) {
            ImagePicker(
                image: $pickerImage,
                sourceType: $imagePickerSource,
                allowsEditing: true,
                skipEmbeddedCrop: true
            ) { image in
                showImagePicker = false
                guard let image else { return }
                outfitImage = image
            }
        }
    }

    @ViewBuilder
    private var outfitPhotoSquare: some View {
        let square = Color(UIColor.tertiarySystemFill)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let outfitImage {
                    Image(uiImage: outfitImage)
                        .resizable()
                        .scaledToFill()
                } else {
                    Image(systemName: "hanger")
                        .font(.body)
                        .foregroundStyle(.secondary)
                }
            }
            .clipped()

        if allowsAddingPhoto {
            Button {
                showPhotoSourceDialog = true
            } label: {
                square
            }
            .buttonStyle(.plain)
            .accessibilityLabel(outfitImage == nil ? "Add outfit photo" : "Replace outfit photo")
        } else {
            square
                .accessibilityLabel(outfitImage == nil ? "Outfit placeholder" : "Outfit photo")
        }
    }
}

// MARK: - Other-user calendar placeholders (deferred — other-user-profile-calendar-deferred.mdc)
// Kept as design stubs for event-redress profile calendar; not shown in UI yet.

struct OtherUserPlaceholderEvent: Identifiable {
    let id = UUID()
    let day: String
    let date: String
    let time: String
    let location: String
}

/// Placeholder event card: SelectionHeader-style gray band + square outfit/items stub + location.
struct OtherUserPlaceholderEventCard: View {
    let event: OtherUserPlaceholderEvent

    private let cornerRadius: CGFloat = 10

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 2) {
                Text(event.day.uppercased())
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                Text(event.date)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.white)

                Text(event.time)
                    .font(.caption2)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .padding(.horizontal, 4)
            .background(Color(UIColor.systemGray))

            Color(UIColor.tertiarySystemFill)
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    Image(systemName: "hanger")
                        .font(.body)
                        .foregroundStyle(.secondary)
                }
                .accessibilityLabel("Chosen items or outfit placeholder")

            HStack(spacing: 3) {
                Image(systemName: "mappin")
                    .font(.caption2)
                Text(event.location)
                    .font(.caption2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 4)
            .padding(.vertical, 6)
            .background(Color(.systemBackground))
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(Color(UIColor.separator), lineWidth: 1)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(event.day) \(event.date), \(event.time), \(event.location)")
    }
}
