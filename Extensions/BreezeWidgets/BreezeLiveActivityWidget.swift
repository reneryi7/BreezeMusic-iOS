#if canImport(ActivityKit)
import ActivityKit
import AppIntents
import BreezeCore
import BreezeDesignSystem
import SwiftUI
import WidgetKit

// MARK: - Live Activity Lyrics Widget (Dynamic Island & Lock Screen Banner)

struct BreezeLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: BreezeLyricsActivityAttributes.self) { context in
            BreezeLockScreenLiveLyricBanner(
                attributes: context.attributes,
                state: context.state
            )
            .activityBackgroundTint(Color(rgbHex: 0x0B1322, alpha: 0.90))
            .activitySystemActionForegroundColor(Color(argbHex: context.state.accentHex))
            .widgetURL(URL(string: "breezemusic://player"))
        } dynamicIsland: { context in
            let accent = Color(argbHex: context.state.accentHex)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 8) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(accent.opacity(0.22))
                                .frame(width: 34, height: 34)
                            Image(systemName: context.state.isPlaying ? "waveform" : "music.note")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(accent)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(context.attributes.songTitle)
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            Text(context.attributes.artist)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(Color.white.opacity(0.68))
                                .lineLimit(1)
                        }
                    }
                    .padding(.leading, 4)
                }

                DynamicIslandExpandedRegion(.trailing) {
                    HStack(spacing: 10) {
                        Button(intent: BreezeToggleFavoriteIntent()) {
                            Image(systemName: context.state.isFavorite ? "heart.fill" : "heart")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(
                                    context.state.isFavorite
                                        ? Color(rgbHex: 0xFF5E84)
                                        : Color.white.opacity(0.80)
                                )
                                .frame(width: 28, height: 28)
                        }
                        .buttonStyle(.plain)

                        Button(intent: BreezeTogglePlayIntent()) {
                            ZStack {
                                Circle()
                                    .fill(accent)
                                    .frame(width: 30, height: 30)
                                Image(systemName: context.state.isPlaying ? "pause.fill" : "play.fill")
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundStyle(Color(rgbHex: 0x0A0E17))
                            }
                        }
                        .buttonStyle(.plain)

                        Button(intent: BreezeNextTrackIntent()) {
                            Image(systemName: "forward.end.fill")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.92))
                                .frame(width: 28, height: 28)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.trailing, 4)
                }

                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .center, spacing: 7) {
                            Capsule()
                                .fill(accent)
                                .frame(width: 3, height: 18)
                            Text(effectiveLyricText(attributes: context.attributes, state: context.state))
                                .font(.system(size: 14.5, weight: .bold))
                                .foregroundStyle(.white)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                        }
                        if !context.state.translationLine.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Text(context.state.translationLine)
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(Color.white.opacity(0.68))
                                .lineLimit(1)
                                .padding(.leading, 10)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 6)
                    .padding(.top, 4)
                }
            } compactLeading: {
                Image(systemName: context.state.isPlaying ? "waveform" : "music.note")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(accent)
            } compactTrailing: {
                Text(compactTrailingSnippet(attributes: context.attributes, state: context.state))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
                    .lineLimit(1)
                    .frame(maxWidth: 92, alignment: .trailing)
            } minimal: {
                Image(systemName: context.state.isPlaying ? "waveform" : "music.note")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(accent)
            }
            .keylineTint(accent)
            .widgetURL(URL(string: "breezemusic://player"))
        }
    }

    private func effectiveLyricText(
        attributes: BreezeLyricsActivityAttributes,
        state: BreezeLyricsActivityAttributes.ContentState
    ) -> String {
        let trimmed = state.currentLine.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        return "\(attributes.songTitle) · \(attributes.artist)"
    }

    private func compactTrailingSnippet(
        attributes: BreezeLyricsActivityAttributes,
        state: BreezeLyricsActivityAttributes.ContentState
    ) -> String {
        let trimmed = state.currentLine.trimmingCharacters(in: .whitespacesAndNewlines)
        let source = trimmed.isEmpty ? attributes.songTitle : trimmed
        if source.count <= 8 { return source }
        return String(source.prefix(7)) + "…"
    }
}

private struct BreezeLockScreenLiveLyricBanner: View {
    let attributes: BreezeLyricsActivityAttributes
    let state: BreezeLyricsActivityAttributes.ContentState

    var body: some View {
        let accent = Color(argbHex: state.accentHex)
        let cleanLyric = state.currentLine.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanTrans = state.translationLine.trimmingCharacters(in: .whitespacesAndNewlines)
        let isEnglish = BreezeLanguageManager.readSharedLanguageMode().resolveIsEnglish()

        HStack(spacing: 12) {
            Capsule(style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [accent, accent.opacity(0.45)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .frame(width: 4)
                .padding(.vertical, 4)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: state.isPlaying ? "waveform" : "music.note")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(accent)
                    Text(attributes.songTitle)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Color.white.opacity(0.88))
                        .lineLimit(1)
                    Text("·")
                        .foregroundStyle(Color.white.opacity(0.42))
                    Text(attributes.artist)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.64))
                        .lineLimit(1)
                }

                Text(
                    cleanLyric.isEmpty
                        ? breezeText("♪  微风音乐正在播放  ♪", "♪  Now Playing on BreezeMusic  ♪", isEnglish: isEnglish)
                        : cleanLyric
                )
                    .font(.system(size: 15.5, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(2)

                if !cleanTrans.isEmpty {
                    Text(cleanTrans)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.66))
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 8) {
                Button(intent: BreezeToggleFavoriteIntent()) {
                    Image(systemName: state.isFavorite ? "heart.fill" : "heart")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(
                            state.isFavorite
                                ? Color(rgbHex: 0xFF5E84)
                                : Color.white.opacity(0.76)
                        )
                        .frame(width: 30, height: 30)
                }
                .buttonStyle(.plain)

                Button(intent: BreezeTogglePlayIntent()) {
                    ZStack {
                        RoundedRectangle(cornerRadius: state.isPlaying ? 11 : 17, style: .continuous)
                            .fill(accent)
                            .frame(width: 34, height: 34)
                        Image(systemName: state.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(Color(rgbHex: 0x0A0E17))
                    }
                }
                .buttonStyle(.plain)

                Button(intent: BreezeNextTrackIntent()) {
                    Image(systemName: "forward.end.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.90))
                        .frame(width: 30, height: 30)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
    }
}
#endif
