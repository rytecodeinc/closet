//
//  RedressEventsPickerSheet.swift
//  closet
//
//  Sheet listing recipient upcoming public/friends events + Outfit of the Day for Redress.
//

import SwiftUI

struct RedressEventsPickerSheet: View {
    let recipientId: UUID
    let selectedBinding: RedressEventBinding?
    let onSelect: (RedressEventBinding?) -> Void

    @EnvironmentObject private var supabaseService: SupabaseService
    @Environment(\.dismiss) private var dismiss

    @State private var events: [RedressTargetEvent] = []
    @State private var isLoading = true
    @State private var loadError: String?

    private var sheetEvents: [RedressTargetEvent] {
        // Synthetic OOTD first; hide duplicate real OOTD rows for the same day.
        let synthetic = events.filter(\.isSyntheticOotd)
        let rest = events.filter { event in
            guard !event.isSyntheticOotd else { return false }
            guard event.isOotd else { return true }
            return !synthetic.contains { syn in
                Self.isSameDay(syn.proposedDate, event.proposedDate)
            }
        }
        return synthetic + rest.sorted {
            ($0.startDate ?? .distantFuture) < ($1.startDate ?? .distantFuture)
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if isLoading {
                    ProgressView("Loading events…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let loadError {
                    Text(loadError)
                        .foregroundStyle(.red)
                        .font(.caption)
                        .padding()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if sheetEvents.isEmpty {
                    Text("No upcoming events")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List {
                        Button {
                            onSelect(nil)
                            dismiss()
                        } label: {
                            HStack(spacing: 12) {
                                Text("None")
                                    .font(.headline)
                                    .foregroundStyle(.primary)
                                Spacer(minLength: 0)
                                if isNoneSelected {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(Color.cayenne)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        ForEach(sheetEvents) { event in
                            Button {
                                onSelect(event.composeBinding)
                                dismiss()
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: event.isOotd || event.isSyntheticOotd ? "hanger" : "calendar")
                                        .foregroundStyle(.primary)
                                        .frame(width: 28)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(event.displayName)
                                            .font(.headline)
                                            .foregroundStyle(.primary)
                                        if let subtitle = dateSubtitle(for: event) {
                                            Text(subtitle)
                                                .font(.subheadline)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    Spacer(minLength: 0)
                                    if isSelected(event) {
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(Color.cayenne)
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("Events")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .task { await load() }
        }
    }

    private var isNoneSelected: Bool {
        selectedBinding?.isAttached != true
    }

    private func isSelected(_ event: RedressTargetEvent) -> Bool {
        guard let selectedBinding, selectedBinding.isAttached else { return false }
        let binding = event.composeBinding
        if binding.targetKind != selectedBinding.targetKind { return false }
        if binding.eventId != nil || selectedBinding.eventId != nil {
            return binding.eventId == selectedBinding.eventId
        }
        return Self.isSameDay(binding.proposedDate, selectedBinding.proposedDate)
    }

    private func dateSubtitle(for event: RedressTargetEvent) -> String? {
        guard let date = event.proposedDate ?? event.startDate else { return nil }
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        if let tzName = event.recipientTimezone, let tz = TimeZone(identifier: tzName) {
            formatter.timeZone = tz
        }
        return formatter.string(from: date)
    }

    private func load() async {
        await MainActor.run {
            isLoading = true
            loadError = nil
        }
        do {
            let fetched = try await supabaseService.fetchRedressTargetEvents(recipientId: recipientId)
            await MainActor.run {
                events = fetched
                isLoading = false
            }
        } catch {
            await MainActor.run {
                events = []
                loadError = error.localizedDescription
                isLoading = false
            }
        }
    }

    private static func isSameDay(_ a: Date?, _ b: Date?) -> Bool {
        guard let a, let b else { return a == nil && b == nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? TimeZone(abbreviation: "UTC")!
        return calendar.isDate(a, inSameDayAs: b)
    }
}
