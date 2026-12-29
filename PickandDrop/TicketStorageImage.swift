//
//  TicketStorageImage.swift
//  PickandDrop
//
//  Created by Ronald Thayer Jr on 12/29/26.
//

import SwiftUI
import UIKit

struct TicketStorageImage: View {

    let path: String

    @State private var image: UIImage?
    @State private var isLoading = true
    @State private var errorMessage: String?

    var body: some View {

        Group {

            if let image {

                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()

            } else if isLoading {

                VStack(spacing: 12) {

                    ProgressView()

                    Text("Loading Ticket...")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

            } else {

                VStack(spacing: 14) {

                    Image(systemName: "photo.badge.exclamationmark")
                        .font(.largeTitle)
                        .foregroundStyle(.orange)

                    Text("Unable to Load Ticket")
                        .font(.headline)

                    Text(errorMessage ?? "Picture unavailable.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)

                    Button("Try Again") {

                        Task {
                            await loadImage()
                        }
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding()
            }
        }
        .task(id: path) {
            await loadImage()
        }
    }

    @MainActor
    private func loadImage() async {

        isLoading = true
        errorMessage = nil
        image = nil

        defer {
            isLoading = false
        }

        do {

            let data =
                try await TicketPhotoStorageManager.shared
                    .downloadTicket(path: path)

            guard let loadedImage = UIImage(data: data)
            else {

                errorMessage =
                    "The ticket picture could not be opened."

                return
            }

            image = loadedImage

        } catch {

            errorMessage = error.localizedDescription

            print(
                "❌ Ticket image load failed:",
                error
            )
        }
    }
}
