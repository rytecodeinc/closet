//
//  EventDetailLayoutPrototypeView.swift
//  closet
//
//  Layout lab only. Fake event data. Not used by Calendar, EventAddView, or EventDetailView.
//  Open from Developer Settings → Event Detail layout prototype.
//  Fields edit by tapping into sheets (no separate Edit list).
//
//  Color: same-hue palette from invite theme base —
//  lightShade, lightAccent, midAccent (halfway lightAccent↔base), base, darkAccent,
//  darkShade. Contrast: light text on dark surfaces, dark text on light surfaces.
//

import SwiftUI
import CoreData
import MapKit
import UIKit

struct EventDetailLayoutPrototypeView: View {
    @State private var eventVisibility: WardrobeVisibility = .private
    @State private var rsvpSelection: PrototypeRSVP = .accepted
    @State private var activeFieldSheet: PrototypeFieldSheet?
    @State private var showDateEditor = false
    @State private var showLocationEditor = false
    @State private var showGuestsEditor = false
    @State private var whenSheetDetent: PresentationDetent = .medium
    @State private var whereSheetDetent: PresentationDetent = .medium
    @State private var showCollapsedEventHeader = false

    // Wardrobe chrome (mirrors Event Add)
    @State private var wardrobeViewMode: EventWardrobeViewMode = .own
    @State private var wardrobeIntentMode: WardrobeIntentMode = .wearing
    @State private var heroSegment: SocialEngagementToolbarSegment = .tshirt
    @State private var isWardrobeGridLayout = false
    @State private var isDecidingOptionsGridLayout = true
    @State private var decidingSingleOptionIndex = 0
    @State private var isGroupOverviewGridLayout = true
    @State private var groupOverviewPersonIndex = 0
    @State private var groupOverviewPane: PrototypeGroupOverviewPane = .wardrobe
    @State private var localOptionReactions: [NSManagedObjectID: EventWardrobeOptionReactionKind] = [:]
    @State private var reactionPickerOptionID: NSManagedObjectID? = nil

    /// Prototype event cover — library pick; blends into `themeColor` (not full-bleed).
    @State private var heroCoverImage: UIImage? = nil
    @State private var showHeroImagePicker = false
    @State private var heroPickerUIImage: UIImage? = nil
    @State private var heroPickerSource: UIImagePickerController.SourceType = .photoLibrary
    @State private var selectedInviteTheme: PrototypeInviteTheme = .white
    @State private var isInviteThemePickerExpanded = false
    /// Top safe area height — included in scroll content so `lightAccent` sits under the
    /// transparent toolbar and scrolls away with the hero (no fixed leak).
    @State private var topSafeAreaInset: CGFloat = 103

    /// Theme root from invite theme circles.
    private var themeColor: Color { selectedInviteTheme.color }

    /// Analogous palette derived from `themeColor`. White uses linen hero + cayenne accents.
    private var themePalette: EventDetailThemePalette {
        selectedInviteTheme.palette
    }

    // MARK: Sample data (aligned with template + Event Add fields)

    @State private var sampleOccasion = "Charity Fundraiser"
    @State private var sampleName = "Lumiere Evening"
    @State private var sampleTheme = "Black Tie & Champagne Masquerade"
    @State private var sampleNotes =
        "An evening of art, elegance, and giving — join us beneath crystal chandeliers with live orchestra and silent auction in support of Arts for Youth."
    @State private var eventStart = Self.prototypeDefaultStart
    @State private var eventEnd = Self.prototypeDefaultEnd
    @State private var sampleIsAllDay = false
    @State private var sampleLocation = "Palais des Arts"
    @State private var sampleAddress = "42 Rue de Rivoli, Paris"

    private let sampleHost = PublicUserProfile(
        userId: UUID(uuidString: "00000000-0000-4000-8000-000000000010")!,
        username: "rina",
        displayName: "Rina Rasia",
        avatarUrl: nil
    )

    @State private var sampleGuestParticipants: [PublicUserProfile] = [
        PublicUserProfile(
            userId: UUID(uuidString: "00000000-0000-4000-8000-000000000001")!,
            username: "alex",
            displayName: "Alex Chen",
            avatarUrl: nil
        ),
        PublicUserProfile(
            userId: UUID(uuidString: "00000000-0000-4000-8000-000000000002")!,
            username: "jordan",
            displayName: "Jordan Lee",
            avatarUrl: nil
        ),
        PublicUserProfile(
            userId: UUID(uuidString: "00000000-0000-4000-8000-000000000003")!,
            username: "sam",
            displayName: "Sam Rivera",
            avatarUrl: nil
        ),
        PublicUserProfile(
            userId: UUID(uuidString: "00000000-0000-4000-8000-000000000004")!,
            username: "casey",
            displayName: "Casey Kim",
            avatarUrl: nil
        )
    ]

    private var overflowGuestCount: Int {
        max(0, sampleGuestParticipants.count - 2)
    }

    private var showsGroupWardrobeSwitcher: Bool { true }

    private var groupOverviewPeople: [EventGroupOverviewPerson] {
        let guests = sampleGuestParticipants.prefix(EventGroupWardrobeParticipants.maxPeople - 1)
        return [EventGroupOverviewPerson(profile: sampleHost, isPending: false)]
            + guests.map { EventGroupOverviewPerson(profile: $0, isPending: false) }
    }

    var body: some View {
        detailLayout
        .tint(.primary)
        .navigationTitle("Event Details")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showDateEditor) {
            PrototypeDateTimeEditorSheet(
                startDate: $eventStart,
                endDate: $eventEnd,
                isAllDay: $sampleIsAllDay
            )
            .presentationDetents([.medium, .large], selection: $whenSheetDetent)
            .presentationDragIndicator(.visible)
            .presentationContentInteraction(.resizes)
        }
        .sheet(isPresented: $showLocationEditor) {
            PrototypeLocationEditorSheet(
                location: $sampleLocation,
                address: $sampleAddress
            )
            .presentationDetents([.medium, .large], selection: $whereSheetDetent)
            .presentationDragIndicator(.visible)
            .presentationContentInteraction(.scrolls)
            .presentationBackgroundInteraction(.disabled)
            .ignoresSafeArea(.keyboard)
        }
        .sheet(item: $activeFieldSheet) { sheet in
            switch sheet {
            case .occasion:
                PrototypeTextFieldSheet(title: "Occasion", placeholder: "Event occasion", text: $sampleOccasion)
                    .presentationDetents([.height(150)])
            case .name:
                PrototypeTextFieldSheet(title: "Name", placeholder: "Event name", text: $sampleName)
                    .presentationDetents([.height(150)])
            case .theme:
                PrototypeTextFieldSheet(title: "Theme", placeholder: "Event theme", text: $sampleTheme)
                    .presentationDetents([.height(150)])
            case .notes:
                PrototypeNotesSheet(text: $sampleNotes)
                    .presentationDetents([.medium, .large])
            }
        }
        .sheet(isPresented: $showGuestsEditor) {
            PrototypeGuestsEditorSheet(
                host: sampleHost,
                guests: $sampleGuestParticipants
            )
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showHeroImagePicker) {
            ImagePicker(
                image: $heroPickerUIImage,
                sourceType: $heroPickerSource,
                allowsEditing: true,
                skipEmbeddedCrop: true,
                completionHandler: { image in
                    if let image {
                        heroCoverImage = image
                    }
                    showHeroImagePicker = false
                    heroPickerUIImage = nil
                }
            )
        }
    }

    // MARK: - Detail (template)

    private var detailLayout: some View {
        ScrollView {
            VStack(spacing: 0) {
                // Top band: under-toolbar `lightAccent` + hero gradient (`lightAccent` → `base`).
                // Both scroll away with content (no fixed leak under the transparent toolbar).
                VStack(spacing: 0) {
                    themePalette.lightAccent
                        .frame(height: topSafeAreaInset)
                    heroImageBlock
                        .background {
                            LinearGradient(
                                stops: [
                                    .init(color: themePalette.lightAccent, location: 0),
                                    .init(color: themePalette.base, location: 1)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        }
                }

                // Bottom band (`base`): theme/privacy and everything below.
                VStack(spacing: 0) {
                    heroBelowImageMeta
                        .padding(.horizontal, 24)
                        .padding(.top, 4)
                    VStack(spacing: 20) {
                        rsvpBar
                        whenWhereCards
                        notesBlock
                        hostWardrobeSection
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
                    .padding(.bottom, 40)
                    .tint(themePalette.base)
                }
                .frame(maxWidth: .infinity)
                .background(themePalette.base)
            }
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .contentMargins(.top, 0, for: .scrollContent)
        // Let the lightAccent spacer sit under the transparent toolbar.
        .ignoresSafeArea(edges: .top)
        .toolbarBackground(.hidden, for: .navigationBar)
        .background {
            // Page default behind scroll — visible through toolbar once hero has scrolled away.
            themePalette.base.ignoresSafeArea()
            PrototypeTransparentNavigationBar()
        }
        // Measure top inset from a non–safe-area-ignoring probe so spacer height stays correct.
        .background {
            GeometryReader { geo in
                Color.clear
                    .onAppear { updateTopSafeAreaInset(geo.safeAreaInsets.top) }
                    .onChange(of: geo.safeAreaInsets.top) { _, value in
                        updateTopSafeAreaInset(value)
                    }
            }
        }
        .onAppear {
            updateTopSafeAreaInset(Self.windowTopSafeAreaInset())
        }
        .onPreferenceChange(PrototypeRSVPFrameKey.self) { frame in
            let maxY = frame.maxY
            DispatchQueue.main.async {
                updateCollapsedHeaderVisibility(rsvpMaxY: maxY)
            }
        }
        .overlay(alignment: .top) {
            if showCollapsedEventHeader {
                collapsedEventHeader
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .onChange(of: wardrobeViewMode) { _, mode in
            if mode == .groupOverview {
                isGroupOverviewGridLayout = true
                groupOverviewPersonIndex = 0
                groupOverviewPane = .wardrobe
                heroSegment = .tshirt
            }
        }
        .onChange(of: wardrobeIntentMode) { _, mode in
            reactionPickerOptionID = nil
            if mode == .deciding {
                isWardrobeGridLayout = false
                isDecidingOptionsGridLayout = true
                decidingSingleOptionIndex = 0
            } else {
                isWardrobeGridLayout = false
            }
        }
    }

    private var sampleWeekday: String {
        Self.weekdayFormatter.string(from: eventStart)
    }

    private var sampleDate: String {
        Self.dateFormatter.string(from: eventStart)
    }

    private var sampleTime: String {
        guard !sampleIsAllDay else { return "All-day" }
        return "\(Self.timeFormatter.string(from: eventStart)) — \(Self.timeFormatter.string(from: eventEnd))"
    }

    private static let prototypeDefaultStart: Date = {
        var components = DateComponents()
        components.year = 2026
        components.month = 10
        components.day = 18
        components.hour = 19
        components.minute = 0
        return Calendar.current.date(from: components) ?? Date()
    }()

    private static let prototypeDefaultEnd: Date = {
        var components = DateComponents()
        components.year = 2026
        components.month = 10
        components.day = 18
        components.hour = 23
        components.minute = 30
        return Calendar.current.date(from: components) ?? Date()
    }()

    private static let weekdayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "EEEE,"
        return formatter
    }()

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "MMM d, yyyy"
        return formatter
    }()

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "h:mm a"
        return formatter
    }()

    private var heroHeaderHeight: CGFloat { 360 }

    /// Top of hero reserved for invite theme control (padding + capsule row) — not part of cover tap.
    private var inviteThemeTapExclusionHeight: CGFloat { 56 }

    private func updateTopSafeAreaInset(_ candidate: CGFloat) {
        let resolved = candidate > 1 ? candidate : Self.windowTopSafeAreaInset()
        if abs(topSafeAreaInset - resolved) > 0.5 {
            topSafeAreaInset = resolved
        }
    }

    private static func windowTopSafeAreaInset() -> CGFloat {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes
            .flatMap(\.windows)
            .first { $0.isKeyWindow }
            ?? scenes.first?.windows.first
        // Status/notch inset + standard nav bar so spacer clears the transparent toolbar.
        let status = window?.safeAreaInsets.top ?? 59
        return status + 44
    }

    /// Cover + title overlay only (theme/privacy live in the `base` band below).
    private var heroImageBlock: some View {
        ZStack(alignment: .bottom) {
            heroBackdrop
                .frame(maxWidth: .infinity)
                .frame(height: heroHeaderHeight)
                .accessibilityHidden(true)

            // Cover tap starts below the invite-theme row and stops above title fields.
            VStack(spacing: 0) {
                Color.clear
                    .frame(height: inviteThemeTapExclusionHeight)
                Color.clear
                    .frame(maxWidth: .infinity)
                    .frame(height: max(heroHeaderHeight * 0.70 - inviteThemeTapExclusionHeight, 0))
                    .contentShape(Rectangle())
                    .onTapGesture {
                        heroPickerSource = .photoLibrary
                        showHeroImagePicker = true
                    }
                    .accessibilityAddTraits(.isButton)
                    .accessibilityLabel(
                        heroCoverImage == nil
                            ? "Add event cover photo from camera roll"
                            : "Change event cover photo"
                    )
                Spacer(minLength: 0)
                    .allowsHitTesting(false)
            }
            .frame(height: heroHeaderHeight)
            .allowsHitTesting(true)

            // Occasion + title sit in the lower hero so they can receive taps.
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                    .allowsHitTesting(false)
                ZStack(alignment: .bottom) {
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0),
                            .init(color: themePalette.base.opacity(0.2), location: 0.28),
                            .init(color: themePalette.base.opacity(0.55), location: 0.55),
                            .init(color: themePalette.base.opacity(0.88), location: 0.78),
                            .init(color: themePalette.base, location: 1)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .allowsHitTesting(false)

                    heroOverlayTitleBlock
                        .padding(.horizontal, 24)
                        .padding(.bottom, 4)
                }
                .frame(maxWidth: .infinity)
                .frame(height: heroHeaderHeight * 0.30)
            }
            .frame(height: heroHeaderHeight)
        }
        .overlay(alignment: .topTrailing) {
            inviteThemePicker
                .padding(.top, 12)
                .padding(.horizontal, 16)
        }
    }

    private var inviteThemePicker: some View {
        HStack(spacing: 10) {
            if isInviteThemePickerExpanded {
                ScrollView(.horizontal, showsIndicators: false) {
                    inviteThemeCirclesRow
                }
                .frame(maxWidth: .infinity)
                .background {
                    Capsule(style: .continuous)
                        .fill(.ultraThinMaterial.opacity(0.55))
                        .overlay {
                            Capsule(style: .continuous)
                                .fill(themePalette.lightAccent.opacity(0.25))
                        }
                }
                .clipShape(Capsule(style: .continuous))
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }

            Button {
                withAnimation(.easeInOut(duration: 0.22)) {
                    isInviteThemePickerExpanded.toggle()
                }
            } label: {
                ZStack {
                    Circle()
                        .fill(isInviteThemePickerExpanded ? Color.white.opacity(0.92) : selectedInviteTheme.color)
                        .frame(width: 28, height: 28)
                        .overlay {
                            Circle()
                                .strokeBorder(
                                    inviteThemeSwatchBorder(
                                        for: selectedInviteTheme,
                                        selected: true,
                                        collapsed: !isInviteThemePickerExpanded
                                    ),
                                    lineWidth: 2
                                )
                        }
                        .shadow(color: .black.opacity(0.2), radius: 2, y: 1)

                    if isInviteThemePickerExpanded {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(themePalette.darkShade)
                    }
                }
                .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isInviteThemePickerExpanded ? "Close invite themes" : "Choose invite theme")
            .accessibilityValue(selectedInviteTheme.accessibilityName)
        }
        .frame(
            maxWidth: isInviteThemePickerExpanded ? .infinity : nil,
            alignment: .trailing
        )
    }

    private var inviteThemeCirclesRow: some View {
        HStack(spacing: 12) {
            ForEach(PrototypeInviteTheme.allCases) { theme in
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        selectedInviteTheme = theme
                    }
                } label: {
                    Circle()
                        .fill(theme.color)
                        .frame(width: 28, height: 28)
                        .overlay {
                            Circle()
                                .strokeBorder(
                                    inviteThemeSwatchBorder(
                                        for: theme,
                                        selected: selectedInviteTheme == theme,
                                        collapsed: false
                                    ),
                                    lineWidth: selectedInviteTheme == theme ? 2.5 : 1
                                )
                        }
                        .shadow(color: .black.opacity(0.2), radius: 2, y: 1)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Invite theme \(theme.accessibilityName)")
                .accessibilityAddTraits(selectedInviteTheme == theme ? .isSelected : [])
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Invite theme")
    }

    /// White swatches need a gray ring; others keep the light ring used on the hero.
    private func inviteThemeSwatchBorder(
        for theme: PrototypeInviteTheme,
        selected: Bool,
        collapsed: Bool
    ) -> Color {
        if theme == .white || theme == .gray {
            return Color.black.opacity(selected ? 0.55 : 0.28)
        }
        if collapsed {
            return Color.white.opacity(0.9)
        }
        return selected ? Color.white : Color.white.opacity(0.35)
    }

    @ViewBuilder
    private func tappableFieldText(
        sheet: PrototypeFieldSheet,
        text: String,
        font: Font,
        color: Color,
        tracking: CGFloat = 0,
        displaysUppercased: Bool = false
    ) -> some View {
        Button {
            activeFieldSheet = sheet
        } label: {
            Text(displaysUppercased ? text.uppercased() : text)
                .font(font)
                .tracking(tracking)
                .foregroundStyle(color)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Edits \(sheet.title)")
    }

    /// Occasion + event title overlaid on the lower hero (title sits where privacy used to).
    private var heroOverlayTitleBlock: some View {
        VStack(spacing: 8) {
            tappableFieldText(
                sheet: .occasion,
                text: sampleOccasion,
                font: .caption.weight(.semibold),
                color: isLightCanvasTheme
                    ? themePalette.darkAccent
                    : themePalette.lightAccent,
                tracking: 1.2,
                displaysUppercased: true
            )

            tappableFieldText(
                sheet: .name,
                text: sampleName,
                font: .system(.largeTitle, design: .serif).weight(.semibold),
                color: isLightCanvasTheme
                    ? themePalette.darkShade
                    : themePalette.lightShade
            )
        }
    }

    /// Theme + privacy on the canvas beneath the hero image.
    private var heroBelowImageMeta: some View {
        VStack(spacing: 8) {
            tappableFieldText(
                sheet: .theme,
                text: sampleTheme,
                font: .body,
                color: isLightCanvasTheme
                    ? themePalette.darkAccent
                    : themePalette.lightAccent
            )

            Menu {
                ForEach(WardrobeVisibility.allCases) { value in
                    Button {
                        eventVisibility = value
                    } label: {
                        Label(value.menuLabel, systemImage: value.iconName)
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: eventVisibility.iconName)
                        .font(.caption)
                    Text(eventVisibility.menuLabel)
                        .font(.subheadline)
                }
                .foregroundStyle(themePalette.darkShade)
                .contentShape(Rectangle())
            }
            .menuIndicator(.hidden)
            .buttonStyle(.plain)
            .accessibilityLabel("Privacy, \(eventVisibility.menuLabel)")
        }
        .frame(maxWidth: .infinity)
    }

    /// Cover at 92% width — sharp left/right edges; soft bottom feather only.
    /// Hero gradient (`lightAccent` → `base`) comes from `heroImageBlock` background.
    private var heroBackdrop: some View {
        GeometryReader { geo in
            let coverWidth = geo.size.width * 0.92
            let cornerRadius: CGFloat = 24

            ZStack(alignment: .top) {
                Color.clear

                if let heroCoverImage {
                    Image(uiImage: heroCoverImage)
                        .resizable()
                        .scaledToFill()
                        .frame(width: coverWidth, height: geo.size.height)
                        .clipped()
                        .clipShape(
                            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        )
                        // Bottom feather only — no left/right fade.
                        .mask {
                            LinearGradient(
                                stops: [
                                    .init(color: .white, location: 0),
                                    .init(color: .white, location: 0.82),
                                    .init(color: .white.opacity(0.55), location: 0.92),
                                    .init(color: .clear, location: 1)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                } else {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(themePalette.lightAccent.opacity(0.55))
                        .frame(width: coverWidth, height: geo.size.height * 0.92)
                        .overlay {
                            VStack(spacing: 12) {
                                Spacer(minLength: 88)
                                Image(systemName: "camera.fill")
                                    .font(.system(size: 56, weight: .medium))
                                    .foregroundStyle(themePalette.darkAccent)
                                Text("Tap to add from camera roll")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(themePalette.darkAccent)
                                Spacer(minLength: 0)
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    private var whenWhereCards: some View {
        HStack(alignment: .top, spacing: 0) {
            infoCard(
                icon: "calendar",
                primary: sampleWeekday,
                primarySecondaryLine: sampleDate,
                secondary: sampleIsAllDay ? "All-day" : sampleTime
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .contentShape(Rectangle())
            .onTapGesture {
                whenSheetDetent = .medium
                showDateEditor = true
            }
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel("Date and time")
            .accessibilityHint("Opens date and time editor")

            infoCard(
                icon: "mappin.and.ellipse",
                primary: sampleLocation,
                secondary: sampleAddress
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .contentShape(Rectangle())
            .onTapGesture {
                whereSheetDetent = .medium
                showLocationEditor = true
            }
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel("Location")
            .accessibilityHint("Opens location editor")
        }
        .fixedSize(horizontal: false, vertical: true)
        .overlay {
            GeometryReader { geo in
                Rectangle()
                    .fill(themePalette.lightAccent)
                    .frame(width: 1, height: geo.size.height * 0.5)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .overlay(alignment: .top) {
            Rectangle()
                .fill(themePalette.lightAccent)
                .frame(height: 1)
        }
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(themePalette.lightAccent)
                .frame(height: 1)
        }
    }

    private func infoCard(
        icon: String,
        primary: String,
        primarySecondaryLine: String? = nil,
        secondary: String
    ) -> some View {
        VStack(alignment: .center, spacing: 8) {
            Image(systemName: icon)
                .font(.body)
                .foregroundStyle(
                    selectedInviteTheme == .black
                        ? themePalette.midAccent
                        : themePalette.deepAccent
                )

            VStack(spacing: 2) {
                Text(primary)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(
                        isLightCanvasTheme
                            ? themePalette.darkShade
                            : Color.white
                    )
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)

                if let primarySecondaryLine {
                    Text(primarySecondaryLine)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(
                            isLightCanvasTheme
                                ? themePalette.darkShade
                                : Color.white
                        )
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Text(secondary)
                .font(.caption)
                .foregroundStyle(whenWhereSecondaryColor)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .padding(.vertical, 16)
        .padding(.horizontal, 8)
    }

    private var notesBlock: some View {
        tappableFieldText(
            sheet: .notes,
            text: sampleNotes,
            font: .subheadline,
            color: isLightCanvasTheme
                ? themePalette.darkShade
                : themePalette.lightAccent
        )
        .padding(.horizontal, 4)
    }

    private var rsvpBar: some View {
        HStack(spacing: 0) {
            ForEach(PrototypeRSVP.allCases) { option in
                Button {
                    rsvpSelection = option
                } label: {
                    Text(option.title)
                        .font(.subheadline.weight(rsvpSelection == option ? .semibold : .regular))
                        .foregroundStyle(
                            rsvpSelection == option
                                ? themePalette.lightShade
                                : rsvpUnselectedForeground
                        )
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background {
                            if rsvpSelection == option {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(rsvpSelectedFill.gradient)
                            }
                        }
                }
                .buttonStyle(.plain)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("RSVP")
        .background {
            GeometryReader { geo in
                Color.clear.preference(
                    key: PrototypeRSVPFrameKey.self,
                    value: geo.frame(in: .global)
                )
            }
        }
    }

    private func updateCollapsedHeaderVisibility(rsvpMaxY: CGFloat) {
        guard rsvpMaxY.isFinite else { return }
        let threshold = topSafeAreaInset
        let shouldShow = showCollapsedEventHeader
            ? rsvpMaxY < threshold + 12
            : rsvpMaxY < threshold - 4
        guard shouldShow != showCollapsedEventHeader else { return }
        withAnimation(.easeInOut(duration: 0.2)) {
            showCollapsedEventHeader = shouldShow
        }
    }

    /// Inverted chrome: light surface, dark title, darker occasion/theme.
    private var collapsedHeaderPrimaryColor: Color { themePalette.darkAccent }

    private var collapsedHeaderSecondaryColor: Color { themePalette.darkShade }

    private var collapsedEventThumbnail: some View {
        Group {
            if let heroCoverImage {
                Image(uiImage: heroCoverImage)
                    .resizable()
                    .scaledToFill()
            } else {
                themePalette.lightAccent
            }
        }
        .frame(width: 52, height: 52)
        .clipped()
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityHidden(true)
    }

    private var collapsedEventHeader: some View {
        HStack(alignment: .center, spacing: 12) {
            collapsedEventThumbnail
            VStack(alignment: .leading, spacing: 2) {
                Text(sampleName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(collapsedHeaderPrimaryColor)
                    .lineLimit(1)
                Text(sampleTheme)
                    .font(.caption)
                    .foregroundStyle(collapsedHeaderSecondaryColor)
                    .lineLimit(1)
                Text(sampleOccasion)
                    .font(.caption)
                    .foregroundStyle(collapsedHeaderSecondaryColor)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(themePalette.lightShade)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(themePalette.lightAccent)
                .frame(height: 1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(sampleName), \(sampleTheme), \(sampleOccasion)")
    }

    /// Host row + host/group wardrobe as one card. Default is the host’s wearing/deciding.
    private var hostWardrobeSection: some View {
        VStack(spacing: 12) {
            hostGuestsRow
            wardrobeBody
        }
        .padding(12)
        .background {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(themePalette.midAccent)
        }
    }

    private var hostGuestsRow: some View {
        HStack(spacing: 12) {
            Button {
                wardrobeViewMode = .own
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "person.crop.circle.fill")
                        .font(.system(size: 36))
                        .foregroundStyle(themePalette.darkAccent)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(sampleHost.displayName ?? sampleHost.username)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(hostNameColor)
                        Text("Host")
                            .font(.caption)
                            .foregroundStyle(hostLabelColor)
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Host wardrobe")
            .accessibilityHint("Shows the host wearing and deciding looks")

            Spacer(minLength: 8)

            hostWardrobeTrailingControl
        }
    }

    private var isLightCanvasTheme: Bool {
        selectedInviteTheme == .white
            || selectedInviteTheme == .yellow
            || selectedInviteTheme == .gray
    }

    private var usesLightReadableHostText: Bool { isLightCanvasTheme }

    private var whenWhereSecondaryColor: Color {
        if selectedInviteTheme == .white { return themePalette.darkAccent }
        if isLightCanvasTheme { return themePalette.darkShade }
        return themePalette.lightAccent
    }

    private var rsvpUnselectedForeground: Color {
        selectedInviteTheme == .white ? themePalette.darkAccent : themePalette.lightAccent
    }

    private var rsvpSelectedFill: Color {
        selectedInviteTheme == .white ? themePalette.darkAccent : themePalette.midAccent
    }

    private var wardrobePickerTrack: Color {
        themePalette.lightAccent
    }

    private var wardrobePickerSelectedFill: Color {
        selectedInviteTheme == .white ? themePalette.darkAccent : themePalette.base
    }

    private var wardrobePickerUnselectedForeground: Color {
        selectedInviteTheme == .white ? themePalette.deepAccent : themePalette.darkShade
    }

    private var hostNameColor: Color {
        usesLightReadableHostText ? themePalette.darkShade : .white
    }

    private var hostLabelColor: Color {
        usesLightReadableHostText ? themePalette.darkAccent : themePalette.darkShade
    }

    @ViewBuilder
    private var hostWardrobeTrailingControl: some View {
        if wardrobeViewMode == .groupOverview {
            Button {
                wardrobeViewMode = .own
            } label: {
                PublicUserProfileAvatarView(profile: sampleHost, size: 32)
                    .overlay {
                        Circle()
                            .strokeBorder(themePalette.lightShade, lineWidth: 2)
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Your wardrobe")
            .accessibilityHint("Shows your wearing and deciding looks")
        } else {
            Button {
                wardrobeViewMode = .groupOverview
            } label: {
                HStack(spacing: -10) {
                    ForEach(sampleGuestParticipants.prefix(2)) { guest in
                        PublicUserProfileAvatarView(profile: guest, size: 32)
                            .overlay {
                                Circle()
                                    .strokeBorder(themePalette.lightShade, lineWidth: 2)
                            }
                    }
                    Text(overflowGuestCount > 0 ? "+\(overflowGuestCount)" : "+")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(themePalette.lightShade)
                        .frame(width: 32, height: 32)
                        .background {
                            Circle().fill(themePalette.darkAccent)
                        }
                        .overlay {
                            Circle()
                                .strokeBorder(themePalette.lightShade, lineWidth: 2)
                        }
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(sampleGuestParticipants.count) guests")
            .accessibilityHint("Shows group wardrobe")
        }
    }

    // MARK: - Wardrobe (host wearing/deciding, or group overview from +N)

    private var wardrobeBody: some View {
        VStack(spacing: 10) {
            if wardrobeViewMode == .groupOverview, showsGroupWardrobeSwitcher {
                groupOverviewModePicker

                groupOverviewDisplayArea

                groupOverviewEngagementRow
                    .disabled(groupOverviewPane == .list)
            } else {
                wardrobeIntentPickerRow

                wardrobeDisplayArea

                SocialEngagementActionsRow(
                    segmentSelection: $heroSegment,
                    showsLikeButton: false,
                    showsCalendarButton: false,
                    showsShareButton: false,
                    showsWornSegment: true,
                    showsSegmentPicker: true,
                    segmentPickerVisible: wardrobeIntentMode == .deciding
                        ? !isDecidingOptionsGridLayout
                        : true,
                    disabledSegments: [.worn],
                    isGridLayout: wardrobeIntentMode == .deciding
                        ? $isDecidingOptionsGridLayout
                        : $isWardrobeGridLayout,
                    isGridLayoutEnabled: wardrobeIntentMode == .deciding,
                    showsRowBackground: false,
                    gridForeground: .white,
                    segmentPickerChromeFill: wardrobePickerTrack,
                    segmentPickerSelectedFill: wardrobePickerSelectedFill,
                    segmentPickerSelectedForeground: themePalette.lightShade,
                    segmentPickerUnselectedForeground: wardrobePickerUnselectedForeground,
                    horizontalPadding: 0,
                    pageIndicatorCount: wardrobeIntentMode == .deciding ? 4 : 0,
                    pageIndicatorSelection: wardrobeIntentMode == .deciding
                        ? $decidingSingleOptionIndex
                        : nil,
                    pageIndicatorsVisible: wardrobeIntentMode == .deciding
                        && !isDecidingOptionsGridLayout
                )
            }
        }
    }

    /// Same tshirt/worn rules as Event Add group overview.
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
            showsRowBackground: false,
            gridForeground: .white,
            segmentPickerChromeFill: wardrobePickerTrack,
            segmentPickerSelectedFill: wardrobePickerSelectedFill,
            segmentPickerSelectedForeground: themePalette.lightShade,
            segmentPickerUnselectedForeground: wardrobePickerUnselectedForeground,
            horizontalPadding: 0,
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

    /// Layout-lab: host is the signed-in user and has a worn look so picker rules can run.
    private var sampleHostHasWornImage: Bool { true }

    /// Own look only until co-guest wardrobe RPC ships. Pending invitees have no look.
    private func groupOverviewPersonHasWornImage(_ person: EventGroupOverviewPerson) -> Bool {
        guard !person.isPending, person.userId == sampleHost.userId else { return false }
        return sampleHostHasWornImage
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

    private var groupOverviewModePicker: some View {
        sectionModePicker(
            titles: PrototypeGroupOverviewPane.allCases.map(\.title),
            selectedIndex: PrototypeGroupOverviewPane.allCases.firstIndex(of: groupOverviewPane) ?? 0
        ) { index in
            groupOverviewPane = PrototypeGroupOverviewPane.allCases[index]
        }
    }

    /// Track = lightAccent; selected tab = base + lightShade text; unselected = darkShade.
    private var wardrobeIntentPickerRow: some View {
        sectionModePicker(
            titles: WardrobeIntentMode.allCases.map(\.title),
            selectedIndex: WardrobeIntentMode.allCases.firstIndex(of: wardrobeIntentMode) ?? 0
        ) { index in
            wardrobeIntentMode = WardrobeIntentMode.allCases[index]
        }
    }

    private func sectionModePicker(
        titles: [String],
        selectedIndex: Int,
        onSelect: @escaping (Int) -> Void
    ) -> some View {
        HStack(spacing: 0) {
            ForEach(Array(titles.enumerated()), id: \.offset) { index, title in
                Button {
                    onSelect(index)
                } label: {
                    Text(title)
                        .font(.caption.weight(selectedIndex == index ? .semibold : .regular))
                        .foregroundStyle(
                            selectedIndex == index
                                ? themePalette.lightShade
                                : wardrobePickerUnselectedForeground
                        )
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background {
                            if selectedIndex == index {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(wardrobePickerSelectedFill)
                            }
                        }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(wardrobePickerTrack)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Wardrobe mode")
    }

    private var groupOverviewDisplayArea: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if groupOverviewPane == .list {
                    groupOverviewGuestList
                } else {
                    EventGroupWardrobeOverviewGrid(
                        people: groupOverviewPeople,
                        currentUserId: sampleHost.userId,
                        ownWearingThumbnails: [],
                        ownDecidingOptions: [],
                        isGridLayout: $isGroupOverviewGridLayout,
                        selectedPersonIndex: $groupOverviewPersonIndex,
                        prefersWornImage: heroSegment == .worn,
                        localOptionReactions: $localOptionReactions,
                        reactionPickerOptionID: $reactionPickerOptionID
                    )
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .accessibilityLabel(
                groupOverviewPane == .list ? "Guest list" : "Group wardrobe"
            )
    }

    private var groupOverviewListRows: [(profile: PublicUserProfile, status: String)] {
        groupOverviewPeople.prefix(EventGroupWardrobeParticipants.maxPeople).map { person in
            (
                profile: person.profile,
                status: person.userId == sampleHost.userId ? "Host" : "Invited"
            )
        }
    }

    private var groupOverviewGuestList: some View {
        Rectangle()
            .fill(.ultraThinMaterial)
            .overlay {
                VStack(spacing: 0) {
                    ForEach(groupOverviewListRows, id: \.profile.userId) { row in
                        HStack(spacing: 8) {
                            PublicUserProfileAvatarView(profile: row.profile, size: 28)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(row.profile.displayName ?? row.profile.username)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(themePalette.darkShade)
                                    .lineLimit(1)
                                Text("@\(row.profile.username)")
                                    .font(.caption2)
                                    .foregroundStyle(themePalette.darkAccent)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            Text(row.status)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(themePalette.darkAccent)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 10)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    }
                }
            }
    }

    @ViewBuilder
    private var wardrobeDisplayArea: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if wardrobeIntentMode == .deciding {
                    decidingOptionsOverlay
                } else {
                    wearingEmptyPlaceholder
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .accessibilityLabel(
                wardrobeIntentMode == .deciding
                    ? "Wardrobe options"
                    : "Tap to add an outfit or items from your closet"
            )
    }

    private var wearingEmptyPlaceholder: some View {
        Rectangle()
            .fill(.ultraThinMaterial)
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
    }

    @ViewBuilder
    private var decidingOptionsOverlay: some View {
        if isDecidingOptionsGridLayout {
            LazyVGrid(
                columns: [
                    GridItem(.flexible(), spacing: 2),
                    GridItem(.flexible(), spacing: 2)
                ],
                spacing: 2
            ) {
                ForEach(0..<4, id: \.self) { index in
                    decidingOptionCell(letter: EventWardrobeOptions.optionLetter(sortOrder: Int16(index)))
                        .aspectRatio(1, contentMode: .fit)
                }
            }
        } else {
            let letter = EventWardrobeOptions.optionLetter(
                sortOrder: Int16(min(max(decidingSingleOptionIndex, 0), 3))
            )
            decidingOptionCell(letter: letter)
        }
    }

    private func decidingOptionCell(letter: String) -> some View {
        Rectangle()
            .fill(.ultraThinMaterial)
            .overlay(alignment: .topLeading) {
                Text(letter)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.tertiary)
                    .padding(8)
            }
            .overlay {
                VStack(spacing: 8) {
                    Image(systemName: "hanger")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                    Text("Option \(letter)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
    }

}

private enum PrototypeGroupOverviewPane: String, CaseIterable, Identifiable {
    case wardrobe
    case list

    var id: String { rawValue }

    var title: String {
        switch self {
        case .wardrobe: return "Wardrobe"
        case .list: return "List"
        }
    }
}

private enum PrototypeFieldSheet: String, Identifiable {
    case occasion
    case name
    case theme
    case notes

    var id: String { rawValue }

    var title: String {
        switch self {
        case .occasion: return "Occasion"
        case .name: return "Name"
        case .theme: return "Theme"
        case .notes: return "Notes"
        }
    }
}

private struct PrototypeTextFieldSheet: View {
    let title: String
    let placeholder: String
    @Binding var text: String
    @Environment(\.dismiss) private var dismiss
    @State private var draft: String

    init(title: String, placeholder: String, text: Binding<String>) {
        self.title = title
        self.placeholder = placeholder
        self._text = text
        _draft = State(initialValue: text.wrappedValue)
    }

    var body: some View {
        VStack(spacing: 12) {
            SelectionPanelHeader(title: title)
            HStack {
                AutofocusTextField(
                    text: $draft,
                    placeholder: placeholder,
                    autocapitalizationType: .words
                )
                Button("Save") {
                    text = draft
                    dismiss()
                }
            }
            .padding(.horizontal)
            Spacer()
        }
    }
}

private struct PrototypeNotesSheet: View {
    @Binding var text: String
    @Environment(\.dismiss) private var dismiss
    @FocusState private var isFocused: Bool
    @State private var draft: String = ""

    var body: some View {
        VStack(spacing: 16) {
            SelectionPanelHeader(title: "Notes") {
                EmptyView()
            } trailing: {
                Button("Save") {
                    text = draft
                    dismiss()
                }
            }
            TextEditor(text: $draft)
                .frame(minHeight: 200)
                .padding(4)
                .background(Color(.systemGray6))
                .cornerRadius(8)
                .focused($isFocused)
                .padding(.horizontal)
            Spacer()
        }
        .onAppear {
            draft = text
            DispatchQueue.main.async {
                isFocused = true
            }
        }
    }
}

private struct PrototypeDateTimeEditorSheet: View {
    @Binding var startDate: Date
    @Binding var endDate: Date
    @Binding var isAllDay: Bool
    @Environment(\.dismiss) private var dismiss

    @State private var draftStartDate = Date()
    @State private var draftEndDate = Date()
    @State private var draftIsAllDay = false

    var body: some View {
        VStack(spacing: 0) {
            SelectionPanelHeader(title: "When") {
                EmptyView()
            } trailing: {
                Button("Save") { commitAndDismiss() }
            }

            VStack(spacing: 12) {
                Toggle("All-day", isOn: $draftIsAllDay)
                    .onChange(of: draftIsAllDay) { _, newValue in
                        let calendar = Calendar.current
                        if newValue {
                            draftStartDate = calendar.startOfDay(for: draftStartDate)
                            draftEndDate = calendar.startOfDay(for: draftEndDate)
                            if draftEndDate < draftStartDate { draftEndDate = draftStartDate }
                        } else {
                            draftStartDate = calendar.date(
                                bySettingHour: 9, minute: 0, second: 0, of: draftStartDate
                            ) ?? draftStartDate
                            draftEndDate = calendar.date(
                                bySettingHour: 10, minute: 0, second: 0, of: draftEndDate
                            ) ?? draftEndDate
                            if draftEndDate <= draftStartDate {
                                draftEndDate = draftStartDate.addingTimeInterval(3600)
                            }
                        }
                    }

                HStack {
                    compactDatePicker(
                        label: "Start Date",
                        selection: $draftStartDate,
                        components: [.date],
                        displayText: compactDateText(draftStartDate)
                    )
                    Spacer(minLength: 8)
                    compactDatePicker(
                        label: "Start Time",
                        selection: $draftStartDate,
                        components: [.hourAndMinute],
                        displayText: compactTimeText(draftStartDate),
                        alignment: .trailing
                    )
                    .opacity(draftIsAllDay ? 0 : 1)
                    .allowsHitTesting(!draftIsAllDay)
                }
                .onChange(of: draftStartDate) { _, _ in
                    clampEndAfterStart()
                }

                HStack {
                    compactDatePicker(
                        label: "End Date",
                        selection: $draftEndDate,
                        components: [.date],
                        range: Calendar.current.startOfDay(for: draftStartDate)...,
                        displayText: compactDateText(draftEndDate)
                    )
                    Spacer(minLength: 8)
                    compactDatePicker(
                        label: "End Time",
                        selection: $draftEndDate,
                        components: [.hourAndMinute],
                        range: draftStartDate.addingTimeInterval(60)...,
                        displayText: compactTimeText(draftEndDate),
                        alignment: .trailing
                    )
                    .opacity(draftIsAllDay ? 0 : 1)
                    .allowsHitTesting(!draftIsAllDay)
                }
                .onChange(of: draftEndDate) { _, _ in
                    clampEndAfterStart()
                }
            }
            .padding(.horizontal)
            .padding(.top, 8)
            Spacer(minLength: 0)
        }
        .onAppear {
            UIDatePicker.appearance().minuteInterval = 5
            draftStartDate = startDate
            draftEndDate = endDate
            draftIsAllDay = isAllDay
            if draftIsAllDay {
                let calendar = Calendar.current
                draftStartDate = calendar.startOfDay(for: draftStartDate)
                draftEndDate = calendar.startOfDay(for: draftEndDate)
            }
        }
    }

    private func commitAndDismiss() {
        startDate = draftStartDate
        endDate = draftEndDate
        isAllDay = draftIsAllDay
        dismiss()
    }

    private func clampEndAfterStart() {
        let calendar = Calendar.current
        if draftIsAllDay {
            var normalized = calendar.startOfDay(for: draftEndDate)
            if normalized < calendar.startOfDay(for: draftStartDate) {
                normalized = calendar.startOfDay(for: draftStartDate)
            }
            if normalized != draftEndDate { draftEndDate = normalized }
        } else if draftEndDate <= draftStartDate {
            draftEndDate = draftStartDate.addingTimeInterval(3600)
        }
    }

    private func compactDatePicker(
        label: String,
        selection: Binding<Date>,
        components: DatePickerComponents,
        range: PartialRangeFrom<Date>? = nil,
        displayText: String,
        alignment: Alignment = .leading
    ) -> some View {
        ZStack(alignment: alignment) {
            Text(displayText)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)

            Group {
                if let range {
                    DatePicker(label, selection: selection, in: range, displayedComponents: components)
                } else {
                    DatePicker(label, selection: selection, displayedComponents: components)
                }
            }
            .labelsHidden()
            .datePickerStyle(.compact)
            .opacity(0.02)
            .scaleEffect(
                x: 1.6,
                y: 1.2,
                anchor: alignment == .trailing ? .trailing : .leading
            )
        }
        .frame(minHeight: 28, alignment: alignment)
    }

    private func compactDateText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "EEE, MMM d"
        return formatter.string(from: date)
    }

    private func compactTimeText(_ date: Date) -> String {
        let calendar = Calendar.current
        let hour24 = calendar.component(.hour, from: date)
        let minute = calendar.component(.minute, from: date)
        var hour12 = hour24 % 12
        if hour12 == 0 { hour12 = 12 }
        var text = "\(hour12)"
        if minute != 0 {
            text += String(format: ":%02d", minute)
        }
        text += hour24 < 12 ? "AM" : "PM"
        return text
    }
}

private struct PrototypeLocationEditorSheet: View {
    @Binding var location: String
    @Binding var address: String
    @Environment(\.dismiss) private var dismiss
    @StateObject private var searchManager = LocationSearchManager()
    @State private var query = ""
    @FocusState private var isSearchFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            SelectionPanelHeader(title: "Where")

            HStack {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Search location", text: $query)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                    .focused($isSearchFocused)
                    .onChange(of: query) { _, newValue in
                        searchManager.updateQuery(newValue)
                    }
                if !query.isEmpty {
                    Button {
                        query = ""
                        searchManager.updateQuery("")
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear location search")
                }
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 12)
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(Color(.separator), lineWidth: 0.5)
            )
            .padding(.horizontal)
            .padding(.top, 12)

            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(searchManager.suggestions, id: \.self) { suggestion in
                        Button {
                            selectSuggestion(suggestion)
                        } label: {
                            HStack(alignment: .top, spacing: 12) {
                                Image(systemName: "mappin.and.ellipse")
                                    .foregroundStyle(.secondary)
                                    .padding(.top, 2)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(suggestion.title)
                                        .foregroundStyle(.primary)
                                    Text(suggestion.subtitle)
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.vertical, 6)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal)
                .padding(.top, 8)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea(.keyboard)
        .onAppear {
            if query.isEmpty {
                let existing = location.trimmingCharacters(in: .whitespacesAndNewlines)
                if !existing.isEmpty {
                    query = existing
                    searchManager.updateQuery(existing)
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                isSearchFocused = true
            }
        }
    }

    private func selectSuggestion(_ suggestion: MKLocalSearchCompletion) {
        let request = MKLocalSearch.Request(completion: suggestion)
        MKLocalSearch(request: request).start { _, _ in
            DispatchQueue.main.async {
                location = suggestion.title
                address = suggestion.subtitle
                dismiss()
            }
        }
    }
}

private struct PrototypeGuestsEditorSheet: View {
    let host: PublicUserProfile
    @Binding var guests: [PublicUserProfile]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("Host") {
                    guestRow(host, status: "Host")
                }
                Section("Guests") {
                    ForEach(guests) { profile in
                        guestRow(profile, status: "Invited")
                    }
                    .onDelete { guests.remove(atOffsets: $0) }
                }
            }
            .navigationTitle("Who")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func guestRow(_ profile: PublicUserProfile, status: String) -> some View {
        HStack(spacing: 12) {
            PublicUserProfileAvatarView(profile: profile, size: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(profile.displayName ?? profile.username)
                    .font(.subheadline.weight(.semibold))
                Text("@\(profile.username)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Text(status)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Transparent nav bar (scroll content shows through toolbar)

private struct PrototypeTransparentNavigationBar: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Controller { Controller() }

    func updateUIViewController(_ uiViewController: Controller, context: Context) {
        uiViewController.scheduleApply()
    }

    final class Controller: UIViewController {
        private var workItem: DispatchWorkItem?

        override func viewDidLoad() {
            super.viewDidLoad()
            view.isUserInteractionEnabled = false
            view.backgroundColor = .clear
        }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            apply()
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            scheduleApply()
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            apply()
        }

        func scheduleApply() {
            workItem?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.apply() }
            workItem = work
            DispatchQueue.main.async(execute: work)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: work)
        }

        func apply() {
            guard let navBar = navigationController?.navigationBar else { return }
            let appearance = UINavigationBarAppearance()
            appearance.configureWithTransparentBackground()
            appearance.shadowColor = .clear
            appearance.shadowImage = UIImage()
            appearance.backgroundColor = .clear
            appearance.backgroundEffect = nil

            navBar.standardAppearance = appearance
            navBar.scrollEdgeAppearance = appearance
            navBar.compactAppearance = appearance
            navBar.compactScrollEdgeAppearance = appearance
            navBar.isTranslucent = true
        }
    }
}

// MARK: - Prototype invite themes

private enum PrototypeInviteTheme: String, CaseIterable, Identifiable {
    case purple
    case pink
    case red
    case orange
    case yellow
    case green
    case blue
    case brown
    case black
    case gray
    case white

    var id: String { rawValue }

    var color: Color {
        switch self {
        case .purple: return Color(red: 0x92 / 255, green: 0x43 / 255, blue: 0xA2 / 255) // #9243A2
        case .pink: return Color(red: 0xC7 / 255, green: 0x34 / 255, blue: 0x7E / 255) // #C7347E
        case .red: return Color(red: 0xA6 / 255, green: 0x08 / 255, blue: 0x10 / 255) // #A60810
        case .orange: return Color(red: 0xCB / 255, green: 0x5E / 255, blue: 0x15 / 255) // #CB5E15
        case .yellow: return Color(red: 0xE5 / 255, green: 0xB3 / 255, blue: 0x48 / 255) // #E5B348
        case .green: return Color(red: 0x5A / 255, green: 0x95 / 255, blue: 0x2E / 255) // #5A952E
        case .blue: return Color(red: 0x17 / 255, green: 0x67 / 255, blue: 0x96 / 255) // #176796
        case .brown: return Color(red: 0x53 / 255, green: 0x28 / 255, blue: 0x16 / 255) // #532816
        case .black: return Color(red: 0x13 / 255, green: 0x13 / 255, blue: 0x13 / 255) // #131313
        case .gray: return EventDetailThemePalette.grayBase
        case .white: return Color.white
        }
    }

    var accessibilityName: String {
        switch self {
        case .purple: return "Purple"
        case .pink: return "Pink"
        case .red: return "Red"
        case .orange: return "Orange"
        case .yellow: return "Yellow"
        case .green: return "Green"
        case .blue: return "Blue"
        case .brown: return "Brown"
        case .black: return "Black"
        case .gray: return "Gray"
        case .white: return "White"
        }
    }

    var palette: EventDetailThemePalette {
        switch self {
        case .white: return .whiteLinenCayenne
        case .gray: return .grayFromWhiteHost
        case .black: return .blackGrayscale
        case .yellow: return .yellowReadable
        default: return EventDetailThemePalette(base: color)
        }
    }
}

private struct PrototypeRSVPFrameKey: PreferenceKey {
    static var defaultValue: CGRect = .null
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let next = nextValue()
        if next != .null {
            value = next
        }
    }
}

// MARK: - Prototype RSVP

private enum PrototypeRSVP: String, CaseIterable, Identifiable {
    case accepted
    case undecided
    case declined

    var id: String { rawValue }

    var title: String {
        switch self {
        case .accepted: return "Accepted"
        case .undecided: return "Undecided"
        case .declined: return "Declined"
        }
    }
}

// MARK: - Theme palette (same hue as base)

/// Named roles from the light→dark swatch guide. Every invite theme base derives these.
private struct EventDetailThemePalette {
    /// Near-white tint — text on dark / inverted surfaces.
    let lightShade: Color
    /// Soft fill / accent on dark canvas.
    let lightAccent: Color
    /// Halfway between `lightAccent` and `base` — selected chips / mid cards.
    let midAccent: Color
    /// Main brand / canvas.
    let base: Color
    /// Icons and secondary labels on light fills.
    let darkAccent: Color
    /// Deep shade of `base` for icons on light cards (pink #C7347E → #511533).
    let deepAccent: Color
    /// Strong text on light fills / dark cards.
    let darkShade: Color

    /// Darkened gray-theme canvas (was the old white host-card gray 0.84).
    static let grayBase = Color(white: 0.58)

    /// Linen hero wash for the white invite theme.
    static let linen = Color(red: 0xF6 / 255, green: 0xEC / 255, blue: 0xE3 / 255) // #F6ECE3

    /// White-theme accent for RSVP / host / picker chrome.
    static let cayenne = Color(red: 0x93 / 255, green: 0x0B / 255, blue: 0x04 / 255) // #930B04

    /// White canvas: linen hero fade, #930B04 accents, lighter derived host fill.
    static let whiteLinenCayenne: EventDetailThemePalette = {
        let accentFamily = EventDetailThemePalette(base: cayenne)
        return EventDetailThemePalette(
            lightShade: Color(white: 0.97),
            lightAccent: linen,
            base: .white,
            darkAccent: cayenne,
            darkShade: Color(white: 0.12),
            midAccent: accentFamily.lightAccent,
            deepAccent: accentFamily.darkAccent
        )
    }()

    /// Gray canvas from a darkened host-section gray.
    static let grayFromWhiteHost = EventDetailThemePalette(
        lightShade: Color(white: 0.97),
        lightAccent: Color(white: 0.78),
        base: grayBase,
        darkAccent: Color(white: 0.36),
        darkShade: Color(white: 0.12)
    )

    /// Near-black canvas with white / light-gray / dark-gray accents.
    static let blackGrayscale = EventDetailThemePalette(
        lightShade: .white,
        lightAccent: Color(white: 0.72),
        base: Color(red: 0x13 / 255, green: 0x13 / 255, blue: 0x13 / 255), // #131313
        darkAccent: Color(white: 0.38),
        darkShade: Color(white: 0.22)
    )

    /// Yellow base with stronger light/dark accents for contrast on a light canvas.
    static let yellowReadable = EventDetailThemePalette(
        lightShade: Color(red: 0xFB / 255, green: 0xF3 / 255, blue: 0xDC / 255), // cream text on dark
        lightAccent: Color(red: 0xF8 / 255, green: 0xE8 / 255, blue: 0xC4 / 255), // brighter than #F2DAA6
        base: Color(red: 0xE5 / 255, green: 0xB3 / 255, blue: 0x48 / 255), // #E5B348
        darkAccent: Color(red: 0x89 / 255, green: 0x5F / 255, blue: 0x05 / 255), // #895F05
        darkShade: Color(red: 0x5A / 255, green: 0x3E / 255, blue: 0x04 / 255)
    )

    init(
        lightShade: Color,
        lightAccent: Color,
        base: Color,
        darkAccent: Color,
        darkShade: Color,
        midAccent: Color? = nil,
        deepAccent: Color? = nil
    ) {
        self.lightShade = lightShade
        self.lightAccent = lightAccent
        self.midAccent = midAccent ?? Self.midway(lightAccent, base)
        self.base = base
        self.darkAccent = darkAccent
        self.deepAccent = deepAccent ?? Self.deepShade(of: base)
        self.darkShade = darkShade
    }

    init(base: Color) {
        self.base = base
        let ui = UIColor(base)
        var h: CGFloat = 0
        var s: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        if ui.getHue(&h, saturation: &s, brightness: &b, alpha: &a) {
            // Same hue family; sat/brightness steps like Aqua Haze → Half Baked → Base → Waikawa → Astronaut.
            self.lightShade = Color(
                hue: Double(h),
                saturation: Double(max(s * 0.08, 0.04)),
                brightness: Double(min(max(b + 0.42, 0.94), 0.98)),
                opacity: Double(a)
            )
            self.lightAccent = Color(
                hue: Double(h),
                saturation: Double(min(max(s * 0.42, 0.28), 0.55)),
                brightness: Double(min(max(b + 0.28, 0.72), 0.88)),
                opacity: Double(a)
            )
            self.darkAccent = Color(
                hue: Double(h),
                saturation: Double(min(max(s * 0.55, 0.4), 0.7)),
                brightness: Double(max(min(b * 0.72, b - 0.08), 0.32)),
                opacity: Double(a)
            )
            self.darkShade = Color(
                hue: Double(h),
                saturation: Double(min(max(s * 0.75, 0.5), 0.9)),
                brightness: Double(max(b * 0.32, 0.16)),
                opacity: Double(a)
            )
            self.midAccent = Self.midway(self.lightAccent, base)
            self.deepAccent = Self.deepShade(of: base)
        } else {
            self.lightShade = Color.white.opacity(0.95)
            self.lightAccent = base.opacity(0.55)
            self.midAccent = Self.midway(self.lightAccent, base)
            self.darkAccent = base.opacity(0.75)
            self.deepAccent = Self.deepShade(of: base)
            self.darkShade = Color.black.opacity(0.85)
        }
    }

    /// Pink #C7347E → #511533; same RGB scale (~0.407×) for every theme base.
    private static let deepShadeFactor: CGFloat = 0x51 / 0xC7

    private static func deepShade(of base: Color) -> Color {
        let ui = UIColor(base)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard ui.getRed(&r, green: &g, blue: &b, alpha: &a) else { return base }
        return Color(
            red: Double(r * deepShadeFactor),
            green: Double(g * deepShadeFactor),
            blue: Double(b * deepShadeFactor),
            opacity: Double(a)
        )
    }

    /// 50/50 RGB blend of two theme colors.
    private static func midway(_ a: Color, _ b: Color) -> Color {
        let ua = UIColor(a)
        let ub = UIColor(b)
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        ua.getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        ub.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        return Color(
            red: Double((r1 + r2) / 2),
            green: Double((g1 + g2) / 2),
            blue: Double((b1 + b2) / 2),
            opacity: Double((a1 + a2) / 2)
        )
    }
}
