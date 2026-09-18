//
//  SingleWardrobeSelectionView.swift
//  closet
//
//  Created by Dan Warner on 10/25/25.
//

import SwiftUI
import CoreData

struct SingleWardrobeSelectionView: View {
    @Binding var selectedWardrobe: Wardrobe?
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var authSession: AuthSession

    /// Single-type list when `showsClosetWishlistPicker` is false (e.g. Pair item sheet).
    let wardrobeType: String
    /// Profile-style "Wardrobes" header with Closet / Wishlist segmented lists.
    var showsClosetWishlistPicker: Bool = false

    @State private var selectedTab: String

    init(
        selectedWardrobe: Binding<Wardrobe?>,
        wardrobeType: String = "closet",
        showsClosetWishlistPicker: Bool = false
    ) {
        self._selectedWardrobe = selectedWardrobe
        self.wardrobeType = wardrobeType
        self.showsClosetWishlistPicker = showsClosetWishlistPicker
        let initialType = selectedWardrobe.wrappedValue?.type?.lowercased()
            ?? wardrobeType.lowercased()
        _selectedTab = State(initialValue: initialType == "wishlist" ? "Wishlist" : "Closet")
    }

    @FetchRequest(
        entity: Wardrobe.entity(),
        sortDescriptors: [NSSortDescriptor(keyPath: \Wardrobe.createdAt, ascending: true)]
    ) private var allWardrobes: FetchedResults<Wardrobe>

    private var currentUserId: String? { authSession.userId?.uuidString }

    private var userClosets: [Wardrobe] {
        wardrobes(ofType: "closet")
    }

    private var userWishlists: [Wardrobe] {
        wardrobes(ofType: "wishlist")
    }

    /// Single-type mode list (legacy).
    private var wardrobes: [Wardrobe] {
        wardrobes(ofType: wardrobeType)
    }

    private func wardrobes(ofType type: String) -> [Wardrobe] {
        let normalized = type.lowercased()
        return allWardrobes.filter {
            ($0.type ?? "").lowercased() == normalized &&
            $0.isSoftDeleted != true &&
            (currentUserId == nil || $0.userId == currentUserId)
        }
    }

    var body: some View {
        if showsClosetWishlistPicker {
            profileStyleBody
        } else {
            legacySingleTypeBody
        }
    }

    // MARK: - Profile-style (Closet / Wishlist)

    private var profileStyleBody: some View {
        VStack(spacing: 0) {
            SelectionPanelHeader(title: "Wardrobes") {
                Picker("", selection: $selectedTab) {
                    Text("Closet (\(userClosets.count))")
                        .tag("Closet")
                    Text("Wishlist (\(userWishlists.count))")
                        .tag("Wishlist")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            Group {
                if selectedTab == "Closet" {
                    wardrobePage(wardrobes: userClosets, emptyNoun: "closets")
                } else {
                    wardrobePage(wardrobes: userWishlists, emptyNoun: "wishlists")
                }
            }
        }
    }

    @ViewBuilder
    private func wardrobePage(wardrobes: [Wardrobe], emptyNoun: String) -> some View {
        List {
            if wardrobes.isEmpty {
                Text("No \(emptyNoun) yet")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .listRowInsets(EdgeInsets(top: 12, leading: 20, bottom: 12, trailing: 20))
            } else {
                ForEach(wardrobes, id: \.objectID) { wardrobe in
                    Button {
                        selectedWardrobe = wardrobe
                        dismiss()
                    } label: {
                        HStack(spacing: 8) {
                            Text(wardrobe.name ?? "Untitled")
                                .fontWeight(selectedWardrobe?.objectID == wardrobe.objectID ? .bold : .regular)
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Spacer(minLength: 8)
                            Text(wardrobeItemCountLabel(for: wardrobe))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            if selectedWardrobe?.objectID == wardrobe.objectID {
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

    // MARK: - Legacy single-type list

    private var legacySingleTypeBody: some View {
        List {
            ForEach(wardrobes, id: \.self) { wardrobe in
                let name = wardrobe.name ?? "Untitled"

                Button {
                    selectedWardrobe = wardrobe
                    dismiss()
                } label: {
                    HStack(spacing: 8) {
                        Text(name)
                            .foregroundColor(.primary)
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        Text(wardrobeItemCountLabel(for: wardrobe))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        if wardrobe == selectedWardrobe {
                            Image(systemName: "checkmark")
                                .foregroundColor(.blue)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
            }
        }
        .listStyle(.plain)
        .navigationTitle("Wardrobes")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                Button {
                    dismiss()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                        Text("Back")
                    }
                }
            }
        }
    }
}
