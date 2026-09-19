//
//  OutfitAttributesSectionView.swift
//  closet
//
//  Created by Dan Warner on 10/25/25.
//

// MARK: - OutfitAttributesSectionView
// Single source of truth for Outfit attributes (Name, Notes, etc.)
// Embedded in OutfitDetailView's List (mirrors AttributesSectionView + ItemDetailView).

import SwiftUI
import CoreData

struct OutfitAttributesSectionView: View {
    @ObservedObject var outfit: Outfit

    // One enum instead of many booleans
    @Binding var activeSheet: Sheet?
    /// Redress suggestions: suggester proposes name/notes only (not recipient category/tags).
    var redressSuggestionMode: Bool = false
    var isReadOnly: Bool = false
    /// Owner outfit detail only — omitted on add/edit and remote read-only profile outfits.
    var showsCost: Bool = false

    var body: some View {
        Section {
            if showsNameRow {
                nameRow()
            }
            if showsCategoryRow {
                categoryRow()
            }
            if showsSeasonRow {
                seasonRow()
            }
            if showsTagRow {
                tagRow()
            }
            if showsNotesRow {
                notesRow()
            }
            if showsCostRow {
                costRow()
            }
        }
    }

    private var showsNameRow: Bool { true }

    private var showsCategoryRow: Bool {
        !isReadOnly && !redressSuggestionMode
    }

    private var showsSeasonRow: Bool {
        if redressSuggestionMode { return false }
        if isReadOnly { return hasSeasons }
        return true
    }

    private var showsTagRow: Bool {
        !isReadOnly && !redressSuggestionMode
    }

    private var showsNotesRow: Bool { true }

    private var showsCostRow: Bool {
        showsCost && outfitItemsCostText != nil
    }

    private var hasName: Bool {
        !(outfit.name?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }

    private var hasCategory: Bool {
        !(outfit.category?.name?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }

    private var hasSeasons: Bool {
        guard let seasons = outfit.seasons as? Set<Season> else { return false }
        return !seasons.isEmpty
    }

    private var hasTags: Bool {
        guard let tagSet = outfit.tags as? Set<Tag> else { return false }
        return !tagSet.isEmpty
    }

    private var hasNotes: Bool {
        !(outfit.notes?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }

    static func hasReadOnlyVisibleContent(for outfit: Outfit) -> Bool {
        true
    }
}

// MARK: - Sheet enum
extension OutfitAttributesSectionView {
    enum Sheet: String, Identifiable {
        case name, category, season, tag, notes
        var id: String { rawValue }
    }
}

// MARK: - Rows
extension OutfitAttributesSectionView {
    // Name
    func nameRow() -> some View {
        Group {
            if isReadOnly {
                readOnlyAttributeRow(title: "Name", value: outfit.name)
            } else {
                Button { activeSheet = .name } label: {
                    editableAttributeLabel(title: "Name", value: outfit.name)
                }
            }
        }
    }

    // Category
    func categoryRow() -> some View {
        Group {
            if isReadOnly {
                readOnlyAttributeRow(title: "Category", value: outfit.category?.name)
            } else {
                Button { activeSheet = .category } label: {
                    editableAttributeLabel(title: "Category", value: outfit.category?.name)
                }
            }
        }
    }

    // Seasons
    func seasonRow() -> some View {
        Group {
            if isReadOnly {
                readOnlyAttributeRow(title: "Seasons", value: seasonNamesText)
            } else {
                Button { activeSheet = .season } label: {
                    editableAttributeLabel(title: "Seasons", value: seasonNamesText, truncatePrefix: 20)
                }
            }
        }
    }

    // Tags
    func tagRow() -> some View {
        Group {
            if isReadOnly {
                readOnlyAttributeRow(title: "Tags", value: tagNamesText)
            } else {
                Button { activeSheet = .tag } label: {
                    editableAttributeLabel(title: "Tags", value: tagNamesText, truncatePrefix: 20)
                }
            }
        }
    }

    // Notes
    func notesRow() -> some View {
        Group {
            if isReadOnly {
                readOnlyAttributeRow(title: "Notes", value: outfit.notes)
            } else {
                Button { activeSheet = .notes } label: {
                    editableAttributeLabel(title: "Notes", value: outfit.notes, truncatePrefix: 30)
                }
            }
        }
    }

    /// Sum of item prices that are set; not editable.
    func costRow() -> some View {
        HStack {
            Text("Cost")
                .foregroundColor(.primary)
            Spacer()
            if let formatted = outfitItemsCostText {
                Text(formatted)
                    .foregroundColor(.gray)
                    .multilineTextAlignment(.trailing)
            }
        }
    }

    private var seasonNamesText: String? {
        guard let seasons = outfit.seasons as? Set<Season>, !seasons.isEmpty else { return nil }
        return seasons.compactMap { $0.name }.sorted().joined(separator: ", ")
    }

    private var tagNamesText: String? {
        guard let tagSet = outfit.tags as? Set<Tag>, !tagSet.isEmpty else { return nil }
        return tagSet.compactMap { $0.name }.sorted().joined(separator: ", ")
    }

    private var outfitItemsCostText: String? {
        let prices = (outfit.items as? Set<Item> ?? []).compactMap(\.price)
        let amounts = prices.compactMap { $0.amount as Decimal? }
        guard !amounts.isEmpty else { return nil }

        let total = amounts.reduce(Decimal(0), +)
        let currencyCode = prices.compactMap(\.currency).first { !$0.isEmpty }
            ?? Locale.current.currency?.identifier
            ?? "USD"
        return CurrencyFormatting.displayPrice(amount: total, currencyCode: currencyCode)
    }

    private func editableAttributeLabel(title: String, value: String?, truncatePrefix: Int? = nil) -> some View {
        HStack {
            Text(title)
                .foregroundColor(.primary)
            Spacer()
            if let value, !value.isEmpty {
                let display = truncatePrefix.map { String(value.prefix($0)) } ?? value
                Text(display)
                    .foregroundColor(.gray)
                    .lineLimit(1)
                    .frame(width: 200, alignment: .trailing)
                    .truncationMode(.tail)
            }
            Image(systemName: "chevron.right")
                .foregroundColor(.gray)
                .font(.caption)
        }
    }

    private func readOnlyAttributeRow(title: String, value: String?) -> some View {
        let displayValue = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return HStack {
            Text(title)
                .foregroundColor(.primary)
            Spacer()
            Text(displayValue)
                .foregroundColor(.gray)
                .multilineTextAlignment(.trailing)
                .lineLimit(title == "Notes" ? 3 : 1)
                .truncationMode(.tail)
        }
    }
}

// MARK: - Remote read-only attributes (public profile outfits)

struct ReadOnlyRemoteOutfitAttributesSection: View {
    let name: String?
    let notes: String?

    var body: some View {
        Section {
            readOnlyRow(title: "Name", value: name)
            readOnlyRow(title: "Notes", value: notes)
        }
    }

    static func hasVisibleContent(name: String?, notes: String?) -> Bool {
        true
    }

    private func readOnlyRow(title: String, value: String?) -> some View {
        let displayValue = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return HStack {
            Text(title)
                .foregroundColor(.primary)
            Spacer()
            Text(displayValue)
                .foregroundColor(.gray)
                .multilineTextAlignment(.trailing)
                .lineLimit(title == "Notes" ? 3 : 1)
                .truncationMode(.tail)
        }
    }
}

struct ReadOnlyOutfitHistorySection: View {
    let label: String
    let date: Date?
    var caption: String? = nil
    @Binding var isExpanded: Bool

    var body: some View {
        if let date {
            Section {
                if isExpanded {
                    OutfitHistoryDateRow(label: label, date: date, caption: caption)
                        .transition(.opacity.combined(with: .slide))
                }
                Color.clear
                    .frame(height: 4)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .environment(\.defaultMinListRowHeight, 1)
            } header: {
                HStack {
                    Text("HISTORY")
                        .fontWeight(.semibold)
                    Spacer()
                    Image(systemName: isExpanded ? "minus" : "plus")
                        .foregroundColor(.gray)
                        .font(.caption)
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    withAnimation {
                        isExpanded.toggle()
                    }
                }
            }
            .listRowInsets(EdgeInsets(.zero))
            .listSectionSpacing(0)
            .padding(.horizontal)
        }
    }
}

struct OutfitHistoryDateRow: View {
    let label: String
    let date: Date
    var caption: String? = nil

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .foregroundColor(.gray)
                if let caption {
                    Text(caption)
                        .font(.caption)
                        .foregroundColor(.gray)
                        .padding(.leading, 12)
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

            Text(Self.historyDateFormatter.string(from: date))
                .foregroundColor(.gray)
                .fixedSize(horizontal: true, vertical: false)
        }
    }

    private static let historyDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "MMM d, yyyy"
        return formatter
    }()
}

// MARK: - Sheet destination extension
extension OutfitAttributesSectionView.Sheet {
    @ViewBuilder
    func destination(for outfit: Outfit) -> some View {
        switch self {
        case .name:     SetOutfitNameView(outfit: outfit)
        case .category: SetOutfitCategoryView(outfit: outfit)
        case .season:   SetOutfitSeasonView(outfit: outfit)
        case .tag:      SetOutfitTagView(outfit: outfit)
        case .notes:    SetOutfitNotesView(outfit: outfit)
        }
    }
}
