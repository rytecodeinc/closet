//
//  WardrobeStatsView.swift
//  closet
//
//  Own-profile wardrobe analytics: Wardrobe · Wear · Worth.
//

import Charts
import CoreData
import SwiftUI

// MARK: - Divisions & time window

enum WardrobeStatsDivision: String, CaseIterable, Identifiable {
    case wardrobe
    case wear
    case worth

    var id: String { rawValue }

    var title: String {
        switch self {
        case .wardrobe: return "Wardrobe"
        case .wear: return "Wear"
        case .worth: return "Worth"
        }
    }
}

enum WardrobeStatsTimeWindow: String, CaseIterable, Identifiable {
    case last30Days
    case calendarMonth
    case yearToDate

    var id: String { rawValue }

    var pickerTitle: String {
        switch self {
        case .last30Days: return "30 Days"
        case .calendarMonth: return "Month"
        case .yearToDate: return "YTD"
        }
    }

    func dayRange(now: Date = Date(), calendar: Calendar = .current) -> ClosedRange<Date> {
        let today = calendar.startOfDay(for: now)
        let start: Date
        switch self {
        case .last30Days:
            start = calendar.date(byAdding: .day, value: -29, to: today) ?? today
        case .calendarMonth:
            let comps = calendar.dateComponents([.year, .month], from: today)
            start = calendar.date(from: comps) ?? today
        case .yearToDate:
            let year = calendar.component(.year, from: today)
            start = calendar.date(from: DateComponents(year: year, month: 1, day: 1)) ?? today
        }
        return start...today
    }

    var dayCount: Int {
        let range = dayRange()
        return (Calendar.current.dateComponents([.day], from: range.lowerBound, to: range.upperBound).day ?? 0) + 1
    }
}

// MARK: - Models

struct WardrobeStatsNamedCount: Identifiable {
    let id: String
    let name: String
    let count: Int
}

struct WardrobeStatsSpendPoint: Identifiable {
    let id: String
    let label: String
    let sortDate: Date
    let amount: Decimal
}

struct WardrobeStatsRankedItem: Identifiable {
    let id: NSManagedObjectID
    let objectURI: String
    let categoryName: String
    let wearLabel: String
    let thumbnail: UIImage?
}

struct WardrobeStatsPairItem: Identifiable {
    let id: String
    let left: WardrobeStatsRankedItem
    let right: WardrobeStatsRankedItem
    let togetherLabel: String
}

struct WardrobeStatsOwnershipSnapshot {
    var itemsOwned: Int = 0
    var pricedItemCount: Int = 0
    var unpricedItemCount: Int = 0
    var wardrobeValue: Decimal = 0
    var currencyCode: String = Locale.current.currency?.identifier ?? "USD"
    var averageCostPerPiece: Decimal?
    var averageCostPerWear: Decimal?
    var categories: [WardrobeStatsNamedCount] = []
    var colors: [WardrobeStatsNamedCount] = []
    var brands: [WardrobeStatsNamedCount] = []
    var styles: [WardrobeStatsNamedCount] = []
    var sizes: [WardrobeStatsNamedCount] = []
    var seasons: [WardrobeStatsNamedCount] = []
    var newAdditionsCount: Int = 0
    var newAdditions: [WardrobeStatsRankedItem] = []
}

struct WardrobeStatsWearSnapshot {
    var mostWorn: [WardrobeStatsRankedItem] = []
    var leastWorn: [WardrobeStatsRankedItem] = []
    var neverWorn: [WardrobeStatsRankedItem] = []
    var recentlyWorn: [WardrobeStatsRankedItem] = []
    var wornThisMonthCount: Int = 0
    var wornThisMonth: [WardrobeStatsRankedItem] = []
    var wearFrequencyLabel: String = "—"
    var utilizationRate: Double = 0
    var utilizationLabel: String = "—"
    var rotationLabel: String = "—"
    var bestCostPerWear: [WardrobeStatsRankedItem] = []
    var highestCostPerWear: [WardrobeStatsRankedItem] = []
    var favoriteCombinations: [WardrobeStatsPairItem] = []
    var mostVersatile: [WardrobeStatsRankedItem] = []
    var styleInsight: String?
}

struct WardrobeStatsWorthSnapshot {
    var periodSpend: Decimal = 0
    var averageCostPerWear: Decimal?
    var bestCostPerWear: [WardrobeStatsRankedItem] = []
    var highestCostPerWear: [WardrobeStatsRankedItem] = []
    var spendingByCategory: [WardrobeStatsNamedCount] = []
    var spendingByBrand: [WardrobeStatsNamedCount] = []
    var spendPoints: [WardrobeStatsSpendPoint] = []
}

// MARK: - Calculator

enum WardrobeStatsCalculator {
    private static let rankedLimit = 6
    private static let chartSliceLimit = 8
    private static let newAdditionsDays = 30
    private static let recentlyWornDays = 14

    private struct ItemScratch {
        let item: Item
        let categoryName: String
        let lifetimeWears: Int
        let periodWears: Int
        let lastWornDay: Date?
        let price: Decimal?
        let purchaseDay: Date?
        let eventIDs: Set<UUID>
    }

    static func buildOwnership(
        context: NSManagedObjectContext,
        userId: String?,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> WardrobeStatsOwnershipSnapshot {
        var snapshot = WardrobeStatsOwnershipSnapshot()
        let items = fetchOwnedClosetItems(context: context, userId: userId)
        snapshot.itemsOwned = items.count
        guard !items.isEmpty else { return snapshot }

        let currency = majorityCurrency(in: items) ?? defaultCurrency
        snapshot.currencyCode = currency

        var categoryCounts: [String: Int] = [:]
        var colorCounts: [String: Int] = [:]
        var brandCounts: [String: Int] = [:]
        var styleCounts: [String: Int] = [:]
        var sizeCounts: [String: Int] = [:]
        var seasonCounts: [String: Int] = [:]

        var value: Decimal = 0
        var priced = 0
        var unpriced = 0
        var lifetimeWearDaysForPriced = 0
        var newItems: [(Item, Date)] = []

        let newCutoff = calendar.date(byAdding: .day, value: -newAdditionsDays, to: calendar.startOfDay(for: now))
            ?? calendar.startOfDay(for: now)

        for item in items {
            let category = trimmed(item.category?.name) ?? "Uncategorized"
            categoryCounts[category, default: 0] += 1

            if let colors = item.colors as? Set<AppColor>, !colors.isEmpty {
                for color in colors {
                    guard let name = trimmed(color.name) else { continue }
                    colorCounts[name, default: 0] += 1
                }
            } else {
                colorCounts["No color", default: 0] += 1
            }

            if let brand = trimmed(item.brand?.name) {
                brandCounts[brand, default: 0] += 1
            } else {
                brandCounts["No brand", default: 0] += 1
            }

            if let tags = item.tags as? Set<Tag>, !tags.isEmpty {
                for tag in tags {
                    guard let name = trimmed(tag.name) else { continue }
                    styleCounts[name, default: 0] += 1
                }
            } else {
                styleCounts["No style", default: 0] += 1
            }

            if let size = item.itemSize {
                let label = sizeLabel(size)
                sizeCounts[label, default: 0] += 1
            } else {
                sizeCounts["No size", default: 0] += 1
            }

            if let seasons = item.seasons as? Set<Season>, !seasons.isEmpty {
                for season in seasons {
                    guard let name = trimmed(season.name) else { continue }
                    seasonCounts[name, default: 0] += 1
                }
            } else {
                seasonCounts["No season", default: 0] += 1
            }

            let lifetimeWears = wearDayCount(for: item, in: nil, calendar: calendar, now: now)
            if let amount = pricedAmount(for: item, currency: currency) {
                value += amount
                priced += 1
                lifetimeWearDaysForPriced += lifetimeWears
            } else {
                unpriced += 1
            }

            let addedDay = calendar.startOfDay(for: item.purchasedAt ?? item.createdAt ?? item.timestamp ?? now)
            if addedDay >= newCutoff {
                newItems.append((item, addedDay))
            }
        }

        snapshot.wardrobeValue = value
        snapshot.pricedItemCount = priced
        snapshot.unpricedItemCount = unpriced
        if priced > 0 {
            snapshot.averageCostPerPiece = value / Decimal(priced)
        }
        if priced > 0, lifetimeWearDaysForPriced > 0 {
            snapshot.averageCostPerWear = value / Decimal(lifetimeWearDaysForPriced)
        }

        snapshot.categories = namedCounts(categoryCounts)
        snapshot.colors = namedCounts(colorCounts)
        snapshot.brands = namedCounts(brandCounts)
        snapshot.styles = namedCounts(styleCounts)
        snapshot.sizes = namedCounts(sizeCounts)
        snapshot.seasons = namedCounts(seasonCounts)

        let sortedNew = newItems.sorted { $0.1 > $1.1 }.prefix(rankedLimit)
        snapshot.newAdditionsCount = newItems.count
        snapshot.newAdditions = sortedNew.map {
            rankedItem(
                item: $0.0,
                category: trimmed($0.0.category?.name) ?? "Uncategorized",
                wearLabel: "Added"
            )
        }
        return snapshot
    }

    static func buildWear(
        context: NSManagedObjectContext,
        userId: String?,
        window: WardrobeStatsTimeWindow,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> WardrobeStatsWearSnapshot {
        var snapshot = WardrobeStatsWearSnapshot()
        let items = fetchOwnedClosetItems(context: context, userId: userId)
        guard !items.isEmpty else { return snapshot }

        let range = window.dayRange(now: now, calendar: calendar)
        let monthRange = WardrobeStatsTimeWindow.calendarMonth.dayRange(now: now, calendar: calendar)
        let recentCutoff = calendar.date(byAdding: .day, value: -recentlyWornDays, to: calendar.startOfDay(for: now))
            ?? calendar.startOfDay(for: now)
        let currency = majorityCurrency(in: items) ?? defaultCurrency
        let scratches = itemScratches(items: items, range: range, calendar: calendar, now: now, currency: currency)

        let wornInPeriod = scratches.filter { $0.periodWears > 0 }
        snapshot.utilizationRate = Double(wornInPeriod.count) / Double(items.count)
        snapshot.utilizationLabel = "\(percentString(snapshot.utilizationRate)) of wardrobe worn"
        if !wornInPeriod.isEmpty {
            let avg = Double(wornInPeriod.map(\.periodWears).reduce(0, +)) / Double(wornInPeriod.count)
            snapshot.wearFrequencyLabel = String(format: "%.1f wears / worn item", avg)
            let days = max(window.dayCount, 1)
            let rotation = Double(wornInPeriod.count) / Double(days) * 7.0
            snapshot.rotationLabel = String(format: "%.1f unique pieces / week", rotation)
        }

        snapshot.mostWorn = wornInPeriod
            .sorted { lhs, rhs in
                if lhs.periodWears != rhs.periodWears { return lhs.periodWears > rhs.periodWears }
                return nameAscending(lhs.item, rhs.item)
            }
            .prefix(rankedLimit)
            .map { rankedItem(item: $0.item, category: $0.categoryName, wearLabel: wearLabel($0.periodWears)) }

        snapshot.leastWorn = scratches
            .sorted { lhs, rhs in
                if lhs.periodWears != rhs.periodWears { return lhs.periodWears < rhs.periodWears }
                return nameAscending(lhs.item, rhs.item)
            }
            .prefix(rankedLimit)
            .map {
                rankedItem(
                    item: $0.item,
                    category: $0.categoryName,
                    wearLabel: $0.periodWears == 0 ? "Not worn" : wearLabel($0.periodWears)
                )
            }

        snapshot.neverWorn = scratches
            .filter { $0.lifetimeWears == 0 }
            .sorted { nameAscending($0.item, $1.item) }
            .prefix(rankedLimit)
            .map { rankedItem(item: $0.item, category: $0.categoryName, wearLabel: "Never worn") }

        snapshot.recentlyWorn = scratches
            .compactMap { scratch -> (ItemScratch, Date)? in
                guard let day = scratch.lastWornDay, day >= recentCutoff else { return nil }
                return (scratch, day)
            }
            .sorted { $0.1 > $1.1 }
            .prefix(rankedLimit)
            .map {
                rankedItem(
                    item: $0.0.item,
                    category: $0.0.categoryName,
                    wearLabel: relativeWornLabel(on: $0.1, now: now, calendar: calendar)
                )
            }

        let monthWorn = scratches
            .filter { wearDayCount(for: $0.item, in: monthRange, calendar: calendar, now: now) > 0 }
            .sorted { lhs, rhs in
                let l = wearDayCount(for: lhs.item, in: monthRange, calendar: calendar, now: now)
                let r = wearDayCount(for: rhs.item, in: monthRange, calendar: calendar, now: now)
                if l != r { return l > r }
                return nameAscending(lhs.item, rhs.item)
            }
        snapshot.wornThisMonthCount = monthWorn.count
        snapshot.wornThisMonth = monthWorn
            .prefix(rankedLimit)
            .map {
                let wears = wearDayCount(for: $0.item, in: monthRange, calendar: calendar, now: now)
                return rankedItem(item: $0.item, category: $0.categoryName, wearLabel: wearLabel(wears))
            }

        let pricedRows = scratches.compactMap { row -> (ItemScratch, Decimal)? in
            guard let price = row.price, price > 0 else { return nil }
            return (row, price / Decimal(max(row.periodWears, 1)))
        }
        snapshot.bestCostPerWear = pricedRows
            .filter { $0.0.periodWears > 0 }
            .sorted { lhs, rhs in
                if lhs.1 != rhs.1 { return lhs.1 < rhs.1 }
                return nameAscending(lhs.0.item, rhs.0.item)
            }
            .prefix(rankedLimit)
            .map {
                rankedItem(
                    item: $0.0.item,
                    category: $0.0.categoryName,
                    wearLabel: "\(CurrencyFormatting.displayPrice(amount: $0.1, currencyCode: currency)) · \(wearLabel($0.0.periodWears))"
                )
            }
        snapshot.highestCostPerWear = pricedRows
            .sorted { lhs, rhs in
                if lhs.1 != rhs.1 { return lhs.1 > rhs.1 }
                return nameAscending(lhs.0.item, rhs.0.item)
            }
            .prefix(rankedLimit)
            .map {
                rankedItem(
                    item: $0.0.item,
                    category: $0.0.categoryName,
                    wearLabel: "\(CurrencyFormatting.displayPrice(amount: $0.1, currencyCode: currency)) · \(wearLabel($0.0.periodWears))"
                )
            }

        snapshot.mostVersatile = scratches
            .filter { !$0.eventIDs.isEmpty }
            .sorted { lhs, rhs in
                if lhs.eventIDs.count != rhs.eventIDs.count { return lhs.eventIDs.count > rhs.eventIDs.count }
                return nameAscending(lhs.item, rhs.item)
            }
            .prefix(rankedLimit)
            .map {
                let n = $0.eventIDs.count
                return rankedItem(
                    item: $0.item,
                    category: $0.categoryName,
                    wearLabel: n == 1 ? "1 event" : "\(n) events"
                )
            }

        snapshot.favoriteCombinations = favoriteCombinations(
            from: scratches,
            range: range,
            calendar: calendar,
            now: now
        )

        var wornCategory: [String: Int] = [:]
        var wornColor: [String: Int] = [:]
        var wornBrand: [String: Int] = [:]
        for scratch in wornInPeriod {
            wornCategory[scratch.categoryName, default: 0] += scratch.periodWears
            if let colors = scratch.item.colors as? Set<AppColor> {
                for color in colors {
                    guard let name = trimmed(color.name) else { continue }
                    wornColor[name, default: 0] += scratch.periodWears
                }
            }
            if let brand = trimmed(scratch.item.brand?.name) {
                wornBrand[brand, default: 0] += scratch.periodWears
            }
        }
        snapshot.styleInsight = makeStyleInsight(
            wornCategoryCounts: wornCategory,
            wornColorCounts: wornColor,
            wornBrandCounts: wornBrand
        )
        return snapshot
    }

    static func buildWorth(
        context: NSManagedObjectContext,
        userId: String?,
        window: WardrobeStatsTimeWindow,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> WardrobeStatsWorthSnapshot {
        var snapshot = WardrobeStatsWorthSnapshot()
        let items = fetchOwnedClosetItems(context: context, userId: userId)
        guard !items.isEmpty else { return snapshot }

        let range = window.dayRange(now: now, calendar: calendar)
        let currency = majorityCurrency(in: items) ?? defaultCurrency
        let ownership = buildOwnership(context: context, userId: userId, now: now, calendar: calendar)
        snapshot.averageCostPerWear = ownership.averageCostPerWear

        var spendByCategory: [String: Decimal] = [:]
        var spendByBrand: [String: Decimal] = [:]
        var spendBuckets: [Date: Decimal] = [:]
        var periodSpend: Decimal = 0
        var scratches: [ItemScratch] = []

        for item in items {
            let category = trimmed(item.category?.name) ?? "Uncategorized"
            let brand = trimmed(item.brand?.name) ?? "No brand"
            let periodWears = wearDayCount(for: item, in: range, calendar: calendar, now: now)
            let lifetimeWears = wearDayCount(for: item, in: nil, calendar: calendar, now: now)
            let price = pricedAmount(for: item, currency: currency)
            scratches.append(
                ItemScratch(
                    item: item,
                    categoryName: category,
                    lifetimeWears: lifetimeWears,
                    periodWears: periodWears,
                    lastWornDay: wearDays(for: item, in: nil, calendar: calendar, now: now).max(),
                    price: price,
                    purchaseDay: item.purchasedAt.map { calendar.startOfDay(for: $0) },
                    eventIDs: []
                )
            )

            guard let amount = price, let purchasedAt = item.purchasedAt else { continue }
            let purchaseDay = calendar.startOfDay(for: purchasedAt)
            guard range.contains(purchaseDay) else { continue }
            periodSpend += amount
            spendByCategory[category, default: 0] += amount
            spendByBrand[brand, default: 0] += amount
            let bucket = spendBucketStart(for: purchaseDay, window: window, calendar: calendar)
            spendBuckets[bucket, default: 0] += amount
        }

        snapshot.periodSpend = periodSpend
        snapshot.spendingByCategory = moneyCounts(spendByCategory)
        snapshot.spendingByBrand = moneyCounts(spendByBrand)
        snapshot.spendPoints = filledSpendPoints(
            buckets: spendBuckets,
            window: window,
            range: range,
            calendar: calendar
        )

        let pricedRows = scratches.compactMap { row -> (ItemScratch, Decimal)? in
            guard let price = row.price, price > 0 else { return nil }
            return (row, price / Decimal(max(row.lifetimeWears, 1)))
        }
        snapshot.bestCostPerWear = pricedRows
            .filter { $0.0.lifetimeWears > 0 }
            .sorted { lhs, rhs in
                if lhs.1 != rhs.1 { return lhs.1 < rhs.1 }
                return nameAscending(lhs.0.item, rhs.0.item)
            }
            .prefix(rankedLimit)
            .map {
                rankedItem(
                    item: $0.0.item,
                    category: $0.0.categoryName,
                    wearLabel: "\(CurrencyFormatting.displayPrice(amount: $0.1, currencyCode: currency)) · \(wearLabel($0.0.lifetimeWears))"
                )
            }
        snapshot.highestCostPerWear = pricedRows
            .sorted { lhs, rhs in
                if lhs.1 != rhs.1 { return lhs.1 > rhs.1 }
                return nameAscending(lhs.0.item, rhs.0.item)
            }
            .prefix(rankedLimit)
            .map {
                rankedItem(
                    item: $0.0.item,
                    category: $0.0.categoryName,
                    wearLabel: "\(CurrencyFormatting.displayPrice(amount: $0.1, currencyCode: currency)) · \(wearLabel($0.0.lifetimeWears))"
                )
            }
        return snapshot
    }

    // MARK: Shared helpers

    private static var defaultCurrency: String {
        Locale.current.currency?.identifier ?? "USD"
    }

    private static func fetchOwnedClosetItems(
        context: NSManagedObjectContext,
        userId: String?
    ) -> [Item] {
        let request = NSFetchRequest<Item>(entityName: "Item")
        var predicates: [NSPredicate] = [
            NSPredicate(format: "isDraft != YES"),
            NSPredicate(format: "isSoftDeleted != YES OR isSoftDeleted == nil"),
        ]
        if let userId, !userId.isEmpty {
            predicates.append(NSPredicate(format: "userId == %@", userId))
        }
        request.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: predicates)
        request.relationshipKeyPathsForPrefetching = [
            "category", "colors", "price", "photos", "brand", "wardrobes", "tags", "seasons", "itemSize",
        ]
        let fetched = (try? context.fetch(request)) ?? []
        return fetched.filter { !ItemLifecycleDates.itemHasWishlistWardrobe($0) }
    }

    private static func itemScratches(
        items: [Item],
        range: ClosedRange<Date>,
        calendar: Calendar,
        now: Date,
        currency: String
    ) -> [ItemScratch] {
        items.map { item in
            let days = wearDays(for: item, in: nil, calendar: calendar, now: now)
            let periodDays = days.filter { range.contains($0) }
            let eventIDs = Set(pastWornEvents(for: item, now: now).compactMap(\.id))
            return ItemScratch(
                item: item,
                categoryName: trimmed(item.category?.name) ?? "Uncategorized",
                lifetimeWears: days.count,
                periodWears: periodDays.count,
                lastWornDay: days.max(),
                price: pricedAmount(for: item, currency: currency),
                purchaseDay: item.purchasedAt.map { calendar.startOfDay(for: $0) },
                eventIDs: eventIDs
            )
        }
    }

    private static func favoriteCombinations(
        from scratches: [ItemScratch],
        range: ClosedRange<Date>,
        calendar: Calendar,
        now: Date
    ) -> [WardrobeStatsPairItem] {
        var pairCounts: [String: (left: Item, right: Item, count: Int)] = [:]
        var eventsToItems: [UUID: [Item]] = [:]

        for scratch in scratches {
            for event in pastWornEvents(for: scratch.item, now: now) {
                guard let eventID = event.id else { continue }
                let days = wearDays(for: event, calendar: calendar, now: now)
                guard days.contains(where: { range.contains($0) }) else { continue }
                eventsToItems[eventID, default: []].append(scratch.item)
            }
        }

        for (_, eventItems) in eventsToItems {
            let unique = Array(Set(eventItems.map(\.objectID))).compactMap { id in
                eventItems.first { $0.objectID == id }
            }
            guard unique.count >= 2 else { continue }
            for i in 0..<unique.count {
                for j in (i + 1)..<unique.count {
                    let a = unique[i]
                    let b = unique[j]
                    let keyParts = [a.objectID.uriRepresentation().absoluteString, b.objectID.uriRepresentation().absoluteString].sorted()
                    let key = keyParts.joined(separator: "|")
                    if var existing = pairCounts[key] {
                        existing.count += 1
                        pairCounts[key] = existing
                    } else {
                        pairCounts[key] = (a, b, 1)
                    }
                }
            }
        }

        return pairCounts.values
            .sorted {
                if $0.count != $1.count { return $0.count > $1.count }
                return true
            }
            .prefix(3)
            .map { pair in
                let leftCat = trimmed(pair.left.category?.name) ?? "Item"
                let rightCat = trimmed(pair.right.category?.name) ?? "Item"
                return WardrobeStatsPairItem(
                    id: pair.left.objectID.uriRepresentation().absoluteString
                        + "|"
                        + pair.right.objectID.uriRepresentation().absoluteString,
                    left: rankedItem(item: pair.left, category: leftCat, wearLabel: leftCat),
                    right: rankedItem(item: pair.right, category: rightCat, wearLabel: rightCat),
                    togetherLabel: pair.count == 1 ? "1 time together" : "\(pair.count) times together"
                )
            }
    }

    private static func pricedAmount(for item: Item, currency: String) -> Decimal? {
        guard let price = item.price,
              let amountNumber = price.amount else { return nil }
        let amount = amountNumber as Decimal
        guard amount > 0,
              normalizedCurrency(price.currency) == normalizedCurrency(currency) else { return nil }
        return amount
    }

    private static func majorityCurrency(in items: [Item]) -> String? {
        var counts: [String: Int] = [:]
        for item in items {
            guard let price = item.price,
                  let amountNumber = price.amount else { continue }
            let amount = amountNumber as Decimal
            guard amount > 0 else { continue }
            counts[normalizedCurrency(price.currency), default: 0] += 1
        }
        return counts.max(by: { $0.value < $1.value })?.key
    }

    private static func normalizedCurrency(_ raw: String?) -> String {
        let value = raw?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() ?? ""
        return value.isEmpty ? defaultCurrency.uppercased() : value
    }

    private static func spendBucketStart(
        for day: Date,
        window: WardrobeStatsTimeWindow,
        calendar: Calendar
    ) -> Date {
        switch window {
        case .last30Days, .calendarMonth:
            return calendar.startOfDay(for: day)
        case .yearToDate:
            let comps = calendar.dateComponents([.year, .month], from: day)
            return calendar.date(from: comps) ?? calendar.startOfDay(for: day)
        }
    }

    private static func filledSpendPoints(
        buckets: [Date: Decimal],
        window: WardrobeStatsTimeWindow,
        range: ClosedRange<Date>,
        calendar: Calendar
    ) -> [WardrobeStatsSpendPoint] {
        let keys: [Date]
        switch window {
        case .last30Days, .calendarMonth:
            var days: [Date] = []
            var cursor = range.lowerBound
            while cursor <= range.upperBound {
                days.append(cursor)
                guard let next = calendar.date(byAdding: .day, value: 1, to: cursor) else { break }
                cursor = next
            }
            keys = days
        case .yearToDate:
            var months: [Date] = []
            var cursor = range.lowerBound
            while cursor <= range.upperBound {
                months.append(cursor)
                guard let next = calendar.date(byAdding: .month, value: 1, to: cursor) else { break }
                cursor = next
            }
            keys = months
        }

        return keys.map { key in
            WardrobeStatsSpendPoint(
                id: String(key.timeIntervalSince1970),
                label: "",
                sortDate: key,
                amount: buckets[key] ?? 0
            )
        }
    }

    private static func namedCounts(_ counts: [String: Int]) -> [WardrobeStatsNamedCount] {
        counts
            .sorted { lhs, rhs in
                if lhs.value != rhs.value { return lhs.value > rhs.value }
                return lhs.key.localizedCaseInsensitiveCompare(rhs.key) == .orderedAscending
            }
            .prefix(chartSliceLimit)
            .map { WardrobeStatsNamedCount(id: $0.key, name: $0.key, count: $0.value) }
    }

    private static func moneyCounts(_ amounts: [String: Decimal]) -> [WardrobeStatsNamedCount] {
        amounts
            .sorted { lhs, rhs in
                if lhs.value != rhs.value { return lhs.value > rhs.value }
                return lhs.key.localizedCaseInsensitiveCompare(rhs.key) == .orderedAscending
            }
            .prefix(chartSliceLimit)
            .map {
                let cents = NSDecimalNumber(decimal: $0.value).doubleValue
                return WardrobeStatsNamedCount(id: $0.key, name: $0.key, count: max(Int(cents.rounded()), 0))
            }
    }

    private static func rankedItem(item: Item, category: String, wearLabel: String) -> WardrobeStatsRankedItem {
        WardrobeStatsRankedItem(
            id: item.objectID,
            objectURI: item.objectID.uriRepresentation().absoluteString,
            categoryName: category,
            wearLabel: wearLabel,
            thumbnail: gridThumbnail(for: item)
        )
    }

    private static func gridThumbnail(for item: Item) -> UIImage? {
        if let primary = item.photos?.first(where: { ($0 as? Photo)?.isPrimary == true }) as? Photo,
           let data = primary.thumbnailData, !data.isEmpty {
            return UIImage(data: data)
        }
        if let any = item.photos?.allObjects.first as? Photo,
           let data = any.thumbnailData, !data.isEmpty {
            return UIImage(data: data)
        }
        return nil
    }

    private static func sizeLabel(_ size: Size) -> String {
        let value = trimmed(size.value) ?? "?"
        if let scale = trimmed(size.scale) {
            return "\(value) (\(scale))"
        }
        return value
    }

    private static func nameAscending(_ lhs: Item, _ rhs: Item) -> Bool {
        let left = trimmed(lhs.name) ?? trimmed(lhs.category?.name) ?? ""
        let right = trimmed(rhs.name) ?? trimmed(rhs.category?.name) ?? ""
        return left.localizedCaseInsensitiveCompare(right) == .orderedAscending
    }

    private static func wearLabel(_ count: Int) -> String {
        count == 1 ? "1 wear" : "\(count) wears"
    }

    private static func percentString(_ value: Double) -> String {
        "\(Int((value * 100).rounded()))%"
    }

    private static func relativeWornLabel(on day: Date, now: Date, calendar: Calendar) -> String {
        let start = calendar.startOfDay(for: now)
        let days = calendar.dateComponents([.day], from: day, to: start).day ?? 0
        if days <= 0 { return "Today" }
        if days == 1 { return "Yesterday" }
        return "\(days)d ago"
    }

    private static func makeStyleInsight(
        wornCategoryCounts: [String: Int],
        wornColorCounts: [String: Int],
        wornBrandCounts: [String: Int]
    ) -> String? {
        guard let topCategory = wornCategoryCounts.max(by: { $0.value < $1.value })?.key else {
            return nil
        }
        var bits: [String] = [topCategory.lowercased()]
        if let topColor = wornColorCounts.max(by: { $0.value < $1.value })?.key {
            bits.append(topColor.lowercased())
        }
        if let topBrand = wornBrandCounts.max(by: { $0.value < $1.value })?.key {
            bits.append(topBrand)
        }
        switch bits.count {
        case 1: return "This period you wore mostly \(bits[0])."
        case 2: return "This period you wore mostly \(bits[0]) and \(bits[1])."
        default: return "This period you wore mostly \(bits[0]), \(bits[1]), and \(bits[2])."
        }
    }

    private static func trimmed(_ raw: String?) -> String? {
        let value = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return value.isEmpty ? nil : value
    }
}

// MARK: - View

struct WardrobeStatsView: View {
    @Environment(\.managedObjectContext) private var viewContext
    @EnvironmentObject private var authSession: AuthSession

    @State private var division: WardrobeStatsDivision = .wardrobe
    @State private var wearWindow: WardrobeStatsTimeWindow = .last30Days
    @State private var worthWindow: WardrobeStatsTimeWindow = .last30Days

    @State private var ownership = WardrobeStatsOwnershipSnapshot()
    @State private var wear = WardrobeStatsWearSnapshot()
    @State private var worth = WardrobeStatsWorthSnapshot()

    private let rankedColumns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Picker("Division", selection: $division) {
                    ForEach(WardrobeStatsDivision.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)

                if ownership.itemsOwned == 0 {
                    emptyCard
                        .padding(.horizontal)
                } else {
                    switch division {
                    case .wardrobe:
                        wardrobeDivision
                    case .wear:
                        wearDivision
                    case .worth:
                        worthDivision
                    }
                }
            }
            .padding(.vertical, 12)
            .padding(.bottom, 24)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Stats")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: reloadAll)
        .onChange(of: authSession.userId) { _, _ in reloadAll() }
        .onChange(of: wearWindow) { _, _ in reloadWear() }
        .onChange(of: worthWindow) { _, _ in reloadWorth() }
        .onChange(of: division) { _, newValue in
            switch newValue {
            case .wardrobe: reloadOwnership()
            case .wear: reloadWear()
            case .worth: reloadWorth()
            }
        }
    }

    // MARK: Wardrobe

    private var wardrobeDivision: some View {
        VStack(alignment: .leading, spacing: 16) {
            overviewMetrics
            barChartCard(title: "Categories", slices: ownership.categories, empty: "No categories yet.")
            colorDonutCard
            barChartCard(title: "Brands", slices: ownership.brands, empty: "No brands yet.")
            barChartCard(title: "Styles", slices: ownership.styles, empty: "No style tags yet.")
            barChartCard(title: "Sizes", slices: ownership.sizes, empty: "No sizes yet.")
            barChartCard(title: "Seasons", slices: ownership.seasons, empty: "No seasons yet.")
            newAdditionsCard
        }
        .padding(.horizontal)
    }

    private var overviewMetrics: some View {
        LazyVGrid(
            columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)],
            spacing: 12
        ) {
            metricCard(
                title: "Total items",
                value: "\(ownership.itemsOwned)",
                subtitle: ownership.averageCostPerPiece.map {
                    "Avg \(CurrencyFormatting.displayPrice(amount: $0, currencyCode: ownership.currencyCode)) / piece"
                }
            )
            metricCard(
                title: "Wardrobe value",
                value: ownership.pricedItemCount > 0
                    ? CurrencyFormatting.displayPrice(
                        amount: ownership.wardrobeValue,
                        currencyCode: ownership.currencyCode
                    )
                    : "—",
                subtitle: ownership.unpricedItemCount > 0
                    ? "\(ownership.unpricedItemCount) missing price"
                    : "\(ownership.pricedItemCount) priced"
            )
        }
    }

    private var colorDonutCard: some View {
        statsCard(title: "Colors") {
            if ownership.colors.isEmpty {
                Text("No colors yet.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                Chart(ownership.colors) { slice in
                    SectorMark(
                        angle: .value("Count", slice.count),
                        innerRadius: .ratio(0.55),
                        angularInset: 1.5
                    )
                    .foregroundStyle(chartColor(for: slice.name))
                    .cornerRadius(3)
                }
                .frame(height: 200)

                LazyVGrid(
                    columns: [GridItem(.flexible()), GridItem(.flexible())],
                    spacing: 8
                ) {
                    ForEach(ownership.colors) { slice in
                        HStack(spacing: 8) {
                            Circle()
                                .fill(chartColor(for: slice.name))
                                .frame(width: 10, height: 10)
                                .overlay {
                                    Circle().stroke(Color.primary.opacity(0.15), lineWidth: 0.5)
                                }
                            Text(slice.name)
                                .font(.caption)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                            Text("\(slice.count)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    private var newAdditionsCard: some View {
        statsCard(title: "New additions") {
            Text("Last \(WardrobeStatsCalculator.newAdditionsDaysPublic) days · \(ownership.newAdditionsCount) items")
                .font(.caption)
                .foregroundStyle(.secondary)
            rankedGrid(
                empty: "No new closet items in the last \(WardrobeStatsCalculator.newAdditionsDaysPublic) days.",
                items: ownership.newAdditions
            )
        }
    }

    // MARK: Wear

    private var wearDivision: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Wear")
                    .font(.headline)
                timeWindowPicker($wearWindow)
                metricRow(title: "Wardrobe utilization", value: wear.utilizationLabel)
                metricRow(title: "Wear frequency", value: wear.wearFrequencyLabel)
                metricRow(title: "Rotation", value: wear.rotationLabel)
                metricRow(title: "Worn this month", value: "\(wear.wornThisMonthCount) items")
                if let insight = wear.styleInsight {
                    Text(insight)
                        .font(.subheadline)
                        .padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

            rankedSectionCard(title: "Most worn", empty: "No wears in this period.", items: wear.mostWorn)
            rankedSectionCard(title: "Least worn", empty: "No items to rank.", items: wear.leastWorn)
            rankedSectionCard(title: "Never worn", empty: "Every item has been worn.", items: wear.neverWorn)
            rankedSectionCard(title: "Recently worn", empty: "Nothing worn in the last 14 days.", items: wear.recentlyWorn)
            rankedSectionCard(
                title: "Worn this month",
                empty: "Nothing worn this calendar month.",
                items: wear.wornThisMonth
            )
            rankedSectionCard(
                title: "Cost per wear",
                empty: "Needs priced items worn in this period.",
                items: wear.bestCostPerWear,
                subtitle: "Best value in selected window"
            )
            if !wear.highestCostPerWear.isEmpty {
                rankedSectionCard(
                    title: "Highest cost per wear",
                    empty: "",
                    items: wear.highestCostPerWear
                )
            }
            rankedSectionCard(
                title: "Most versatile pieces",
                empty: "Wear items across more events to see versatility.",
                items: wear.mostVersatile
            )
            combinationsCard
        }
        .padding(.horizontal)
    }

    private var combinationsCard: some View {
        statsCard(title: "Favorite combinations") {
            if wear.favoriteCombinations.isEmpty {
                Text("Wear multiple items together on the calendar to unlock pairs.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 12) {
                    ForEach(wear.favoriteCombinations) { pair in
                        HStack(spacing: 10) {
                            pairThumb(pair.left)
                            Image(systemName: "plus")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            pairThumb(pair.right)
                            Spacer(minLength: 0)
                            Text(pair.togetherLabel)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.trailing)
                        }
                    }
                }
            }
        }
    }

    // MARK: Worth

    private var worthDivision: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Spending over time")
                    .font(.headline)
                timeWindowPicker($worthWindow)
                Text(
                    CurrencyFormatting.displayPrice(
                        amount: worth.periodSpend,
                        currencyCode: ownership.currencyCode
                    )
                )
                .font(.title3.weight(.semibold))
                if let avg = worth.averageCostPerWear {
                    Text(
                        "Lifetime avg \(CurrencyFormatting.displayPrice(amount: avg, currencyCode: ownership.currencyCode)) / wear"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                if worth.periodSpend == 0 {
                    Text("No priced purchases in this period.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.top, 4)
                } else {
                    Chart(worth.spendPoints) { point in
                        BarMark(
                            x: .value("Date", point.sortDate),
                            y: .value("Spend", NSDecimalNumber(decimal: point.amount).doubleValue)
                        )
                        .foregroundStyle(Color.accentColor.opacity(0.85))
                    }
                    .chartXAxis {
                        AxisMarks(values: .automatic(desiredCount: 4)) { value in
                            AxisGridLine()
                            AxisValueLabel {
                                if let date = value.as(Date.self) {
                                    Text(shortAxisLabel(for: date, window: worthWindow))
                                        .font(.caption2)
                                }
                            }
                        }
                    }
                    .frame(height: 160)
                    .padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

            moneyBarCard(title: "Spending by category", slices: worth.spendingByCategory)
            moneyBarCard(title: "Spending by brand", slices: worth.spendingByBrand)
            rankedSectionCard(
                title: "Cost per wear",
                empty: "Add prices and wear history to see value ranks.",
                items: worth.bestCostPerWear,
                subtitle: "Best lifetime value"
            )
            if !worth.highestCostPerWear.isEmpty {
                rankedSectionCard(
                    title: "Highest cost per wear",
                    empty: "",
                    items: worth.highestCostPerWear
                )
            }
        }
        .padding(.horizontal)
    }

    // MARK: Building blocks

    private var emptyCard: some View {
        statsCard(title: "Your wardrobe") {
            Text("Add closet items to see Wardrobe, Wear, and Worth stats.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    private func metricCard(title: String, value: String, subtitle: String?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title3.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            if let subtitle {
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 88, alignment: .topLeading)
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func metricRow(title: String, value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.subheadline)
            Spacer()
            Text(value)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
        }
    }

    private func statsCard<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.headline)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func timeWindowPicker(_ window: Binding<WardrobeStatsTimeWindow>) -> some View {
        Picker("Time window", selection: window) {
            ForEach(WardrobeStatsTimeWindow.allCases) { option in
                Text(option.pickerTitle).tag(option)
            }
        }
        .pickerStyle(.segmented)
    }

    private func barChartCard(title: String, slices: [WardrobeStatsNamedCount], empty: String) -> some View {
        statsCard(title: title) {
            if slices.isEmpty {
                Text(empty)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                Chart(slices) { slice in
                    BarMark(
                        x: .value("Count", slice.count),
                        y: .value("Name", slice.name)
                    )
                    .foregroundStyle(Color.primary.opacity(0.75))
                }
                .frame(height: CGFloat(max(140, slices.count * 28)))
            }
        }
    }

    private func moneyBarCard(title: String, slices: [WardrobeStatsNamedCount]) -> some View {
        statsCard(title: title) {
            if slices.isEmpty {
                Text("No priced purchases in this period.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                Chart(slices) { slice in
                    BarMark(
                        x: .value("Spend", slice.count),
                        y: .value("Name", slice.name)
                    )
                    .foregroundStyle(Color.accentColor.opacity(0.85))
                }
                .frame(height: CGFloat(max(140, slices.count * 28)))
            }
        }
    }

    private func rankedSectionCard(
        title: String,
        empty: String,
        items: [WardrobeStatsRankedItem],
        subtitle: String? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.headline)
            if let subtitle {
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            rankedGrid(empty: empty, items: items)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func rankedGrid(empty: String, items: [WardrobeStatsRankedItem]) -> some View {
        Group {
            if items.isEmpty {
                Text(empty)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                LazyVGrid(columns: rankedColumns, spacing: 12) {
                    ForEach(items) { item in
                        NavigationLink(value: ProfileRoute.ownedItem(uriString: item.objectURI)) {
                            VStack(alignment: .leading, spacing: 6) {
                                rankedThumbnail(item.thumbnail)
                                Text(item.categoryName)
                                    .font(.caption.weight(.medium))
                                    .lineLimit(1)
                                Text(item.wearLabel)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func rankedThumbnail(_ image: UIImage?) -> some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Color(.tertiarySystemFill)
                    .overlay {
                        Image(systemName: "tshirt")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func pairThumb(_ item: WardrobeStatsRankedItem) -> some View {
        NavigationLink(value: ProfileRoute.ownedItem(uriString: item.objectURI)) {
            VStack(alignment: .leading, spacing: 4) {
                rankedThumbnail(item.thumbnail)
                    .frame(width: 64, height: 64)
                Text(item.categoryName)
                    .font(.caption2)
                    .lineLimit(1)
            }
            .frame(width: 64, alignment: .leading)
        }
        .buttonStyle(.plain)
    }

    // MARK: Reload

    private func reloadAll() {
        reloadOwnership()
        reloadWear()
        reloadWorth()
    }

    private func reloadOwnership() {
        ownership = WardrobeStatsCalculator.buildOwnership(
            context: viewContext,
            userId: authSession.userId?.uuidString
        )
    }

    private func reloadWear() {
        wear = WardrobeStatsCalculator.buildWear(
            context: viewContext,
            userId: authSession.userId?.uuidString,
            window: wearWindow
        )
    }

    private func reloadWorth() {
        worth = WardrobeStatsCalculator.buildWorth(
            context: viewContext,
            userId: authSession.userId?.uuidString,
            window: worthWindow
        )
    }

    private func shortAxisLabel(for date: Date, window: WardrobeStatsTimeWindow) -> String {
        let formatter = DateFormatter()
        formatter.locale = .current
        switch window {
        case .yearToDate: formatter.dateFormat = "MMM"
        case .last30Days, .calendarMonth: formatter.dateFormat = "M/d"
        }
        return formatter.string(from: date)
    }

    private func chartColor(for name: String) -> Color {
        let mapped = colorFromName(name)
        if mapped != .clear { return mapped.opacity(name.lowercased() == "white" ? 0.95 : 0.9) }
        return Color.secondary.opacity(0.45)
    }
}

private extension WardrobeStatsCalculator {
    static var newAdditionsDaysPublic: Int { 30 }
}
