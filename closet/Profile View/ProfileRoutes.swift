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
    case attributePreferences
    case categoryVisibility
    case colorVisibility
    case seasonVisibility
    case developerSettings
    case developerSignIn
    case developerRegister
    /// Layout lab for Event Detail — fake data only (`EventDetailLayoutPrototypeView`).
    case eventDetailLayoutPrototype
    case notifications
    /// Pending event invite preview (`EventInviteeView`).
    case eventInvite(eventId: UUID)
    case users
    case friends(userId: UUID, friendsCount: Int, followersCount: Int, followingCount: Int, initialSegment: FriendsSegment = .friends)
    /// Dedicated mutual-friends entry — same `FriendsView` chrome, starts on Friends tab.
    case friendsList(userId: UUID)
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
    case itemFilter
    case outfitFilter
    /// Own-profile pending Redress suggestion → `RedressDetailView`.
    case pendingRedress(RedressDetailDestination)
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
