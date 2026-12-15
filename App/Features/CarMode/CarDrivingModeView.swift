import BreezeAudioEngine
import BreezeCore
import BreezeDesignSystem
import Foundation
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Driving Mode Quick Source Enum & Data Models

public enum CarQuickMusicSource: String, Hashable, CaseIterable, Identifiable, Sendable {
    case dailyRecommend = "DAILY_RECOMMEND"
    case personalFm = "PERSONAL_FM"
    case myPlaylists = "MY_PLAYLISTS"
    case localMusic = "LOCAL_MUSIC"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .dailyRecommend: return "每日推荐"
        case .personalFm: return "私人 FM"
        case .myPlaylists: return "我的歌单"
        case .localMusic: return "本地音乐"
        }
    }

    public var subtitle: String {
        switch self {
        case .dailyRecommend: return "懂你此刻口味的 30 首精选"
        case .personalFm: return "无限流漫游 · 一键切歌"
        case .myPlaylists: return "直达你的自建与收藏歌单"
        case .localMusic: return "离线无损 Hi-Res 本地曲库"
        }
    }

    public var symbolName: String {
        switch self {
        case .dailyRecommend: return "sparkles"
        case .personalFm: return "dot.radiowaves.left.and.right"
        case .myPlaylists: return "music.note.list"
        case .localMusic: return "internaldrive.fill"
        }
    }
}

public struct CarDrivingStageState: Hashable, Sendable {
    public var song: Song?
    public var isPlaying: Bool
    public var isFavorite: Bool
    public var playMode: PlayMode
    public var positionMs: Int64
    public var durationMs: Int64
    public var currentLyric: String
    public var secondaryLyric: String
    public var coverAccentHex: UInt32
    public var carState: CarInterconnectState
    public var quickPlaylists: [Playlist]

    public init(
        song: Song? = nil,
        isPlaying: Bool = false,
        isFavorite: Bool = false,
        playMode: PlayMode = .repeatAll,
        positionMs: Int64 = 0,
        durationMs: Int64 = 0,
        currentLyric: String = "",
        secondaryLyric: String = "",
        coverAccentHex: UInt32 = 0xFF00C4A7,
        carState: CarInterconnectState = CarInterconnectState(),
        quickPlaylists: [Playlist] = []
    ) {
        self.song = song
        self.isPlaying = isPlaying
        self.isFavorite = isFavorite
        self.playMode = playMode
        self.positionMs = max(0, positionMs)
        self.durationMs = max(0, durationMs)
        self.currentLyric = currentLyric
        self.secondaryLyric = secondaryLyric
        self.coverAccentHex = coverAccentHex
        self.carState = carState
        self.quickPlaylists = quickPlaylists
    }

    public var progressFraction: Double {
        guard durationMs > 0 else { return 0 }
        return min(max(Double(positionMs) / Double(durationMs), 0), 1)
    }
}

public struct CarDrivingStageActions {
    public var onTogglePlayPause: () -> Void
    public var onPreviousTrack: () -> Void
    public var onNextTrack: () -> Void
    public var onToggleFavorite: () -> Void
    public var onCyclePlayMode: () -> Void
    public var onSelectCabinMode: (CarCabinAcousticMode) -> Void
    public var onToggleBluetoothLyric: (Bool) -> Void
    public var onUpdateCarLyricOffsetMs: (Int64) -> Void
    public var onToggleSmartNavDucking: (Bool) -> Void
    public var onSelectQuickSource: (CarQuickMusicSource) -> Void
    public var onSelectPlaylist: (Playlist) -> Void
    public var onOpenCarSettings: (() -> Void)?
    public var onExitDrivingMode: () -> Void

    public init(
        onTogglePlayPause: @escaping () -> Void = {},
        onPreviousTrack: @escaping () -> Void = {},
        onNextTrack: @escaping () -> Void = {},
        onToggleFavorite: @escaping () -> Void = {},
        onCyclePlayMode: @escaping () -> Void = {},
        onSelectCabinMode: @escaping (CarCabinAcousticMode) -> Void = { _ in },
        onToggleBluetoothLyric: @escaping (Bool) -> Void = { _ in },
        onUpdateCarLyricOffsetMs: @escaping (Int64) -> Void = { _ in },
        onToggleSmartNavDucking: @escaping (Bool) -> Void = { _ in },
        onSelectQuickSource: @escaping (CarQuickMusicSource) -> Void = { _ in },
        onSelectPlaylist: @escaping (Playlist) -> Void = { _ in },
        onOpenCarSettings: (() -> Void)? = nil,
        onExitDrivingMode: @escaping () -> Void = {}
    ) {
        self.onTogglePlayPause = onTogglePlayPause
        self.onPreviousTrack = onPreviousTrack
        self.onNextTrack = onNextTrack
        self.onToggleFavorite = onToggleFavorite
        self.onCyclePlayMode = onCyclePlayMode
        self.onSelectCabinMode = onSelectCabinMode
        self.onToggleBluetoothLyric = onToggleBluetoothLyric
        self.onUpdateCarLyricOffsetMs = onUpdateCarLyricOffsetMs
        self.onToggleSmartNavDucking = onToggleSmartNavDucking
        self.onSelectQuickSource = onSelectQuickSource
        self.onSelectPlaylist = onSelectPlaylist
        self.onOpenCarSettings = onOpenCarSettings
        self.onExitDrivingMode = onExitDrivingMode
    }
}

// MARK: - CarDrivingModeView (Phone-Side Full-Screen High-Contrast Driving Stage)

/// Full-screen, glare-free, oversized-touch driving stage designed for phone mounts
/// in both portrait and landscape orientations. Strictly phone-side UI + 64-bit cabin DSP.
public struct CarDrivingModeView: View {
    public let stageState: CarDrivingStageState
    public let actions: CarDrivingStageActions

    @State private var showQuickSourceDrawer = false
    @State private var showCabinQuickSheet = false
    @State private var didInvokeExitCallback = false

    public init(
        stageState: CarDrivingStageState,
        actions: CarDrivingStageActions
    ) {
        self.stageState = stageState
        self.actions = actions
    }

    private var accentColor: Color {
        Color(argbHex: stageState.coverAccentHex)
    }

    private var cyanAccent: Color {
        BreezeColorPalette.darkAbyss.cyanAccent
    }

    public var body: some View {
        GeometryReader { proxy in
            let isLandscape = proxy.size.width > proxy.size.height

            ZStack {
                // High-contrast dark cockpit canvas minimizing nighttime windshield glare
                cockpitBackdrop

                VStack(spacing: isLandscape ? 12 : 18) {
                    topCockpitStatusBar(isLandscape: isLandscape)

                    if isLandscape {
                        landscapeDrivingStage(size: proxy.size)
                    } else {
                        portraitDrivingStage(size: proxy.size)
                    }
                }
                .padding(.horizontal, isLandscape ? 24 : 20)
                .padding(.vertical, isLandscape ? 12 : 14)
                .frame(width: proxy.size.width, height: proxy.size.height)
            }
        }
        .preferredColorScheme(.dark)
        .statusBarHidden(false)
        .sheet(isPresented: $showQuickSourceDrawer) {
            CarQuickSourceDrawerSheet(
                quickPlaylists: stageState.quickPlaylists,
                onSelectSource: { source in
                    showQuickSourceDrawer = false
                    actions.onSelectQuickSource(source)
                },
                onSelectPlaylist: { playlist in
                    showQuickSourceDrawer = false
                    actions.onSelectPlaylist(playlist)
                }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showCabinQuickSheet) {
            CarModeQuickControlSheet(
                carState: stageState.carState,
                onSelectCabinMode: actions.onSelectCabinMode,
                onToggleBluetoothLyric: actions.onToggleBluetoothLyric,
                onUpdateCarLyricOffsetMs: actions.onUpdateCarLyricOffsetMs,
                onToggleSmartNavDucking: actions.onToggleSmartNavDucking,
                onOpenFullSettings: {
                    showCabinQuickSheet = false
                    actions.onOpenCarSettings?()
                },
                onExitDrivingMode: {
                    showCabinQuickSheet = false
                    performExit()
                }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .onDisappear {
            performExit()
        }
    }

    private func performExit() {
        guard !didInvokeExitCallback else { return }
        didInvokeExitCallback = true
        actions.onExitDrivingMode()
    }

    // MARK: - Backdrop

    private var cockpitBackdrop: some View {
        ZStack {
            Color(rgbHex: 0x060A12)
                .ignoresSafeArea()

            RadialGradient(
                colors: [accentColor.opacity(0.24), .clear],
                center: UnitPoint(x: 0.22, y: 0.16),
                startRadius: 10,
                endRadius: 420
            )
            .ignoresSafeArea()

            RadialGradient(
                colors: [cyanAccent.opacity(0.16), .clear],
                center: UnitPoint(x: 0.85, y: 0.82),
                startRadius: 10,
                endRadius: 380
            )
            .ignoresSafeArea()
        }
    }

    // MARK: - Top Status Bar

    private func topCockpitStatusBar(isLandscape: Bool) -> some View {
        HStack(spacing: 10) {
            Button {
                BreezeHaptics.mediumImpact()
                performExit()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 15, weight: .bold))
                    Text("退出")
                        .font(.system(size: 15, weight: .bold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .frame(height: 44)
                .background(Color.white.opacity(0.12), in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("退出驾驶模式")
            .accessibilityIdentifier("breeze.carmode.exit")

            Spacer(minLength: 6)

            // Active cabin & Bluetooth connection status pill (taps open 4-mode acoustics & Bluetooth quick sheet)
            Button {
                BreezeHaptics.selection()
                showCabinQuickSheet = true
            } label: {
                HStack(spacing: 7) {
                    Circle()
                        .fill(cyanAccent)
                        .frame(width: 8, height: 8)
                    Text(activeConnectionHeadline)
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundStyle(cyanAccent)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(cyanAccent)
                }
                .padding(.horizontal, 13)
                .frame(height: 44)
                .background(cyanAccent.opacity(0.16), in: Capsule())
            }
            .buttonStyle(.plain)

            if !isLandscape {
                Button {
                    BreezeHaptics.lightImpact()
                    showQuickSourceDrawer = true
                } label: {
                    Image(systemName: "square.grid.2x2.fill")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(Color.white.opacity(0.12), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("快捷切源")
            }
        }
    }

    private var activeConnectionHeadline: String {
        let device = stageState.carState.activeCarDeviceName.trimmingCharacters(in: .whitespacesAndNewlines)
        let cabinBadge = stageState.carState.cabinAcousticMode.shortBadge
        if !device.isEmpty {
            return "\(device) · \(cabinBadge)"
        }
        return cabinBadge
    }

    // MARK: - Portrait Driving Stage

    private func portraitDrivingStage(size: CGSize) -> some View {
        let coverEdge = min(max(size.width * 0.48, 176), 240)

        return VStack(spacing: 18) {
            Spacer(minLength: 0)

            // Large cover art + track title
            VStack(spacing: 14) {
                carCoverArtwork(size: coverEdge)

                VStack(spacing: 5) {
                    Text(stageState.song?.title ?? "未在播放")
                        .font(.system(size: 25, weight: .heavy))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(stageState.song?.artist ?? "轻点右上切源开始驾驶音乐")
                        .font(.system(size: 16.5, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.72))
                        .lineLimit(1)
                }
                .multilineTextAlignment(.center)
                .padding(.horizontal, 8)
            }

            // High-contrast oversized 2-line lyric panel
            drivingLyricPanel(isLandscape: false)

            Spacer(minLength: 0)

            // Smooth non-distracting progress bar
            drivingProgressBar

            // Oversized anti-mistouch transport buttons
            drivingTransportControls(isLandscape: false)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Landscape Driving Stage (Phone Horizontal Car Mount)

    private func landscapeDrivingStage(size: CGSize) -> some View {
        let coverEdge = min(max(size.height * 0.44, 132), 196)

        return HStack(spacing: 24) {
            // Left pane: Cover art + title + 4-mode 64-bit cabin acoustics grid
            VStack(spacing: 14) {
                HStack(spacing: 16) {
                    carCoverArtwork(size: coverEdge)

                    VStack(alignment: .leading, spacing: 6) {
                        Text(stageState.song?.title ?? "未在播放")
                            .font(.system(size: 24, weight: .heavy))
                            .foregroundStyle(.white)
                            .lineLimit(2)
                        Text(stageState.song?.artist ?? "轻点右侧切源开始听歌")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.72))
                            .lineLimit(1)

                        if let song = stageState.song, !song.album.isEmpty {
                            Text(song.album)
                                .font(.system(size: 13.5, weight: .medium))
                                .foregroundStyle(Color.white.opacity(0.48))
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                cabinAcousticCapsuleGrid

                Spacer(minLength: 0)
            }
            .frame(maxWidth: size.width * 0.44, maxHeight: .infinity)

            // Right pane: Oversized 2-line lyrics + progress + oversized transport controls
            VStack(spacing: 14) {
                drivingLyricPanel(isLandscape: true)
                    .frame(maxHeight: .infinity)

                drivingProgressBar

                drivingTransportControls(isLandscape: true)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Stage Subcomponents

    private func carCoverArtwork(size: CGFloat) -> some View {
        let rawCover = stageState.song?.coverUrl.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let resolvedCover = PlayerFormatting.upgradeCoverURL(rawCover, sizeToken: "480")
        #if canImport(UIKit)
        let localImage: UIImage? = {
            guard !rawCover.isEmpty else { return nil }
            if rawCover.hasPrefix("file://"), let fileURL = URL(string: rawCover) {
                return UIImage(contentsOfFile: fileURL.path)
            }
            if rawCover.hasPrefix("/") {
                return UIImage(contentsOfFile: rawCover)
            }
            return nil
        }()
        #else
        let localImage: AnyObject? = nil
        #endif
        let coverURL = localImage == nil ? URL(string: resolvedCover) : nil

        return Group {
            #if canImport(UIKit)
            if let localImage {
                Image(uiImage: localImage)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else if let coverURL, !resolvedCover.isEmpty {
                AsyncImage(url: coverURL) { phase in
                    switch phase {
                    case .success(let image):
                        image
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                    default:
                        fallbackCoverPlaceholder(size: size)
                    }
                }
            } else {
                fallbackCoverPlaceholder(size: size)
            }
            #else
            if let coverURL, !resolvedCover.isEmpty {
                AsyncImage(url: coverURL) { phase in
                    switch phase {
                    case .success(let image):
                        image
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                    default:
                        fallbackCoverPlaceholder(size: size)
                    }
                }
            } else {
                fallbackCoverPlaceholder(size: size)
            }
            #endif
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .strokeBorder(Color.white.opacity(0.18), lineWidth: 1.2)
        )
        .shadow(color: accentColor.opacity(0.32), radius: 22, x: 0, y: 10)
    }

    private func fallbackCoverPlaceholder(size: CGFloat) -> some View {
        ZStack {
            LinearGradient(
                colors: [Color(rgbHex: 0x162642), Color(rgbHex: 0x0E1A30)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Image(systemName: "waveform")
                .font(.system(size: size * 0.34, weight: .bold))
                .foregroundStyle(cyanAccent.opacity(0.75))
        }
    }

    private func drivingLyricPanel(isLandscape: Bool) -> some View {
        let primary = stageState.currentLyric.trimmingCharacters(in: .whitespacesAndNewlines)
        let secondary = stageState.secondaryLyric.trimmingCharacters(in: .whitespacesAndNewlines)

        return VStack(spacing: 8) {
            Text(primary.isEmpty ? "♪  微风座舱纯净听歌中  ♪" : primary)
                .font(.system(size: isLandscape ? 26 : 23, weight: .heavy))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.82)

            if !secondary.isEmpty {
                Text(secondary)
                    .font(.system(size: isLandscape ? 17 : 16, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.66))
                    .multilineTextAlignment(.center)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, minHeight: isLandscape ? 92 : 76)
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Color.white.opacity(0.07))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
        )
    }

    private var cabinAcousticCapsuleRow: some View {
        HStack(spacing: 8) {
            ForEach(CarCabinAcousticMode.allCases, id: \.self) { mode in
                cabinModeButton(mode)
            }
        }
    }

    private var cabinAcousticCapsuleGrid: some View {
        let modes = CarCabinAcousticMode.allCases
        return VStack(spacing: 8) {
            HStack(spacing: 8) {
                if modes.count > 0 { cabinModeButton(modes[0]) }
                if modes.count > 1 { cabinModeButton(modes[1]) }
            }
            HStack(spacing: 8) {
                if modes.count > 2 { cabinModeButton(modes[2]) }
                if modes.count > 3 { cabinModeButton(modes[3]) }
            }
        }
    }

    private func cabinModeButton(_ mode: CarCabinAcousticMode) -> some View {
        let selected = stageState.carState.cabinAcousticMode == mode
        return Button {
            BreezeHaptics.selection()
            actions.onSelectCabinMode(mode)
        } label: {
            HStack(spacing: 5) {
                if selected {
                    Circle()
                        .fill(cyanAccent)
                        .frame(width: 7, height: 7)
                }
                Text(mode.shortBadge)
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(selected ? cyanAccent : Color.white.opacity(0.82))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .padding(.horizontal, 8)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(selected ? cyanAccent.opacity(0.22) : Color.white.opacity(0.08))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(selected ? cyanAccent.opacity(0.55) : Color.white.opacity(0.08), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    private var drivingProgressBar: some View {
        VStack(spacing: 6) {
            GeometryReader { barGeo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.16))
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [cyanAccent, accentColor],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: max(6, barGeo.size.width * stageState.progressFraction))
                }
            }
            .frame(height: 6)

            HStack {
                Text(formatDuration(stageState.positionMs))
                Spacer()
                Text(formatDuration(stageState.durationMs))
            }
            .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
            .foregroundStyle(Color.white.opacity(0.62))
        }
    }

    private func drivingTransportControls(isLandscape: Bool) -> some View {
        let sideButtonSize: CGFloat = isLandscape ? 58 : 56
        let skipButtonSize: CGFloat = isLandscape ? 70 : 68
        let playButtonSize: CGFloat = isLandscape ? 86 : 84

        return HStack(spacing: isLandscape ? 16 : 12) {
            // Favorite heart button
            Button {
                BreezeHaptics.favoritePop()
                actions.onToggleFavorite()
            } label: {
                Image(systemName: stageState.isFavorite ? "heart.fill" : "heart")
                    .font(.system(size: 26, weight: .bold))
                    .foregroundStyle(stageState.isFavorite ? Color(rgbHex: 0xFF5E84) : .white)
                    .frame(width: sideButtonSize, height: sideButtonSize)
                    .background(Color.white.opacity(0.11), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(stageState.isFavorite ? "取消收藏" : "收藏歌曲")

            Spacer(minLength: 0)

            // Previous track oversized hit zone
            Button {
                BreezeHaptics.mediumImpact()
                actions.onPreviousTrack()
            } label: {
                Image(systemName: "backward.end.fill")
                    .font(.system(size: 30, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: skipButtonSize, height: skipButtonSize)
                    .background(Color.white.opacity(0.14), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("上一首")

            // Primary play/pause core
            Button {
                BreezeHaptics.heavyImpact()
                actions.onTogglePlayPause()
            } label: {
                ZStack {
                    RoundedRectangle(
                        cornerRadius: stageState.isPlaying ? 28 : playButtonSize * 0.5,
                        style: .continuous
                    )
                    .fill(
                        LinearGradient(
                            colors: [cyanAccent, Color(rgbHex: 0x2B8CFF)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: playButtonSize, height: playButtonSize)
                    .shadow(color: cyanAccent.opacity(0.38), radius: 16, x: 0, y: 6)

                    Image(systemName: stageState.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 36, weight: .black))
                        .foregroundStyle(Color(rgbHex: 0x060A12))
                        .offset(x: stageState.isPlaying ? 0 : 2)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(stageState.isPlaying ? "暂停" : "播放")

            // Next track oversized hit zone
            Button {
                BreezeHaptics.mediumImpact()
                actions.onNextTrack()
            } label: {
                Image(systemName: "forward.end.fill")
                    .font(.system(size: 30, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: skipButtonSize, height: skipButtonSize)
                    .background(Color.white.opacity(0.14), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("下一首")

            Spacer(minLength: 0)

            // Quick source drawer trigger (or play mode in portrait)
            Button {
                BreezeHaptics.lightImpact()
                if isLandscape {
                    showQuickSourceDrawer = true
                } else {
                    actions.onCyclePlayMode()
                }
            } label: {
                Image(systemName: isLandscape ? "square.grid.2x2.fill" : playModeSymbol(stageState.playMode))
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: sideButtonSize, height: sideButtonSize)
                    .background(Color.white.opacity(0.11), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isLandscape ? "快捷切源" : "切换播放模式")
        }
        .padding(.bottom, 4)
    }

    private func playModeSymbol(_ mode: PlayMode) -> String {
        switch mode {
        case .repeatAll: return "repeat"
        case .repeatOne: return "repeat.1"
        case .shuffle: return "shuffle"
        }
    }

    private func formatDuration(_ ms: Int64) -> String {
        let total = max(0, ms) / 1000
        return String(format: "%02lld:%02lld", total / 60, total % 60)
    }
}

// MARK: - Quick Source Drawer Sheet (Oversized Driving-Safe Cards)

public struct CarQuickSourceDrawerSheet: View {
    public let quickPlaylists: [Playlist]
    public let onSelectSource: (CarQuickMusicSource) -> Void
    public let onSelectPlaylist: (Playlist) -> Void

    private let columns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(CarQuickMusicSource.allCases) { source in
                            Button {
                                BreezeHaptics.mediumImpact()
                                onSelectSource(source)
                            } label: {
                                VStack(alignment: .leading, spacing: 8) {
                                    Image(systemName: source.symbolName)
                                        .font(.system(size: 24, weight: .bold))
                                        .foregroundStyle(BreezeColorPalette.darkAbyss.cyanAccent)
                                    Text(source.title)
                                        .font(.system(size: 18, weight: .heavy))
                                        .foregroundStyle(.white)
                                    Text(source.subtitle)
                                        .font(.system(size: 12.5, weight: .medium))
                                        .foregroundStyle(Color.white.opacity(0.65))
                                        .lineLimit(2)
                                }
                                .frame(maxWidth: .infinity, minHeight: 112, alignment: .leading)
                                .padding(16)
                                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    if !quickPlaylists.isEmpty {
                        Text("常用歌单")
                            .font(.headline)
                            .foregroundStyle(.white.opacity(0.84))

                        VStack(spacing: 10) {
                            ForEach(quickPlaylists.prefix(8)) { playlist in
                                Button {
                                    BreezeHaptics.selection()
                                    onSelectPlaylist(playlist)
                                } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: playlist.isPureLocalPlaylist ? "folder.fill" : "music.note.list")
                                            .font(.system(size: 18, weight: .bold))
                                            .foregroundStyle(BreezeColorPalette.darkAbyss.brandPrimary)
                                            .frame(width: 42, height: 42)
                                            .background(Color.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(playlist.title)
                                                .font(.system(size: 16, weight: .bold))
                                                .foregroundStyle(.white)
                                                .lineLimit(1)
                                            Text("共 \(playlist.trackCount) 首")
                                                .font(.caption)
                                                .foregroundStyle(Color.white.opacity(0.62))
                                        }
                                        Spacer()
                                        Image(systemName: "play.circle.fill")
                                            .font(.system(size: 26))
                                            .foregroundStyle(BreezeColorPalette.darkAbyss.cyanAccent)
                                    }
                                    .padding(12)
                                    .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(18)
            }
            .background(Color(rgbHex: 0x0B111E).ignoresSafeArea())
            .navigationTitle("驾驶快捷切源")
            .navigationBarTitleDisplayMode(.inline)
        }
        .preferredColorScheme(.dark)
    }
}

// MARK: - CarModeQuickControlSheet (Aligned With Android CarModeOverlays.kt)

public struct CarModeQuickControlSheet: View {
    public let carState: CarInterconnectState
    public let onSelectCabinMode: (CarCabinAcousticMode) -> Void
    public let onToggleBluetoothLyric: (Bool) -> Void
    public let onUpdateCarLyricOffsetMs: (Int64) -> Void
    public let onToggleSmartNavDucking: (Bool) -> Void
    public let onOpenFullSettings: () -> Void
    public let onExitDrivingMode: () -> Void

    private let cyanAccent = BreezeColorPalette.darkAbyss.cyanAccent
    private let coralAccent = BreezeColorPalette.darkAbyss.coralAccent
    private let mintAccent = BreezeColorPalette.darkAbyss.mintAccent

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // Header banner
                    HStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .fill(cyanAccent.opacity(0.18))
                                .frame(width: 44, height: 44)
                            Image(systemName: "car.fill")
                                .font(.system(size: 20, weight: .bold))
                                .foregroundStyle(cyanAccent)
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            Text("车载座舱声学中心")
                                .font(.headline.bold())
                                .foregroundStyle(.white)
                            Text("\(carState.activeConnectionSource.label) · \(carState.activeCarDeviceName.isEmpty ? "已自动保护日常音效" : carState.activeCarDeviceName)")
                                .font(.caption)
                                .foregroundStyle(cyanAccent)
                        }
                        Spacer()
                    }

                    // 4-mode 64-bit cabin presets
                    Text("64-bit 座舱声场预设")
                        .font(.subheadline.bold())
                        .foregroundStyle(.white.opacity(0.80))

                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                        ForEach(CarCabinAcousticMode.allCases, id: \.self) { mode in
                            let selected = carState.cabinAcousticMode == mode
                            Button {
                                BreezeHaptics.selection()
                                onSelectCabinMode(mode)
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 6) {
                                        if selected {
                                            Circle()
                                                .fill(cyanAccent)
                                                .frame(width: 7, height: 7)
                                        }
                                        Text(mode.label)
                                            .font(.subheadline.bold())
                                            .foregroundStyle(selected ? cyanAccent : .white)
                                            .lineLimit(1)
                                    }
                                    Text(mode.shortBadge)
                                        .font(.caption2)
                                        .foregroundStyle(.white.opacity(0.62))
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(13)
                                .background(
                                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                                        .fill(selected ? cyanAccent.opacity(0.22) : Color.white.opacity(0.07))
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    // Bluetooth AVRCP lyric & navigation ducking card
                    VStack(spacing: 14) {
                        Toggle(isOn: Binding(
                            get: { carState.carBluetoothLyricEnabled },
                            set: { onToggleBluetoothLyric($0) }
                        )) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("蓝牙 AVRCP 车载同步歌词")
                                    .font(.subheadline.bold())
                                    .foregroundStyle(.white)
                                Text("前奏自动跳过制作信息 · 长间奏优雅展示音符")
                                    .font(.caption2)
                                    .foregroundStyle(.white.opacity(0.62))
                            }
                        }
                        .tint(cyanAccent)

                        if carState.carBluetoothLyricEnabled {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text("车载歌词延迟校准（负延后 · 正提前）")
                                        .font(.caption.bold())
                                        .foregroundStyle(.white.opacity(0.80))
                                    Spacer()
                                    Text("\(carState.carLyricOffsetMs > 0 ? "+" : "")\(carState.carLyricOffsetMs) ms")
                                        .font(.caption.bold().monospacedDigit())
                                        .foregroundStyle(cyanAccent)
                                }

                                Slider(
                                    value: Binding(
                                        get: { Double(carState.carLyricOffsetMs) },
                                        set: { raw in
                                            let snapped = Int64((raw / 50.0).rounded()) * 50
                                            onUpdateCarLyricOffsetMs(min(max(snapped, -5_000), 5_000))
                                        }
                                    ),
                                    in: -5_000 ... 5_000
                                )
                                .tint(cyanAccent)

                                HStack(spacing: 6) {
                                    quickOffsetPill("-200", target: carState.carLyricOffsetMs - 200)
                                    quickOffsetPill("-50", target: carState.carLyricOffsetMs - 50)
                                    quickOffsetPill("默认", target: -250, highlighted: carState.carLyricOffsetMs == -250)
                                    quickOffsetPill("+50", target: carState.carLyricOffsetMs + 50)
                                    quickOffsetPill("+200", target: carState.carLyricOffsetMs + 200)
                                }
                            }
                        }

                        Divider().overlay(Color.white.opacity(0.10))

                        Toggle(isOn: Binding(
                            get: { carState.smartNavDuckingEnabled },
                            set: { onToggleSmartNavDucking($0) }
                        )) {
                            let pct = Int((carState.navDuckingTargetGain * 100).rounded())
                            VStack(alignment: .leading, spacing: 2) {
                                Text("导航播报自动柔和降音 (\(pct)%)")
                                    .font(.subheadline.bold())
                                    .foregroundStyle(.white)
                                Text("导航说话时平滑压低背景音乐并保留人声清晰度")
                                    .font(.caption2)
                                    .foregroundStyle(.white.opacity(0.62))
                            }
                        }
                        .tint(mintAccent)
                    }
                    .padding(16)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 18, style: .continuous))

                    HStack(spacing: 10) {
                        Button {
                            BreezeHaptics.lightImpact()
                            onOpenFullSettings()
                        } label: {
                            Label("完整车载设置", systemImage: "gearshape.fill")
                                .font(.subheadline.bold())
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 13)
                                .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(.plain)

                        Button {
                            BreezeHaptics.mediumImpact()
                            onExitDrivingMode()
                        } label: {
                            Label("退出并还原音效", systemImage: "power")
                                .font(.subheadline.bold())
                                .foregroundStyle(coralAccent)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 13)
                                .background(coralAccent.opacity(0.16), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(18)
            }
            .background(Color(rgbHex: 0x0D1422).ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
        }
        .preferredColorScheme(.dark)
    }

    private func quickOffsetPill(_ title: String, target: Int64, highlighted: Bool = false) -> some View {
        Button {
            BreezeHaptics.selection()
            onUpdateCarLyricOffsetMs(min(max(target, -5_000), 5_000))
        } label: {
            Text(title)
                .font(.caption2.bold())
                .foregroundStyle(highlighted ? cyanAccent : .white.opacity(0.86))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(highlighted ? cyanAccent.opacity(0.24) : Color.white.opacity(0.09))
                )
        }
        .buttonStyle(.plain)
    }
}
