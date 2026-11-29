//
//  ProfileRoutes.swift
//  closet
//
//  Path entries for the Profile tab NavigationStack (Calendar-style).
//

import Foundation

/// Pushed on Profile’s stack. Settings / notifications / friends / item detail are path values,
/// not nested `isPresented` or `item:` destinations on this stack.
enum ProfileRoute: Hashable {
    case settings
    case notificationSettings
    /// Settings → people you blocked (Unblock).
    case blockedList
    case attributePreferences
    case categoryVisibility
    case colorVisibility
    case seasonVisibility
    case developerSettings
    /// Developer Settings → notification type / copy / trigger catalog.
    case developerNotificationCatalog
    case developerSignIn
    case developerRegister
    /// Layout lab for Event Detail — fake data only (`EventDetailLayoutPrototypeView`).
    case eventDetailLayoutPrototype
    /// Layout lab for Event Add form — empty placeholders (`EventAddPrototypeView`).
    case eventAddLayoutPrototype
    case notifications
    /// Pending event invite preview (`EventInviteeView`).
    case eventInvite(eventId: UUID)
    case users
    /// Friends list (+ Pending on own profile). Opened from Friends count.
    case friendsList(userId: UUID, friendsCount: Int = 0)
    /// Followers / Following. Opened from Followers count.
    case followList(
        userId: UUID,
        followersCount: Int,
        followingCount: Int,
        initialSegment: FollowListSegment = .followers
    )
    case editProfile
    case otherUser(PublicUserProfile)
    case readOnlyItem(ProfileReadOnlyItemDestination)
    case readOnlyOutfit(
        ownerUserId: UUID,
        wardrobeId: UUID,
        outfit: VisibleWardrobeOutfit,
        wardrobeType: String,
        ownerProfile: PublicUserProfile?
    )
    case itemRedress(RedressItemDestination)
    /// Other-user outfit detail → Redress compose with that outfit’s items preselected.
    case outfitRedress(RedressOutfitDestination)
    /// Other-user profile header / calendar / upcoming-event Redress compose.
    case profileRedress(ProfileRedressDestination)
    case itemFilter
    case outfitFilter
    /// Own-profile pending Redress suggestion → `RedressDetailView`.
    case pendingRedress(RedressDetailDestination)
    /// Own-profile Review inbox (all pending redress requests).
    case reviewOutfits
    /// Redressed grid (accepted suggestions this user sent). Own or other-user.
    case redressed(userId: UUID)
    /// Profile calendar: pick items/outfits for a quick-add OOTD draft.
    case profileOotdItems(eventURI: String)
    case profileOotdItemsFilter
    case profileOotdOutfitsFilter
    /// Own-profile wardrobe analytics.
    case wardrobeStats
    /// Owned item detail pushed from wardrobe stats ranked lists.
    case ownedItem(uriString: String)
    /// Owned outfit detail (closet outfit or OOTD preview draft).
    case ownedOutfit(uriString: String)
}

/// Nested Redress push from read-only item detail.
struct RedressItemDestination: Identifiable, Hashable {
    let id: UUID
    let recipient: PublicUserProfile
    let item: VisibleWardrobeItem
    let wardrobeType: String
    /// Wardrobe the user was browsing — items sheet opens here.
    let wardrobeId: UUID
}

/// Nested Redress push from read-only outfit detail (canvas seeded with outfit items).
struct RedressOutfitDestination: Identifiable, Hashable {
    let id: UUID
    let recipient: PublicUserProfile
    let wardrobeType: String
    let wardrobeId: UUID
    let proposedName: String?
    let itemThumbnails: [VisibleOutfitItemThumb]
    /// Canvas layout from the source outfit (`transformation_json`).
    var itemTransforms: [SavedOutfitItem] = []
}

/// Redress compose from other-user profile (header, upcoming event, or empty OOTD day).
struct ProfileRedressDestination: Identifiable, Hashable {
    let id: UUID
    let recipient: PublicUserProfile
    let wardrobeType: String
    let wardrobeId: UUID?
    let eventBinding: RedressEventBinding?
}
