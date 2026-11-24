import AppKit
import SwiftUI

struct AboutView: View {
    private var shortVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0"
    }

    private var buildNumber: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
    }

    var body: some View {
        VStack(spacing: 16) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 72, height: 72)

            VStack(spacing: 4) {
                Text("Cairn")
                    .font(.title.weight(.bold))

                Text("Version \(shortVersion) (\(buildNumber))")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                Text("Track books, films, series, albums, podcasts, and courses with a ranked queue and look-back history.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.top, 4)
            }

            Divider()

            VStack(spacing: 10) {
                TMDBLogoView()

                Text("This product uses the TMDB API but is not endorsed or certified by TMDB.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(24)
        .frame(width: 360)
        .fixedSize()
    }
}

/// Vector badge rendering the official TMDB wordmark and gradient accent bar.
private struct TMDBLogoView: View {
    private let tmdbDarkNavy = Color(red: 13 / 255, green: 37 / 255, blue: 63 / 255)
    private let tmdbTeal = Color(red: 144 / 255, green: 206 / 255, blue: 161 / 255)
    private let tmdbBlue = Color(red: 1 / 255, green: 180 / 255, blue: 228 / 255)

    var body: some View {
        HStack(spacing: 8) {
            Text("TMDB")
                .font(.system(size: 16, weight: .heavy, design: .rounded))
                .tracking(1.2)
                .foregroundStyle(
                    LinearGradient(
                        colors: [tmdbTeal, tmdbBlue],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )

            Capsule()
                .fill(
                    LinearGradient(
                        colors: [tmdbTeal, tmdbBlue],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .frame(width: 34, height: 12)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(tmdbDarkNavy, in: RoundedRectangle(cornerRadius: 8))
        .accessibilityLabel("TMDB")
    }
}
