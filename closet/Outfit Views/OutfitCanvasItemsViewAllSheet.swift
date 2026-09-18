import SwiftUI
import CoreData

struct OutfitCanvasItemsViewAllSheet: View {
    let items: [Item]
    var showsWardrobePicker: Bool
    var initialSegment: PairItemSelectionView.PairSourceSegment
    let wardrobeType: String
    let lockWardrobeSource: Bool
    var initialWardrobe: Wardrobe?
    let isOnCanvas: (Item) -> Bool
    let onSelect: (Item) -> Void
    let onRemove: (Item) -> Void
    let onAddItem: (Item) -> Void
    let onRemoveFromCanvas: (Item) -> Void

    @State private var segment: PairItemSelectionView.PairSourceSegment

    init(
        items: [Item],
        showsWardrobePicker: Bool,
        initialSegment: PairItemSelectionView.PairSourceSegment,
        wardrobeType: String,
        lockWardrobeSource: Bool,
        initialWardrobe: Wardrobe? = nil,
        isOnCanvas: @escaping (Item) -> Bool,
        onSelect: @escaping (Item) -> Void,
        onRemove: @escaping (Item) -> Void,
        onAddItem: @escaping (Item) -> Void,
        onRemoveFromCanvas: @escaping (Item) -> Void
    ) {
        self.items = items
        self.showsWardrobePicker = showsWardrobePicker
        self.initialSegment = initialSegment
        self.wardrobeType = wardrobeType
        self.lockWardrobeSource = lockWardrobeSource
        self.initialWardrobe = initialWardrobe
        self.isOnCanvas = isOnCanvas
        self.onSelect = onSelect
        self.onRemove = onRemove
        self.onAddItem = onAddItem
        self.onRemoveFromCanvas = onRemoveFromCanvas
        _segment = State(initialValue: initialSegment)
    }

    private var itemTypeSegmentBinding: Binding<OutfitItemTypeSegment> {
        Binding(
            get: { OutfitItemTypeSegment(pairSourceSegment: segment) },
            set: { segment = $0 == .wishlist ? .wishlist : .closet }
        )
    }

    var body: some View {
        NavigationStack {
            OutfitItemSelectionView(
                wardrobeType: wardrobeType,
                lockWardrobeSource: lockWardrobeSource,
                initialWardrobe: initialWardrobe,
                itemTypeSegment: itemTypeSegmentBinding,
                isOnCanvas: isOnCanvas,
                canvasItemCount: items.count,
                canvasItems: items,
                onAddItem: onAddItem,
                onRemoveFromCanvas: onRemoveFromCanvas,
                onSelectCanvasItem: onSelect,
                initialSheetTab: items.isEmpty ? .wardrobe : .added
            )
        }
        .onAppear {
            segment = initialSegment
        }
    }
}
