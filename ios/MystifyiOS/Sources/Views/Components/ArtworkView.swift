import SwiftUI

struct ArtworkView: View {
    let imageSet: ImageSet
    let size: CGFloat
    var cornerRadius: CGFloat = 10
    var isRound: Bool = false
    var targetWidth: UInt32 = 300

    var body: some View {
        Group {
            if let url = imageSet.pickURL(targetWidth: targetWidth) {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image
                            .resizable()
                            .scaledToFill()
                    case .failure:
                        placeholder
                    case .empty:
                        placeholder
                            .overlay(ProgressView().controlSize(.mini).tint(.white.opacity(0.4)))
                    @unknown default:
                        placeholder
                    }
                }
            } else {
                placeholder
            }
        }
        .frame(width: size, height: size)
        .clipShape(isRound ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)))
        .overlay {
            if isRound {
                Circle().strokeBorder(Color.white.opacity(0.1), lineWidth: 0.5)
            } else {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.1), lineWidth: 0.5)
            }
        }
    }

    private var placeholder: some View {
        ZStack {
            LinearGradient(
                colors: [Color(white: 0.18), Color(white: 0.11)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Image(systemName: isRound ? "person.fill" : "music.note")
                .font(.system(size: max(14, size * 0.3)))
                .foregroundStyle(.white.opacity(0.45))
        }
    }
}
