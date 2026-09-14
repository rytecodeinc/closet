//
//  ShareAddDestinationSheet.swift
//  closet
//
//  Modal destination chooser after Safari / share-extension add-item deep links.
//  URL shares use Link Presentation (LPMetadataProvider + LPLinkView) — same rich-link
//  path as WWDC19 “Embedding and Sharing Visually Rich Links”.
//

import LinkPresentation
import SwiftUI
import UIKit

/// Preview payload handed from the chooser into `ItemAddView` (avoids a second network scrape).
struct ShareAddPreview: Equatable {
    var title: String?
    var image: UIImage?

    var hasContent: Bool { title != nil || image != nil }

    static func == (lhs: ShareAddPreview, rhs: ShareAddPreview) -> Bool {
        lhs.title == rhs.title && (lhs.image != nil) == (rhs.image != nil)
    }
}

struct ShareAddDestinationSheet: View {
    let image: UIImage?
    let url: URL?
    let onAddToCloset: (ShareAddPreview) -> Void
    let onAddToWishlist: (ShareAddPreview) -> Void
    let onCancel: () -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var linkMetadata: LPLinkMetadata?
    @State private var preview = ShareAddPreview()
    @State private var isFetchingPreview = false
    @State private var fetchFailed = false
    @State private var fittedHeight: CGFloat = 320

    private var handoffPreview: ShareAddPreview {
        ShareAddPreview(
            title: preview.title,
            image: preview.image ?? image
        )
    }

    var body: some View {
        VStack(spacing: 20) {
            Text("Add Item")
                .font(.headline)

            previewCard

            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    Button {
                        onAddToCloset(handoffPreview)
                        dismiss()
                    } label: {
                        Text("Add to Closet")
                            .fontWeight(.semibold)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)

                    Button {
                        onAddToWishlist(handoffPreview)
                        dismiss()
                    } label: {
                        Text("Add to Wishlist")
                            .fontWeight(.semibold)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }

                Button("Cancel", role: .cancel) {
                    onCancel()
                    dismiss()
                }
                .padding(.top, 4)
            }
            .padding(.horizontal, 4)
        }
        .padding(.horizontal, 24)
        .padding(.top, 28)
        .padding(.bottom, 20)
        .frame(maxWidth: .infinity)
        .background(Color(.systemBackground))
        .background {
            GeometryReader { proxy in
                Color.clear
                    .preference(key: ShareAddSheetHeightKey.self, value: proxy.size.height)
            }
        }
        .onPreferenceChange(ShareAddSheetHeightKey.self) { height in
            guard height > 0, abs(height - fittedHeight) > 0.5 else { return }
            fittedHeight = height
        }
        .presentationDetents([.height(fittedHeight)])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(20)
        .task(id: url?.absoluteString) {
            await fetchLinkMetadataIfNeeded()
        }
    }

    @ViewBuilder
    private var previewCard: some View {
        if let url {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color(.secondarySystemBackground))

                if let linkMetadata {
                    RichLinkPreview(metadata: linkMetadata)
                } else if isFetchingPreview {
                    ProgressView()
                } else if let fallback = preview.image ?? image {
                    Image(uiImage: fallback)
                        .resizable()
                        .scaledToFill()
                } else {
                    Image(systemName: fetchFailed ? "link.badge.exclamationmark" : "link")
                        .font(.system(size: 36, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 160)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color(.separator).opacity(0.35), lineWidth: 0.5)
            }
            .id(url.absoluteString)
        } else if let image {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: 160, height: 160)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color(.separator).opacity(0.35), lineWidth: 0.5)
                }
        } else {
            Image(systemName: "photo")
                .font(.system(size: 36, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 160, height: 160)
                .background(Color(.secondarySystemBackground))
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    private func fetchLinkMetadataIfNeeded() async {
        guard let url else {
            if let image {
                await MainActor.run { preview = ShareAddPreview(title: nil, image: image) }
            }
            return
        }
        isFetchingPreview = true
        fetchFailed = false
        defer { isFetchingPreview = false }

        do {
            // One fetch per provider instance (Apple requirement).
            let provider = LPMetadataProvider()
            let metadata = try await provider.startFetchingMetadata(for: url)
            // Load image providers immediately — file-backed providers can be invalidated after fetch.
            let loadedImage = await Self.loadPreviewImage(from: metadata)
            let title = metadata.title?.trimmingCharacters(in: .whitespacesAndNewlines)
            await MainActor.run {
                linkMetadata = metadata
                preview = ShareAddPreview(
                    title: (title?.isEmpty == false) ? title : nil,
                    image: loadedImage
                )
            }
        } catch {
            print("⚠️ ShareAddDestinationSheet: LPMetadataProvider failed: \(error.localizedDescription)")
            await MainActor.run { fetchFailed = true }
        }
    }

    private static func loadPreviewImage(from metadata: LPLinkMetadata) async -> UIImage? {
        if let image = await loadUIImage(from: metadata.imageProvider) {
            return image
        }
        return await loadUIImage(from: metadata.iconProvider)
    }

    private static func loadUIImage(from provider: NSItemProvider?) async -> UIImage? {
        guard let provider, provider.canLoadObject(ofClass: UIImage.self) else { return nil }
        return await withCheckedContinuation { continuation in
            provider.loadObject(ofClass: UIImage.self) { object, _ in
                continuation.resume(returning: object as? UIImage)
            }
        }
    }
}

// MARK: - Link Presentation bridge

private struct ShareAddSheetHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// System rich-link card from [WWDC19 Embedding and Sharing Visually Rich Links](https://developer.apple.com/videos/play/wwdc2019/262/).
private struct RichLinkPreview: UIViewRepresentable {
    let metadata: LPLinkMetadata

    func makeUIView(context: Context) -> SizedLPLinkView {
        let view = SizedLPLinkView(metadata: metadata)
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        return view
    }

    func updateUIView(_ uiView: SizedLPLinkView, context: Context) {
        uiView.metadata = metadata
    }
}

/// `LPLinkView` with a fixed intrinsic size so SwiftUI framing is predictable in the sheet.
private final class SizedLPLinkView: LPLinkView {
    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: 160)
    }
}
