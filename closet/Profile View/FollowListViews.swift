//
//  FollowListViews.swift
//  closet
//

import SwiftUI

enum FriendsSegment: String, CaseIterable, Identifiable, Hashable {
    case friends
    case followers
    case following
    case pending

    var id: String { rawValue }

    var navigationTitle: String {
        switch self {
        case .friends: "Friends"
        case .followers: "Followers"
        case .following: "Following"
        case .pending: "Pending"
        }
    }

    var emptyMessage: String {
        switch self {
        case .friends: "No friends yet"
        case .followers: "No followers yet"
        case .following: "Not following anyone yet"
        case .pending: "No pending friend requests."
        }
    }

    /// Tabs always shown (Pending is conditional).
    static var standardCases: [FriendsSegment] { [.friends, .followers, .following] }
}

/// Friends / Followers / Following lists with search, opened from profile social counts.
/// Own profile also shows a Pending tab when the user has outgoing friend requests.
struct FriendsView: View {
    let userId: UUID
    let friendsCount: Int
    let followersCount: Int
    let followingCount: Int
    var initialSegment: FriendsSegment = .friends
    /// Shared with Profile — same pattern as `ItemFilterView` / read-only detail.
    var tabBarHideState: TabBarHideState? = nil
    var navigationPath: Binding<NavigationPath>? = nil

    @EnvironmentObject private var supabaseService: SupabaseService
    @EnvironmentObject private var authSession: AuthSession

    @State private var selectedSegment: FriendsSegment
    @State private var friendsSearchText = ""
    @State private var followersSearchText = ""
    @State private var followingSearchText = ""
    @State private var pendingSearchText = ""
    @State private var friends: [PublicUserProfile] = []
    @State private var followers: [PublicUserProfile] = []
    @State private var following: [PublicUserProfile] = []
    @State private var pendingOutgoing: [PublicUserProfile] = []
    @State private var isLoadingFriends = true
    @State private var isLoadingFollowers = true
    @State private var isLoadingFollowing = true
    @State private var isLoadingPending = true
    @State private var friendsError: String?
    @State private var followersError: String?
    @State private var followingError: String?
    @State private var pendingError: String?
    @State private var unsendingUserIds: Set<UUID> = []
    @State private var selectedProfile: PublicUserProfile?

    init(
        userId: UUID,
        friendsCount: Int = 0,
        followersCount: Int,
        followingCount: Int,
        initialSegment: FriendsSegment = .friends,
        tabBarHideState: TabBarHideState? = nil,
        navigationPath: Binding<NavigationPath>? = nil
    ) {
        self.userId = userId
        self.friendsCount = friendsCount
        self.followersCount = followersCount
        self.followingCount = followingCount
        self.initialSegment = initialSegment
        self.tabBarHideState = tabBarHideState
        self.navigationPath = navigationPath
        let start = initialSegment == .pending ? FriendsSegment.friends : initialSegment
        _selectedSegment = State(initialValue: start)
    }

    private var isViewingOwnList: Bool {
        authSession.userId == userId
    }

    private var pickerSegments: [FriendsSegment] {
        var segments = FriendsSegment.standardCases
        if isViewingOwnList, !pendingOutgoing.isEmpty || selectedSegment == .pending {
            segments.append(.pending)
        }
        return segments
    }

    private var friendsPickerCount: Int {
        isLoadingFriends ? friendsCount : friends.count
    }

    private var followersPickerCount: Int {
        isLoadingFollowers ? followersCount : followers.count
    }

    private var followingPickerCount: Int {
        isLoadingFollowing ? followingCount : following.count
    }

    private var pendingPickerCount: Int {
        pendingOutgoing.count
    }

    private var displayedFriends: [PublicUserProfile] {
        filtered(friends, query: friendsSearchText)
    }

    private var displayedFollowers: [PublicUserProfile] {
        filtered(followers, query: followersSearchText)
    }

    private var displayedFollowing: [PublicUserProfile] {
        filtered(following, query: followingSearchText)
    }

    private var displayedPending: [PublicUserProfile] {
        filtered(pendingOutgoing, query: pendingSearchText)
    }

    var body: some View {
        if navigationPath != nil {
            friendsChrome
        } else {
            friendsChrome
                .navigationDestination(item: $selectedProfile) { profile in
                    ProfileView(viewedProfile: profile, sharedTabBarHideState: tabBarHideState)
                }
        }
    }

    private var friendsChrome: some View {
        VStack(spacing: 0) {
            Picker("", selection: $selectedSegment) {
                ForEach(pickerSegments) { segment in
                    Text(pickerLabel(for: segment)).tag(segment)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.top, 8)
            .padding(.bottom, 8)
            .frame(maxWidth: .infinity)
            .background(Color(UIColor.secondarySystemBackground))

            TabView(selection: $selectedSegment) {
                friendsPage(
                    segment: .friends,
                    searchText: $friendsSearchText,
                    profiles: displayedFriends,
                    isLoading: isLoadingFriends,
                    loadError: friendsError
                )
                .tag(FriendsSegment.friends)

                friendsPage(
                    segment: .followers,
                    searchText: $followersSearchText,
                    profiles: displayedFollowers,
                    isLoading: isLoadingFollowers,
                    loadError: followersError
                )
                .tag(FriendsSegment.followers)

                friendsPage(
                    segment: .following,
                    searchText: $followingSearchText,
                    profiles: displayedFollowing,
                    isLoading: isLoadingFollowing,
                    loadError: followingError
                )
                .tag(FriendsSegment.following)

                if pickerSegments.contains(.pending) {
                    friendsPage(
                        segment: .pending,
                        searchText: $pendingSearchText,
                        profiles: displayedPending,
                        isLoading: isLoadingPending,
                        loadError: pendingError,
                        showsUnsend: true
                    )
                    .tag(FriendsSegment.pending)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .background(Color(.systemBackground))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground))
        .navigationTitle(selectedSegment.navigationTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar((tabBarHideState?.shouldHideTabBar ?? false) ? .hidden : .automatic, for: .tabBar)
        .onAppear {
            tabBarHideState?.shouldHideTabBar = true
        }
        .toolbarBackground(Color(UIColor.secondarySystemBackground), for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .modifier(NavigationBarHairlineHidden(backgroundColor: UIColor.secondarySystemBackground))
        .task(id: supabaseService.friendshipEpoch) {
            await loadAll()
        }
        .onChange(of: pendingOutgoing.count) { _, count in
            if count == 0, !isLoadingPending, selectedSegment == .pending {
                selectedSegment = .friends
            }
        }
    }

    private func pickerLabel(for segment: FriendsSegment) -> String {
        switch segment {
        case .friends: return "Friends (\(friendsPickerCount))"
        case .followers: return "Followers (\(followersPickerCount))"
        case .following: return "Following (\(followingPickerCount))"
        case .pending: return "Pending (\(pendingPickerCount))"
        }
    }

    @ViewBuilder
    private func friendsPage(
        segment: FriendsSegment,
        searchText: Binding<String>,
        profiles: [PublicUserProfile],
        isLoading: Bool,
        loadError: String?,
        showsUnsend: Bool = false
    ) -> some View {
        VStack(spacing: 0) {
            HStack {
                TextField("Search users", text: searchText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(Color(.systemBackground))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(Color(.separator), lineWidth: 0.5)
                    )
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
            .background(Color(.systemBackground))

            Group {
                if isLoading {
                    ProgressView("Loading \(segment.navigationTitle.lowercased())…")
                        .padding()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let loadError {
                    Text(loadError)
                        .foregroundStyle(.red)
                        .font(.caption)
                        .padding()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if profiles.isEmpty {
                    Text(emptyMessage(for: segment, searchText: searchText.wrappedValue))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List(profiles) { profile in
                        profileListRow(profile, showsUnsend: showsUnsend)
                            .listRowBackground(Color(.systemBackground))
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .background(Color(.systemBackground))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(.systemBackground))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground))
    }

    private func emptyMessage(for segment: FriendsSegment, searchText: String) -> String {
        if !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "No users found"
        }
        if segment == .friends, isViewingOwnList {
            return "You don’t have any friends yet. Add friends from Users."
        }
        if segment == .friends, !isViewingOwnList {
            return "No friends to show."
        }
        return segment.emptyMessage
    }

    @ViewBuilder
    private func profileListRow(_ profile: PublicUserProfile, showsUnsend: Bool) -> some View {
        HStack(spacing: 12) {
            if isOwnUser(profile) {
                profileRow(profile)
            } else {
                Button {
                    openProfile(profile)
                } label: {
                    profileRow(profile)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            if showsUnsend {
                Button("Unsend") {
                    Task { await unsendPendingRequest(to: profile.userId) }
                }
                .buttonStyle(.bordered)
                .font(.caption)
                .disabled(unsendingUserIds.contains(profile.userId))
            }
        }
    }

    private func profileRow(_ profile: PublicUserProfile) -> some View {
        HStack(spacing: 12) {
            PublicUserProfileAvatarView(profile: profile, size: 44)
            VStack(alignment: .leading, spacing: 4) {
                Text(profile.username)
                    .font(.headline)
                if let name = profile.displayName, !name.isEmpty {
                    Text(name)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
    }

    private func isOwnUser(_ profile: PublicUserProfile) -> Bool {
        guard let ownId = authSession.userId else { return false }
        return profile.userId == ownId
    }

    private func openProfile(_ profile: PublicUserProfile) {
        guard !isOwnUser(profile) else { return }
        if let navigationPath {
            navigationPath.wrappedValue.append(ProfileRoute.otherUser(profile))
        } else {
            selectedProfile = profile
        }
    }

    private func filtered(_ profiles: [PublicUserProfile], query: String) -> [PublicUserProfile] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return profiles }
        return profiles.filter { profile in
            profile.username.localizedCaseInsensitiveContains(trimmed)
                || (profile.displayName ?? "").localizedCaseInsensitiveContains(trimmed)
        }
    }

    private func loadAll() async {
        async let friendsLoad: Void = loadFriends()
        async let followersLoad: Void = loadFollowers()
        async let followingLoad: Void = loadFollowing()
        async let pendingLoad: Void = loadPendingOutgoing()
        _ = await (friendsLoad, followersLoad, followingLoad, pendingLoad)
    }

    private func loadFriends() async {
        await MainActor.run {
            isLoadingFriends = true
            friendsError = nil
        }
        do {
            let fetched = try await supabaseService.fetchFriends(forUserId: userId)
            await MainActor.run {
                friends = fetched
                isLoadingFriends = false
            }
            ProfileAvatarImageCache.prefetch(profiles: fetched)
        } catch {
            await MainActor.run {
                friends = []
                friendsError = error.localizedDescription
                isLoadingFriends = false
            }
        }
    }

    private func loadFollowers() async {
        await MainActor.run {
            isLoadingFollowers = true
            followersError = nil
        }
        do {
            let fetched = try await supabaseService.fetchFollowerProfiles(forUserId: userId)
            await MainActor.run {
                followers = fetched
                isLoadingFollowers = false
            }
            ProfileAvatarImageCache.prefetch(profiles: fetched)
        } catch {
            await MainActor.run {
                followers = []
                followersError = error.localizedDescription
                isLoadingFollowers = false
            }
        }
    }

    private func loadFollowing() async {
        await MainActor.run {
            isLoadingFollowing = true
            followingError = nil
        }
        do {
            let fetched = try await supabaseService.fetchFollowingProfiles(forUserId: userId)
            await MainActor.run {
                following = fetched
                isLoadingFollowing = false
            }
            ProfileAvatarImageCache.prefetch(profiles: fetched)
        } catch {
            await MainActor.run {
                following = []
                followingError = error.localizedDescription
                isLoadingFollowing = false
            }
        }
    }

    private func loadPendingOutgoing() async {
        guard isViewingOwnList else {
            await MainActor.run {
                pendingOutgoing = []
                isLoadingPending = false
                pendingError = nil
            }
            return
        }
        await MainActor.run {
            isLoadingPending = true
            pendingError = nil
        }
        do {
            let fetched = try await supabaseService.fetchOutgoingPendingFriendRequests()
            await MainActor.run {
                pendingOutgoing = fetched
                isLoadingPending = false
            }
            ProfileAvatarImageCache.prefetch(profiles: fetched)
        } catch {
            await MainActor.run {
                pendingOutgoing = []
                pendingError = error.localizedDescription
                isLoadingPending = false
            }
        }
    }

    private func unsendPendingRequest(to targetUserId: UUID) async {
        await MainActor.run { unsendingUserIds.insert(targetUserId) }
        defer { Task { @MainActor in unsendingUserIds.remove(targetUserId) } }
        do {
            try await supabaseService.cancelFriendRequest(toUserId: targetUserId)
            await MainActor.run {
                pendingOutgoing.removeAll { $0.userId == targetUserId }
            }
        } catch {
            print("Failed to unsend friend request: \(error.localizedDescription)")
        }
    }
}

/// Back-compat wrappers (deep links / older call sites).
struct FollowingView: View {
    let userId: UUID
    var followingCount: Int = 0
    var followersCount: Int = 0

    var body: some View {
        FriendsView(
            userId: userId,
            friendsCount: 0,
            followersCount: followersCount,
            followingCount: followingCount,
            initialSegment: .following
        )
    }
}

struct FollowersView: View {
    let userId: UUID
    var followingCount: Int = 0
    var followersCount: Int = 0

    var body: some View {
        FriendsView(
            userId: userId,
            friendsCount: 0,
            followersCount: followersCount,
            followingCount: followingCount,
            initialSegment: .followers
        )
    }
}
