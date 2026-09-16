//
//  RedressReviewView.swift
//  closet
//
//  Recipient grid of pending Redress submissions for one event / OOTD.
//

import SwiftUI
import CoreData

struct RedressReviewView: View {
    @ObservedObject var event: Event
    @ObservedObject var tabBarHideState: TabBarHideState
    var backButtonTitle: String? = nil

    @Environment(\.managedObjectContext) private var viewContext
    @EnvironmentObject private var authSession: AuthSession
    @EnvironmentObject private var supabaseService: SupabaseService

    @State private var suggestions: [VisibleOutfitSuggestion] = []
    @State private var isLoading = true
    @State private var loadError: String?
    @State private var selectedPendingRedress: RedressDetailDestination?

    private let columns = [
        GridItem(.flexible(), spacing: 2),
        GridItem(.flexible(), spacing: 2),
        GridItem(.flexible(), spacing: 2)
    ]

    private var navigationTitleText: String {
        event.isOutfitOfTheDay ? "Redress OOTD" : "Redress Event"
    }

    var body: some View {
        Group {
            if isLoading && suggestions.isEmpty {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let loadError, suggestions.isEmpty {
                Text(loadError)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if suggestions.isEmpty {
                VStack(spacing: 12) {
                    Image("Redress.SFSymbol")
                        .resizable()
                        .renderingMode(.template)
                        .scaledToFit()
                        .frame(width: 36, height: 36)
                        .foregroundStyle(.secondary)
                    Text("No Redress yet")
                        .font(.headline)
                    Text("When friends Redress this \(event.isOutfitOfTheDay ? "day" : "event"), they’ll show up here.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 2) {
                        ForEach(suggestions) { suggestion in
                            Button {
                                openSuggestion(suggestion)
                            } label: {
                                RedressReviewGridCell(suggestion: suggestion)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(accessibilityLabel(for: suggestion))
                        }
                    }
                    .padding(.top, 2)
                }
            }
        }
        .background(Color(.systemBackground))
        .navigationTitle(navigationTitleText)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(tabBarHideState.shouldHideTabBar ? .hidden : .automatic, for: .tabBar)
        .onAppear { tabBarHideState.shouldHideTabBar = true }
        .navigationDestination(item: $selectedPendingRedress) { destination in
            RedressDetailView(
                recipientUserId: destination.recipientUserId,
                wardrobeId: destination.wardrobeId,
                suggestionSummary: destination.suggestionSummary,
                viewerRole: destination.viewerRole,
                onSuggestionResolved: {
                    selectedPendingRedress = nil
                    if let eventId = event.id {
                        supabaseService.invalidateRecipientOutfitSuggestionsForEventCache(eventId: eventId)
                    }
                    NotificationCenter.default.post(
                        name: Notification.Name("Closet.PendingRedressResolved"),
                        object: nil
                    )
                    Task { await loadSuggestions(forceRefresh: true) }
                },
                backButtonTitle: backButtonTitle ?? "Redress"
            )
            .toolbar(.hidden, for: .tabBar)
            .onAppear { tabBarHideState.shouldHideTabBar = true }
        }
        .task(id: event.id) {
            await loadSuggestions(forceRefresh: true)
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("Closet.PendingRedressResolved"))) { _ in
            Task { await loadSuggestions(forceRefresh: true) }
        }
    }

    private func accessibilityLabel(for suggestion: VisibleOutfitSuggestion) -> String {
        let name = suggestion.name?.trimmingCharacters(in: .whitespacesAndNewlines)
        let outfit = (name?.isEmpty == false) ? name! : "Redress"
        if let username = suggestion.suggesterUsername?.trimmingCharacters(in: .whitespacesAndNewlines),
           !username.isEmpty {
            return "\(outfit) from @\(username)"
        }
        return outfit
    }

    private func openSuggestion(_ suggestion: VisibleOutfitSuggestion) {
        guard let recipientUserId = authSession.userId,
              let wardrobeId = defaultClosetWardrobeId() else {
            return
        }
        selectedPendingRedress = RedressDetailDestination(
            recipientUserId: recipientUserId,
            wardrobeId: wardrobeId,
            suggestionSummary: suggestion.asGridOutfit(),
            viewerRole: .recipient
        )
    }

    private func defaultClosetWardrobeId() -> UUID? {
        guard let uid = authSession.userId?.uuidString else { return nil }
        return try? WardrobeBootstrap.fetchPrimaryWardrobe(
            forType: "closet",
            userIdString: uid,
            in: viewContext
        )?.id
    }

    @MainActor
    private func loadSuggestions(forceRefresh: Bool) async {
        guard let eventId = event.id else {
            suggestions = []
            isLoading = false
            loadError = "Event unavailable"
            return
        }
        if suggestions.isEmpty {
            isLoading = true
        }
        loadError = nil
        do {
            let fetched = try await supabaseService.fetchRecipientOutfitSuggestionsForEvent(
                eventId: eventId,
                forceRefresh: forceRefresh
            )
            suggestions = fetched
            isLoading = false
        } catch {
            if suggestions.isEmpty {
                loadError = error.localizedDescription
            }
            isLoading = false
        }
    }
}

private struct RedressReviewGridCell: View {
    let suggestion: VisibleOutfitSuggestion

    private var collageURL: URL? {
        guard let imageUrl = suggestion.imageUrl, let url = URL(string: imageUrl) else { return nil }
        return url
    }

    var body: some View {
        Color(red: 247 / 255, green: 247 / 255, blue: 247 / 255)
            .overlay {
                if let url = collageURL {
                    AsyncImage(url: url) { phase in
                        switch phase {
                        case .success(let image):
                            image.resizable().scaledToFill()
                        case .failure:
                            Image(systemName: "photo").foregroundStyle(.secondary)
                        default:
                            ProgressView()
                        }
                    }
                } else {
                    Image(systemName: "photo").foregroundStyle(.secondary)
                }
            }
            .overlay(alignment: .topLeading) {
                if let profile = suggestion.suggesterProfile {
                    RedressSuggesterAvatarBadge(profile: profile)
                        .padding(6)
                }
            }
            .clipped()
            .aspectRatio(1, contentMode: .fit)
    }
}
