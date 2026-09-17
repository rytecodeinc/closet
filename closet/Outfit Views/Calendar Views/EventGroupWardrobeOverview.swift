//
//  EventGroupWardrobeOverview.swift
//  closet
//
//  Browse-only group wardrobe overview for multi-guest events
//  (host + pending/accepted guests, cap 4).
//

import CoreData
import SwiftUI

enum EventWardrobeViewMode: Equatable {
    case own
    case groupOverview
}

/// One person in the group overview grid (host, accepted guest, or pending invitee).
struct EventGroupOverviewPerson: Identifiable {
    let profile: PublicUserProfile
    let isPending: Bool

    var id: UUID { profile.userId }
    var userId: UUID { profile.userId }
}

/// Host first, then guests in invite order (createdAt). Includes pending invitees. Cap 4.
enum EventGroupWardrobeParticipants {
    static let maxPeople = 4

    static func overviewPeople(
        from participants: [EventParticipantRecord],
        hostFallback: PublicUserProfile?
    ) -> [EventGroupOverviewPerson] {
        let active = participants.filter { $0.status == "pending" || $0.status == "accepted" }
        let host = active.first(where: { $0.role == "host" })
        let guests = active
            .filter { $0.role != "host" }
            .sorted {
                ($0.createdAt ?? .distantFuture) < ($1.createdAt ?? .distantFuture)
            }

        var people: [EventGroupOverviewPerson] = []
        if let host {
            people.append(EventGroupOverviewPerson(profile: host.publicProfile, isPending: false))
        } else if let hostFallback {
            people.append(EventGroupOverviewPerson(profile: hostFallback, isPending: false))
        }
        people.append(contentsOf: guests.map {
            EventGroupOverviewPerson(profile: $0.publicProfile, isPending: $0.status == "pending")
        })

        // Deduplicate by userId while preserving order.
        var seen = Set<UUID>()
        people = people.filter { seen.insert($0.userId).inserted }
        return Array(people.prefix(maxPeople))
    }

    /// Show switcher when there is at least one accepted guest (host + guest ≥ 2 people).
    static func canShowSwitcher(participants: [EventParticipantRecord]) -> Bool {
        // TEMP: ungated for UX testing — restore: accepted guest required.
        true
        // participants.contains { $0.status == "accepted" && $0.role != "host" }
    }
}

struct EventWardrobeSectionTitleRow: View {
    let showsGroupSwitcher: Bool
    @Binding var viewMode: EventWardrobeViewMode

    var body: some View {
        HStack(spacing: 8) {
            Text("WARDROBE")
                .font(.caption.weight(.semibold))
                .foregroundColor(.gray)
            Spacer(minLength: 0)
            if showsGroupSwitcher {
                Menu {
                    if viewMode == .groupOverview {
                        Button {
                            viewMode = .own
                        } label: {
                            Label("My wardrobe", systemImage: "person.crop.circle")
                        }
                    } else {
                        Button {
                            viewMode = .groupOverview
                        } label: {
                            Label("Group overview", systemImage: "person.3")
                        }
                    }
                } label: {
                    Image(systemName: viewMode == .groupOverview ? "person.3.fill" : "person.crop.circle")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(
                    viewMode == .groupOverview
                        ? "Group wardrobe overview, switch view"
                        : "Wardrobe, switch to group overview"
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Browse-only tiles for host + guests’ event looks (2×2 grid or one-at-a-time).
struct EventGroupWardrobeOverviewGrid: View {
    let people: [EventGroupOverviewPerson]
    let currentUserId: UUID?
    /// Local look for the signed-in user only (wearing preferred, else deciding options).
    let ownWearingThumbnails: [EventSelectedThumbnail]
    let ownDecidingOptions: [EventWardrobeOption]
    @Binding var isGridLayout: Bool
    @Binding var selectedPersonIndex: Int
    var prefersWornImage: Bool = false
    @Binding var localOptionReactions: [NSManagedObjectID: EventWardrobeOptionReactionKind]
    @Binding var reactionPickerOptionID: NSManagedObjectID?

    var body: some View {
        VStack(spacing: 0) {
            if !isGridLayout, people.indices.contains(selectedPersonIndex) {
                personIdentityBar(people[selectedPersonIndex].profile)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 4)
            }

            Color(.systemBackground)
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    if isGridLayout {
                        gridOverlay
                    } else {
                        singleOverlay
                    }
                }
                .clipped()
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Group wardrobe overview")
        }
        .onChange(of: people.count) { _, _ in
            clampSelectedIndex()
        }
        .onAppear { clampSelectedIndex() }
    }

    private func personIdentityBar(_ profile: PublicUserProfile) -> some View {
        HStack(spacing: 8) {
            PublicUserProfileAvatarView(profile: profile, size: 28)
            Text(personDisplayName(profile))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        // Match wearing/deciding segmented picker row height.
        .frame(minHeight: 32)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(personDisplayName(profile))
    }

    private func personDisplayName(_ profile: PublicUserProfile) -> String {
        let name = profile.displayName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !name.isEmpty { return name }
        let username = profile.username.trimmingCharacters(in: .whitespacesAndNewlines)
        if !username.isEmpty { return username }
        return "Guest"
    }

    private var gridOverlay: some View {
        let slots = paddedSlots
        return VStack(spacing: 1) {
            HStack(spacing: 1) {
                tile(slots[0])
                tile(slots[1])
            }
            HStack(spacing: 1) {
                tile(slots[2])
                tile(slots[3])
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground))
    }

    private var singleOverlay: some View {
        Group {
            if people.indices.contains(selectedPersonIndex) {
                participantTile(
                    people[selectedPersonIndex],
                    largeAvatar: true,
                    showsAvatarOverlay: false
                )
            } else {
                emptyLookPlaceholder
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var paddedSlots: [EventGroupOverviewPerson?] {
        var slots: [EventGroupOverviewPerson?] = people.map { Optional($0) }
        while slots.count < EventGroupWardrobeParticipants.maxPeople {
            slots.append(nil)
        }
        return Array(slots.prefix(EventGroupWardrobeParticipants.maxPeople))
    }

    @ViewBuilder
    private func tile(_ person: EventGroupOverviewPerson?) -> some View {
        Group {
            if let person,
               let personIndex = people.firstIndex(where: { $0.userId == person.userId }) {
                Button {
                    reactionPickerOptionID = nil
                    selectedPersonIndex = personIndex
                    isGridLayout = false
                } label: {
                    participantTile(person, largeAvatar: false, showsAvatarOverlay: true)
                }
                .buttonStyle(.plain)
                .accessibilityHint(
                    person.isPending
                        ? "Shows this invitation full size"
                        : "Shows this person’s wardrobe full size"
                )
            } else {
                Color(.systemBackground)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func participantTile(
        _ person: EventGroupOverviewPerson,
        largeAvatar: Bool,
        showsAvatarOverlay: Bool
    ) -> some View {
        let profile = person.profile
        let isSelf = profile.userId == currentUserId
        let avatarSize: CGFloat = largeAvatar ? 36 : 28
        return ZStack(alignment: .topLeading) {
            lookContent(for: person)
            if showsAvatarOverlay {
                PublicUserProfileAvatarView(profile: profile, size: avatarSize)
                    .overlay(Circle().strokeBorder(Color(.systemBackground), lineWidth: 1.5))
                    .padding(6)
            }
        }
        .accessibilityLabel(tileAccessibilityLabel(person: person, isSelf: isSelf))
    }

    @ViewBuilder
    private func lookContent(for person: EventGroupOverviewPerson) -> some View {
        if person.isPending {
            invitationPendingPlaceholder
        } else if person.userId == currentUserId {
            if !ownWearingThumbnails.isEmpty {
                EventSelectedItemsDisplayArea(
                    thumbnails: ownWearingThumbnails,
                    fillsEdgeToEdge: true,
                    prefersWornImage: prefersWornImage
                )
            } else if !ownDecidingOptions.isEmpty {
                decidingCollage(ownDecidingOptions)
            } else {
                emptyLookPlaceholder
            }
        } else {
            // Co-guest looks need per-participant wardrobe RPC — empty until that ships.
            emptyLookPlaceholder
        }
    }

    private func decidingCollage(_ options: [EventWardrobeOption]) -> some View {
        let filled = Array(options.prefix(EventGroupWardrobeParticipants.maxPeople))
        return VStack(spacing: 1) {
            HStack(spacing: 1) {
                optionCell(filled, index: 0)
                optionCell(filled, index: 1)
            }
            HStack(spacing: 1) {
                optionCell(filled, index: 2)
                optionCell(filled, index: 3)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground))
    }

    @ViewBuilder
    private func optionCell(_ filled: [EventWardrobeOption], index: Int) -> some View {
        Group {
            if index < filled.count {
                let option = filled[index]
                let thumbs = EventWardrobeOptions.thumbnails(for: option)
                // Match Deciding grid: letter from display index among shown options (A–D), not raw sortOrder.
                let letter = EventWardrobeOptions.optionLetter(for: option, among: ownDecidingOptions)
                ZStack {
                    Color(.secondarySystemBackground)
                    if !thumbs.isEmpty {
                        Color(.systemBackground)
                        EventSelectedItemsDisplayArea(
                            thumbnails: thumbs,
                            fillsEdgeToEdge: true,
                            prefersWornImage: prefersWornImage
                        )
                    }
                    VStack {
                        HStack {
                            EventWardrobeOptionLetterBadge(letter: letter)
                            Spacer(minLength: 0)
                        }
                        Spacer(minLength: 0)
                        if !isGridLayout {
                            HStack(alignment: .bottom) {
                                Spacer(minLength: 0)
                                EventWardrobeOptionReactionControl(
                                    selected: localOptionReactions[option.objectID],
                                    isExpanded: reactionPickerOptionID == option.objectID,
                                    onToggleExpanded: {
                                        if reactionPickerOptionID == option.objectID {
                                            reactionPickerOptionID = nil
                                        } else {
                                            reactionPickerOptionID = option.objectID
                                        }
                                    },
                                    onSelect: { kind in
                                        if let kind {
                                            localOptionReactions[option.objectID] = kind
                                        } else {
                                            localOptionReactions.removeValue(forKey: option.objectID)
                                        }
                                        reactionPickerOptionID = nil
                                    }
                                )
                            }
                        }
                    }
                }
            } else {
                Color(.secondarySystemBackground)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyLookPlaceholder: some View {
        Color(.systemBackground)
            .overlay {
                VStack(spacing: 4) {
                    Image(systemName: "hanger")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("No outfit")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
    }

    private var invitationPendingPlaceholder: some View {
        Color(.secondarySystemBackground)
            .overlay {
                VStack(spacing: 4) {
                    Image(systemName: "envelope")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("Invitation Pending")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.horizontal, 8)
            }
    }

    private func tileAccessibilityLabel(person: EventGroupOverviewPerson, isSelf: Bool) -> String {
        let profile = person.profile
        let name = profile.displayName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let label = (name?.isEmpty == false) ? name! : profile.username
        if person.isPending { return "\(label), invitation pending" }
        if isSelf {
            if !ownWearingThumbnails.isEmpty { return "\(label), wearing" }
            if !ownDecidingOptions.isEmpty { return "\(label), deciding" }
        }
        return "\(label), no outfit"
    }

    private func clampSelectedIndex() {
        if people.isEmpty {
            selectedPersonIndex = 0
            return
        }
        if selectedPersonIndex >= people.count {
            selectedPersonIndex = people.count - 1
        }
        if selectedPersonIndex < 0 {
            selectedPersonIndex = 0
        }
    }
}
