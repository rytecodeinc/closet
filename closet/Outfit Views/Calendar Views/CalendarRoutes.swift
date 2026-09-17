//
//  CalendarRoutes.swift
//  closet
//
//  Path entries for the calendar tab NavigationStack (Closet-style).
//

import Foundation
import Combine
import CoreLocation
import CoreData

/// Pushed on Calendar’s stack. Location and items are path values, not nested `item:` destinations.
enum CalendarRoute: Hashable {
    case eventDetail(String)
    case createEvent(id: UUID, initialDate: Date)
    /// Unused for OOTD create (calendar / day sheet persist a draft and push `.items`). Kept for path compatibility.
    case createOotd(id: UUID, initialDate: Date)
    case editEvent(String)
    case location
    case items(String)
    /// Wardrobe option items/outfits picker (`EventWardrobeOption` object URI).
    case optionItems(eventURI: String, optionURI: String)
    case itemsFilter
    case outfitsFilter
}

/// Shared by Event Add and path-pushed `LocationSearchView` (destinations do not inherit Event Add bindings).
final class EventLocationDraft: ObservableObject {
    @Published var selectedTitle: String?
    @Published var selectedSubtitle: String?
    @Published var selectedPlacemark: CLPlacemark?
    @Published var eventLocation: String = ""

    func reset() {
        selectedTitle = nil
        selectedSubtitle = nil
        selectedPlacemark = nil
        eventLocation = ""
    }
}

/// Shared by Event items/outfits selection and path-pushed wardrobe/filter screens.
final class EventItemsSelectionDraft: ObservableObject {
    @Published var selectedWardrobe: Wardrobe?
    let itemFilterModel = ItemFilterModel()
    let outfitFilterModel = OutfitFilterModel()
    let tabBarHideState = TabBarHideState()

    /// While Event Add is on-screen, wardrobe path destinations (`items` / `optionItems`) resolve
    /// objects in this child editing context instead of the store context.
    weak var eventAddEditingContext: NSManagedObjectContext?

    private var cancellables = Set<AnyCancellable>()

    init() {
        itemFilterModel.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        outfitFilterModel.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        tabBarHideState.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
    }

    var persistsWardrobeSelectionToStore: Bool {
        eventAddEditingContext == nil
    }
}
