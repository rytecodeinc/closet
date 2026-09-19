//
//  EventDetailView.swift
//  closet
//
//  Created by Dan Warner on 10/11/25.
//

import SwiftUI
import CoreData
import UIKit

struct EventDetailView: View {
    @ObservedObject var event: Event
    @Binding var navigationPath: NavigationPath
    @ObservedObject var tabBarHideState: TabBarHideState

    /// Bumped when returning from edit so notes/other fields re-render from Core Data.
    @State private var notesRefreshToken = UUID()
    @State private var isWhoExpanded = true
    @State private var isWhatExpanded = true
    @State private var isWhenExpanded = true
    @State private var isWhereExpanded = true
    @State private var heroSegment: SocialEngagementToolbarSegment = .tshirt
    @State private var wardrobeDayIndex = 0
    @State private var isWardrobeGridLayout = false
    @State private var wardrobeIntentMode: WardrobeIntentMode = .wearing
    @State private var optionPendingFinalize: EventWardrobeOption?
    @State private var showFinalizeOptionConfirm = false
    /// UI-only reaction stub until options sync + reaction backend ship.
    @State private var localOptionReactions: [NSManagedObjectID: EventWardrobeOptionReactionKind] = [:]
    @State private var reactionPickerOptionID: NSManagedObjectID? = nil
    /// Deciding options default to 2×2 grid; `false` = one option at a time.
    @State private var isDecidingOptionsGridLayout = true
    @State private var decidingSingleOptionIndex = 0
    @State private var eventParticipants: [EventParticipantRecord] = []
    @State private var showParticipantsSheet = false
    @State private var showCopiedAddressToast = false
    @State private var wardrobeViewMode: EventWardrobeViewMode = .own
    /// Group overview defaults to 2×2 people; `false` = one person at a time (like Deciding).
    @State private var isGroupOverviewGridLayout = true
    @State private var groupOverviewPersonIndex = 0
    @State private var pendingRedressCount = 0
    @State private var showRedressReview = false
    
    @Environment(\.managedObjectContext) private var viewContext
    @Environment(\.appCapabilities) private var appCapabilities
    @EnvironmentObject private var authSession: AuthSession
    @EnvironmentObject private var supabaseService: SupabaseService

    @FetchRequest(
        entity: UserProfile.entity(),
        sortDescriptors: []
    ) private var allUserProfiles: FetchedResults<UserProfile>
    
    private var isAllDay: Bool {
        guard let start = event.startDate, let end = event.endDate else { return false }
        let calendar = Calendar.current
        let startComponents = calendar.dateComponents([.hour, .minute], from: start)
        let endComponents = calendar.dateComponents([.hour, .minute], from: end)
        return (startComponents.hour == 0 && startComponents.minute == 0) &&
               (endComponents.hour == 0 && endComponents.minute == 0)
    }
    
    private var usesPerDayWardrobe: Bool {
        guard let start = event.startDate,
              let end = event.endDate else { return false }
        return !Calendar.current.isDate(start, inSameDayAs: end)
    }

    private var tripWardrobeDays: [Date] {
        guard let start = event.startDate, let end = event.endDate else { return [] }
        return EventTripDayWardrobe.days(from: start, to: end)
    }

    private var focusedTripDay: Date {
        let days = tripWardrobeDays
        guard !days.isEmpty else {
            return Calendar.current.startOfDay(for: event.startDate ?? Date())
        }
        let idx = min(max(wardrobeDayIndex, 0), days.count - 1)
        return days[idx]
    }

    private var wardrobeSourceEvent: Event? {
        if usesPerDayWardrobe {
            guard let parentId = event.id,
                  let userId = event.userId else { return nil }
            return EventTripDayWardrobe.findDayOOTD(
                parentEventId: parentId,
                day: focusedTripDay,
                userId: userId,
                in: viewContext
            )
        }
        return event
    }

    private var selectedItems: [Item] {
        guard let source = wardrobeSourceEvent,
              let itemsOrderedSet = source.items as? NSOrderedSet else { return [] }
            return itemsOrderedSet.array as? [Item] ?? []
    }

    private var selectedOutfits: [Outfit] {
        guard let source = wardrobeSourceEvent,
              let outfitsSet = source.outfits as? Set<Outfit> else { return [] }
        return outfitsSet.sorted { ($0.createdAt ?? .distantPast) > ($1.createdAt ?? .distantPast) }
    }

    private var hasSelection: Bool {
        if usesPerDayWardrobe {
            // Keep WARDROBE visible for multi-day trips even before day outfits exist.
            return true
        }
        if hasWardrobeContent { return true }
        return !wardrobeOptions.isEmpty
    }

    private var wardrobeOptions: [EventWardrobeOption] {
        guard let source = wardrobeSourceEvent else { return [] }
        return EventWardrobeOptions.activeOptions(for: source)
    }

    private var showsWardrobeIntentPicker: Bool {
        !(usesPerDayWardrobe && isWardrobeGridLayout)
    }

    private var decidingOptionSlots: [EventWardrobeOption?] {
        var slots: [EventWardrobeOption?] = []
        for index in 0..<EventWardrobeOptions.pageSize {
            if index < wardrobeOptions.count {
                slots.append(wardrobeOptions[index])
            } else {
                slots.append(nil)
            }
        }
        return slots
    }

    private var isEventHost: Bool {
        guard let eventUserId = event.userId else { return true }
        return authSession.userId?.uuidString == eventUserId
    }

    private var showsRedressReviewToolbarButton: Bool {
        appCapabilities.enablesFriendsAndSharing
            && isEventHost
            && pendingRedressCount > 0
    }

    @MainActor
    private func refreshPendingRedressCount() async {
        guard appCapabilities.enablesFriendsAndSharing,
              isEventHost,
              let eventId = event.id else {
            pendingRedressCount = 0
            return
        }
        do {
            let rows = try await supabaseService.fetchRecipientOutfitSuggestionsForEvent(
                eventId: eventId,
                forceRefresh: true
            )
            pendingRedressCount = rows.count
        } catch {
            print("⚠️ Failed to load event Redress count: \(error.localizedDescription)")
        }
    }

    private var copyableLocationText: String? {
        let locationName = event.location?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let fullAddress = event.fullAddress?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        if !locationName.isEmpty, !fullAddress.isEmpty {
            return "\(locationName)\n\(fullAddress)"
        }
        if !fullAddress.isEmpty { return fullAddress }
        if !locationName.isEmpty { return locationName }
        return nil
    }

    private var hasEventLocation: Bool {
        copyableLocationText != nil
    }

    private var locationNameText: String {
        event.location?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    private var addressText: String {
        event.fullAddress?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    private var locationRowPrimary: String {
        if !locationNameText.isEmpty { return locationNameText }
        return addressText
    }

    private var locationRowCaption: String? {
        guard !locationNameText.isEmpty, !addressText.isEmpty else { return nil }
        return addressText
    }

    private var displayedNotes: String? {
        let _ = notesRefreshToken
        let trimmed = event.notes?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }

    private var displayedTheme: String? {
        let _ = notesRefreshToken
        let trimmed = event.theme?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }

    private var displayedOccasion: String? {
        let _ = notesRefreshToken
        let trimmed = event.occasion?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }

    private var attributeRowInsets: EdgeInsets {
        EdgeInsets(top: 5, leading: 20, bottom: 5, trailing: 20)
    }

    private var whereSectionBottomPad: some View {
        Color.clear
            .frame(height: 4)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
            .environment(\.defaultMinListRowHeight, 1)
    }

    private var eventNameText: String {
        let trimmed = event.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed
    }

    // MARK: - Date & Time section

    /// Compact time like "9AM" / "9:30AM" — omits :00 minutes.
    private func compactTime(_ date: Date, includePeriod: Bool = true) -> String {
        let calendar = Calendar.current
        let hour24 = calendar.component(.hour, from: date)
        let minute = calendar.component(.minute, from: date)
        var hour12 = hour24 % 12
        if hour12 == 0 { hour12 = 12 }
        var text = "\(hour12)"
        if minute != 0 { text += String(format: ":%02d", minute) }
        if includePeriod { text += hour24 < 12 ? "AM" : "PM" }
        return text
    }

    private func dateTimeLine(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "EEE, MMM d"
        return "\(formatter.string(from: date)) · \(compactTime(date))"
    }

    private var dateTimeCombinedLine: String? {
        guard let startDate = event.startDate else { return nil }
        let endDate = event.endDate ?? startDate
        let formatter = DateFormatter()
        formatter.dateFormat = "EEE, MMM d"
        let calendar = Calendar.current
        if isAllDay {
            let startText = formatter.string(from: startDate)
            if calendar.isDate(startDate, inSameDayAs: endDate) {
                return startText
            }
            return "\(startText) – \(formatter.string(from: endDate))"
        }
        if calendar.isDate(startDate, inSameDayAs: endDate) {
            let samePeriod =
                (calendar.component(.hour, from: startDate) < 12)
                == (calendar.component(.hour, from: endDate) < 12)
            let startTime = compactTime(startDate, includePeriod: !samePeriod)
            let endTime = compactTime(endDate, includePeriod: true)
            return "\(formatter.string(from: startDate)) · \(startTime) - \(endTime)"
        }
        return "\(dateTimeLine(for: startDate))\n\(dateTimeLine(for: endDate))"
    }

    private var showsGroupWardrobeSwitcher: Bool {
        // TEMP: ungated for UX testing — restore cloud + accepted-guest gates before ship.
        true
    }

    private var showsWardrobeSection: Bool {
        hasSelection || showsGroupWardrobeSwitcher
    }

    private var groupOverviewPeople: [EventGroupOverviewPerson] {
        EventGroupWardrobeParticipants.overviewPeople(
            from: eventParticipants,
            hostFallback: whoHostProfile
        )
    }

    private var ownDecidingOptionsForOverview: [EventWardrobeOption] {
        filledDecidingOptions
    }

    var body: some View {
        List {
            if showsWardrobeSection {
                Section {
                    EventWardrobeSectionTitleRow(
                        showsGroupSwitcher: showsGroupWardrobeSwitcher,
                        viewMode: $wardrobeViewMode
                    )
                    .listRowInsets(EdgeInsets(top: 8, leading: 20, bottom: 4, trailing: 16))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color(.systemBackground))

                    if wardrobeViewMode == .groupOverview, showsGroupWardrobeSwitcher {
                        EventGroupWardrobeOverviewGrid(
                            people: groupOverviewPeople,
                            currentUserId: authSession.userId,
                            ownWearingThumbnails: wearingThumbnails,
                            ownDecidingOptions: ownDecidingOptionsForOverview,
                            isGridLayout: $isGroupOverviewGridLayout,
                            selectedPersonIndex: $groupOverviewPersonIndex,
                            prefersWornImage: heroSegment == .worn,
                            localOptionReactions: $localOptionReactions,
                            reactionPickerOptionID: $reactionPickerOptionID
                        )
                        .listRowInsets(EdgeInsets())
                        .listRowSeparator(.hidden)
                        groupOverviewEngagementRow
                            .listRowInsets(EdgeInsets())
                            .listRowSeparator(.hidden)
                    } else {
                        if usesPerDayWardrobe {
                            wardrobeDaySwitcherRow
                                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 4, trailing: 16))
                                .listRowSeparator(.hidden)
                        }
                        if showsWardrobeIntentPicker {
                            wardrobeIntentPickerRow
                                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 4, trailing: 16))
                                .listRowSeparator(.hidden)
                        }
                        itemsHeroRow
                            .listRowInsets(EdgeInsets())
                            .listRowSeparator(.hidden)
                        heroEngagementRow
                            .listRowInsets(EdgeInsets())
                            .listRowSeparator(.hidden)
                    }
                }
                .listSectionSpacing(0)
                .onChange(of: showsGroupWardrobeSwitcher) { _, canShow in
                    if !canShow { wardrobeViewMode = .own }
                }
                .onChange(of: wardrobeViewMode) { _, mode in
                    if mode == .groupOverview {
                        isGroupOverviewGridLayout = true
                        groupOverviewPersonIndex = 0
                        heroSegment = .tshirt
                    }
                }
            }

            if appCapabilities.enablesCloudSync {
                Section {
                    if isWhoExpanded {
                        privacyRow
                        if isEventHost {
                            inviteParticipantsRow
                        }
                        whoParticipantRows
                    }
                } header: {
                    sectionHeader("WHO", isExpanded: $isWhoExpanded)
                }
                .listSectionSpacing(4)
            }

            Section {
                if isWhatExpanded {
                    detailFieldRow(label: "Name", value: eventNameText)
                    if let occasion = displayedOccasion {
                        detailFieldRow(label: "Occasion", value: occasion)
                    }
                    if let theme = displayedTheme {
                        detailFieldRow(label: "Theme", value: theme)
                    }
                    if let notes = displayedNotes {
                        detailFieldRow(label: "Notes", value: notes, allowsMultiline: true)
                    }
                }
            } header: {
                sectionHeader("WHAT", isExpanded: $isWhatExpanded)
            }
            .listSectionSpacing(4)

            if event.startDate != nil || event.endDate != nil {
                Section {
                    if isWhenExpanded {
                        if let value = dateTimeCombinedLine {
                            detailFieldRow(
                                label: "Date",
                                value: value,
                                caption: isAllDay ? "All-day" : nil,
                                allowsMultiline: !isAllDay && value.contains("\n"),
                                preventsLabelWrapping: true
                            )
                        }
                    }
                } header: {
                    sectionHeader("WHEN", isExpanded: $isWhenExpanded)
                }
                .listSectionSpacing(4)
            }

                if hasEventLocation {
                Section {
                    if isWhereExpanded {
                        detailFieldRow(
                            label: "Location",
                            value: locationRowPrimary,
                            caption: locationRowCaption
                        )
                        EventLocationShareActionsRow(
                            shareText: copyableLocationText ?? locationRowPrimary,
                            mapsQueryAddress: mapsQueryAddress,
                            latitude: event.latitude,
                            longitude: event.longitude,
                            rowInsets: attributeRowInsets,
                            onCopiedAddress: presentCopiedAddressToast
                        )
                    }
                    whereSectionBottomPad
                } header: {
                    sectionHeader("WHERE", isExpanded: $isWhereExpanded)
                }
                .listSectionSpacing(4)
            }
        }
        .listStyle(.plain)
        .scrollIndicators(.hidden)
        .contentMargins(.top, 0, for: .scrollContent)
        .id(notesRefreshToken)
        .background(Color(.systemBackground))
        .navigationTitle("Event Details")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(tabBarHideState.shouldHideTabBar ? .hidden : .automatic, for: .tabBar)
        .onAppear { tabBarHideState.shouldHideTabBar = true }
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                if showsRedressReviewToolbarButton {
                    Button {
                        showRedressReview = true
                    } label: {
                        Image("Redress.SFSymbol")
                            .resizable()
                            .renderingMode(.template)
                            .scaledToFit()
                            .frame(width: 18, height: 18)
                    }
                    .accessibilityLabel("Review Redress")
                }
                Button("Edit") {
                    navigationPath.append(
                        CalendarRoute.editEvent(event.objectID.uriRepresentation().absoluteString)
                    )
                }
            }
        }
        .navigationDestination(isPresented: $showRedressReview) {
            RedressReviewView(
                event: event,
                tabBarHideState: tabBarHideState,
                backButtonTitle: event.isOutfitOfTheDay ? "Outfit of the Day" : "Event"
            )
        }
        .task(id: event.id) {
            await refreshPendingRedressCount()
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("Closet.PendingRedressResolved"))) { _ in
            Task { await refreshPendingRedressCount() }
        }
        .onChange(of: navigationPath.count) { _, _ in
            viewContext.refresh(event, mergeChanges: true)
            notesRefreshToken = UUID()
            Task { await loadEventParticipants() }
        }
        .task(id: event.id) {
            await loadEventParticipants()
            // Prefer Wearing when a chosen look exists; only open Deciding when options are the sole wardrobe.
            if !wardrobeOptions.isEmpty && !hasWardrobeContent {
                wardrobeIntentMode = .deciding
            } else {
                wardrobeIntentMode = .wearing
            }
        }
        .alert(finalizeOptionAlertTitle, isPresented: $showFinalizeOptionConfirm) {
            Button("Cancel", role: .cancel) {
                optionPendingFinalize = nil
            }
            Button("Wear") {
                if let option = optionPendingFinalize {
                    finalizeWardrobeOption(option)
                }
                optionPendingFinalize = nil
            }
        } message: {
            Text("Save this option to wear for this event. Other options will be cleared.")
        }
        .sheet(isPresented: $showParticipantsSheet) {
            EventParticipantsSheet(
                hostProfile: currentUserAvatarProfile,
                eventName: event.name ?? "",
                participants: $eventParticipants,
                onEnsureEventSaved: ensureEventIdForInvite
            )
        }
        .overlay(alignment: .top) {
            if showCopiedAddressToast {
                Text("Copied address to clipboard")
                    .font(.subheadline)
                    .foregroundColor(.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(.black.opacity(0.8))
                    .clipShape(Capsule())
                    .padding(.top, 10)
                    .padding(.horizontal, 16)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
    }

    private func presentCopiedAddressToast() {
        withAnimation(.easeInOut(duration: 0.18)) {
            showCopiedAddressToast = true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
            withAnimation(.easeInOut(duration: 0.22)) {
                showCopiedAddressToast = false
            }
        }
    }

    // MARK: - Rows

    private var wardrobeIntentPickerRow: some View {
        Picker("Wardrobe mode", selection: $wardrobeIntentMode) {
            ForEach(WardrobeIntentMode.allCases) { mode in
                Text(mode.title).tag(mode)
            }
        }
        .pickerStyle(.segmented)
        .onChange(of: wardrobeIntentMode) { _, mode in
            reactionPickerOptionID = nil
            optionPendingFinalize = nil
            if mode == .deciding {
                isWardrobeGridLayout = false
                isDecidingOptionsGridLayout = true
                decidingSingleOptionIndex = 0
            } else {
                isWardrobeGridLayout = false
            }
        }
        .accessibilityLabel("Wardrobe mode")
    }

    private var itemsHeroRow: some View {
        Color(.systemBackground)
            .aspectRatio(1, contentMode: .fit)
            .overlay { heroOverlayContent }
            .clipped()
            .accessibilityElement(children: .combine)
            .accessibilityLabel(itemsHeroAccessibilityLabel)
    }

    private var itemsHeroAccessibilityLabel: String {
        if usesPerDayWardrobe && isWardrobeGridLayout {
            return "Trip day outfits at a glance"
        }
        if wardrobeIntentMode == .deciding {
            return usesPerDayWardrobe ? "Wardrobe options for selected day" : "Wardrobe options"
        }
        return usesPerDayWardrobe ? "Trip day wardrobe" : "Event items and outfits"
    }

    @ViewBuilder
    private var heroOverlayContent: some View {
        if usesPerDayWardrobe && isWardrobeGridLayout {
            tripDayGridOverlay
        } else if !usesPerDayWardrobe && isWardrobeGridLayout {
            selectionGridOverlay
        } else if wardrobeIntentMode == .deciding {
            ZStack {
                optionsGridOverlay
                    .opacity(isDecidingOptionsGridLayout ? 1 : 0)
                    .allowsHitTesting(isDecidingOptionsGridLayout)
                optionsSingleOverlay
                    .opacity(isDecidingOptionsGridLayout ? 0 : 1)
                    .allowsHitTesting(!isDecidingOptionsGridLayout)
            }
        } else {
            // Wearing matches deciding: same mosaic, worn via prefersWornImage.
            itemsHeroPage
        }
    }

    private var optionsGridOverlay: some View {
        let cells = decidingOptionSlots
        return VStack(spacing: 1) {
            HStack(spacing: 1) {
                optionGridCell(cells[0], slotOffset: 0)
                optionGridCell(cells[1], slotOffset: 1)
            }
            HStack(spacing: 1) {
                optionGridCell(cells[2], slotOffset: 2)
                optionGridCell(cells[3], slotOffset: 3)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground))
    }

    private var optionsSingleOverlay: some View {
        let options = filledDecidingOptions
        return Group {
            if options.isEmpty {
                optionsGridOverlay
            } else {
                TabView(selection: $decidingSingleOptionIndex) {
                    ForEach(Array(options.enumerated()), id: \.element.objectID) { index, option in
                        optionSinglePage(option)
                            .tag(index)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(.systemBackground))
                .onAppear { clampDecidingSingleOptionIndex() }
                .onChange(of: options.count) { _, _ in
                    clampDecidingSingleOptionIndex()
                }
                .onChange(of: decidingSingleOptionIndex) { _, _ in
                    reactionPickerOptionID = nil
                    if heroSegment == .worn, !currentDecidingOptionHasWornImage {
                        heroSegment = .tshirt
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func optionSinglePage(_ option: EventWardrobeOption) -> some View {
        let letter = EventWardrobeOptions.optionLetter(for: option, among: wardrobeOptions)
        let isFinalizeCandidate = optionPendingFinalize?.objectID == option.objectID
        ZStack {
            ZStack {
                Color(.systemBackground)
                EventSelectedItemsDisplayArea(
                    thumbnails: EventWardrobeOptions.thumbnails(for: option),
                    fillsEdgeToEdge: true,
                    prefersWornImage: heroSegment == .worn
                )
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay {
                if isFinalizeCandidate {
                    Rectangle()
                        .strokeBorder(Color.cayenne, lineWidth: 3)
                }
            }
            .allowsHitTesting(false)

            VStack {
                HStack {
                    EventWardrobeOptionLetterBadge(
                        letter: letter,
                        isSelected: isFinalizeCandidate,
                        action: isEventHost
                            ? {
                                reactionPickerOptionID = nil
                                promptWearOption(option)
                            }
                            : nil
                    )
                    Spacer(minLength: 0)
                }
                Spacer(minLength: 0)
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
        .accessibilityLabel("Option \(letter)")
    }

    @ViewBuilder
    private func optionGridCell(_ option: EventWardrobeOption?, slotOffset: Int) -> some View {
        let hasContent = option.map { EventWardrobeOptions.hasWardrobeContent($0) } ?? false
        let letter = EventWardrobeOptions.optionLetter(sortOrder: Int16(slotOffset))
        let isFinalizeCandidate =
            option != nil
            && optionPendingFinalize?.objectID == option?.objectID
        ZStack {
            Button {
                guard let option, hasContent,
                      let index = filledDecidingOptions.firstIndex(where: { $0.objectID == option.objectID }) else {
                    return
                }
                reactionPickerOptionID = nil
                decidingSingleOptionIndex = index
                isDecidingOptionsGridLayout = false
            } label: {
                ZStack {
                    Color(.secondarySystemBackground)
                    if let option, hasContent {
                        Color(.systemBackground)
                        EventSelectedItemsDisplayArea(
                            thumbnails: EventWardrobeOptions.thumbnails(for: option),
                            fillsEdgeToEdge: true,
                            prefersWornImage: heroSegment == .worn
                        )
                    } else {
                        Image(systemName: "xmark")
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    if isFinalizeCandidate {
                        Rectangle()
                            .strokeBorder(Color.cayenne, lineWidth: 3)
                    }
                }
            }
            .buttonStyle(.plain)
            .allowsHitTesting(hasContent)
            .accessibilityHint(hasContent ? "Shows this option full size" : "")

            VStack {
                HStack {
                    EventWardrobeOptionLetterBadge(
                        letter: letter,
                        isSelected: isFinalizeCandidate,
                        action: (isEventHost && hasContent)
                            ? {
                                reactionPickerOptionID = nil
                                if let option { promptWearOption(option) }
                            }
                            : nil
                    )
                    Spacer(minLength: 0)
                }
                Spacer(minLength: 0)
                if hasContent, let option {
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
    }

    private var itemsHeroPage: some View {
        ZStack {
            Group {
                if hasWardrobeContent {
                    EventSelectedItemsDisplayArea(
                        thumbnails: wearingThumbnails,
                        fillsEdgeToEdge: true,
                        prefersWornImage: heroSegment == .worn
                    )
                } else {
                    Rectangle()
                        .fill(Color(.secondarySystemBackground))
                        .overlay {
                            VStack(spacing: 10) {
                                Image(systemName: "plus")
                                    .foregroundStyle(.secondary)
                                    .font(.system(size: 28, weight: .medium))
                                Text("Tap to add an outfit or items from your closet")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(.secondary)
                                    .multilineTextAlignment(.center)
                                    .padding(.horizontal, 24)
                            }
                        }
                        .contentShape(Rectangle())
                        .onTapGesture {
                            guard isEventHost else { return }
                            navigationPath.append(
                                CalendarRoute.editEvent(event.objectID.uriRepresentation().absoluteString)
                            )
                        }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var hasWardrobeContent: Bool {
        !selectedItems.isEmpty || !selectedOutfits.isEmpty
    }

    private var wearingThumbnails: [EventSelectedThumbnail] {
        selectedOutfits.map { .outfit($0) } + selectedItems.map { .item($0) }
    }

    private var wearingHasWornImage: Bool {
        wearingThumbnails.contains { $0.hasWornImage }
    }

    private var tripDayGridOverlay: some View {
        let days = tripWardrobeDays
        let pageStart = (wardrobeDayIndex / 4) * 4
        let pageDays = Array(days.dropFirst(pageStart).prefix(4))
        let cells: [Date?] = pageDays + Array(repeating: nil, count: max(0, 4 - pageDays.count))
        return ZStack {
            Color(.systemBackground)
            VStack(spacing: 1) {
            HStack(spacing: 1) {
                tripDayGridCell(day: cells[0], index: pageStart)
                tripDayGridCell(day: cells[1], index: pageStart + 1)
            }
            HStack(spacing: 1) {
                tripDayGridCell(day: cells[2], index: pageStart + 2)
                tripDayGridCell(day: cells[3], index: pageStart + 3)
            }
            }
        }
    }

    @ViewBuilder
    private func tripDayGridCell(day: Date?, index: Int) -> some View {
        let isActive = day != nil && index < tripWardrobeDays.count
        Button {
            guard isActive else { return }
            wardrobeDayIndex = index
            isWardrobeGridLayout = false
        } label: {
            ZStack {
                if let day {
                    let ootd = dayOOTDIfPresent(for: day)
                    let thumbs = EventTripDayWardrobe.thumbnails(for: ootd)
                    if !thumbs.isEmpty {
                        Color(.systemBackground)
                        EventSelectedItemsDisplayArea(thumbnails: Array(thumbs.prefix(4)), fillsEdgeToEdge: true)
                    } else {
                        Color(.secondarySystemBackground)
                    }
                    VStack {
                        Spacer()
                        Text(shortDayLabel(day))
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(.ultraThinMaterial, in: Capsule())
                            .padding(6)
                    }
                } else {
                    Color(.systemBackground)
                }
            }
            .aspectRatio(1, contentMode: .fit)
        }
        .buttonStyle(.plain)
        .allowsHitTesting(isActive)
    }

    private var selectionGridOverlay: some View {
        let thumbs = selectedOutfits.map { EventSelectedThumbnail.outfit($0) }
            + selectedItems.map { EventSelectedThumbnail.item($0) }
        let padded: [EventSelectedThumbnail?] = {
            let prefix = Array(thumbs.prefix(4))
            return prefix + Array(repeating: nil, count: max(0, 4 - prefix.count))
        }()
        return ZStack {
            Color(.systemBackground)
            VStack(spacing: 1) {
            HStack(spacing: 1) {
                selectionGridCell(padded[0])
                selectionGridCell(padded[1])
            }
            HStack(spacing: 1) {
                selectionGridCell(padded[2])
                selectionGridCell(padded[3])
            }
            }
        }
    }

    @ViewBuilder
    private func selectionGridCell(_ thumb: EventSelectedThumbnail?) -> some View {
        ZStack {
            Color(.systemBackground)
            if let thumb {
                EventSelectedItemsDisplayArea(
                    thumbnails: [thumb],
                    fillsEdgeToEdge: true,
                    prefersWornImage: heroSegment == .worn
                )
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }

    private var wardrobePageSize: Int { 4 }

    private var wardrobePageCount: Int {
        let dayCount = tripWardrobeDays.count
        guard dayCount > 0 else { return 1 }
        return Int(ceil(Double(dayCount) / Double(wardrobePageSize)))
    }

    private var wardrobePageIndex: Int {
        guard !tripWardrobeDays.isEmpty else { return 0 }
        return min(wardrobeDayIndex / wardrobePageSize, wardrobePageCount - 1)
    }

    private var wardrobeSwitcherShowsPageArrows: Bool {
        isWardrobeGridLayout && tripWardrobeDays.count > wardrobePageSize
    }

    private var wardrobeDaySwitcherRow: some View {
        HStack {
            wardrobeSwitcherChevron(
                systemName: "chevron.left",
                visible: isWardrobeGridLayout
                    ? (wardrobeSwitcherShowsPageArrows && wardrobePageIndex > 0)
                    : wardrobeDayIndex > 0
            ) {
                if isWardrobeGridLayout {
                    wardrobeDayIndex = max(0, (wardrobePageIndex - 1) * wardrobePageSize)
                } else {
                    wardrobeDayIndex = max(0, wardrobeDayIndex - 1)
                }
            }

            Spacer(minLength: 8)

            VStack(spacing: 2) {
                Text(wardrobeSwitcherTitle)
                    .font(.subheadline.weight(.semibold))
                    .multilineTextAlignment(.center)
                Text(wardrobeSwitcherCaption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            Spacer(minLength: 8)

            wardrobeSwitcherChevron(
                systemName: "chevron.right",
                visible: isWardrobeGridLayout
                    ? (wardrobeSwitcherShowsPageArrows && wardrobePageIndex < wardrobePageCount - 1)
                    : wardrobeDayIndex < tripWardrobeDays.count - 1
            ) {
                if isWardrobeGridLayout {
                    wardrobeDayIndex = min(
                        max(tripWardrobeDays.count - 1, 0),
                        (wardrobePageIndex + 1) * wardrobePageSize
                    )
                } else {
                    wardrobeDayIndex = min(tripWardrobeDays.count - 1, wardrobeDayIndex + 1)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(wardrobeSwitcherTitle). \(wardrobeSwitcherCaption)")
    }

    private func wardrobeSwitcherChevron(
        systemName: String,
        visible: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.body.weight(.semibold))
                .frame(width: 36, height: 36)
        }
        .buttonStyle(.plain)
        .opacity(visible ? 1 : 0)
        .allowsHitTesting(visible)
        .accessibilityHidden(!visible)
    }

    private var wardrobeSwitcherTitle: String {
        let trimmedName = eventNameText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedName.isEmpty { return trimmedName }
        return "This Event"
    }

    private var wardrobeSwitcherCaption: String {
        let totalDays = max(tripWardrobeDays.count, 1)
        if isWardrobeGridLayout {
            let startDay = wardrobePageIndex * wardrobePageSize + 1
            let endDay = min(startDay + wardrobePageSize - 1, totalDays)
            return "Days \(startDay)–\(endDay) of \(totalDays) · Page \(wardrobePageIndex + 1) of \(wardrobePageCount)"
        }
        return "Day \(min(wardrobeDayIndex + 1, totalDays)) of \(totalDays) · \(focusedTripDayLabel)"
    }

    private var focusedTripDayLabel: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "EEE, MMM d"
        return formatter.string(from: focusedTripDay)
    }

    private func shortDayLabel(_ day: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "EEE d"
        return formatter.string(from: day)
    }

    private func dayOOTDIfPresent(for day: Date) -> Event? {
        guard let parentId = event.id, let userId = event.userId else { return nil }
        return EventTripDayWardrobe.findDayOOTD(
            parentEventId: parentId,
            day: day,
            userId: userId,
            in: viewContext
        )
    }

    private var filledDecidingOptions: [EventWardrobeOption] {
        wardrobeOptions.filter { EventWardrobeOptions.hasWardrobeContent($0) }
    }

    private var currentDecidingOption: EventWardrobeOption? {
        guard filledDecidingOptions.indices.contains(decidingSingleOptionIndex) else { return nil }
        return filledDecidingOptions[decidingSingleOptionIndex]
    }

    private var currentDecidingOptionHasWornImage: Bool {
        guard let option = currentDecidingOption else { return false }
        return EventWardrobeOptions.thumbnails(for: option).contains { $0.hasWornImage }
    }

    private var anyDecidingOptionHasWornImage: Bool {
        filledDecidingOptions.contains { option in
            EventWardrobeOptions.thumbnails(for: option).contains { $0.hasWornImage }
        }
    }

    private func clampDecidingSingleOptionIndex() {
        let count = filledDecidingOptions.count
        if count == 0 {
            decidingSingleOptionIndex = 0
            if !isDecidingOptionsGridLayout {
                isDecidingOptionsGridLayout = true
            }
            return
        }
        if decidingSingleOptionIndex >= count {
            decidingSingleOptionIndex = count - 1
        }
    }

    private var groupOverviewEngagementRow: some View {
        let people = groupOverviewPeople
        let showSingleChrome = !isGroupOverviewGridLayout
        return SocialEngagementActionsRow(
            segmentSelection: $heroSegment,
            showsLikeButton: false,
            showsCalendarButton: false,
            showsShareButton: false,
            showsWornSegment: true,
            showsSegmentPicker: true,
            segmentPickerVisible: !isGroupOverviewGridLayout || anyGroupOverviewPersonHasWornImage,
            disabledSegments: groupOverviewDisabledSegments,
            isGridLayout: $isGroupOverviewGridLayout,
            isGridLayoutEnabled: !people.isEmpty,
            pageIndicatorCount: max(people.count, 0),
            pageIndicatorSelection: $groupOverviewPersonIndex,
            pageIndicatorsVisible: showSingleChrome && people.count > 1
        )
        .onChange(of: isGroupOverviewGridLayout) { _, isGrid in
            reactionPickerOptionID = nil
            heroSegment = .tshirt
            if !isGrid {
                clampGroupOverviewPersonIndex()
            }
        }
        .onChange(of: anyGroupOverviewPersonHasWornImage) { _, hasWorn in
            if !hasWorn, heroSegment == .worn {
                heroSegment = .tshirt
            }
        }
        .onChange(of: groupOverviewPersonIndex) { _, _ in
            reactionPickerOptionID = nil
            if heroSegment == .worn, !currentGroupOverviewPersonHasWornImage {
                heroSegment = .tshirt
            }
        }
    }

    private func clampGroupOverviewPersonIndex() {
        let count = groupOverviewPeople.count
        if count == 0 {
            groupOverviewPersonIndex = 0
            if !isGroupOverviewGridLayout {
                isGroupOverviewGridLayout = true
            }
            return
        }
        if groupOverviewPersonIndex >= count {
            groupOverviewPersonIndex = count - 1
        }
        if groupOverviewPersonIndex < 0 {
            groupOverviewPersonIndex = 0
        }
    }

    /// Own look only until co-guest wardrobe RPC ships. Pending invitees have no look.
    private func groupOverviewPersonHasWornImage(_ person: EventGroupOverviewPerson) -> Bool {
        guard !person.isPending, person.userId == authSession.userId else { return false }
        if !wearingThumbnails.isEmpty {
            return wearingHasWornImage
        }
        if !ownDecidingOptionsForOverview.isEmpty {
            return anyDecidingOptionHasWornImage
        }
        return false
    }

    private var anyGroupOverviewPersonHasWornImage: Bool {
        groupOverviewPeople.contains { groupOverviewPersonHasWornImage($0) }
    }

    private var currentGroupOverviewPersonHasWornImage: Bool {
        let people = groupOverviewPeople
        guard people.indices.contains(groupOverviewPersonIndex) else { return false }
        return groupOverviewPersonHasWornImage(people[groupOverviewPersonIndex])
    }

    private var groupOverviewDisabledSegments: Set<SocialEngagementToolbarSegment> {
        if isGroupOverviewGridLayout {
            return anyGroupOverviewPersonHasWornImage ? [] : [.worn]
        }
        return currentGroupOverviewPersonHasWornImage ? [] : [.worn]
    }

    private var heroEngagementRow: some View {
        let isDeciding = wardrobeIntentMode == .deciding
        let showDecidingSingleChrome = isDeciding && !isDecidingOptionsGridLayout
        let wearingSelectionGrid = !isDeciding && isWardrobeGridLayout && !usesPerDayWardrobe
        return SocialEngagementActionsRow(
            segmentSelection: $heroSegment,
            showsLikeButton: false,
            showsCalendarButton: false,
            showsShareButton: false,
            showsWornSegment: true,
            showsSegmentPicker: true,
            segmentPickerVisible: isDeciding
                ? (!isDecidingOptionsGridLayout || anyDecidingOptionHasWornImage)
                : (!wearingSelectionGrid || wearingHasWornImage),
            disabledSegments: heroDisabledSegments,
            isGridLayout: isDeciding ? $isDecidingOptionsGridLayout : $isWardrobeGridLayout,
            isGridLayoutEnabled: isDeciding
                ? !filledDecidingOptions.isEmpty
                : false,
            pageIndicatorCount: isDeciding ? max(filledDecidingOptions.count, 0) : 0,
            pageIndicatorSelection: isDeciding ? $decidingSingleOptionIndex : nil,
            pageIndicatorsVisible: showDecidingSingleChrome && filledDecidingOptions.count > 1
        )
        .onChange(of: isWardrobeGridLayout) { _, isGrid in
            if isGrid {
                wardrobeDayIndex = (wardrobeDayIndex / wardrobePageSize) * wardrobePageSize
                if heroSegment == .worn {
                    heroSegment = .tshirt
                }
            }
        }
        .onChange(of: isDecidingOptionsGridLayout) { _, isGrid in
            reactionPickerOptionID = nil
            heroSegment = .tshirt
            if !isGrid {
                clampDecidingSingleOptionIndex()
            }
        }
        .onChange(of: anyDecidingOptionHasWornImage) { _, hasWorn in
            if !hasWorn, heroSegment == .worn, wardrobeIntentMode == .deciding {
                heroSegment = .tshirt
            }
        }
        .onChange(of: wearingHasWornImage) { _, hasWorn in
            if !hasWorn, heroSegment == .worn, wardrobeIntentMode == .wearing {
                heroSegment = .tshirt
            }
        }
    }

    /// Worn enabled when the current wardrobe has worn photos (same rule as deciding).
    /// Trip-day at-a-glance grid keeps worn disabled.
    private var heroDisabledSegments: Set<SocialEngagementToolbarSegment> {
        if wardrobeIntentMode == .deciding {
            if isDecidingOptionsGridLayout {
                return anyDecidingOptionHasWornImage ? [] : [.worn]
            }
            return currentDecidingOptionHasWornImage ? [] : [.worn]
        }
        if usesPerDayWardrobe && isWardrobeGridLayout { return [.worn] }
        if !hasWardrobeContent { return [.worn] }
        return wearingHasWornImage ? [] : [.worn]
    }

    private var currentUserProfile: UserProfile? {
        guard let userId = authSession.userId?.uuidString else { return nil }
        return allUserProfiles.first { $0.userId == userId }
    }

    private var currentUserAvatarProfile: PublicUserProfile? {
        guard let uid = authSession.userId else { return nil }
        return PublicUserProfile(
            userId: uid,
            username: currentUserProfile?.username ?? supabaseService.cachedUsername ?? "",
            displayName: currentUserProfile?.displayName,
            avatarUrl: currentUserProfile?.storedProfileAvatarURL
        )
    }

    private var eventParticipantGuestRecords: [EventParticipantRecord] {
        eventParticipants.filter {
            $0.role != "host" && ($0.status == "pending" || $0.status == "accepted")
        }
    }

    /// Host profile for WHO: prefer current user when they own the event, else first host record.
    private var whoHostProfile: PublicUserProfile? {
        if let current = currentUserAvatarProfile,
           event.userId == authSession.userId?.uuidString {
            return current
        }
        if let host = eventParticipants.first(where: { $0.role == "host" }) {
            return host.publicProfile
        }
        return currentUserAvatarProfile
    }

    private var whoHostStatusLabel: String {
        if event.userId == authSession.userId?.uuidString {
            return "You"
        }
        return "Host"
    }

    @ViewBuilder
    private var whoParticipantRows: some View {
        if let host = whoHostProfile {
            EventParticipantRow(
                profile: host,
                statusLabel: whoHostStatusLabel
            )
            .listRowInsets(attributeRowInsets)
            .listRowSeparator(.hidden)
        }

        ForEach(eventParticipantGuestRecords) { participant in
            EventParticipantRow(
                profile: participant.publicProfile,
                statusLabel: participant.statusLabel ?? "Invited"
            )
            .listRowInsets(attributeRowInsets)
            .listRowSeparator(.hidden)
        }
    }

    private var inviteParticipantsRow: some View {
        Button {
            showParticipantsSheet = true
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "person.badge.plus")
                    .foregroundColor(.gray)
                    .frame(width: 22)
                Text("Invite")
                    .foregroundColor(.primary)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .foregroundColor(.gray)
                    .font(.caption)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowInsets(attributeRowInsets)
        .listRowSeparator(.hidden)
        .accessibilityLabel("Invites")
    }

    private var privacyRow: some View {
        HStack(alignment: .center, spacing: 8) {
            Text("Profile Visibility")
                .foregroundColor(.primary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
            Spacer(minLength: 8)
            HStack(alignment: .center, spacing: 6) {
                Image(systemName: event.eventVisibility.iconName)
                    .foregroundColor(.gray)
                Text(event.eventVisibility.menuLabel)
                    .foregroundColor(.gray)
                    .lineLimit(1)
            }
        }
        .listRowInsets(attributeRowInsets)
        .listRowSeparator(.hidden)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Profile Visibility, \(event.eventVisibility.menuLabel)")
    }

    @MainActor
    private func loadEventParticipants() async {
        guard appCapabilities.enablesCloudSync, authSession.isAuthenticated else {
            eventParticipants = []
            return
        }
        guard let eventId = event.id else {
            eventParticipants = []
            return
        }
        do {
            eventParticipants = try await supabaseService.fetchEventParticipants(eventId: eventId)
        } catch {
            print("⚠️ Could not load event participants: \(error.localizedDescription)")
        }
    }

    @MainActor
    private func ensureEventIdForInvite() async throws -> UUID {
        guard let eventId = event.id else {
            throw NSError(
                domain: "EventDetailView",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "This event is missing an id."]
            )
        }
        return eventId
    }

    private var finalizeOptionAlertTitle: String {
        guard let option = optionPendingFinalize else { return "Wear this?" }
        let letter = EventWardrobeOptions.optionLetter(for: option, among: wardrobeOptions)
        return "Wear Option \(letter)?"
    }

    private func promptWearOption(_ option: EventWardrobeOption) {
        guard EventWardrobeOptions.hasWardrobeContent(option) else { return }
        optionPendingFinalize = option
        showFinalizeOptionConfirm = true
    }

    private func finalizeWardrobeOption(_ option: EventWardrobeOption) {
        guard let target = option.event ?? wardrobeSourceEvent else { return }
        EventWardrobeOptions.finalize(option: option, onto: target, in: viewContext)
        do {
            try viewContext.save()
            SyncService.shared.syncEventIfNeeded(target)
        } catch {
            print("Failed to finalize wardrobe option: \(error)")
        }
        wardrobeIntentMode = .wearing
        optionPendingFinalize = nil
        localOptionReactions.removeAll()
        reactionPickerOptionID = nil
        notesRefreshToken = UUID()
    }

    private func detailFieldRow(
        label: String,
        value: String,
        caption: String? = nil,
        allowsMultiline: Bool = false,
        preventsLabelWrapping: Bool = false
    ) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(label)
                .foregroundColor(.primary)
                .lineLimit(1)
                .fixedSize(horizontal: preventsLabelWrapping, vertical: false)
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                Text(value)
                    .foregroundColor(.gray)
                    .multilineTextAlignment(.trailing)
                    .lineLimit(allowsMultiline ? nil : 1)
                    .truncationMode(.tail)
                    .fixedSize(horizontal: false, vertical: allowsMultiline)
                if let caption, !caption.isEmpty {
                    Text(caption)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.trailing)
                        .lineLimit(2)
                        .truncationMode(.tail)
                }
            }
        }
        .listRowInsets(attributeRowInsets)
        .listRowSeparator(.hidden)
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

    // MARK: - Map query

    private var mapsQueryAddress: String? {
        if let fullAddress = event.fullAddress?.trimmingCharacters(in: .whitespacesAndNewlines),
           !fullAddress.isEmpty {
            return fullAddress
        }
        if let location = event.location?.trimmingCharacters(in: .whitespacesAndNewlines),
           !location.isEmpty {
            return location
        }
        return nil
    }
    
}
