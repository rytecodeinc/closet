//
//  RedressTargetEvent.swift
//  closet
//
//  Visible upcoming events (and synthetic Outfit of the Day) for Redress targeting.
//

import Foundation

enum RedressTargetKind: String, Codable, Equatable {
    case none
    case event
    case ootd
}

enum RedressAcceptOutcome: String, Codable, Equatable {
    case closet
    case wearing
    case replaceWearing = "replace_wearing"
    case option
    case ootd
    case replaceOotd = "replace_ootd"
}

/// Row from `get_redress_target_events`.
struct RedressTargetEvent: Identifiable, Equatable, Hashable, Decodable {
    let eventId: UUID?
    let name: String?
    let theme: String?
    let visibility: String?
    let startDate: Date?
    let endDate: Date?
    let hasWearingWardrobe: Bool
    let isOotd: Bool
    let isSyntheticOotd: Bool
    let proposedDate: Date?
    let recipientTimezone: String?
    /// Viewer already has a pending Redress suggestion for this event / OOTD day.
    let hasViewerPendingSuggestion: Bool

    enum CodingKeys: String, CodingKey {
        case eventId = "event_id"
        case name
        case theme
        case visibility
        case startDate = "start_date"
        case endDate = "end_date"
        case hasWearingWardrobe = "has_wearing_wardrobe"
        case isOotd = "is_ootd"
        case isSyntheticOotd = "is_synthetic_ootd"
        case proposedDate = "proposed_date"
        case recipientTimezone = "recipient_timezone"
        case hasViewerPendingSuggestion = "has_viewer_pending_suggestion"
    }

    init(
        eventId: UUID?,
        name: String?,
        theme: String?,
        visibility: String?,
        startDate: Date?,
        endDate: Date?,
        hasWearingWardrobe: Bool,
        isOotd: Bool,
        isSyntheticOotd: Bool,
        proposedDate: Date?,
        recipientTimezone: String?,
        hasViewerPendingSuggestion: Bool = false
    ) {
        self.eventId = eventId
        self.name = name
        self.theme = theme
        self.visibility = visibility
        self.startDate = startDate
        self.endDate = endDate
        self.hasWearingWardrobe = hasWearingWardrobe
        self.isOotd = isOotd
        self.isSyntheticOotd = isSyntheticOotd
        self.proposedDate = proposedDate
        self.recipientTimezone = recipientTimezone
        self.hasViewerPendingSuggestion = hasViewerPendingSuggestion
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        eventId = try c.decodeIfPresent(UUID.self, forKey: .eventId)
        name = try c.decodeIfPresent(String.self, forKey: .name)
        theme = try c.decodeIfPresent(String.self, forKey: .theme)
        visibility = try c.decodeIfPresent(String.self, forKey: .visibility)
        startDate = try c.decodeIfPresent(Date.self, forKey: .startDate)
        endDate = try c.decodeIfPresent(Date.self, forKey: .endDate)
        hasWearingWardrobe = try c.decodeIfPresent(Bool.self, forKey: .hasWearingWardrobe) ?? false
        isOotd = try c.decodeIfPresent(Bool.self, forKey: .isOotd) ?? false
        isSyntheticOotd = try c.decodeIfPresent(Bool.self, forKey: .isSyntheticOotd) ?? false
        proposedDate = try c.decodeIfPresent(Date.self, forKey: .proposedDate)
        recipientTimezone = try c.decodeIfPresent(String.self, forKey: .recipientTimezone)
        hasViewerPendingSuggestion = try c.decodeIfPresent(Bool.self, forKey: .hasViewerPendingSuggestion) ?? false
    }

    var id: String {
        if isSyntheticOotd {
            let day = proposedDate.map { Self.dayFormatter.string(from: $0) } ?? "ootd"
            return "synthetic-ootd-\(day)"
        }
        return eventId?.uuidString ?? "unknown"
    }

    var displayName: String {
        if isSyntheticOotd || isOotd {
            return "Outfit of the Day"
        }
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? "Untitled event" : trimmed
    }

    var targetKind: RedressTargetKind {
        if isSyntheticOotd || isOotd { return .ootd }
        return .event
    }

    /// Bindings used when composing / sending Redress.
    var composeBinding: RedressEventBinding {
        RedressEventBinding(
            eventId: eventId,
            proposedDate: proposedDate,
            targetKind: targetKind,
            displayName: displayName,
            hasWearingWardrobe: hasWearingWardrobe
        )
    }

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
}

/// Optional event / OOTD attachment carried through Redress compose.
struct RedressEventBinding: Equatable, Hashable {
    var eventId: UUID?
    var proposedDate: Date?
    var targetKind: RedressTargetKind
    var displayName: String
    var hasWearingWardrobe: Bool

    static let none = RedressEventBinding(
        eventId: nil,
        proposedDate: nil,
        targetKind: .none,
        displayName: "",
        hasWearingWardrobe: false
    )

    var isAttached: Bool { targetKind != .none }

    var selectRowLabel: String {
        guard isAttached else { return "Select" }
        return displayName
    }

    var proposedDateString: String? {
        guard let proposedDate else { return nil }
        return Self.dayFormatter.string(from: proposedDate)
    }

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
}
