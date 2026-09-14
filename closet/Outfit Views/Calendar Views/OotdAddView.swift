//
//  OotdAddView.swift
//  closet
//
//  Low-effort Outfit of the Day add. Layout inspired by EventDetailLayoutPrototypeView;
//  only date, privacy, and outfit/items — no full event form.
//

import SwiftUI
import UIKit
import CoreData

struct OotdAddView: View {
    @Environment(\.managedObjectContext) private var viewContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appCapabilities) private var appCapabilities
    @EnvironmentObject private var authSession: AuthSession

    let eventToEdit: Event?
    @Binding var navigationPath: NavigationPath

    @State private var selectedDate: Date
    @State private var visibility: WardrobeVisibility = .private
    @State private var isWhenExpanded = true
    @State private var isWhoExpanded = true
    @State private var draftEvent: Event?
    @State private var refreshToken = UUID()
    @State private var heroSegment: SocialEngagementToolbarSegment = .tshirt
    @State private var showDiscardAlert = false
    @State private var didCaptureBaseline = false
    @State private var baselineDate: Date = Date()
    @State private var baselineVisibility: WardrobeVisibility = .private
    @State private var baselineItems: [Item] = []
    @State private var baselineOutfits: [Outfit] = []
    @State private var showWornAddOptionsDialog = false
    @State private var showWornImagePicker = false
    @State private var wornImagePickerSource: UIImagePickerController.SourceType = .photoLibrary
    @State private var wornPickerUIImage: UIImage? = nil

    init(
        eventToEdit: Event? = nil,
        initialDate: Date = Date(),
        navigationPath: Binding<NavigationPath>
    ) {
        self.eventToEdit = eventToEdit
        _navigationPath = navigationPath
        if let event = eventToEdit {
            let day = Calendar.current.startOfDay(for: event.startDate ?? event.date ?? initialDate)
            _selectedDate = State(initialValue: day)
            _visibility = State(initialValue: event.eventVisibility)
            _draftEvent = State(initialValue: event)
        } else {
            let day = Calendar.current.startOfDay(for: initialDate)
            _selectedDate = State(initialValue: day)
        }
    }

    private var calendarAccountUserId: String? {
        authSession.userId?.uuidString
    }

    private var selectedItems: [Item] {
        guard let event = draftEvent,
              let ordered = event.items as? NSOrderedSet else { return [] }
        return ordered.array as? [Item] ?? []
    }

    private var selectedOutfits: [Outfit] {
        guard let event = draftEvent,
              let set = event.outfits as? Set<Outfit> else { return [] }
        return set.sorted { ($0.createdAt ?? .distantPast) > ($1.createdAt ?? .distantPast) }
    }

    private var hasSelection: Bool {
        !selectedItems.isEmpty || !selectedOutfits.isEmpty
    }

    private var canSave: Bool {
        hasSelection
    }

    private var hasUnsavedChanges: Bool {
        if !Calendar.current.isDate(selectedDate, inSameDayAs: baselineDate) { return true }
        if visibility != baselineVisibility { return true }
        if selectedItems.map(\.objectID) != baselineItems.map(\.objectID) { return true }
        if Set(selectedOutfits.map(\.objectID)) != Set(baselineOutfits.map(\.objectID)) { return true }
        return false
    }

    private var isEditingExisting: Bool {
        eventToEdit != nil
    }

    private var attributeRowInsets: EdgeInsets {
        EdgeInsets(top: 5, leading: 20, bottom: 5, trailing: 20)
    }

    var body: some View {
        List {
            Section {
                EventWardrobeSectionTitleRow(
                    showsGroupSwitcher: false,
                    viewMode: .constant(.own)
                )
                .listRowInsets(EdgeInsets(top: 8, leading: 20, bottom: 4, trailing: 16))
                .listRowSeparator(.hidden)
                .listRowBackground(Color(.systemBackground))

                outfitHeroRow
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
                heroEngagementRow
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
            }
            .listSectionSpacing(0)

            if appCapabilities.enablesCloudSync {
                Section {
                    if isWhoExpanded {
                        privacyRow
                    }
                } header: {
                    sectionHeader("WHO", isExpanded: $isWhoExpanded)
                }
                .listSectionSpacing(4)
            }

            Section {
                if isWhenExpanded {
                    dateRow
                }
            } header: {
                sectionHeader("WHEN", isExpanded: $isWhenExpanded)
            }
            .listSectionSpacing(4)
        }
        .listStyle(.plain)
        .scrollIndicators(.hidden)
        .contentMargins(.top, 0, for: .scrollContent)
        .id(refreshToken)
        .background(Color(.systemBackground))
        .navigationTitle("Outfit of the Day")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                Button(action: attemptDismiss) {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                        Text(hasUnsavedChanges ? "Cancel" : "Back")
                    }
                }
                .accessibilityLabel(hasUnsavedChanges ? "Cancel" : "Back")
            }
            ToolbarItem(placement: .navigationBarTrailing) {
                Button("Save", action: attemptSave)
                    .disabled(!canSave)
            }
        }
        .alert(
            isEditingExisting ? "Discard Changes?" : "Discard Outfit of the Day?",
            isPresented: $showDiscardAlert
        ) {
            Button("Keep Editing", role: .cancel) {}
            Button("Discard", role: .destructive) {
                discardAndDismiss(discardingChanges: true)
            }
        } message: {
            Text(
                isEditingExisting
                    ? "You have unsaved edits. Going back will discard them."
                    : "You have unsaved changes. Going back will discard them."
            )
        }
        .confirmationDialog(
            "Add Worn Photo",
            isPresented: $showWornAddOptionsDialog,
            titleVisibility: .visible
        ) {
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                Button("Take Photo") {
                    wornImagePickerSource = .camera
                    showWornImagePicker = true
                }
            }
            Button("Choose from Library") {
                wornImagePickerSource = .photoLibrary
                showWornImagePicker = true
            }
            Button("Cancel", role: .cancel) {}
        }
        .sheet(isPresented: $showWornImagePicker) {
            ImagePicker(
                image: $wornPickerUIImage,
                sourceType: $wornImagePickerSource,
                allowsEditing: true,
                completionHandler: { image in
                    if let image {
                        saveWornImageToWearingOutfit(image)
                    }
                    showWornImagePicker = false
                    wornPickerUIImage = nil
                }
            )
        }
        .onAppear {
            guard !didCaptureBaseline else { return }
            baselineDate = selectedDate
            baselineVisibility = visibility
            baselineItems = selectedItems
            baselineOutfits = selectedOutfits
            didCaptureBaseline = true
        }
        .onChange(of: navigationPath.count) { _, _ in
            refreshToken = UUID()
            if let event = draftEvent {
                viewContext.refresh(event, mergeChanges: true)
            }
        }
    }

    // MARK: - Rows

    private var outfitHeroRow: some View {
        Group {
            if hasSelection, heroSegment == .worn, !wearingHasWornImage, outfitNeedingWornImage != nil {
                EventWearingWornAddPlaceholder {
                    showWornAddOptionsDialog = true
                }
                .aspectRatio(1, contentMode: .fit)
            } else {
                Button(action: openItemsSelection) {
                    Color(.systemBackground)
                        .aspectRatio(1, contentMode: .fit)
                        .overlay { heroOverlayContent }
                        .clipped()
                }
                .buttonStyle(.plain)
            }
        }
        .accessibilityLabel(
            hasSelection && heroSegment == .worn && !wearingHasWornImage && outfitNeedingWornImage != nil
                ? "Add worn photo"
                : (hasSelection ? "Edit outfit of the day" : "Add outfit of the day")
        )
    }

    @ViewBuilder
    private var heroOverlayContent: some View {
        if hasSelection {
            EventSelectedItemsDisplayArea(
                thumbnails: wearingThumbnails,
                fillsEdgeToEdge: true,
                prefersWornImage: heroSegment == .worn
            )
        } else {
            VStack(spacing: 8) {
                Image(systemName: "plus")
                    .font(.title2)
                    .foregroundStyle(.secondary)
                Text("Tap to add items or outfits")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal)
        }
    }

    private var heroEngagementRow: some View {
        SocialEngagementActionsRow(
            segmentSelection: Binding(
                get: { heroSegment },
                set: { segment in
                    guard segment != .worn || wearingHasWornImage || canAddWornToSelectedOutfit else { return }
                    heroSegment = segment
                }
            ),
            showsLikeButton: false,
            showsCalendarButton: false,
            showsShareButton: false,
            showsWornSegment: true,
            disabledSegments: heroDisabledSegments
        )
        .onChange(of: hasSelection) { _, hasItemsOrOutfits in
            if !hasItemsOrOutfits, heroSegment == .worn {
                heroSegment = .tshirt
            }
        }
        .onChange(of: wearingHasWornImage) { _, hasWorn in
            if !hasWorn, heroSegment == .worn, !canAddWornToSelectedOutfit {
                heroSegment = .tshirt
            }
        }
    }

    /// Same wearing rule as Event Add: worn when selection has worn, or an outfit can receive one.
    private var heroDisabledSegments: Set<SocialEngagementToolbarSegment> {
        if !hasSelection { return [.worn] }
        if wearingHasWornImage || canAddWornToSelectedOutfit { return [] }
        return [.worn]
    }

    private var wearingThumbnails: [EventSelectedThumbnail] {
        selectedOutfits.map { .outfit($0) } + selectedItems.map { .item($0) }
    }

    private var wearingHasWornImage: Bool {
        wearingThumbnails.contains { $0.hasWornImage }
    }

    private var outfitNeedingWornImage: Outfit? {
        selectedOutfits.first { !$0.hasWornImageData }
    }

    private var canAddWornToSelectedOutfit: Bool {
        outfitNeedingWornImage != nil
    }

    private func saveWornImageToWearingOutfit(_ image: UIImage) {
        guard let outfit = outfitNeedingWornImage,
              let data = image.processForStorage() else { return }
        outfit.wornImage = data
        setUpdatedAt(outfit)
        do {
            try viewContext.save()
            if outfit.isDraft != true {
                SyncService.shared.syncOutfitWornUploadIfNeeded(outfit)
            }
            heroSegment = .worn
            refreshToken = UUID()
        } catch {
            print("Failed to save worn outfit image from OOTD: \(error.localizedDescription)")
        }
    }

    private var dateRowValue: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "EEE, MMM d"
        return formatter.string(from: selectedDate)
    }

    private var dateRow: some View {
        HStack(alignment: .center, spacing: 8) {
            Text("Date")
                .foregroundColor(.primary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
            Spacer(minLength: 8)
            // Compact DatePicker is nearly invisible; gray label shows the value like Event Add.
            ZStack(alignment: .trailing) {
                Text(dateRowValue)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)

                DatePicker(
                    "Date",
                    selection: $selectedDate,
                    displayedComponents: [.date]
                )
                .labelsHidden()
                .datePickerStyle(.compact)
                .opacity(0.02)
                .scaleEffect(x: 1.6, y: 1.2, anchor: .trailing)
            }
            .frame(minHeight: 28, alignment: .trailing)
        }
        .listRowInsets(attributeRowInsets)
        .listRowSeparator(.hidden)
        .onChange(of: selectedDate) { _, newValue in
            let day = Calendar.current.startOfDay(for: newValue)
            if selectedDate != day {
                selectedDate = day
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Date, \(dateRowValue)")
    }

    private var privacyRow: some View {
        HStack(alignment: .center, spacing: 8) {
            Text("Profile Visibility")
                .foregroundColor(.primary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
            Spacer(minLength: 8)
            Menu {
                ForEach(WardrobeVisibility.allCases) { value in
                    Button {
                        visibility = value
                    } label: {
                        Label(value.menuLabel, systemImage: value.iconName)
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: visibility.iconName)
                    Text(visibility.menuLabel)
                        .font(.subheadline)
                }
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .menuIndicator(.hidden)
            .buttonStyle(.plain)
        }
        .listRowInsets(attributeRowInsets)
        .listRowSeparator(.hidden)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Profile Visibility, \(visibility.menuLabel)")
    }

    private func sectionHeader(_ title: String, isExpanded: Binding<Bool>) -> some View {
        HStack {
            Text(title)
                .fontWeight(.semibold)
                .foregroundColor(.gray)
            Spacer()
            Image(systemName: isExpanded.wrappedValue ? "minus" : "plus")
                .foregroundColor(.gray)
                .font(.caption)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            withAnimation {
                isExpanded.wrappedValue.toggle()
            }
        }
    }

    // MARK: - Actions

    private func attemptDismiss() {
        if hasUnsavedChanges {
            showDiscardAlert = true
        } else {
            discardAndDismiss(discardingChanges: false)
        }
    }

    private func discardAndDismiss(discardingChanges: Bool) {
        if let event = eventToEdit {
            if discardingChanges {
                restoreFromBaseline(event)
            }
            dismiss()
            return
        }

        // New OOTD: remove any draft row created during this session.
        if let event = draftEvent {
            if event.objectID.isTemporaryID {
                viewContext.delete(event)
            } else {
                softDelete(event)
                do {
                    try viewContext.save()
                    SyncService.shared.syncEventIfNeeded(event)
                } catch {
                    print("Error discarding OOTD draft: \(error)")
                }
            }
        }
        dismiss()
    }

    private func restoreFromBaseline(_ event: Event) {
        applyAllDayDates(to: event, date: baselineDate)
        event.eventVisibility = baselineVisibility
        event.name = Event.ootdDisplayName
        event.theme = Event.ootdThemeMarker

        if let existingItems = event.items as? NSOrderedSet {
            event.removeFromItems(existingItems)
        }
        for item in baselineItems {
            event.addToItems(item)
        }

        if let existingOutfits = event.outfits as? Set<Outfit> {
            for outfit in existingOutfits {
                event.removeFromOutfits(outfit)
            }
        }
        for outfit in baselineOutfits {
            event.addToOutfits(outfit)
        }

        guard viewContext.hasChanges else { return }
        do {
            try viewContext.save()
            SyncService.shared.syncEventIfNeeded(event)
        } catch {
            print("Error restoring OOTD after discard: \(error)")
        }
    }

    private func openItemsSelection() {
        ensureDraftEvent()
        guard let event = draftEvent else { return }
        if event.objectID.isTemporaryID {
            do {
                try viewContext.obtainPermanentIDs(for: [event])
            } catch {
                print("Error obtaining permanent ID for OOTD before items selection: \(error)")
                return
            }
        }
        navigationPath.append(CalendarRoute.items(event.objectID.uriRepresentation().absoluteString))
    }

    private func ensureDraftEvent() {
        if draftEvent == nil {
            let event = Event(context: viewContext)
            event.id = UUID()
            event.userId = calendarAccountUserId
            event.eventVisibility = visibility
            applyAllDayDates(to: event)
            event.name = Event.ootdDisplayName
            event.theme = Event.ootdThemeMarker
            event.timestamp = Date()
            setCreatedAndUpdatedAt(event)
            draftEvent = event
        } else {
            updateDraftEvent()
        }
    }

    private func updateDraftEvent() {
        guard let event = draftEvent else { return }
        applyAllDayDates(to: event)
        event.eventVisibility = visibility
        event.name = Event.ootdDisplayName
        event.theme = Event.ootdThemeMarker
    }

    private func applyAllDayDates(to event: Event, date: Date? = nil) {
        let day = Calendar.current.startOfDay(for: date ?? selectedDate)
        event.startDate = day
        event.endDate = day
        event.date = day
    }

    private func attemptSave() {
        guard canSave else { return }
        ensureDraftEvent()
        guard draftEvent != nil else { return }

        // Items-vs-outfit is decided in EventIndividualItemSelection when saving wardrobe
        // from closet — do not prompt again on OOTD Save.
        commitSave()
    }

    private func commitSave() {
        guard canSave else { return }
        ensureDraftEvent()
        guard let event = draftEvent else { return }

        applyAllDayDates(to: event)
        event.name = Event.ootdDisplayName
        event.theme = Event.ootdThemeMarker
        event.eventVisibility = visibility
        if (event.userId == nil || (event.userId ?? "").isEmpty), let uid = calendarAccountUserId {
            event.userId = uid
        }
        if event.createdAt == nil {
            setCreatedAndUpdatedAt(event)
        } else {
            setUpdatedAt(event)
        }

        // Loose items vs outfit already resolved when wardrobe was saved from closet.

        do {
            try viewContext.save()
            SyncService.shared.syncEventIfNeeded(event)
            dismiss()
        } catch {
            print("Error saving Outfit of the Day: \(error)")
        }
    }
}

extension Event {
    static let ootdDisplayName = "Outfit of the Day"
    static let ootdThemeMarker = "ootd"

    var isOutfitOfTheDay: Bool {
        let trimmedTheme = (theme ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if trimmedTheme == Self.ootdThemeMarker { return true }
        // Trip-linked day OOTDs use "ootd:<parentEventUUID>"
        if trimmedTheme.hasPrefix("\(Self.ootdThemeMarker):") { return true }

        let trimmedName = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedName.caseInsensitiveCompare(Self.ootdDisplayName) == .orderedSame { return true }
        // Short / legacy labels
        return trimmedName.caseInsensitiveCompare("OOTD") == .orderedSame
    }

    /// First outfit/item image for calendar OOTD squares and drawer previews.
    var calendarThumbnailImage: UIImage? {
        if let outfitsSet = outfits as? Set<Outfit> {
            for outfit in outfitsSet {
                if let imageData = outfit.image,
                   let uiImage = UIImage(data: imageData) {
                    return uiImage
                }
            }
        }

        if let itemsOrderedSet = items as? NSOrderedSet {
            for item in itemsOrderedSet.array as? [Item] ?? [] {
                if let image = item.calendarPreviewImage {
                    return image
                }
            }
        }

        return nil
    }

    /// Primary outfit for OOTD full-screen preview (newest with collage when multiple).
    var primaryOotdOutfit: Outfit? {
        guard let outfitsSet = outfits as? Set<Outfit> else { return nil }
        return outfitsSet.sorted { ($0.createdAt ?? .distantPast) > ($1.createdAt ?? .distantPast) }.first
    }

    /// Collage slot for `OutfitFullScreenView` — outfit image, else first item/outfit thumb.
    var ootdFullScreenCollageImage: UIImage? {
        if let outfit = primaryOotdOutfit,
           let imageData = outfit.image,
           let uiImage = UIImage(data: imageData) {
            return uiImage
        }
        return calendarThumbnailImage
    }

    /// Worn slot for `OutfitFullScreenView` from any linked outfit.
    var ootdFullScreenWornImage: UIImage? {
        guard let outfitsSet = outfits as? Set<Outfit> else { return nil }
        for outfit in outfitsSet {
            if let imageData = outfit.wornImage,
               let uiImage = UIImage(data: imageData) {
                return uiImage
            }
        }
        return nil
    }
}

extension Item {
    /// Calendar / event-sheet preview: prefer grid `thumbnailData`, then full photo, then legacy `image`.
    var calendarPreviewImage: UIImage? {
        let photos = (photos as? Set<Photo>) ?? []
        let ordered = photos.sorted { lhs, rhs in
            if lhs.isPrimary != rhs.isPrimary { return lhs.isPrimary && !rhs.isPrimary }
            return false
        }
        for photo in ordered {
            if let thumbnailData = photo.thumbnailData, !thumbnailData.isEmpty,
               let image = UIImage(data: thumbnailData) {
                return image
            }
            if let data = photo.data, !data.isEmpty,
               let image = UIImage(data: data) {
                return image
            }
        }
        if let imageData = image, let uiImage = UIImage(data: imageData) {
            return uiImage
        }
        return nil
    }
}
