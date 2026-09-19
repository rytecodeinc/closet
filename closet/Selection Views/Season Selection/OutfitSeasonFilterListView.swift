//
//  OutfitSeasonFilterListView.swift
//  closet
//

import SwiftUI
import CoreData

/// Multi-select seasons that appear on outfits (scoped to wardrobe tab when set).
struct OutfitSeasonFilterListView: View {
    @Environment(\.managedObjectContext) private var viewContext
    @Binding var selectedSeasonNames: Set<String>
    var userId: String? = nil
    var outfitFilterWardrobe: Wardrobe? = nil

    @State private var seasons: [Season] = []

    private var emptyStateLabel: String {
        if outfitFilterWardrobe?.type?.lowercased() == "wishlist" {
            return "Seasons added to outfits in this wishlist will appear here."
        }
        if outfitFilterWardrobe?.type?.lowercased() == "closet" {
            return "Seasons added to outfits in this closet will appear here."
        }
        return "Seasons added to your outfits will appear here."
    }

    var body: some View {
        List {
            if seasons.isEmpty {
                Text(emptyStateLabel)
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ForEach(seasons, id: \.objectID) { season in
                    let name = season.name ?? ""
                    Button {
                        if selectedSeasonNames.contains(name) {
                            selectedSeasonNames.remove(name)
                        } else {
                            selectedSeasonNames.insert(name)
                        }
                    } label: {
                        HStack {
                            Text(name)
                                .foregroundColor(.primary)
                            Spacer()
                            if selectedSeasonNames.contains(name) {
                                Image(systemName: "checkmark")
                                    .foregroundColor(.blue)
                            }
                        }
                    }
                    .contentShape(Rectangle())
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle("Select Season")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            fetchSeasons()
        }
    }

    private func fetchSeasons() {
        do {
            seasons = try viewContext.fetchOutfitSeasonsForFilterList(
                userId: userId,
                wardrobe: outfitFilterWardrobe
            )
        } catch {
            print("❌ Failed to fetch outfit seasons: \(error)")
            seasons = []
        }
    }
}
