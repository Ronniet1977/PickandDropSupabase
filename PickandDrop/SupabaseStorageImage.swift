import SwiftUI
import UIKit

struct SupabaseStorageImage: View {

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

                ProgressView("Loading receipt...")

            } else {

                VStack(spacing: 12) {

                    Image(systemName: "photo.badge.exclamationmark")
                        .font(.largeTitle)
                        .foregroundStyle(.secondary)

                    Text(errorMessage ?? "Receipt unavailable")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)

                    Button {

                        Task {
                            await loadImage()
                        }

                    } label: {

                        Label(
                            "Try Again",
                            systemImage: "arrow.clockwise"
                        )
                    }
                    .buttonStyle(.bordered)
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
                try await FuelReceiptStorageManager.shared
                    .downloadReceipt(path: path)

            guard let loadedImage = UIImage(data: data)
            else {

                errorMessage = "Invalid receipt picture."

                return
            }

            image = loadedImage

            print("✅ Authenticated fuel receipt loaded")

        } catch {

            errorMessage = "Unable to load receipt."

            print("❌ Receipt image load failed:", error)
        }
    }
}
