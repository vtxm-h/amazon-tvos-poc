import SwiftUI

enum LibraryStyle {
    static let accent = Color(red: 0.53, green: 0.75, blue: 1.00)
    static let muted = Color(red: 0.70, green: 0.78, blue: 0.90)
    static let background = Color(red: 0.055, green: 0.12, blue: 0.25)
    static let backgroundDeep = Color(red: 0.02, green: 0.045, blue: 0.11)
}

extension View {
    func libraryBackdrop() -> some View {
        foregroundStyle(.white)
            .background {
                LinearGradient(colors: [LibraryStyle.background, LibraryStyle.backgroundDeep],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                    .ignoresSafeArea()
            }
            .preferredColorScheme(.dark)
    }
}

struct LibraryControlStyle: ButtonStyle {
    let focused: Bool
    var selected = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 24, weight: .semibold))
            .padding(.horizontal, 22)
            .frame(height: 52)
            .foregroundStyle(focused ? LibraryStyle.backgroundDeep : .white)
            .background(focused ? LibraryStyle.accent : LibraryStyle.accent.opacity(selected ? 0.24 : 0.10), in: Capsule())
            .overlay { Capsule().strokeBorder(LibraryStyle.accent.opacity(selected && !focused ? 0.75 : 0.20)) }
    }
}

struct LibraryPosterButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
    }
}

struct LibraryPoster: View {
    let title: LibraryTitle

    var body: some View {
        Rectangle()
            .fill(.clear)
            .aspectRatio(title.publicPosterURL == nil ? 2.0 / 3.0 : 3.0 / 4.0, contentMode: .fit)
            .overlay {
                GeometryReader { geometry in
                    let width = geometry.size.width
                    let height = geometry.size.height
                    ZStack(alignment: .topLeading) {
                        LinearGradient(colors: [palette.0, palette.1], startPoint: .topLeading, endPoint: .bottomTrailing)
                        if title.poster == nil {
                            Image(systemName: "photo")
                                .font(.system(size: width * 0.22, weight: .light))
                                .foregroundStyle(.white.opacity(0.44))
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else {
                            Circle()
                                .fill(palette.2.opacity(0.75).gradient)
                                .frame(width: width * motif.diameter)
                                .position(x: width * motif.x, y: height * motif.y)
                            Ellipse()
                                .strokeBorder(.white.opacity(0.28), lineWidth: 1)
                                .frame(width: width * 1.5, height: height * 0.31)
                                .rotationEffect(.degrees(motif.tilt))
                                .position(x: width * 0.56, y: height * 0.46)
                            Rectangle()
                                .fill(.black.opacity(0.37).gradient)
                                .frame(width: width * 1.55, height: height * 0.58)
                                .rotationEffect(.degrees(-28))
                                .position(x: width * 0.56, y: height * 0.82)
                            Text(title.title)
                                .font(.system(size: width * 0.104, weight: .semibold, design: .serif))
                                .foregroundStyle(.white)
                                .lineLimit(3)
                                .minimumScaleFactor(0.8)
                                .frame(maxHeight: .infinity, alignment: .bottomLeading)
                                .padding(width * 0.095)
                        }
                        if let url = title.publicPosterURL {
                            CachedLibraryPoster(url: url, width: width, height: height)
                        }
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .accessibilityHidden(true)
    }

    private var motif: (x: CGFloat, y: CGFloat, diameter: CGFloat, tilt: Double) {
        switch title.poster {
        case .dusk: return (0.68, 0.20, 0.55, -18)
        case .ember: return (0.77, 0.56, 0.95, 32)
        case .tide: return (0.65, 0.32, 0.68, -24)
        case .moss: return (0.32, 0.54, 0.64, 16)
        case .violet: return (0.47, 0.30, 0.42, 51)
        case .frost, nil: return (0.75, 0.21, 0.83, 7)
        }
    }

    private var palette: (Color, Color, Color) {
        switch title.poster {
        case .dusk: return (Color(red: 0.27, green: 0.35, blue: 0.63), Color(red: 0.14, green: 0.14, blue: 0.30), .orange)
        case .ember: return (Color(red: 0.66, green: 0.31, blue: 0.18), Color(red: 0.26, green: 0.13, blue: 0.17), .yellow)
        case .tide: return (Color(red: 0.13, green: 0.44, blue: 0.57), Color(red: 0.09, green: 0.21, blue: 0.33), .mint)
        case .moss: return (Color(red: 0.28, green: 0.47, blue: 0.28), Color(red: 0.13, green: 0.22, blue: 0.20), .yellow)
        case .violet: return (Color(red: 0.48, green: 0.31, blue: 0.60), Color(red: 0.22, green: 0.16, blue: 0.32), .pink)
        case .frost: return (Color(red: 0.30, green: 0.49, blue: 0.63), Color(red: 0.14, green: 0.22, blue: 0.31), .cyan)
        case nil: return (LibraryStyle.background, LibraryStyle.backgroundDeep, .clear)
        }
    }
}

private struct CachedLibraryPoster: View {
    let url: URL
    let width: CGFloat
    let height: CGFloat
    @State private var loaded: (url: URL, image: LibraryPosterImage)?

    var body: some View {
        let image = loaded?.url == url ? loaded?.image : LibraryPosterCache.shared.cachedImage(for: url)
        ZStack {
            if let image {
                Image(decorative: image.bitmap, scale: 1)
                    .resizable().scaledToFit()
                    .frame(width: width, height: height)
                    .clipped()
            }
        }
        .frame(width: width, height: height)
        .task(id: url) {
            if let image = await LibraryPosterCache.shared.image(for: url), !Task.isCancelled {
                loaded = (url, image)
            }
        }
        .onDisappear { loaded = nil }
    }
}

