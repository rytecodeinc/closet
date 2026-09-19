//
//  SetOutfitSeasonView.swift
//  closet
//

import SwiftUI
import CoreData

struct SetOutfitSeasonView: View {
    @ObservedObject var outfit: Outfit
    @Environment(\.managedObjectContext) private var viewContext
    @EnvironmentObject private var authSession: AuthSession
    @EnvironmentObject private var syncService: SyncService

    @State private var selectedSeasonNames: Set<String> = []

    private var referenceUserId: String? {
        effectiveReferenceDataUserId(signedInUserId: authSession.userId, entityUserId: outfit.userId)
    }

    var body: some View {
        Section(header: SelectionHeader(title: "Select Season")) {
            SeasonListView(selectedSeasonNames: $selectedSeasonNames, userId: referenceUserId)
        }
        .onAppear {
            if let seasons = outfit.seasons as? Set<Season> {
                selectedSeasonNames = Set(seasons.compactMap { $0.name })
            }
        }
        .onDisappear {
            applySeasonSelectionToOutfit()
        }
        .presentationDetents([.medium, .large])
    }

    private func applySeasonSelectionToOutfit() {
        if let existingSeasons = outfit.seasons as? Set<Season> {
            for season in existingSeasons {
                if !selectedSeasonNames.contains(season.name ?? "") {
                    outfit.removeFromSeasons(season)
                }
            }
        }

        for name in selectedSeasonNames {
            let alreadyAssigned = (outfit.seasons as? Set<Season>)?.contains { $0.name == name } ?? false
            if !alreadyAssigned {
                let season = fetchOrCreateSeason(named: name)
                outfit.addToSeasons(season)
            }
        }

        setUpdatedAt(outfit)

        if viewContext.parent == nil {
            do {
                try viewContext.save()
                syncService.syncOutfitIfNeeded(outfit)
            } catch {
                print("❌ Failed to save outfit seasons: \(error.localizedDescription)")
            }
        }
    }

    private func fetchOrCreateSeason(named name: String) -> Season {
        let request: NSFetchRequest<Season> = Season.fetchRequest()
        if let uid = referenceUserId, !uid.isEmpty {
            request.predicate = NSPredicate(format: "name ==[c] %@ AND userId == %@", name, uid)
        } else {
            request.predicate = NSPredicate(format: "name ==[c] %@", name)
        }
        do {
            if let match = try viewContext.fetch(request).first {
                return match
            }
        } catch {
            print("❌ Fetch error: \(error)")
        }

        let newSeason = Season(context: viewContext)
        newSeason.name = name
        newSeason.id = UUID()
        newSeason.isVisible = true
        newSeason.userId = referenceUserId ?? outfit.userId
        return newSeason
    }
}
