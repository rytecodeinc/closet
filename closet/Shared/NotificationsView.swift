//
//  NotificationsView.swift
//  closet
//
//  Notifications list + toolbar bell (friend requests, Redress, etc.).
//

import SwiftUI
import CoreData
import UIKit

private struct RemoteSquareThumbnailView: View {
    let url: URL?
    var size: CGFloat = 56

    @State private var image: UIImage?
    @State private var loadedURLKey: String?
    @State private var isLoading = false

    var body: some View {
        Group {
            if let image = displayedImage {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else if url != nil, isLoading {
                placeholder
                    .overlay { ProgressView().scaleEffect(0.7) }
            } else {
                placeholder
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .task(id: url?.absoluteString ?? "") {
            await loadImage()
        }
    }

    /// Prefer in-state, then process-wide cache (List filter remounts must not refetch).
    private var displayedImage: UIImage? {
        if let image { return image }
        guard let key = url?.absoluteString else { return nil }
        return NotificationThumbnailImageCache.image(for: key)
    }

    private var placeholder: some View {
        ZStack {
            Color(.systemGray6)
            Image(systemName: "photo")
                .foregroundStyle(.secondary)
        }
    }

    @MainActor
    private func loadImage() async {
        guard let url else {
            image = nil
            loadedURLKey = nil
            isLoading = false
            return
        }

        let urlKey = url.absoluteString
        if loadedURLKey == urlKey, image != nil {
            return
        }
        if let cached = NotificationThumbnailImageCache.image(for: urlKey) {
            image = cached
            loadedURLKey = urlKey
            isLoading = false
            return
        }

        // Keep prior image when URL changes; only show spinner when nothing to display.
        isLoading = displayedImage == nil
        defer { isLoading = false }

        do {
            var request = URLRequest(url: url)
            request.cachePolicy = .returnCacheDataElseLoad
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse,
                  (200...299).contains(http.statusCode),
                  let loaded = UIImage(data: data) else {
                return
            }
            NotificationThumbnailImageCache.store(loaded, for: urlKey)
            image = loaded
            loadedURLKey = urlKey
        } catch {
            // Keep placeholder / prior image on failure.
        }
    }
}

/// Memory cache for notification content thumbnails (items / outfits / Redress).
/// Survives `List` remounts when switching All / Items / Outfits / … filters.
private enum NotificationThumbnailImageCache {
    private static let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 120
        c.totalCostLimit = 48 * 1024 * 1024
        return c
    }()

    static func image(for key: String) -> UIImage? {
        cache.object(forKey: key as NSString)
    }

    static func store(_ image: UIImage, for key: String) {
        let cost = Int(image.size.width * image.size.height * image.scale * image.scale * 4)
        cache.setObject(image, forKey: key as NSString, cost: max(cost, 1))
    }
}

struct NotificationsBellButton: View {
    var onTap: () -> Void

    @EnvironmentObject private var supabaseService: SupabaseService
    @EnvironmentObject private var authSession: AuthSession

    @State private var unreadNotificationsCount = 0

    var body: some View {
        Button {
            onTap()
        } label: {
            bellLabel
        }
        .task(id: authSession.userId) {
            await refreshUnreadCount()
        }
    }

    private var bellLabel: some View {
        ZStack(alignment: .topTrailing) {
            Image(systemName: "bell")
            if unreadNotificationsCount > 0 {
                Text("\(min(unreadNotificationsCount, 99))")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 2)
                    .background(Color.red)
                    .clipShape(Capsule())
                    .offset(x: 8, y: -8)
            }
        }
    }

    private func refreshUnreadCount() async {
        guard authSession.isAuthenticated else {
            unreadNotificationsCount = 0
            return
        }

        do {
            let fetched = try await supabaseService.fetchNotifications()
            unreadNotificationsCount = fetched.filter { !$0.is_read }.count
        } catch {
            unreadNotificationsCount = 0
        }
    }
}

struct NotificationsView: View {
    var onDismiss: () -> Void = {}
    var tabBarHideState: TabBarHideState? = nil
    var navigationPath: Binding<NavigationPath>? = nil

    @EnvironmentObject private var supabaseService: SupabaseService
    @EnvironmentObject private var authSession: AuthSession
    @EnvironmentObject private var deepLinkRouter: DeepLinkRouter
    @Environment(\.managedObjectContext) private var viewContext

    private enum NotificationFilter: String, CaseIterable, Identifiable {
        case all = "All"
        case items = "Items"
        case outfits = "Outfits"
        case events = "Events"
        case friends = "Friends"

        var id: String { rawValue }
    }

    @State private var notifications: [NotificationRecord] = []
    @State private var selectedFilter: NotificationFilter = .all
    @State private var isLoadingNotifications = false
    @State private var notificationsError: String?
    @State private var respondingNotificationIds: Set<UUID> = []
    @State private var selectedPendingRedress: RedressDetailDestination?
    @State private var selectedLikedOutfitURI: String?
    @State private var selectedLikedItemURI: String?
    @State private var selectedProfile: PublicUserProfile?
    @State private var selectedEventInviteId: UUID?
    @State private var selectedHostEventURI: String?
    @State private var showDeclineEventConfirmFor: UUID?
    @State private var actorProfilesByUserId: [UUID: PublicUserProfile] = [:]
    @State private var openingSuggestionId: UUID?
    @State private var openingLikedOutfitId: UUID?
    @State private var openingLikedItemId: UUID?
    @State private var suggestionThumbnailURLs: [UUID: URL] = [:]

    private var filteredNotifications: [NotificationRecord] {
        notifications.filter { matchesFilter($0, selectedFilter) }
    }

    var body: some View {
        notificationsContent
            .navigationTitle("Notifications")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(item: $selectedPendingRedress) { destination in
                RedressDetailView(
                    recipientUserId: destination.recipientUserId,
                    wardrobeId: destination.wardrobeId,
                    suggestionSummary: destination.suggestionSummary,
                    viewerRole: destination.viewerRole,
                    onSuggestionResolved: {
                        Task { await loadNotifications() }
                    },
                    backButtonTitle: "Notifications"
                )
            }
            .navigationDestination(item: $selectedLikedOutfitURI) { uriString in
                Group {
                    if let outfit = managedOutfit(forURI: uriString) {
                        OutfitDetailView(
                            outfit: outfit,
                            initialWardrobe: preferredWardrobe(for: outfit)
                        )
                    } else {
                        Text("This outfit is no longer available.")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationDestination(item: $selectedLikedItemURI) { uriString in
                Group {
                    if let item = managedItem(forURI: uriString) {
                        ItemDetailView(item: item)
                    } else {
                        Text("This item is no longer available.")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationDestination(item: $selectedProfile) { profile in
                // Keep binding until system pop — same as FriendsView → profile.
                // Clearing onAppear orphans this push and breaks Back.
                ProfileView(viewedProfile: profile, sharedTabBarHideState: tabBarHideState)
            }
            .navigationDestination(item: $selectedEventInviteId) { eventId in
                EventInviteeView(
                    eventId: eventId,
                    tabBarHideState: tabBarHideState,
                    onResolved: {
                        Task { await loadNotifications() }
                    }
                )
            }
            .navigationDestination(item: $selectedHostEventURI) { uri in
                if let event = localEvent(uriString: uri) {
                    EventDetailView(
                        event: event,
                        navigationPath: navigationPath ?? .constant(NavigationPath()),
                        tabBarHideState: tabBarHideState ?? TabBarHideState()
                    )
                } else {
                    Text("Event is no longer available.")
                        .foregroundStyle(.secondary)
                        .padding()
                }
            }
            .task {
                await loadNotifications(markPassiveAsRead: true)
                presentPendingInviteFromPushIfNeeded()
            }
            .onChange(of: deepLinkRouter.pendingEventInviteId) { _, _ in
                presentPendingInviteFromPushIfNeeded()
            }
            .onDisappear {
                onDismiss()
            }
            .confirmationDialog(
                "Decline this invitation?",
                isPresented: Binding(
                    get: { showDeclineEventConfirmFor != nil },
                    set: { if !$0 { showDeclineEventConfirmFor = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("Decline", role: .destructive) {
                    if let id = showDeclineEventConfirmFor,
                       let notification = notifications.first(where: { $0.id == id }) {
                        Task { await respondToEventInvite(notification: notification, accept: false) }
                    }
                    showDeclineEventConfirmFor = nil
                }
                Button("Cancel", role: .cancel) {
                    showDeclineEventConfirmFor = nil
                }
            } message: {
                Text("You can be invited again later.")
            }
    }

    private func presentPendingInviteFromPushIfNeeded() {
        guard let eventId = deepLinkRouter.consumePendingEventInviteId() else { return }
        selectedEventInviteId = eventId
    }

    @ViewBuilder
    private var notificationsContent: some View {
        if isLoadingNotifications {
            ProgressView("Loading notifications…")
        } else if let error = notificationsError {
            Text(error)
                .foregroundColor(.red)
                .padding()
        } else {
            VStack(spacing: 0) {
                if availableNotificationFilters.count > 1 {
                    notificationFilterPicker
                }
                if notifications.isEmpty {
                    Text("No new notifications")
                        .foregroundColor(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding()
                } else if filteredNotifications.isEmpty {
                    Text(emptyFilterMessage)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding()
                } else {
                    List(filteredNotifications) { notification in
                        notificationRow(notification)
                            .listRowBackground(Color(.systemBackground))
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .background(Color(.systemBackground))
                }
            }
        }
    }

    /// `All` plus any type tab that currently has at least one notification.
    private var availableNotificationFilters: [NotificationFilter] {
        var filters: [NotificationFilter] = [.all]
        for filter in NotificationFilter.allCases where filter != .all {
            if notifications.contains(where: { matchesFilter($0, filter) }) {
                filters.append(filter)
            }
        }
        return filters
    }

    private var notificationFilterPicker: some View {
        Picker("Filter", selection: $selectedFilter) {
            ForEach(availableNotificationFilters) { filter in
                Text(filter.rawValue).tag(filter)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .padding(.horizontal)
        .padding(.vertical, 8)
        .onChange(of: notifications.map(\.id)) { _, _ in
            if !availableNotificationFilters.contains(selectedFilter) {
                selectedFilter = .all
            }
        }
    }

    private var emptyFilterMessage: String {
        switch selectedFilter {
        case .all:
            return "No new notifications"
        case .items:
            return "No item notifications"
        case .outfits:
            return "No outfit notifications"
        case .events:
            return "No event notifications"
        case .friends:
            return "No friend notifications"
        }
    }

    private func matchesFilter(_ notification: NotificationRecord, _ filter: NotificationFilter) -> Bool {
        switch filter {
        case .all:
            return true
        case .items:
            if notification.type == "content_share",
               notification.payload?["target_type"] == "item" {
                return true
            }
            return notification.type == "content_like"
                && notification.payload?["target_type"] == "item"
        case .outfits:
            if notification.type == "outfit_suggestion"
                || notification.type == "outfit_suggestion_accepted"
                || notification.type == "outfit_suggestion_declined" {
                return true
            }
            if notification.type == "content_share",
               notification.payload?["target_type"] == "outfit" {
                return true
            }
            return notification.type == "content_like"
                && notification.payload?["target_type"] == "outfit"
        case .events:
            return notification.type == "event_invite"
                || notification.type == "event_invite_accepted"
                || notification.type == "event_invite_declined"
        case .friends:
            return notification.type == "friend_request"
                || notification.type == "friend_accepted"
        }
    }

    private func notificationRow(_ notification: NotificationRecord) -> some View {
        // Match FriendsView row: 44pt avatar, headline title, subheadline secondary date.
        HStack(spacing: 12) {
            actorAvatarButton(for: notification)

            if isOutfitLikeNotification(notification) {
                Button {
                    openLikedOutfitIfNeeded(from: notification)
                } label: {
                    notificationTextAndThumbnail(notification)
                }
                .buttonStyle(.plain)
                .disabled(openingLikedOutfitId == likedOutfitId(for: notification))
            } else if notification.type == "event_invite" {
                Button {
                    openEventInvite(from: notification)
                } label: {
                    notificationTextAndThumbnail(notification)
                }
                .buttonStyle(.plain)
            } else if notification.type == "event_invite_accepted"
                        || notification.type == "event_invite_declined" {
                Button {
                    openHostEventDetail(from: notification)
                } label: {
                    notificationTextAndThumbnail(notification)
                }
                .buttonStyle(.plain)
            } else {
                notificationTextAndThumbnail(notification)
            }
        }
        .padding(.vertical, 4)
    }

    private func notificationTextAndThumbnail(_ notification: NotificationRecord) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                notificationPrimaryLine(notification)

                if notification.type == "event_invite",
                   let caption = eventInviteCaption(for: notification) {
                    Text(caption)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else if notification.type != "outfit_suggestion",
                   let body = notification.body, !body.isEmpty {
                    Text(body)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                notificationDateLine(notification)

                if notification.type == "friend_request", notification.is_read == false {
                    friendRequestActions(for: notification)
                }

                if notification.type == "event_invite", isEventInviteStillPending(notification) {
                    eventInviteActions(for: notification)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            trailingContentThumbnail(for: notification)
        }
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private func actorAvatarButton(for notification: NotificationRecord) -> some View {
        if let profile = actorProfile(for: notification) {
            Button {
                selectedProfile = profile
            } label: {
                PublicUserProfileAvatarView(profile: profile, size: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("View \(actorDisplayName(for: notification))'s profile")
        } else {
            Circle()
                .fill(Color(.systemGray5))
                .frame(width: 44, height: 44)
                .overlay {
                    Image(systemName: "person.fill")
                        .foregroundStyle(.secondary)
                }
        }
    }

    @ViewBuilder
    private func notificationPrimaryLine(_ notification: NotificationRecord) -> some View {
        let name = actorDisplayName(for: notification)
        let suffix = notificationActionSuffix(for: notification)
        let linksActionSuffix = notification.type == "outfit_suggestion"
            || isOutfitLikeNotification(notification)

        // Single Text flow so wrapping stays left-aligned (HStack + Buttons right-align wrap).
        Text(notificationTitleAttributed(name: name, suffix: suffix, linksActionSuffix: linksActionSuffix))
            .font(.headline)
            .foregroundStyle(.primary)
            .tint(.primary)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .environment(\.openURL, OpenURLAction { url in
                switch url.scheme {
                case "closet-notification-profile":
                    if let profile = actorProfile(for: notification) {
                        selectedProfile = profile
                    }
                    return .handled
                case "closet-notification-action":
                    if isOutfitLikeNotification(notification) {
                        openLikedOutfitIfNeeded(from: notification)
                    } else {
                        openOutfitSuggestionIfNeeded(from: notification)
                    }
                    return .handled
                default:
                    return .systemAction
                }
            })
    }

    private func notificationTitleAttributed(
        name: String,
        suffix: String,
        linksActionSuffix: Bool
    ) -> AttributedString {
        var namePart = AttributedString(name)
        namePart.font = .headline
        namePart.foregroundColor = .primary
        namePart.link = URL(string: "closet-notification-profile://actor")

        var suffixPart = AttributedString(suffix)
        suffixPart.font = .headline
        suffixPart.foregroundColor = .primary
        if linksActionSuffix {
            suffixPart.link = URL(string: "closet-notification-action://content")
        }

        return namePart + suffixPart
    }

    @ViewBuilder
    private func notificationDateLine(_ notification: NotificationRecord) -> some View {
        // Same typography as FriendsView display name.
        let dateText = Text(notificationDateText(notification.created_at))
            .font(.subheadline)
            .foregroundStyle(.secondary)

        if notification.type == "outfit_suggestion" {
            Button {
                openOutfitSuggestionIfNeeded(from: notification)
            } label: {
                dateText
            }
            .buttonStyle(.plain)
        } else {
            dateText
        }
    }

    /// First week: relative → weekday. This year: `MMM d`. Older years: `MMM d, yyyy`.
    private func notificationDateText(_ date: Date) -> String {
        let calendar = Calendar.current
        let now = Date()
        let startNow = calendar.startOfDay(for: now)
        let startDate = calendar.startOfDay(for: date)
        let dayDelta = calendar.dateComponents([.day], from: startDate, to: startNow).day ?? 0

        if (0..<7).contains(dayDelta) {
            if dayDelta == 0 {
                let minutes = max(0, Int(now.timeIntervalSince(date) / 60))
                if minutes < 1 { return "Just now" }
                if minutes < 60 { return "\(minutes)m ago" }
                let hours = max(1, minutes / 60)
                return "\(hours)h ago"
            }
            if dayDelta == 1 { return "Yesterday" }
            return Self.weekdayFormatter.string(from: date)
        }

        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        return (sameYear ? Self.thisYearDateFormatter : Self.olderYearDateFormatter).string(from: date)
    }

    private static let weekdayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "EEEE"
        return formatter
    }()

    private static let thisYearDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "MMM d"
        return formatter
    }()

    private static let olderYearDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "MMM d, yyyy"
        return formatter
    }()

    @ViewBuilder
    private func trailingContentThumbnail(for notification: NotificationRecord) -> some View {
        if notification.type == "outfit_suggestion" {
            let isOpening = openingSuggestionId == suggestionId(for: notification)
            Button {
                openOutfitSuggestionIfNeeded(from: notification)
            } label: {
                ZStack {
                    outfitSuggestionThumbnail(for: notification)
                    if isOpening {
                        RoundedRectangle(cornerRadius: 8)
                            .fill(Color.black.opacity(0.25))
                        ProgressView()
                            .tint(.white)
                    }
                }
            }
            .buttonStyle(.plain)
            .disabled(isOpening)
        } else if isOutfitLikeNotification(notification) {
            let isOpening = openingLikedOutfitId == likedOutfitId(for: notification)
            ZStack {
                RemoteSquareThumbnailView(url: contentLikeImageURL(for: notification))
                if isOpening {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(Color.black.opacity(0.25))
                    ProgressView()
                        .tint(.white)
                }
            }
        } else if isItemLikeNotification(notification) {
            let isOpening = openingLikedItemId == likedContentId(for: notification)
            Button {
                openLikedItemIfNeeded(from: notification)
            } label: {
                ZStack {
                    RemoteSquareThumbnailView(url: contentLikeImageURL(for: notification))
                    if isOpening {
                        RoundedRectangle(cornerRadius: 8)
                            .fill(Color.black.opacity(0.25))
                        ProgressView()
                            .tint(.white)
                    }
                }
            }
            .buttonStyle(.plain)
            .disabled(isOpening)
        } else if notification.type == "content_like" || notification.type == "content_share" {
            RemoteSquareThumbnailView(url: contentLikeImageURL(for: notification))
        }
    }

    private func openOutfitSuggestionIfNeeded(from notification: NotificationRecord) {
        let isOpening = openingSuggestionId == suggestionId(for: notification)
        guard !isOpening else { return }
        Task { await openOutfitSuggestion(from: notification) }
    }

    private func isOutfitLikeNotification(_ notification: NotificationRecord) -> Bool {
        notification.type == "content_like" && notification.payload?["target_type"] == "outfit"
    }

    private func isItemLikeNotification(_ notification: NotificationRecord) -> Bool {
        notification.type == "content_like" && notification.payload?["target_type"] == "item"
    }

    private func likedContentId(for notification: NotificationRecord) -> UUID? {
        notification.payload?["target_id"].flatMap(UUID.init(uuidString:))
    }

    private func likedOutfitId(for notification: NotificationRecord) -> UUID? {
        likedContentId(for: notification)
    }

    private func openLikedOutfitIfNeeded(from notification: NotificationRecord) {
        guard isOutfitLikeNotification(notification),
              let outfitId = likedOutfitId(for: notification),
              openingLikedOutfitId != outfitId else { return }

        openingLikedOutfitId = outfitId
        notificationsError = nil

        guard let outfit = localOutfit(id: outfitId) else {
            openingLikedOutfitId = nil
            notificationsError = "Could not open this outfit."
            return
        }

        selectedLikedOutfitURI = outfit.objectID.uriRepresentation().absoluteString
        openingLikedOutfitId = nil
    }

    private func openLikedItemIfNeeded(from notification: NotificationRecord) {
        guard isItemLikeNotification(notification),
              let itemId = likedContentId(for: notification),
              openingLikedItemId != itemId else { return }

        openingLikedItemId = itemId
        notificationsError = nil

        guard let item = localItem(id: itemId) else {
            openingLikedItemId = nil
            notificationsError = "Could not open this item."
            return
        }

        selectedLikedItemURI = item.objectID.uriRepresentation().absoluteString
        openingLikedItemId = nil
    }

    private func localItem(id: UUID) -> Item? {
        let request = NSFetchRequest<Item>(entityName: "Item")
        request.fetchLimit = 1
        var predicates = [
            NSPredicate(format: "id == %@", id as CVarArg),
            NSPredicate(format: "isSoftDeleted != YES OR isSoftDeleted == nil"),
            NSPredicate(format: "isDraft != YES")
        ]
        if let userId = authSession.userId?.uuidString {
            predicates.append(NSPredicate(format: "userId == %@", userId))
        }
        request.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: predicates)
        return try? viewContext.fetch(request).first
    }

    private func localOutfit(id: UUID) -> Outfit? {
        let request = NSFetchRequest<Outfit>(entityName: "Outfit")
        request.fetchLimit = 1
        var predicates = [
            NSPredicate(format: "id == %@", id as CVarArg),
            NSPredicate(format: "isSoftDeleted != YES OR isSoftDeleted == nil"),
            NSPredicate(format: "isDraft != YES")
        ]
        if let userId = authSession.userId?.uuidString {
            predicates.append(NSPredicate(format: "userId == %@", userId))
        }
        request.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: predicates)
        return try? viewContext.fetch(request).first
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

    private func managedItem(forURI uriString: String) -> Item? {
        guard let url = URL(string: uriString),
              let objectID = viewContext.persistentStoreCoordinator?.managedObjectID(forURIRepresentation: url),
              let item = try? viewContext.existingObject(with: objectID) as? Item,
              item.isSoftDeleted != true else {
            return nil
        }
        return item
    }

    private func actorUserId(for notification: NotificationRecord) -> UUID? {
        if let from = notification.payload?["from_user_id"].flatMap(UUID.init(uuidString:)) {
            return from
        }
        return notification.payload?["suggester_user_id"].flatMap(UUID.init(uuidString:))
    }

    private func actorProfile(for notification: NotificationRecord) -> PublicUserProfile? {
        guard let userId = actorUserId(for: notification) else { return nil }
        if let cached = actorProfilesByUserId[userId] {
            return cached
        }
        let username = resolvedActorUsername(for: notification)
        return PublicUserProfile(
            userId: userId,
            username: username,
            displayName: nil,
            avatarUrl: nil
        )
    }

    private func resolvedActorUsername(for notification: NotificationRecord) -> String {
        if let fromUsername = notification.payload?["from_username"]?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !fromUsername.isEmpty {
            return fromUsername
        }
        if let parsed = actorNameParsedFromTitle(notification) {
            return parsed
        }
        return "Someone"
    }

    private func actorNameParsedFromTitle(_ notification: NotificationRecord) -> String? {
        let title = notification.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let midPhrases = [
            " invited you",
            " sent you an invitation",
            " has sent you an invitation to",
            " accepted your invitation to",
            " declined your invitation to"
        ]
        for phrase in midPhrases {
            if let range = title.range(of: phrase) {
                let name = String(title[..<range.lowerBound])
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty { return name }
            }
        }
        let suffixes = [
            " sent you a friend request",
            " accepted your friend request",
            " redressed you",
            " liked your item",
            " liked your outfit",
            " shared an item with you",
            " shared an outfit with you",
            " invited you",
            " invited you to an event"
        ]
        for suffix in suffixes where title.hasSuffix(suffix) {
            let name = String(title.dropLast(suffix.count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty { return name }
        }
        if let body = notification.body, body.hasSuffix(" suggested an outfit for you") {
            let name = String(body.dropLast(" suggested an outfit for you".count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty { return name }
        }
        return nil
    }

    private func actorDisplayName(for notification: NotificationRecord) -> String {
        if let userId = actorUserId(for: notification),
           let profile = actorProfilesByUserId[userId] {
            let display = profile.displayName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !display.isEmpty { return display }
            let username = profile.username.trimmingCharacters(in: .whitespacesAndNewlines)
            if !username.isEmpty { return username }
        }
        return resolvedActorUsername(for: notification)
    }

    private func notificationActionSuffix(for notification: NotificationRecord) -> String {
        switch notification.type {
        case "friend_request":
            return " sent you a friend request"
        case "friend_accepted":
            return " accepted your friend request"
        case "content_like":
            let noun = notification.payload?["target_type"] == "outfit" ? "outfit" : "item"
            return " liked your \(noun)"
        case "content_share":
            let noun = notification.payload?["target_type"] == "outfit" ? "outfit" : "item"
            return " shared an \(noun) with you"
        case "outfit_suggestion":
            return " redressed you"
        case "outfit_suggestion_accepted":
            return " accepted your Redress"
        case "outfit_suggestion_declined":
            return " declined your Redress"
        case "event_invite":
            return " invited you"
        case "event_invite_accepted":
            let eventName = notification.payload?["event_name"]?.trimmingCharacters(in: .whitespacesAndNewlines)
            let namePart = (eventName?.isEmpty == false) ? eventName! : "an event"
            return " accepted your invitation to \(namePart)"
        case "event_invite_declined":
            let eventName = notification.payload?["event_name"]?.trimmingCharacters(in: .whitespacesAndNewlines)
            let namePart = (eventName?.isEmpty == false) ? eventName! : "an event"
            return " declined your invitation to \(namePart)"
        default:
            let name = actorDisplayName(for: notification)
            if notification.title.hasPrefix(name) {
                return String(notification.title.dropFirst(name.count))
            }
            return notification.title.isEmpty ? "" : " — \(notification.title)"
        }
    }

    private func eventInviteCaption(for notification: NotificationRecord) -> String? {
        let eventName = notification.payload?["event_name"]?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let dateLabel = notification.payload?["event_date_label"]?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let namePart = (eventName?.isEmpty == false) ? eventName : nil
        let datePart = (dateLabel?.isEmpty == false) ? dateLabel : nil
        switch (namePart, datePart) {
        case let (name?, date?):
            return "\(name) · \(date)"
        case let (name?, nil):
            return name
        case let (nil, date?):
            return date
        case (nil, nil):
            return nil
        }
    }

    private func defaultClosetWardrobeId() -> UUID? {
        guard let uid = authSession.userId?.uuidString else { return nil }
        return try? WardrobeBootstrap.fetchPrimaryWardrobe(
            forType: "closet",
            userIdString: uid,
            in: viewContext
        )?.id
    }

    private func openOutfitSuggestion(from notification: NotificationRecord) async {
        guard let suggestionId = suggestionId(for: notification),
              let recipientUserId = authSession.userId else {
            await MainActor.run {
                notificationsError = "Could not open this Redress."
            }
            return
        }

        await MainActor.run {
            openingSuggestionId = suggestionId
            notificationsError = nil
        }

        // Accepted Redress is materialized as a local outfit with the same id.
        if let existing = localOutfit(id: suggestionId) {
            await MainActor.run {
                selectedLikedOutfitURI = existing.objectID.uriRepresentation().absoluteString
                openingSuggestionId = nil
            }
            return
        }

        // Rematerialize if accepted on another device / after cache miss.
        do {
            let record = try await supabaseService.fetchOutfitSuggestionForMaterialization(
                suggestionId: suggestionId
            )
            switch record.status {
            case "accepted":
                let outfit = try await OutfitSuggestionMaterializer.materializeOutfitSuggestion(
                    suggestionId: suggestionId,
                    recipientUserId: recipientUserId,
                    in: viewContext,
                    supabaseService: supabaseService
                )
                await MainActor.run {
                    selectedLikedOutfitURI = outfit.objectID.uriRepresentation().absoluteString
                    openingSuggestionId = nil
                }
                return
            case "declined", "withdrawn":
                await MainActor.run {
                    notificationsError = "This Redress is no longer available."
                    openingSuggestionId = nil
                }
                return
            default:
                break
            }
        } catch {
            // Fall through to pending detail when status lookup fails.
        }

        guard let wardrobeId = defaultClosetWardrobeId() else {
            await MainActor.run {
                notificationsError = "Could not open this Redress."
                openingSuggestionId = nil
            }
            return
        }

        let imageUrl = suggestionThumbnailURLs[suggestionId]?.absoluteString
        let summary = VisibleWardrobeOutfit(
            id: suggestionId,
            name: nil,
            imageUrl: imageUrl,
            wornImageUrl: nil,
            isPendingSuggestion: true
        )

        await MainActor.run {
            selectedPendingRedress = RedressDetailDestination(
                recipientUserId: recipientUserId,
                wardrobeId: wardrobeId,
                suggestionSummary: summary,
                viewerRole: .recipient
            )
            openingSuggestionId = nil
        }
    }

    /// Prefer a wardrobe that contains the most outfit items (closet before wishlist on ties).
    private func preferredWardrobe(for outfit: Outfit) -> Wardrobe? {
        guard let items = outfit.items as? Set<Item> else { return nil }
        var counts: [NSManagedObjectID: (wardrobe: Wardrobe, count: Int)] = [:]
        for item in items {
            let wardrobes = (item.wardrobes as? Set<Wardrobe>) ?? []
            for wardrobe in wardrobes where wardrobe.isSoftDeleted != true {
                let key = wardrobe.objectID
                let prior = counts[key]?.count ?? 0
                counts[key] = (wardrobe, prior + 1)
            }
        }
        return counts.values
            .sorted { lhs, rhs in
                if lhs.count != rhs.count { return lhs.count > rhs.count }
                let lt = (lhs.wardrobe.type ?? "closet").lowercased()
                let rt = (rhs.wardrobe.type ?? "closet").lowercased()
                if lt != rt { return lt == "closet" && rt != "closet" }
                return (lhs.wardrobe.name ?? "").localizedCaseInsensitiveCompare(rhs.wardrobe.name ?? "") == .orderedAscending
            }
            .first?
            .wardrobe
    }

    private func outfitSuggestionImageURL(for notification: NotificationRecord) -> URL? {
        payloadImageURL(for: notification)
    }

    private func contentLikeImageURL(for notification: NotificationRecord) -> URL? {
        payloadImageURL(for: notification)
    }

    private func payloadImageURL(for notification: NotificationRecord) -> URL? {
        guard let urlString = notification.payload?["image_url"]?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !urlString.isEmpty else {
            return nil
        }
        return URL(string: urlString)
    }

    private func suggestionId(for notification: NotificationRecord) -> UUID? {
        notification.payload?["suggestion_id"].flatMap(UUID.init(uuidString:))
    }

    private func resolvedThumbnailURL(for notification: NotificationRecord) -> URL? {
        if let suggestionId = suggestionId(for: notification),
           let cached = suggestionThumbnailURLs[suggestionId] {
            return cached
        }
        return outfitSuggestionImageURL(for: notification)
    }

    @ViewBuilder
    private func outfitSuggestionThumbnail(for notification: NotificationRecord) -> some View {
        RemoteSquareThumbnailView(url: resolvedThumbnailURL(for: notification))
    }

    @ViewBuilder
    private func friendRequestActions(for notification: NotificationRecord) -> some View {
        let isBusy = respondingNotificationIds.contains(notification.id)
        let friendshipIdString = notification.payload?["friendship_id"]
        let friendshipId = friendshipIdString.flatMap { UUID(uuidString: $0) }

        if friendshipId == nil {
            Text("Unable to respond to this request.")
                .font(.caption)
                .foregroundColor(.secondary)
        } else {
            HStack(spacing: 12) {
                Button {
                    Task { await respondToFriendRequest(notification: notification, accept: true) }
                } label: {
                    if isBusy {
                        ProgressView().scaleEffect(0.8)
                    } else {
                        Text("Accept")
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(isBusy)

                Button(role: .destructive) {
                    Task { await respondToFriendRequest(notification: notification, accept: false) }
                } label: {
                    Text("Decline")
                }
                .buttonStyle(.bordered)
                .disabled(isBusy)
            }
        }
    }

    @ViewBuilder
    private func eventInviteActions(for notification: NotificationRecord) -> some View {
        let isBusy = respondingNotificationIds.contains(notification.id)
        let eventId = eventId(for: notification)

        if eventId == nil {
            Text("Unable to respond to this invite.")
                .font(.caption)
                .foregroundColor(.secondary)
        } else {
            HStack(spacing: 12) {
                Button(role: .destructive) {
                    showDeclineEventConfirmFor = notification.id
                } label: {
                    Text("Decline")
                }
                .buttonStyle(.bordered)
                .disabled(isBusy)

                Button {
                    Task { await respondToEventInvite(notification: notification, accept: true) }
                } label: {
                    Group {
                        if isBusy {
                            ProgressView()
                                .tint(.white)
                                .scaleEffect(0.8)
                        } else {
                            Text("Accept")
                                .fontWeight(.semibold)
                        }
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.cayenne.gradient)
                    )
                }
                .buttonStyle(.plain)
                .disabled(isBusy)
            }
        }
    }

    private func eventId(for notification: NotificationRecord) -> UUID? {
        notification.payload?["event_id"].flatMap(UUID.init(uuidString:))
    }

    private func isEventInviteStillPending(_ notification: NotificationRecord) -> Bool {
        // Keep actions until Accept/Decline (read state alone does not resolve).
        notification.type == "event_invite"
            && !respondingNotificationIds.contains(notification.id)
            && notifications.contains(where: { $0.id == notification.id && $0.type == "event_invite" })
    }

    private func openEventInvite(from notification: NotificationRecord) {
        guard let eventId = eventId(for: notification) else { return }
        selectedEventInviteId = eventId
    }

    private func openHostEventDetail(from notification: NotificationRecord) {
        guard let eventId = eventId(for: notification),
              let event = localEvent(id: eventId) else {
            notificationsError = "Could not open this event."
            return
        }
        selectedHostEventURI = event.objectID.uriRepresentation().absoluteString
        Task {
            try? await supabaseService.markNotificationRead(id: notification.id)
            await loadNotifications()
        }
    }

    private func localEvent(id: UUID) -> Event? {
        let request = NSFetchRequest<Event>(entityName: "Event")
        request.fetchLimit = 1
        var predicates: [NSPredicate] = [
            NSPredicate(format: "id == %@", id as CVarArg),
            NSPredicate(format: "isSoftDeleted != YES OR isSoftDeleted == nil")
        ]
        if let userId = authSession.userId?.uuidString {
            predicates.append(NSPredicate(format: "userId == %@", userId))
        }
        request.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: predicates)
        return try? viewContext.fetch(request).first
    }

    private func localEvent(uriString: String) -> Event? {
        guard let url = URL(string: uriString),
              let objectID = viewContext.persistentStoreCoordinator?.managedObjectID(forURIRepresentation: url),
              let event = try? viewContext.existingObject(with: objectID) as? Event else {
            return nil
        }
        return event
    }

    private func respondToEventInvite(notification: NotificationRecord, accept: Bool) async {
        guard let eventId = eventId(for: notification) else { return }

        await MainActor.run {
            respondingNotificationIds.insert(notification.id)
        }

        do {
            try await supabaseService.respondToEventInvite(eventId: eventId, accept: accept)
            if accept {
                try await SyncService.shared.materializeAcceptedGuestEvent(eventId: eventId)
            }
            try await supabaseService.markNotificationRead(id: notification.id)
            await loadNotifications()
            if accept {
                await MainActor.run {
                    selectedEventInviteId = nil
                }
            }
        } catch {
            await MainActor.run {
                notificationsError = error.localizedDescription
            }
        }

        await MainActor.run {
            respondingNotificationIds.remove(notification.id)
        }
    }

    private func loadNotifications(markPassiveAsRead: Bool = false) async {
        guard authSession.isAuthenticated else {
            notifications = []
            suggestionThumbnailURLs = [:]
            actorProfilesByUserId = [:]
            return
        }

        isLoadingNotifications = true
        notificationsError = nil

        do {
            var fetched = try await supabaseService.fetchNotifications()
            let actorIds = fetched.compactMap { actorUserId(for: $0) }

            await MainActor.run {
                notifications = fetched
                actorProfilesByUserId.merge(supabaseService.cachedPublicProfiles(userIds: actorIds)) { _, new in new }
                isLoadingNotifications = false
            }

            if markPassiveAsRead {
                let idsToMarkRead = fetched
                    .filter { !$0.is_read && !notificationRequiresAction($0) }
                    .map(\.id)

                if !idsToMarkRead.isEmpty {
                    try? await supabaseService.markNotificationsRead(ids: idsToMarkRead)
                    fetched = (try? await supabaseService.fetchNotifications()) ?? fetched
                    await MainActor.run {
                        notifications = fetched
                    }
                }
            }
            if fetched.contains(where: { $0.type == "friend_accepted" }) {
                await supabaseService.refreshOwnFriendshipStateFromServer()
            }
            await loadActorProfiles(for: fetched)
            await loadSuggestionThumbnailURLs(for: fetched)
        } catch {
            await MainActor.run {
                notificationsError = error.localizedDescription
                notifications = []
                suggestionThumbnailURLs = [:]
                actorProfilesByUserId = [:]
            }
        }

        await MainActor.run {
            isLoadingNotifications = false
        }
    }

    private func loadActorProfiles(for notifications: [NotificationRecord]) async {
        let userIds = Array(Set(notifications.compactMap { actorUserId(for: $0) }))
        guard !userIds.isEmpty else { return }

        var profilesById = supabaseService.cachedPublicProfiles(userIds: userIds)
        await MainActor.run {
            actorProfilesByUserId.merge(profilesById) { _, new in new }
        }

        let missingAfterCache = userIds.filter { profilesById[$0] == nil }
        if !missingAfterCache.isEmpty, let friends = try? await supabaseService.fetchFriends() {
            for friend in friends where missingAfterCache.contains(friend.userId) {
                profilesById[friend.userId] = friend
            }
        }

        let missingIds = userIds.filter { profilesById[$0] == nil }
        if !missingIds.isEmpty,
           let fetched = try? await supabaseService.fetchPublicProfiles(userIds: missingIds) {
            for profile in fetched {
                profilesById[profile.userId] = profile
            }
        }

        supabaseService.rememberPublicProfiles(Array(profilesById.values))

        await MainActor.run {
            actorProfilesByUserId.merge(profilesById) { _, new in new }
        }
        ProfileAvatarImageCache.prefetch(profiles: Array(profilesById.values))
    }

    private func notificationRequiresAction(_ notification: NotificationRecord) -> Bool {
        notification.type == "friend_request"
            || notification.type == "outfit_suggestion"
            || notification.type == "event_invite"
    }

    private func loadSuggestionThumbnailURLs(for notifications: [NotificationRecord]) async {
        let existing = await MainActor.run { suggestionThumbnailURLs }
        var urls = existing

        for notification in notifications where notification.type == "outfit_suggestion" {
            guard let suggestionId = suggestionId(for: notification) else { continue }
            // Keep prior resolution across reloads / filter remounts — don't re-hit the API.
            if urls[suggestionId] != nil { continue }

            if let payloadURL = outfitSuggestionImageURL(for: notification) {
                urls[suggestionId] = payloadURL
                continue
            }

            if let fetchedURL = try? await supabaseService.fetchOutfitSuggestionImageURL(suggestionId: suggestionId) {
                urls[suggestionId] = fetchedURL
            }
        }

        await MainActor.run {
            suggestionThumbnailURLs = urls
        }
    }

    private func respondToFriendRequest(notification: NotificationRecord, accept: Bool) async {
        guard let friendshipIdString = notification.payload?["friendship_id"],
              let friendshipId = UUID(uuidString: friendshipIdString) else {
            return
        }

        await MainActor.run {
            respondingNotificationIds.insert(notification.id)
        }

        do {
            try await supabaseService.respondToFriendRequest(friendshipId: friendshipId, accept: accept)
            try await supabaseService.markNotificationRead(id: notification.id)
            await loadNotifications()
        } catch {
            await MainActor.run {
                notificationsError = error.localizedDescription
            }
        }

        await MainActor.run {
            respondingNotificationIds.remove(notification.id)
        }
    }
}
