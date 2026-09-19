//
//  PublicUserProfileAvatarView.swift
//  closet
//
//  Circular avatar for public profiles: remote image when `avatarUrl` is set.
//  Uses memory + disk cache (see ProfileAvatarImageCache); gray placeholder when unknown.
//

import SwiftUI
import UIKit

struct PublicUserProfileAvatarView: View {
    let profile: PublicUserProfile
    var size: CGFloat = 44

    @State private var remoteImage: UIImage?
    @State private var loadedRemoteURLString: String?
    @State private var isLoadingRemote = false

    var body: some View {
        Group {
            if let image = displayedImage {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else if isLoadingRemote {
                grayPlaceholder
                    .overlay { ProgressView().scaleEffect(0.7) }
            } else {
                grayPlaceholder
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .task(id: remoteLoadToken) {
            await loadRemoteImageIfNeeded()
        }
    }

    /// Local file → in-state → memory/disk for URL → last-known for userId (no initials flash).
    private var displayedImage: UIImage? {
        if let resolvedLocalImage { return resolvedLocalImage }
        if let remoteImage { return remoteImage }
        if let urlKey = resolvedRemoteURL?.absoluteString,
           let cached = ProfileAvatarImageCache.image(for: urlKey) {
            return cached
        }
        return ProfileAvatarImageCache.image(forUserId: profile.userId)
    }

    private var remoteLoadToken: String {
        "\(profile.userId.uuidString)|\(resolvedRemoteURL?.absoluteString ?? "")"
    }

    private var resolvedLocalImage: UIImage? {
        // Cloud HTTPS URLs must win over any leftover on-disk TestFlight/local file.
        if let url = resolvedStoredURL, !url.isFileURL {
            return nil
        }
        if let url = resolvedStoredURL, url.isFileURL,
           let image = UIImage(contentsOfFile: url.path) {
            return image
        }
        // No stored URL: allow local-only avatar (TestFlight / offline).
        if resolvedStoredURL == nil,
           ProfileAvatarLocalStorage.hasSavedAvatar(userId: profile.userId) {
            let path = ProfileAvatarLocalStorage.fileURL(for: profile.userId).path
            return UIImage(contentsOfFile: path)
        }
        return nil
    }

    /// HTTPS (or other remote) URL — never a missing `file://` path.
    private var resolvedRemoteURL: URL? {
        guard let url = resolvedStoredURL, !url.isFileURL else { return nil }
        return url
    }

    private var resolvedStoredURL: URL? {
        guard let raw = profile.avatarUrl?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else { return nil }
        return URL(string: raw)
    }

    @MainActor
    private func loadRemoteImageIfNeeded() async {
        if let local = resolvedLocalImage {
            remoteImage = local
            isLoadingRemote = false
            return
        }

        guard let url = resolvedRemoteURL else {
            // No remote URL: still surface last-known disk/memory face if we have one.
            if remoteImage == nil, let last = ProfileAvatarImageCache.image(forUserId: profile.userId) {
                remoteImage = last
            }
            isLoadingRemote = false
            return
        }

        let urlKey = url.absoluteString
        if loadedRemoteURLString == urlKey, remoteImage != nil {
            return
        }

        // Exact URL hit (memory or disk).
        if let cached = ProfileAvatarImageCache.image(for: urlKey) {
            remoteImage = cached
            loadedRemoteURLString = urlKey
            isLoadingRemote = false
            return
        }

        // Different URL / cold: keep last-known for this user while fetching (no blank/initials).
        if remoteImage == nil, let lastKnown = ProfileAvatarImageCache.image(forUserId: profile.userId) {
            remoteImage = lastKnown
        }

        isLoadingRemote = remoteImage == nil
        defer { isLoadingRemote = false }

        do {
            var request = URLRequest(url: url)
            // Prefer URLSession cache; uploads use unique `?v=` so new photos still refresh.
            request.cachePolicy = .returnCacheDataElseLoad
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse,
                  (200...299).contains(http.statusCode),
                  let image = UIImage(data: data) else {
                return
            }
            let etag = http.value(forHTTPHeaderField: "ETag")
            ProfileAvatarImageCache.store(
                image,
                jpegData: data,
                for: urlKey,
                userId: profile.userId,
                etag: etag
            )
            remoteImage = image
            loadedRemoteURLString = urlKey
        } catch {
            // Keep last-known / gray placeholder on failure.
        }
    }

    private var grayPlaceholder: some View {
        Circle()
            .fill(Color(.systemGray5))
    }
}
