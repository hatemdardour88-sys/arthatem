import ImageIO
import SwiftUI

struct TrackArtworkThumbnail: View {
    @Environment(\.artPalette) private var palette
    let artworkURL: URL?
    var size: CGFloat = 46

    @State private var loadedImage: UIImage?

    // Bound decoded thumbnails so large libraries cannot grow the cache without limit.
    @MainActor
    private static let imageCache: NSCache<NSURL, UIImage> = {
        let cache = NSCache<NSURL, UIImage>()
        cache.countLimit = 256
        cache.totalCostLimit = 32 * 1024 * 1024
        return cache
    }()

    var body: some View {
        Group {
            if let loadedImage {
                Image(uiImage: loadedImage)
                    .resizable()
                    .scaledToFill()
            } else {
                ZStack {
                    palette.panelSurface
                    Image(systemName: "cassette")
                        .font(.system(size: size * 0.42))
                        .foregroundStyle(palette.caramelAccent)
                }
            }
        }
        .frame(width: size, height: size)
        .clipped()
        .overlay(Rectangle().stroke(palette.espressoBorder, lineWidth: 1.2))
        .task(id: artworkURL) {
            loadedImage = nil
            guard let artworkURL else { return }

            let key = artworkURL as NSURL
            if let cached = Self.imageCache.object(forKey: key) {
                loadedImage = cached
                return
            }

            // Read and downsample off the main actor. A 160px thumbnail is ample
            // for the 46pt library artwork and avoids retaining full-size covers.
            let image = await Task.detached(priority: .utility) { () -> UIImage? in
                guard let source = CGImageSourceCreateWithURL(artworkURL as CFURL, nil) else {
                    return nil
                }
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 160
                ]
                guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
                    return nil
                }
                return UIImage(cgImage: thumbnail)
            }.value

            guard !Task.isCancelled, let image else { return }
            Self.imageCache.setObject(image, forKey: key, cost: image.cgImage.map {
                $0.bytesPerRow * $0.height
            } ?? 0)
            loadedImage = image
        }
    }
}

struct TrackRowView: View {
    @Environment(\.artPalette) private var palette
    let track: TrackEntity
    var isCurrent: Bool = false
    let onPlay: () -> Void
    let onToggleFavorite: () -> Void
    var onPlayNext: (() -> Void)? = nil
    var onAddToQueue: (() -> Void)? = nil
    var onAddToPlaylist: (() -> Void)? = nil
    var onDelete: (() -> Void)? = nil

    var body: some View {
        let available = track.isFileAvailable

        HStack(spacing: 12) {
            TrackArtworkThumbnail(artworkURL: track.artworkURL, size: 46)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(track.title)
                        .font(ARTFonts.body(15, weight: isCurrent ? .bold : .semibold))
                        .foregroundStyle(isCurrent ? palette.caramelAccent : palette.primaryText)
                        .lineLimit(1)

                    if !available {
                        RetroBadge(text: "Unavailable")
                    }
                }

                HStack(spacing: 6) {
                    Text(track.artist)
                        .font(ARTFonts.body(12))
                        .foregroundStyle(palette.secondaryText)
                        .lineLimit(1)
                    Text("•")
                        .foregroundStyle(palette.secondaryText)
                    Text(track.fileFormat.uppercased())
                        .font(ARTFonts.mono(10, weight: .bold))
                        .foregroundStyle(palette.secondaryText)
                }
            }

            Spacer()

            Text(TimeFormatter.string(from: track.duration))
                .font(ARTFonts.mono(11))
                .foregroundStyle(palette.secondaryText)

            Button(action: onToggleFavorite) {
                Image(systemName: track.isFavorite ? "heart.fill" : "heart")
                    .foregroundStyle(track.isFavorite ? palette.caramelAccent : palette.secondaryText)
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 10)
        .background(isCurrent ? palette.panelSurface : palette.elevatedSurface)
        .overlay(
            Rectangle()
                .stroke(isCurrent ? palette.caramelAccent : palette.subtleDivider, lineWidth: 1)
        )
        .opacity(available ? 1.0 : 0.65)
        .contentShape(Rectangle())
        .onTapGesture {
            if available {
                onPlay()
            }
        }
        .contextMenu {
            if available {
                Button("Play Now", systemImage: "play.fill", action: onPlay)
                if let onPlayNext {
                    Button("Play Next", systemImage: "text.insert", action: onPlayNext)
                }
                if let onAddToQueue {
                    Button("Add to Queue", systemImage: "text.append", action: onAddToQueue)
                }
            }
            Button(track.isFavorite ? "Unfavorite" : "Favorite", systemImage: track.isFavorite ? "heart.slash" : "heart", action: onToggleFavorite)
            if let onAddToPlaylist {
                Button("Add to Playlist", systemImage: "music.note.list", action: onAddToPlaylist)
            }
            if let onDelete {
                Button("Delete Track", systemImage: "trash", role: .destructive, action: onDelete)
            }
        }
    }
}
