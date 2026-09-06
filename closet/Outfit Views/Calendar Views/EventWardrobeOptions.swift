//
//  EventWardrobeOptions.swift
//  closet
//
//  Alternate wardrobe looks (options) for an event or trip-day OOTD.
//

import CoreData
import Foundation
import UIKit

enum EventWardrobeOptions {
    static let pageSize = 4

    static func activeOptions(
        for event: Event,
        in context: NSManagedObjectContext? = nil
    ) -> [EventWardrobeOption] {
        let raw = (event.wardrobeOptions as? Set<EventWardrobeOption>) ?? []
        return raw
            .filter { $0.isSoftDeleted != true }
            .sorted {
                if $0.sortOrder != $1.sortOrder { return $0.sortOrder < $1.sortOrder }
                return ($0.createdAt ?? .distantPast) < ($1.createdAt ?? .distantPast)
            }
    }

    static func hasActiveOptions(on event: Event) -> Bool {
        !activeOptions(for: event).isEmpty
    }

    @discardableResult
    static func createOption(
        on event: Event,
        userId: String?,
        in context: NSManagedObjectContext
    ) -> EventWardrobeOption {
        // Compute order before attaching — a default sortOrder of 0 would otherwise
        // include this new object and bump the first option to "B".
        let nextOrder = (activeOptions(for: event).map(\.sortOrder).max() ?? -1) + 1
        let option = EventWardrobeOption(context: context)
        option.id = UUID()
        option.userId = userId ?? event.userId
        option.event = event
        option.isSoftDeleted = false
        option.sortOrder = nextOrder
        setCreatedAndUpdatedAt(option)
        return option
    }

    /// Ensures at least one empty slot exists when entering options mode (creates first option if none).
    @discardableResult
    static func ensureOptionsMode(
        on event: Event,
        userId: String?,
        in context: NSManagedObjectContext
    ) -> [EventWardrobeOption] {
        var options = activeOptions(for: event)
        if options.isEmpty {
            options = [createOption(on: event, userId: userId, in: context)]
        }
        return options
    }

    static func thumbnails(for option: EventWardrobeOption) -> [EventSelectedThumbnail] {
        let outfits: [Outfit] = {
            guard let set = option.outfits as? Set<Outfit> else { return [] }
            return set.sorted { ($0.createdAt ?? .distantPast) > ($1.createdAt ?? .distantPast) }
        }()
        let items: [Item] = {
            guard let ordered = option.items as? NSOrderedSet else { return [] }
            return ordered.array as? [Item] ?? []
        }()
        return outfits.map { .outfit($0) } + items.map { .item($0) }
    }

    static func hasWardrobeContent(_ option: EventWardrobeOption) -> Bool {
        !thumbnails(for: option).isEmpty
    }

    static func previewImage(for option: EventWardrobeOption) -> UIImage? {
        for thumb in thumbnails(for: option) {
            switch thumb {
            case .outfit(let outfit):
                if let data = outfit.image, let image = UIImage(data: data) { return image }
            case .item(let item):
                if let image = item.calendarPreviewImage { return image }
            }
        }
        return nil
    }

    /// First worn photo found among this option’s outfits (and items if present).
    static func wornImage(for option: EventWardrobeOption) -> UIImage? {
        for thumb in thumbnails(for: option) {
            switch thumb {
            case .outfit(let outfit):
                if let data = outfit.wornImage, let image = UIImage(data: data) {
                    return image
                }
            case .item(let item):
                if let photos = item.photos as? Set<Photo>,
                   let worn = photos.first(where: { ItemPhotoSlot.normalizedType($0) == "worn" }),
                   let data = worn.data,
                   let image = UIImage(data: data) {
                    return image
                }
            }
        }
        return nil
    }

    /// Copy option wardrobe onto the event as the single look; soft-delete all options.
    static func finalize(
        option: EventWardrobeOption,
        onto event: Event,
        in context: NSManagedObjectContext
    ) {
        if let existingItems = event.items as? NSOrderedSet {
            event.removeFromItems(existingItems)
        }
        if let existingOutfits = event.outfits as? Set<Outfit> {
            for outfit in existingOutfits {
                event.removeFromOutfits(outfit)
            }
        }

        if let ordered = option.items as? NSOrderedSet {
            for case let item as Item in ordered.array {
                event.addToItems(item)
            }
        }
        if let outfits = option.outfits as? Set<Outfit> {
            for outfit in outfits {
                event.addToOutfits(outfit)
            }
        }

        for other in activeOptions(for: event) {
            softDelete(other)
        }
        setUpdatedAt(event)
    }

    /// Whether save should materialize loose items into a closet outfit on an option.
    static func shouldMaterializeLooseItemsOnSave(
        itemCount: Int,
        saveMultipleAsOutfit: Bool?
    ) -> Bool {
        guard itemCount > 1 else { return false }
        return saveMultipleAsOutfit == true
    }

    /// Turn loose items on an option into a closet outfit (or reuse duplicate), clear items.
    @MainActor
    @discardableResult
    static func materializeLooseItemsIfNeeded(
        on option: EventWardrobeOption,
        userId: String?,
        in context: NSManagedObjectContext
    ) -> Outfit? {
        let items: [Item] = {
            guard let ordered = option.items as? NSOrderedSet else { return [] }
            return ordered.array as? [Item] ?? []
        }()
        guard !items.isEmpty else { return nil }
        guard let uid = userId ?? option.userId ?? option.event?.userId, !uid.isEmpty else { return nil }

        guard let outfit = OutfitAutoGridMaterializer.matchingOrCreatingOutfit(
            from: items,
            userId: uid,
            in: context
        ) else { return nil }

        option.addToOutfits(outfit)
        if let existingItems = option.items as? NSOrderedSet {
            option.removeFromItems(existingItems)
        }
        return context.insertedObjects.contains(outfit) ? outfit : nil
    }

    static func optionLetter(sortOrder: Int16) -> String {
        let index = Int(sortOrder)
        if index >= 0, index < 26 {
            let scalar = UnicodeScalar(65 + index)!
            return String(Character(scalar))
        }
        return "\(index + 1)"
    }

    /// Display letter matching the Deciding grid slot (index in active options).
    static func optionLetter(for option: EventWardrobeOption, among options: [EventWardrobeOption]) -> String {
        if let index = options.firstIndex(where: { $0.objectID == option.objectID }) {
            return optionLetter(sortOrder: Int16(index))
        }
        return optionLetter(sortOrder: option.sortOrder)
    }
}
