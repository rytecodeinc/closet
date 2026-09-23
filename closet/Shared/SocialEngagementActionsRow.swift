//
//  SocialEngagementActionsRow.swift
//  closet
//

import SwiftUI

enum SocialEngagementToolbarSegment: Int, CaseIterable, Hashable {
    case tshirt
    case worn

    var systemImage: String {
        switch self {
        case .tshirt: "tshirt"
        case .worn: "person.crop.square.badge.camera"
        }
    }

    var accessibilityLabel: String {
        switch self {
        case .tshirt: "T-shirt"
        case .worn: "Worn photo"
        }
    }
}

struct SocialEngagementActionsRow: View {
    @Binding private var segmentSelection: SocialEngagementToolbarSegment

    /// When non-`nil`, the heart reflects liked/favorited on/off (`true` = `heart.fill`). When `nil`, shows outline `heart`.
    var favoriteSelection: Bool?
    /// When non-`nil`, shows the social like count under the heart (other-user profiles).
    var likeCount: Int? = nil
    /// When non-`nil`, shows completed-calendar count under the calendar icon (owned closet item detail).
    var calendarCount: Int? = nil
    var showsLikeButton: Bool = true
    var isLikeInteractive: Bool = true
    var showsCalendarButton: Bool = false
    var showsRedressButton: Bool = false
    var showsShareButton: Bool
    var showsMoveToClosetButton: Bool
    var showsWornSegment: Bool = true
    /// When false, hides the trailing tshirt/worn segmented control entirely.
    var showsSegmentPicker: Bool = true
    /// When `showsSegmentPicker` is true, fades the control without removing its layout space.
    var segmentPickerVisible: Bool = true
    var disabledSegments: Set<SocialEngagementToolbarSegment> = []
    /// Leading control that toggles wardrobe hero between 1×1 and 2×2 (4-up) layout.
    /// When the segment picker is hidden, this control is placed on the trailing end instead.
    var isGridLayout: Binding<Bool>? = nil
    var isGridLayoutEnabled: Bool = true
    /// When set, grid control calls this instead of toggling `isGridLayout` (e.g. Deciding fullscreen).
    var onGridLayoutTap: (() -> Void)? = nil
    /// Overrides the system image when non-`nil`.
    var gridLayoutSystemImage: String? = nil
    var gridLayoutAccessibilityLabel: String? = nil
    /// When false, omits the solid row background (prototype / theme surfaces).
    var showsRowBackground: Bool = true
    /// Optional tint for the grid control (e.g. match when/where icons).
    var gridForeground: Color? = nil
    /// Optional style for the grid control (e.g. match a material placeholder fill).
    var gridForegroundStyle: AnyShapeStyle? = nil
    /// When set, replaces the system segmented tshirt/worn control with chrome matching
    /// the wearing/deciding picker (material 0.55 + this fill at 0.2; active tab = this fill).
    var segmentPickerChromeFill: Color? = nil
    /// Selected segment fill when using themed chrome (defaults to `segmentPickerChromeFill`).
    var segmentPickerSelectedFill: Color? = nil
    /// Selected segment label color when using themed chrome (defaults to `.primary`).
    var segmentPickerSelectedForeground: Color? = nil
    /// Unselected segment tint when using `segmentPickerChromeFill` (defaults to `.secondary`).
    var segmentPickerUnselectedForeground: Color? = nil
    /// Horizontal inset; use `0` to align grid / segment edges with the wardrobe hero.
    var horizontalPadding: CGFloat = 14
    /// When `pageIndicatorCount > 1`, reserves dots between leading actions and the segment picker.
    /// Use `pageIndicatorsVisible` to fade them without shifting layout.
    var pageIndicatorCount: Int = 0
    var pageIndicatorSelection: Binding<Int>? = nil
    var pageIndicatorsVisible: Bool = true
    var onLike: () -> Void
    var onCalendar: () -> Void
    var onRedress: () -> Void
    var onShare: () -> Void
    var onMoveToCloset: () -> Void

    private var heartSystemImage: String {
        guard let isOn = favoriteSelection else { return "heart" }
        return isOn ? "heart.fill" : "heart"
    }

    private var heartAccessibilityLabel: String {
        let base: String
        if let isOn = favoriteSelection {
            base = isOn ? "Unlike" : "Like"
        } else {
            base = "Like"
        }
        if let likeCount, likeCount > 0 {
            return "\(base), \(likeCount) \(likeCount == 1 ? "like" : "likes")"
        }
        return base
    }

    private var calendarAccessibilityLabel: String {
        if let calendarCount, calendarCount > 0 {
            return "Calendar, worn \(calendarCount) \(calendarCount == 1 ? "time" : "times")"
        }
        return "Calendar"
    }

    private var showsCountRow: Bool {
        (showsLikeButton && likeCount != nil) || (showsCalendarButton && calendarCount != nil)
    }

    private var showsGridButton: Bool {
        isGridLayout != nil || onGridLayoutTap != nil
    }

    private var resolvedGridSystemImage: String {
        if let gridLayoutSystemImage { return gridLayoutSystemImage }
        if isGridLayout?.wrappedValue == true { return "square" }
        return "square.grid.2x2"
    }

    private var resolvedGridAccessibilityLabel: String {
        if let gridLayoutAccessibilityLabel { return gridLayoutAccessibilityLabel }
        return isGridLayout?.wrappedValue == true ? "Show one at a time" : "Show four at a glance"
    }

    init(
        segmentSelection: Binding<SocialEngagementToolbarSegment> = .constant(.tshirt),
        favoriteSelection: Bool? = nil,
        likeCount: Int? = nil,
        calendarCount: Int? = nil,
        showsLikeButton: Bool = true,
        isLikeInteractive: Bool = true,
        showsCalendarButton: Bool = false,
        showsRedressButton: Bool = false,
        showsShareButton: Bool = true,
        showsMoveToClosetButton: Bool = false,
        showsWornSegment: Bool = true,
        showsSegmentPicker: Bool = true,
        segmentPickerVisible: Bool = true,
        disabledSegments: Set<SocialEngagementToolbarSegment> = [],
        isGridLayout: Binding<Bool>? = nil,
        isGridLayoutEnabled: Bool = true,
        onGridLayoutTap: (() -> Void)? = nil,
        gridLayoutSystemImage: String? = nil,
        gridLayoutAccessibilityLabel: String? = nil,
        showsRowBackground: Bool = true,
        gridForeground: Color? = nil,
        gridForegroundStyle: AnyShapeStyle? = nil,
        segmentPickerChromeFill: Color? = nil,
        segmentPickerSelectedFill: Color? = nil,
        segmentPickerSelectedForeground: Color? = nil,
        segmentPickerUnselectedForeground: Color? = nil,
        horizontalPadding: CGFloat = 14,
        pageIndicatorCount: Int = 0,
        pageIndicatorSelection: Binding<Int>? = nil,
        pageIndicatorsVisible: Bool = true,
        onLike: @escaping () -> Void = {},
        onCalendar: @escaping () -> Void = {},
        onRedress: @escaping () -> Void = {},
        onShare: @escaping () -> Void = {},
        onMoveToCloset: @escaping () -> Void = {}
    ) {
        _segmentSelection = segmentSelection
        self.favoriteSelection = favoriteSelection
        self.likeCount = likeCount
        self.calendarCount = calendarCount
        self.showsLikeButton = showsLikeButton
        self.isLikeInteractive = isLikeInteractive
        self.showsCalendarButton = showsCalendarButton
        self.showsRedressButton = showsRedressButton
        self.showsShareButton = showsShareButton
        self.showsMoveToClosetButton = showsMoveToClosetButton
        self.showsWornSegment = showsWornSegment
        self.showsSegmentPicker = showsSegmentPicker
        self.segmentPickerVisible = segmentPickerVisible
        self.disabledSegments = disabledSegments
        self.isGridLayout = isGridLayout
        self.isGridLayoutEnabled = isGridLayoutEnabled
        self.onGridLayoutTap = onGridLayoutTap
        self.gridLayoutSystemImage = gridLayoutSystemImage
        self.gridLayoutAccessibilityLabel = gridLayoutAccessibilityLabel
        self.showsRowBackground = showsRowBackground
        self.gridForeground = gridForeground
        self.gridForegroundStyle = gridForegroundStyle
        self.segmentPickerChromeFill = segmentPickerChromeFill
        self.segmentPickerSelectedFill = segmentPickerSelectedFill
        self.segmentPickerSelectedForeground = segmentPickerSelectedForeground
        self.segmentPickerUnselectedForeground = segmentPickerUnselectedForeground
        self.horizontalPadding = horizontalPadding
        self.pageIndicatorCount = pageIndicatorCount
        self.pageIndicatorSelection = pageIndicatorSelection
        self.pageIndicatorsVisible = pageIndicatorsVisible
        self.onLike = onLike
        self.onCalendar = onCalendar
        self.onRedress = onRedress
        self.onShare = onShare
        self.onMoveToCloset = onMoveToCloset
    }

    private var visibleSegments: [SocialEngagementToolbarSegment] {
        guard showsSegmentPicker else { return [] }
        return showsWornSegment
            ? SocialEngagementToolbarSegment.allCases
            : [.tshirt]
    }

    private var showsPageIndicatorSlot: Bool {
        pageIndicatorCount > 1 && pageIndicatorSelection != nil
    }

    /// Shared column width so counts center under icons without shifting the actions row.
    private let actionColumnWidth: CGFloat = 28

    @ViewBuilder
    private var likeControlLabel: some View {
        Image(systemName: heartSystemImage)
            .imageScale(.large)
            .frame(width: actionColumnWidth, alignment: .center)
    }

    @ViewBuilder
    private func countText(_ count: Int) -> some View {
        Text(count > 0 ? "\(count)" : "0")
            .font(.caption.weight(.semibold))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .opacity(count > 0 ? 1 : 0)
            .frame(width: actionColumnWidth, alignment: .center)
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private var gridLayoutButton: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.28)) {
                if let onGridLayoutTap {
                    onGridLayoutTap()
                } else {
                    isGridLayout?.wrappedValue.toggle()
                }
            }
        } label: {
            Image(systemName: resolvedGridSystemImage)
                .imageScale(.large)
                .foregroundStyle(gridForegroundStyle ?? AnyShapeStyle(gridForeground ?? Color.primary))
                .frame(width: actionColumnWidth, alignment: .center)
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(.plain)
        .disabled(!isGridLayoutEnabled)
        .accessibilityLabel(resolvedGridAccessibilityLabel)
    }

    private var systemSegmentPicker: some View {
        Picker("", selection: $segmentSelection) {
            ForEach(visibleSegments, id: \.self) { segment in
                Image(systemName: segment.systemImage)
                    .tag(segment)
                    .selectionDisabled(disabledSegments.contains(segment))
                    .accessibilityLabel(segment.accessibilityLabel)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(maxWidth: showsWornSegment ? 140 : 70)
    }

    /// Matches wearing/deciding picker chrome in EventDetailLayoutPrototypeView.
    private func themedSegmentPicker(chromeFill: Color) -> some View {
        let selectedFill = segmentPickerSelectedFill ?? chromeFill
        let selectedForeground = segmentPickerSelectedForeground ?? Color.primary
        let unselectedForeground = segmentPickerUnselectedForeground ?? Color.secondary
        return HStack(spacing: 0) {
            ForEach(visibleSegments, id: \.self) { segment in
                let isSelected = segmentSelection == segment
                let isDisabled = disabledSegments.contains(segment)
                Button {
                    guard !isDisabled else { return }
                    segmentSelection = segment
                } label: {
                    Image(systemName: segment.systemImage)
                        .font(.caption.weight(isSelected ? .semibold : .regular))
                        .foregroundStyle(isSelected ? selectedForeground : unselectedForeground)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background {
                            if isSelected {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(selectedFill)
                            }
                        }
                }
                .buttonStyle(.plain)
                .disabled(isDisabled)
                .opacity(isDisabled ? 0.4 : 1)
                .accessibilityLabel(segment.accessibilityLabel)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(3)
        .background {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(chromeFill)
        }
        .frame(maxWidth: showsWornSegment ? 140 : 70)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Wardrobe display")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 24) {
                if showsGridButton {
                    gridLayoutButton
                }

                if showsLikeButton {
                    Group {
                        if isLikeInteractive {
                            Button(action: onLike) {
                                likeControlLabel
                            }
                            .buttonStyle(.plain)
                        } else {
                            likeControlLabel
                        }
                    }
                    .accessibilityLabel(heartAccessibilityLabel)
                }

                if showsCalendarButton {
                    Button(action: onCalendar) {
                        Image(systemName: "calendar")
                            .imageScale(.large)
                            .frame(width: actionColumnWidth, alignment: .center)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(calendarAccessibilityLabel)
                }

                if showsRedressButton {
                    Button(action: onRedress) {
                        Image("Redress.SFSymbol")
                            .resizable()
                            .renderingMode(.template)
                            .scaledToFit()
                            .frame(width: 22, height: 22)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Redress")
                }

                if showsMoveToClosetButton {
                    Button(action: onMoveToCloset) {
                        Image(systemName: "hanger")
                            .imageScale(.large)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Add to closet")
                }

                if showsShareButton {
                    Button(action: onShare) {
                        Image(systemName: "paperplane")
                            .imageScale(.large)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Share")
                }

                Spacer(minLength: 12)

                if showsPageIndicatorSlot, let selection = pageIndicatorSelection {
                    HStack(spacing: 8) {
                        ForEach(0..<pageIndicatorCount, id: \.self) { index in
                            Circle()
                                .fill(selection.wrappedValue == index ? Color.primary : Color.gray.opacity(0.4))
                                .frame(width: 8, height: 8)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    selection.wrappedValue = index
                                }
                        }
                    }
                    .opacity(pageIndicatorsVisible ? 1 : 0)
                    .allowsHitTesting(pageIndicatorsVisible)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Option \(selection.wrappedValue + 1) of \(pageIndicatorCount)")
                    .accessibilityHidden(!pageIndicatorsVisible)
                }

                if !visibleSegments.isEmpty {
                    Group {
                        if let chromeFill = segmentPickerChromeFill {
                            themedSegmentPicker(chromeFill: chromeFill)
                        } else {
                            systemSegmentPicker
                        }
                    }
                    .opacity(segmentPickerVisible ? 1 : 0)
                    .allowsHitTesting(segmentPickerVisible)
                    .accessibilityHidden(!segmentPickerVisible)
                }
            }

            // Counts under like / calendar columns (same spacing as the icon row).
            // Reserve slots when enabled so revealing a count doesn't shift layout.
            if showsCountRow {
                HStack(spacing: 24) {
                    if showsLikeButton {
                        if let likeCount {
                            countText(likeCount)
                        } else {
                            Color.clear.frame(width: actionColumnWidth, height: 1)
                        }
                    }

                    if showsCalendarButton {
                        if let calendarCount {
                            Button(action: onCalendar) {
                                countText(calendarCount)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(calendarAccessibilityLabel)
                        } else {
                            Color.clear.frame(width: actionColumnWidth, height: 1)
                        }
                    }

                    Spacer(minLength: 0)
                }
            }
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, horizontalPadding)
        .padding(.top, 4)
        .background {
            if showsRowBackground {
                Color(.systemBackground)
            }
        }
    }
}
