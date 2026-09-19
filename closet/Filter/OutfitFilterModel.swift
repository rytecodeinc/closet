//
//  OutfitFilterModel.swift
//  closet
//
//  Created by Dan Warner on 12/19/25.
//

import SwiftUI
import CoreData
import Foundation

class OutfitFilterModel: ObservableObject {
    @Published var selectedCategory: OutfitCategory?
    @Published var selectedTags: Set<Tag> = []
    /// When true, filter outfits with no tags. Mutually exclusive with `selectedTags`.
    @Published var filterTagsNotSet: Bool = false
    @Published var selectedSeasons: Set<String> = []
    @Published var favoritesOnly: Bool = false
    @Published var sortOrder: ItemSortOrder = .newestFirst
    @Published var searchQuery: String = ""

    var trimmedSearchQuery: String {
        searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Label shown in the filter summary row for tags (including "None").
    var selectedTagsDisplayLabel: String? {
        if filterTagsNotSet { return "None" }
        guard !selectedTags.isEmpty else { return nil }
        return selectedTags.compactMap(\.name).sorted().joined(separator: ", ")
    }

    var selectedSeasonsDisplayLabel: String? {
        guard !selectedSeasons.isEmpty else { return nil }
        return selectedSeasons.sorted().joined(separator: ", ")
    }

    /// AND across whitespace tokens; each token OR-matches name, outfit category, tags, seasons.
    static func outfitSearchPredicate(query: String) -> NSPredicate? {
        let tokens = ItemFilterModel.searchTokens(from: query)
        guard !tokens.isEmpty else { return nil }
        let perToken = tokens.map { token in
            NSCompoundPredicate(orPredicateWithSubpredicates: [
                NSPredicate(format: "name CONTAINS[cd] %@", token),
                NSPredicate(format: "category.name CONTAINS[cd] %@", token),
                NSPredicate(format: "ANY tags.name CONTAINS[cd] %@", token),
                NSPredicate(format: "ANY seasons.name CONTAINS[cd] %@", token)
            ])
        }
        return perToken.count == 1
            ? perToken[0]
            : NSCompoundPredicate(andPredicateWithSubpredicates: perToken)
    }

    func clearAll() {
        selectedCategory = nil
        selectedTags.removeAll()
        filterTagsNotSet = false
        selectedSeasons.removeAll()
        favoritesOnly = false
        sortOrder = .newestFirst
        searchQuery = ""
    }

    /// Number of active filter dimensions (excludes sort and search).
    var activeFilterCount: Int {
        var count = 0
        if selectedCategory != nil { count += 1 }
        if !selectedTags.isEmpty || filterTagsNotSet { count += 1 }
        if !selectedSeasons.isEmpty { count += 1 }
        if favoritesOnly { count += 1 }
        return count
    }
}

func makeOutfitPredicate(for filterModel: OutfitFilterModel) -> NSPredicate? {
    var subpredicates: [NSPredicate] = []
    
    // Category filter
    if let category = filterModel.selectedCategory {
        subpredicates.append(NSPredicate(format: "category == %@", category))
    }
    
    // Tag filter
    if filterModel.filterTagsNotSet {
        subpredicates.append(NSPredicate(format: "tags.@count == 0"))
    } else if !filterModel.selectedTags.isEmpty {
        let tagNames = filterModel.selectedTags.compactMap { $0.name }
        let tagPredicate = NSPredicate(format: "ANY tags.name IN %@", tagNames)
        subpredicates.append(tagPredicate)
    }

    // Season filter
    if !filterModel.selectedSeasons.isEmpty {
        subpredicates.append(
            NSPredicate(format: "ANY seasons.name IN %@", Array(filterModel.selectedSeasons))
        )
    }
    
    // Favorites-only filter
    if filterModel.favoritesOnly {
        let favoritesPredicate = NSPredicate(format: "isFavorite == YES")
        subpredicates.append(favoritesPredicate)
    }
    
    if subpredicates.isEmpty {
        return nil
    } else if subpredicates.count == 1 {
        return subpredicates.first
    } else {
        return NSCompoundPredicate(andPredicateWithSubpredicates: subpredicates)
    }
}
