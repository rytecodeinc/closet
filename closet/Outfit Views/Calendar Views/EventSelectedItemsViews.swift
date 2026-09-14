//
//  EventSelectedItemsViews.swift
//  closet
//

import SwiftUI
import UIKit
import CoreData

/// Unified thumbnail entry so selected outfits and items share one mosaic with equal cell sizes.
enum EventSelectedThumbnail: Identifiable {
    case item(Item)
    case outfit(Outfit)

    var id: NSManagedObjectID {
        switch self {
        case .item(let item): return item.objectID
        case .outfit(let outfit): return outfit.objectID
        }
    }

    var hasWornImage: Bool {
        switch self {
        case .item(let item):
            return ItemPhotoStorage.wornPhoto(for: item)?.data != nil
        case .outfit(let outfit):
            return outfit.wornImage != nil && !(outfit.wornImage?.isEmpty ?? true)
        }
    }
}

struct EventSelectedItemsDisplayArea: View {
    let thumbnails: [EventSelectedThumbnail]
    /// When true, mosaic fills its container edge-to-edge with no rounded inset.
    var fillsEdgeToEdge: Bool = false
    /// When true, each cell prefers that item/outfit’s worn image (falls back to front/look).
    var prefersWornImage: Bool = false

    private let mosaicGap: CGFloat = 1

    init(
        thumbnails: [EventSelectedThumbnail],
        fillsEdgeToEdge: Bool = false,
        prefersWornImage: Bool = false
    ) {
        self.thumbnails = thumbnails
        self.fillsEdgeToEdge = fillsEdgeToEdge
        self.prefersWornImage = prefersWornImage
    }

    init(items: [Item], fillsEdgeToEdge: Bool = false, prefersWornImage: Bool = false) {
        self.thumbnails = items.map { .item($0) }
        self.fillsEdgeToEdge = fillsEdgeToEdge
        self.prefersWornImage = prefersWornImage
    }

    var body: some View {
        Group {
            if fillsEdgeToEdge {
                // Hero / calendar grid: fit equal-square mosaic inside bounds.
                fittingMosaic
            } else {
                // Event sheet / upcoming: same fitting rules, in a width-driven square host.
                listFittingMosaic
            }
        }
        .frame(maxWidth: .infinity, maxHeight: fillsEdgeToEdge ? .infinity : nil, alignment: .leading)
        .clipped()
        .modifier(EventSelectedItemsClipModifier(fillsEdgeToEdge: fillsEdgeToEdge))
    }

    /// Lays out every thumbnail in equal squares that always fit inside the available bounds.
    /// Shared by calendar grid cells and event sheet / upcoming mosaics.
    private var fittingMosaic: some View {
        GeometryReader { geo in
            let layout = Self.gridLayout(for: thumbnails.count)
            let cell = Self.cellSide(
                in: geo.size,
                columns: layout.columns,
                rows: layout.rows,
                gap: mosaicGap
            )
            let gridWidth = cell * CGFloat(layout.columns) + mosaicGap * CGFloat(max(layout.columns - 1, 0))
            let gridHeight = cell * CGFloat(layout.rows) + mosaicGap * CGFloat(max(layout.rows - 1, 0))

            VStack(spacing: mosaicGap) {
                ForEach(0..<layout.rows, id: \.self) { row in
                    HStack(spacing: mosaicGap) {
                        ForEach(0..<layout.columns, id: \.self) { column in
                            let index = row * layout.columns + column
                            if index < thumbnails.count {
                                eventCell(for: thumbnails[index])
                                    .frame(width: cell, height: cell)
                            } else {
                                Color(.systemBackground)
                                    .frame(width: cell, height: cell)
                            }
                        }
                    }
                }
            }
            .frame(width: gridWidth, height: gridHeight)
            .frame(width: geo.size.width, height: geo.size.height, alignment: .center)
        }
    }

    /// Square host for list rows so LazyVStack/List get a real width; mosaic uses `fittingMosaic`.
    private var listFittingMosaic: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay {
                fittingMosaic
            }
    }

    /// Compact near-square grids so N thumbnails fill the display without scrolling/overflow.
    private static func gridLayout(for count: Int) -> (columns: Int, rows: Int) {
        guard count > 0 else { return (1, 1) }
        switch count {
        case 1: return (1, 1)
        case 2: return (2, 1)
        case 3, 4: return (2, 2)
        default:
            let columns = max(2, Int(ceil(sqrt(Double(count)))))
            let rows = Int(ceil(Double(count) / Double(columns)))
            return (columns, rows)
        }
    }

    private static func cellSide(
        in size: CGSize,
        columns: Int,
        rows: Int,
        gap: CGFloat
    ) -> CGFloat {
        guard columns > 0, rows > 0, size.width > 0, size.height > 0 else { return 0 }
        let widthGaps = gap * CGFloat(max(columns - 1, 0))
        let heightGaps = gap * CGFloat(max(rows - 1, 0))
        let byWidth = (size.width - widthGaps) / CGFloat(columns)
        let byHeight = (size.height - heightGaps) / CGFloat(rows)
        return max(0, floor(min(byWidth, byHeight)))
    }

    @ViewBuilder
    private func eventCell(for thumbnail: EventSelectedThumbnail) -> some View {
        Group {
            switch thumbnail {
            case .item(let item):
                EventItemThumbnailView(
                    item: item,
                    clipsRounded: !fillsEdgeToEdge,
                    prefersWornImage: prefersWornImage
                )
            case .outfit(let outfit):
                EventOutfitThumbnailView(
                    outfit: outfit,
                    clipsRounded: !fillsEdgeToEdge,
                    prefersWornImage: prefersWornImage
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }
}

private struct EventSelectedItemsClipModifier: ViewModifier {
    let fillsEdgeToEdge: Bool

    func body(content: Content) -> some View {
        if fillsEdgeToEdge {
            content
        } else {
            content.clipShape(RoundedRectangle(cornerRadius: 4))
        }
    }
}

struct EventItemThumbnailView: View {
    let item: Item
    var clipsRounded: Bool = true
    var prefersWornImage: Bool = false

    private var displayImage: UIImage? {
        if prefersWornImage,
           let data = ItemPhotoStorage.wornPhoto(for: item)?.data,
           let worn = UIImage(data: data) {
            return worn
        }
        return item.calendarPreviewImage
    }

    var body: some View {
        ZStack {
            Color(.systemBackground)
            if let uiImage = displayImage {
                Image(uiImage: uiImage)
                    .resizable()
                    .aspectRatio(1, contentMode: .fill)
            } else {
                Color(.systemGray5)
                    .overlay(
                        Image(systemName: "photo")
                            .foregroundColor(.secondary)
                            .font(.caption)
                    )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .modifier(EventThumbnailRoundedClip(enabled: clipsRounded))
    }
}

struct EventOutfitThumbnailView: View {
    let outfit: Outfit
    var clipsRounded: Bool = true
    var prefersWornImage: Bool = false

    private var displayImage: UIImage? {
        if prefersWornImage,
           let data = outfit.wornImage,
           let worn = UIImage(data: data) {
            return worn
        }
        if let imageData = outfit.image, let uiImage = UIImage(data: imageData) {
            return uiImage
        }
        return nil
    }

    var body: some View {
        ZStack {
            // Opaque base so transparent collage pixels don’t show List/grouped gray behind.
            Color(.systemBackground)
            if let uiImage = displayImage {
                Image(uiImage: uiImage)
                    .resizable()
                    .aspectRatio(1, contentMode: .fill)
            } else {
                Color(.systemGray5)
                    .overlay(
                        Image(systemName: "photo")
                            .foregroundColor(.secondary)
                            .font(.caption)
                    )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .modifier(EventThumbnailRoundedClip(enabled: clipsRounded))
    }
}

private struct EventThumbnailRoundedClip: ViewModifier {
    let enabled: Bool

    func body(content: Content) -> some View {
        if enabled {
            content.clipShape(RoundedRectangle(cornerRadius: 4))
        } else {
            content
        }
    }
}

struct EventItemsSelectionSection: View {
    let items: [Item]
    var outfits: [Outfit] = []
    var isReadOnly: Bool = false
    let onTap: () -> Void

    private var thumbnails: [EventSelectedThumbnail] {
        outfits.map { .outfit($0) } + items.map { .item($0) }
    }

    private var selectionSummary: String {
        switch (items.count, outfits.count) {
        case (0, 0):
            return isReadOnly ? "No items or outfits" : "Add items or outfits"
        case let (itemCount, 0) where itemCount > 0:
            return "\(itemCount) item\(itemCount == 1 ? "" : "s") selected"
        case let (0, outfitCount) where outfitCount > 0:
            return "\(outfitCount) outfit\(outfitCount == 1 ? "" : "s") selected"
        default:
            return "\(items.count) item\(items.count == 1 ? "" : "s"), \(outfits.count) outfit\(outfits.count == 1 ? "" : "s")"
        }
    }

    var body: some View {
        Group {
            if isReadOnly {
                sectionContent(showsChevron: false)
            } else {
                Button(action: onTap) {
                    sectionContent(showsChevron: true)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func sectionContent(showsChevron: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: "tshirt")
                    .foregroundColor(.gray)
                    .frame(width: 22)

                Text(selectionSummary)
                    .foregroundColor(items.count + outfits.count > 0 ? .primary : .secondary)

                Spacer(minLength: 0)
            }

            if !thumbnails.isEmpty {
                HStack(alignment: .top, spacing: 12) {
                    Color.clear
                        .frame(width: 22)

                    EventSelectedItemsDisplayArea(thumbnails: thumbnails)
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .padding(.trailing, showsChevron ? 12 : 0)
        .overlay(alignment: .trailing) {
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
        .contentShape(Rectangle())
    }
}

// MARK: - Wearing worn add (Event Add / OOTD Add)

extension Outfit {
    var hasWornImageData: Bool {
        guard let wornImage, !wornImage.isEmpty else { return false }
        return true
    }
}

/// Empty worn hero for wearing flows — same CTA as `OutfitDetailView` worn placeholder.
struct EventWearingWornAddPlaceholder: View {
    var message: String = "Tap to add a photo of you wearing this outfit"
    let onTap: () -> Void

    var body: some View {
        Rectangle()
            .fill(Color(.secondarySystemBackground))
            .overlay {
                VStack(spacing: 10) {
                    Image(systemName: "person.crop.square.badge.camera")
                        .foregroundStyle(.secondary)
                        .font(.system(size: 40))
                    Text(message)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture(perform: onTap)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel("Add worn photo")
    }
}
