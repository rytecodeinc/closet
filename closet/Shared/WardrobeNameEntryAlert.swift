//
//  WardrobeNameEntryAlert.swift
//  closet
//

import SwiftUI
import UIKit

/// Name dialog for creating a closet or wishlist. Stays up when Save is tapped with an invalid name.
struct WardrobeNameEntryAlert: View {
    let title: String
    let placeholder: String
    @Binding var name: String
    /// Shown in red under the field. Nil hides the line.
    let errorMessage: String?
    let onCancel: () -> Void
    let onSave: () -> Void

    @FocusState private var isFieldFocused: Bool
    @State private var keyboardOverlap: CGFloat = 0

    var body: some View {
        ZStack {
            Color.black.opacity(0.35)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                Text(title)
                    .font(.headline)
                    .multilineTextAlignment(.center)
                    .padding(.top, 18)
                    .padding(.horizontal, 16)

                TextField(placeholder, text: $name)
                    .textInputAutocapitalization(.words)
                    .textFieldStyle(.roundedBorder)
                    .focused($isFieldFocused)
                    .submitLabel(.done)
                    .onSubmit(onSave)
                    .padding(.top, 14)
                    .padding(.horizontal, 16)

                if let errorMessage, !errorMessage.isEmpty {
                    Text(errorMessage)
                        .font(.footnote)
                        .foregroundStyle(Color.red)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.top, 6)
                        .padding(.horizontal, 16)
                }

                Divider()
                    .padding(.top, 16)

                HStack(spacing: 0) {
                    dialogButton("Cancel", weight: .regular, action: onCancel)
                    Rectangle()
                        .fill(Color(uiColor: .separator))
                        .frame(width: 0.5)
                    dialogButton("Save", weight: .semibold, action: onSave)
                }
                .frame(height: 44)
            }
            .frame(maxWidth: 300)
            .background(Color(uiColor: .systemBackground))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .shadow(color: .black.opacity(0.2), radius: 20, y: 8)
            .padding(.horizontal, 36)
            .padding(.bottom, keyboardOverlap)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            GeometryReader { proxy in
                Color.clear
                    .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { notification in
                        guard let frame = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
                        let overlap = max(0, proxy.frame(in: .global).maxY - frame.minY)
                        let duration = notification.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double ?? 0.25
                        withAnimation(.easeOut(duration: duration)) {
                            keyboardOverlap = overlap
                        }
                    }
            }
        }
        .onAppear { isFieldFocused = true }
    }

    private func dialogButton(_ title: String, weight: Font.Weight, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.body.weight(weight))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.accentColor)
    }
}
