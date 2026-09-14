//
//  EventWardrobeOptionCellChrome.swift
//  closet
//
//  Shared Deciding-option overlays (menu + local reaction UI).
//  Reactions are UI-only until options sync + reaction backend ship.
//

import SwiftUI

enum WardrobeIntentMode: String, CaseIterable, Identifiable {
    case wearing
    case deciding

    var id: String { rawValue }

    var title: String {
        switch self {
        case .wearing: return "Wearing"
        case .deciding: return "Deciding"
        }
    }
}

/// Preset reactions for a wardrobe option (one per user; replaceable / clearable).
enum EventWardrobeOptionReactionKind: String, CaseIterable, Identifiable {
    case heart
    case thumbsUp
    case thumbsDown

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .heart: return "heart.fill"
        case .thumbsUp: return "hand.thumbsup.fill"
        case .thumbsDown: return "hand.thumbsdown.fill"
        }
    }

    var accessibilityLabel: String {
        switch self {
        case .heart: return "Love"
        case .thumbsUp: return "Thumbs up"
        case .thumbsDown: return "Thumbs down"
        }
    }
}

/// Reaction control: smile / selected reaction; expands radially or in a horizontal row.
/// Counts for each kind sit in a VStack above the trigger (`count` then icon per row).
struct EventWardrobeOptionReactionControl: View {
    enum Anchor {
        /// Bottom-trailing; arc opens up and left.
        case bottomTrailing
        /// Bottom-leading; arc opens up and right.
        case bottomLeading
    }

    enum ExpansionStyle {
        case radial
        /// Trigger on the leading side; presets expand to the right in a row.
        case horizontalTrailing
    }

    let selected: EventWardrobeOptionReactionKind?
    let isExpanded: Bool
    /// Aggregate tallies per kind. When empty, shows `1` for `selected` if set (local stub).
    var counts: [EventWardrobeOptionReactionKind: Int] = [:]
    var anchor: Anchor = .bottomTrailing
    var expansionStyle: ExpansionStyle = .radial
    let onToggleExpanded: () -> Void
    let onSelect: (EventWardrobeOptionReactionKind?) -> Void

    private let triggerSize: CGFloat = 34
    private let optionSize: CGFloat = 30
    private let radius: CGFloat = 48

    private var layoutExtent: CGFloat {
        isExpanded ? radius + optionSize / 2 + triggerSize / 2 : triggerSize
    }

    private var optionCenterOffset: CGFloat {
        (triggerSize - optionSize) / 2
    }

    private var stackAlignment: Alignment {
        switch anchor {
        case .bottomTrailing: return .bottomTrailing
        case .bottomLeading: return .bottomLeading
        }
    }

    private var countsColumnAlignment: HorizontalAlignment {
        switch anchor {
        case .bottomTrailing: return .trailing
        case .bottomLeading: return .leading
        }
    }

    private var countRows: [(kind: EventWardrobeOptionReactionKind, count: Int)] {
        let source: [EventWardrobeOptionReactionKind: Int]
        if counts.isEmpty {
            if let selected {
                source = [selected: 1]
            } else {
                source = [:]
            }
        } else {
            source = counts
        }
        return EventWardrobeOptionReactionKind.allCases.compactMap { kind in
            let value = source[kind] ?? 0
            guard value > 0 else { return nil }
            return (kind, value)
        }
    }

    var body: some View {
        VStack(alignment: countsColumnAlignment, spacing: 4) {
            countStack

            Group {
                switch expansionStyle {
                case .radial:
                    radialBody
                case .horizontalTrailing:
                    horizontalTrailingBody
                }
            }
        }
        .animation(.spring(response: 0.34, dampingFraction: 0.72), value: isExpanded)
        .animation(.easeInOut(duration: 0.2), value: countRows.map(\.kind.id))
    }

    @ViewBuilder
    private var countStack: some View {
        let rows = countRows
        if !rows.isEmpty {
            VStack(alignment: countsColumnAlignment, spacing: 2) {
                ForEach(rows, id: \.kind.id) { row in
                    HStack(spacing: 3) {
                        Text("\(row.count)")
                            .font(.caption2.weight(.semibold))
                            .monospacedDigit()
                        Image(systemName: row.kind.systemImage)
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(.primary)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(row.count) \(row.kind.accessibilityLabel)")
                }
            }
            .padding(.horizontal, 6)
        }
    }

    private var horizontalTrailingBody: some View {
        HStack(alignment: .center, spacing: 6) {
            triggerButton

            if isExpanded {
                ForEach(EventWardrobeOptionReactionKind.allCases) { kind in
                    reactionOptionButton(kind)
                        .transition(.scale.combined(with: .opacity))
                }
            }
        }
        // Horizontal only so the row shares the same vertical center as nearby controls (e.g. worn picker).
        .padding(.horizontal, 6)
    }

    private var radialBody: some View {
        ZStack(alignment: stackAlignment) {
            ForEach(Array(EventWardrobeOptionReactionKind.allCases.enumerated()), id: \.element.id) { index, kind in
                let angle = radialAngle(index: index, count: EventWardrobeOptionReactionKind.allCases.count)
                reactionOptionButton(kind)
                    .offset(optionOffset(angle: angle))
                    .opacity(isExpanded ? 1 : 0)
                    .scaleEffect(isExpanded ? 1 : 0.15)
                    .allowsHitTesting(isExpanded)
                    .accessibilityHidden(!isExpanded)
            }

            triggerButton
        }
        .frame(width: layoutExtent, height: layoutExtent, alignment: stackAlignment)
        .padding(6)
    }

    private var triggerButton: some View {
        Button(action: onToggleExpanded) {
            Image(systemName: isExpanded ? "xmark" : (selected?.systemImage ?? "face.smiling"))
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(isExpanded ? Color.white : Color.primary)
                .frame(width: triggerSize, height: triggerSize)
                .background(
                    Circle().fill(isExpanded ? Color.red : Color(.secondarySystemBackground))
                )
                .overlay(
                    Circle()
                        .strokeBorder(Color.white, lineWidth: 2)
                )
                .shadow(color: .black.opacity(0.2), radius: 3, y: 1)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            isExpanded
                ? "Close reactions"
                : (selected.map { "Reaction \($0.accessibilityLabel)" } ?? "React to option")
        )
        .accessibilityHint(isExpanded ? "Dismisses reaction choices" : "Shows reaction choices")
    }

    private func reactionOptionButton(_ kind: EventWardrobeOptionReactionKind) -> some View {
        Button {
            onSelect(kind == selected ? nil : kind)
        } label: {
            Image(systemName: kind.systemImage)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: optionSize, height: optionSize)
                .background(
                    Circle().fill(
                        kind == selected ? Color.accentColor : Color.primary.opacity(0.82)
                    )
                )
                .overlay(
                    Circle()
                        .strokeBorder(Color.white, lineWidth: 2)
                )
                .shadow(color: .black.opacity(0.22), radius: 3, y: 1)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(kind.accessibilityLabel)
        .accessibilityAddTraits(kind == selected ? .isSelected : [])
    }

    private func optionOffset(angle: Double) -> CGSize {
        let expandedX = isExpanded ? CGFloat(cos(angle)) * radius : 0
        let expandedY = isExpanded ? -CGFloat(sin(angle)) * radius : 0
        switch anchor {
        case .bottomTrailing:
            return CGSize(width: -optionCenterOffset + expandedX, height: -optionCenterOffset + expandedY)
        case .bottomLeading:
            return CGSize(width: optionCenterOffset + expandedX, height: -optionCenterOffset + expandedY)
        }
    }

    /// Trailing anchor: up (`π/2`) → left (`π`). Leading anchor: up (`π/2`) → right (`0`).
    private func radialAngle(index: Int, count: Int) -> Double {
        guard count > 1 else { return .pi / 2 }
        let t = Double(index) / Double(count - 1)
        switch anchor {
        case .bottomTrailing:
            return (.pi / 2) + (.pi / 2) * t
        case .bottomLeading:
            return (.pi / 2) * (1 - t)
        }
    }
}

/// Letter badge for a Deciding option slot (A–D). Tap selects the option to wear.
struct EventWardrobeOptionLetterBadge: View {
    let letter: String
    var isSelected: Bool = false
    var action: (() -> Void)? = nil

    private var idleBackground: Color {
        switch letter.uppercased() {
        case "A": Color.pink.opacity(0.28)
        case "B": Color.green.opacity(0.28)
        case "C": Color.purple.opacity(0.28)
        case "D": Color.blue.opacity(0.28)
        default: Color.secondary.opacity(0.18)
        }
    }

    var body: some View {
        let label = Text(letter)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(isSelected ? Color.white : Color.primary)
            .frame(width: 22, height: 22)
            .background {
                if isSelected {
                    Circle().fill(Color.cayenne.gradient)
                } else {
                    Circle().fill(idleBackground)
                }
            }
            .padding(6)
            .contentShape(Rectangle())

        if let action {
            Button(action: action) {
                label
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Wear Option \(letter)")
            .accessibilityAddTraits(isSelected ? .isSelected : [])
        } else {
            label
                .accessibilityLabel("Option \(letter)")
        }
    }
}

/// Top-trailing control to remove a filled wardrobe slot (option or wearing look).
struct EventWardrobeOptionRemoveButton: View {
    var accessibilityLabel: String = "Remove option"
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(.red)
                .padding(8)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
    }
}
