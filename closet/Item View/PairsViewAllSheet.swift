import SwiftUI
import CoreData

struct PairsViewAllSheet: View {
    @ObservedObject var sourceItem: Item
    var showsWardrobePicker: Bool
    var initialSegment: PairItemSelectionView.PairSourceSegment
    var allowsUnpair: Bool
    let onSelect: (Item) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var segment: PairItemSelectionView.PairSourceSegment

    init(
        sourceItem: Item,
        showsWardrobePicker: Bool,
        initialSegment: PairItemSelectionView.PairSourceSegment,
        allowsUnpair: Bool,
        onSelect: @escaping (Item) -> Void
    ) {
        self.sourceItem = sourceItem
        self.showsWardrobePicker = showsWardrobePicker
        self.initialSegment = initialSegment
        self.allowsUnpair = allowsUnpair
        self.onSelect = onSelect
        _segment = State(initialValue: initialSegment)
    }

    private var hasPairs: Bool {
        guard let set = sourceItem.pairedItems as? Set<Item> else { return false }
        return set.contains { $0.isSoftDeleted != true }
    }

    var body: some View {
        PairItemSelectionView(
            item: sourceItem,
            pairSourceSegment: $segment,
            dismissesSheetOnSuccess: true,
            allowsUnpair: allowsUnpair,
            onUnpairComplete: nil,
            onPairSuccess: { dismiss() },
            onSelectPairedItem: onSelect,
            initialSheetTab: hasPairs ? .paired : .wardrobe
        )
        .onAppear {
            segment = initialSegment
        }
    }
}
