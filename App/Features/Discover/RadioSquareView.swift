import BreezeCore
import BreezeDesignSystem
import BreezeKugouKit
import SwiftUI

/// 「随心听电台广场」（8 大分类 · 70 席精选官方高频电台 · 沉浸 FM 调频舱 · 点击即刻拉流起播与加载态 · 精选曲目预览与换一批）。
public struct RadioSquareView: View {
    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.breezeIsEnglishUI) private var isEnglish
    @Environment(\.breezeAdaptiveLayout) private var adaptiveLayout
    @Environment(\.breezeBottomContentInset) private var bottomContentInset
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    @Environment(\.dismiss) private var dismiss

    @Bindable public var viewModel: DiscoverViewModel
    public var initialChannelId: String?
    public var currentSong: Song?
    public var isPlaying: Bool
    public var onBack: (() -> Void)?
    public var onPlaySongs: (Song, [Song], String) -> Void
    public var onSongMoreClick: (Song) -> Void

    @State private var hasAppliedInitialChannel: Bool = false
    @State private var showAllStationsInAllTab: Bool = false
    @State private var isPlazaExpanded: Bool = true

    private static let topAnchorId = "radio_square_top_anchor"

    public init(
        viewModel: DiscoverViewModel,
        initialChannelId: String? = nil,
        currentSong: Song? = nil,
        isPlaying: Bool = false,
        onBack: (() -> Void)? = nil,
        onPlaySongs: @escaping (Song, [Song], String) -> Void,
        onSongMoreClick: @escaping (Song) -> Void = { _ in }
    ) {
        self.viewModel = viewModel
        self.initialChannelId = initialChannelId
        self.currentSong = currentSong
        self.isPlaying = isPlaying
        self.onBack = onBack
        self.onPlaySongs = onPlaySongs
        self.onSongMoreClick = onSongMoreClick
    }

    private var currentStation: FmChannel {
        viewModel.currentRadioStation
    }

    private var currentCategoryAccent: Color {
        DiscoverFormatters.radioCategoryAccentColor(currentStation.category, palette: palette)
    }

    private var filteredStationsForDisplay: [FmChannel] {
        viewModel.filteredRadioStations
    }

    private var visiblePlazaStations: [FmChannel] {
        let all = filteredStationsForDisplay
        if viewModel.selectedRadioCategory == "全部"
            && !showAllStationsInAllTab
            && all.count > 16 {
            return Array(all.prefix(16))
        }
        return all
    }

    private var stationColumns: [GridItem] {
        let count = adaptiveLayout.gridColumnCount >= 3 ? 3 : 2
        return Array(repeating: GridItem(.flexible(), spacing: 10), count: count)
    }

    public var body: some View {
        BreezeStageBackground {
            ZStack {
                VStack(spacing: 0) {
                    topHeaderBar

                    ScrollViewReader { proxy in
                        ScrollView(.vertical, showsIndicators: false) {
                            LazyVStack(alignment: .leading, spacing: 18) {
                                Color.clear
                                    .frame(height: 1)
                                    .id(Self.topAnchorId)

                                fmTunerHeroCard
                                    .padding(.horizontal, adaptiveLayout.horizontalContentPadding)

                                radioPlazaSection

                                currentStationPreviewSection
                                    .padding(.horizontal, adaptiveLayout.horizontalContentPadding)
                            }
                            .frame(maxWidth: adaptiveLayout.singleColumnMaxWidth ?? .infinity, alignment: .leading)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 6)
                            .padding(.bottom, bottomContentInset + 16)
                        }
                        .breezeSoftBottomScrollEdge()
                        .refreshable {
                            await viewModel.loadRadioCatalog(forceRefresh: true)
                            _ = await viewModel.loadRadioStationSongs(
                                channelId: currentStation.id,
                                size: 20,
                                forceNextBatch: true
                            )
                        }
                        .onChange(of: viewModel.selectedRadioStationId) { _, _ in
                            withAnimation(BreezeMotion.resolved(BreezeMotion.categoryContent, reducedMotion: reducedMotion)) {
                                proxy.scrollTo(Self.topAnchorId, anchor: .top)
                            }
                        }
                    }
                }

                if let toast = viewModel.toastMessage {
                    VStack {
                        Spacer()
                        Text(toast)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .background(Color.black.opacity(0.76), in: Capsule())
                            .padding(.bottom, max(24, bottomContentInset + 4))
                    }
                    .allowsHitTesting(false)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .task {
            await bootstrapRadioState()
        }
    }

    // MARK: - Top Header (1:1 Android Minimal Borderless Without Subtitle)

    private var topHeaderBar: some View {
        HStack(spacing: 10) {
            Button {
                BreezeHaptics.selection()
                if let onBack {
                    onBack()
                } else {
                    dismiss()
                }
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(palette.textPrimary)
                    .frame(width: 44, height: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.88))
            .accessibilityLabel(breezeText("返回", "Back", isEnglish: isEnglish))
            .accessibilityIdentifier("breeze.radio.back")

            Text(breezeText("场景电台", "Scene Radio", isEnglish: isEnglish))
                .font(.system(size: 19, weight: .heavy, design: .rounded))
                .foregroundStyle(palette.textPrimary)

            Spacer()

            Button {
                BreezeHaptics.selection()
                withAnimation(BreezeMotion.resolved(BreezeMotion.expressiveMicro, reducedMotion: reducedMotion)) {
                    isPlazaExpanded.toggle()
                }
            } label: {
                HStack(spacing: 4) {
                    Text(isPlazaExpanded ? breezeText("收起电台", "Hide Plaza", isEnglish: isEnglish) : breezeText("展开电台", "Show Plaza", isEnglish: isEnglish))
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                    Image(systemName: isPlazaExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10, weight: .bold))
                }
                .foregroundStyle(currentCategoryAccent)
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .background(currentCategoryAccent.opacity(palette.isDark ? 0.16 : 0.11), in: Capsule())
            }
            .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.93))
        }
        .padding(.horizontal, adaptiveLayout.horizontalContentPadding)
        .padding(.top, 8)
        .padding(.bottom, 8)
    }

    // MARK: - Immersive FM Tuner Hero Card

    private var fmTunerHeroCard: some View {
        let coverUrl = currentStation.coverUrl.isEmpty
            ? (viewModel.radioStationSongs.first?.coverUrl ?? "")
            : currentStation.coverUrl
        let isThisStationLoading = viewModel.loadingRadioStationId == currentStation.id || viewModel.radioStationLoading
        let isSpinning = isPlaying && currentSong != nil && !reducedMotion

        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 16) {
                // Rotating Vinyl Disc (0 FPS when paused or reduced motion enabled)
                radioTunerDisc(coverUrl: coverUrl, accent: currentCategoryAccent, isSpinning: isSpinning)

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Text(fmFrequencyLabel(for: currentStation.id))
                            .font(.system(size: 10.5, weight: .black).monospacedDigit())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(currentCategoryAccent, in: Capsule())

                        Text(currentStation.category)
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(currentCategoryAccent)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(currentCategoryAccent.opacity(palette.isDark ? 0.18 : 0.12), in: Capsule())
                    }

                    HStack(spacing: 6) {
                        Text(currentStation.name)
                            .font(.system(size: 20, weight: .heavy))
                            .foregroundStyle(palette.textPrimary)
                            .lineLimit(1)

                        if isSpinning {
                            Image(systemName: "waveform")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(currentCategoryAccent)
                        }
                    }

                    Text(currentStation.desc.isEmpty ? "全天候官方精选智能调频" : currentStation.desc)
                        .font(.system(size: 12.5))
                        .foregroundStyle(palette.textSecondary)
                        .lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            // 调频舱三键一体操控：立即播放 / 换一批 / +20首
            HStack(spacing: 10) {
                Button {
                    BreezeHaptics.mediumImpact()
                    Task { await playStationImmediately(currentStation) }
                } label: {
                    HStack(spacing: 6) {
                        if isThisStationLoading && viewModel.radioStationSongs.isEmpty {
                            ProgressView()
                                .tint(.white)
                                .scaleEffect(0.75)
                        } else {
                            Image(systemName: "play.fill")
                                .font(.system(size: 13, weight: .bold))
                        }
                        Text(viewModel.radioStationSongs.isEmpty ? "即刻拉流起播" : "播放全部")
                            .font(.system(size: 13.5, weight: .heavy))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 40)
                    .background(currentCategoryAccent, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)

                Button {
                    BreezeHaptics.lightImpact()
                    Task {
                        _ = await viewModel.loadRadioStationSongs(
                            channelId: currentStation.id,
                            size: 20,
                            forceNextBatch: true,
                            append: false
                        )
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 12.5, weight: .bold))
                        Text("换一批")
                            .font(.system(size: 13, weight: .bold))
                    }
                    .foregroundStyle(palette.textPrimary)
                    .padding(.horizontal, 14)
                    .frame(height: 40)
                    .background(palette.elevatedCardSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(viewModel.radioStationLoading)

                Button {
                    BreezeHaptics.lightImpact()
                    Task {
                        _ = await viewModel.loadRadioStationSongs(
                            channelId: currentStation.id,
                            size: 20,
                            forceNextBatch: true,
                            append: true
                        )
                    }
                } label: {
                    HStack(spacing: 4) {
                        if viewModel.radioStationAppending {
                            ProgressView()
                                .tint(currentCategoryAccent)
                                .scaleEffect(0.72)
                        } else {
                            Image(systemName: "plus")
                                .font(.system(size: 12, weight: .bold))
                        }
                        Text("20首")
                            .font(.system(size: 13, weight: .bold))
                    }
                    .foregroundStyle(currentCategoryAccent)
                    .padding(.horizontal, 12)
                    .frame(height: 40)
                    .background(
                        currentCategoryAccent.opacity(palette.isDark ? 0.16 : 0.11),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                    )
                }
                .buttonStyle(.plain)
                .disabled(viewModel.radioStationAppending)
            }
        }
        .padding(16)
        .background(
            LinearGradient(
                colors: [
                    currentCategoryAccent.opacity(palette.isDark ? 0.22 : 0.13),
                    palette.cardSurface,
                    palette.cardSurface
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 24, style: .continuous)
        )
    }

    @ViewBuilder
    private func radioTunerDisc(coverUrl: String, accent: Color, isSpinning: Bool) -> some View {
        if isSpinning {
            TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
                let angle = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 18.0) * 20.0
                vinylDiscBody(coverUrl: coverUrl, accent: accent, rotationDegrees: angle)
            }
        } else {
            vinylDiscBody(coverUrl: coverUrl, accent: accent, rotationDegrees: 0)
        }
    }

    private func vinylDiscBody(coverUrl: String, accent: Color, rotationDegrees: Double) -> some View {
        ZStack {
            Circle()
                .fill(
                    RadialGradient(
                        colors: [Color(rgbHex: 0x202736), Color(rgbHex: 0x0B0E16)],
                        center: .center,
                        startRadius: 12,
                        endRadius: 48
                    )
                )
                .frame(width: 92, height: 92)
                .shadow(color: accent.opacity(0.24), radius: 10, x: 0, y: 4)

            Circle()
                .fill(Color.white.opacity(0.05))
                .frame(width: 76, height: 76)

            DiscoverArtworkView(
                urlString: coverUrl,
                size: 56,
                cornerRadius: 28,
                fallbackIcon: "radio.fill",
                fallbackTint: accent
            )

            Circle()
                .fill(palette.cardSurface)
                .frame(width: 12, height: 12)
        }
        .rotationEffect(.degrees(rotationDegrees))
    }

    // MARK: - 8-Category · 70-Station Plaza

    private var radioPlazaSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("电台广场")
                    .font(.system(size: 16.5, weight: .heavy))
                    .foregroundStyle(palette.textPrimary)

                Text("\(filteredStationsForDisplay.count) 席")
                    .font(.system(size: 11.5, weight: .bold).monospacedDigit())
                    .foregroundStyle(currentCategoryAccent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2.5)
                    .background(currentCategoryAccent.opacity(palette.isDark ? 0.16 : 0.11), in: Capsule())

                Spacer()

                Button {
                    BreezeHaptics.selection()
                    withAnimation(BreezeMotion.resolved(BreezeMotion.expressiveMicro, reducedMotion: reducedMotion)) {
                        isPlazaExpanded.toggle()
                    }
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(palette.textSecondary)
                        .rotationEffect(.degrees(isPlazaExpanded ? 180 : 0))
                        .frame(width: 30, height: 30)
                        .background(palette.elevatedCardSurface, in: Circle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, adaptiveLayout.horizontalContentPadding)

            if isPlazaExpanded {
                // 8 Categories + All Sliding Category Tabs (L2 horizontal swipe supported)
                let categoryTabs: [BreezeSlidingCategoryTabItem<String>] = viewModel.radioCategories.map { category in
                    let accent = category == "全部"
                        ? palette.brandPrimary
                        : DiscoverFormatters.radioCategoryAccentColor(category, palette: palette)
                    return BreezeSlidingCategoryTabItem(key: category, label: category, accentColor: accent)
                }

                BreezeSlidingCategoryTabs(
                    tabs: categoryTabs,
                    selectedKey: viewModel.selectedRadioCategory,
                    scrollable: true,
                    onSelectTab: { category in
                        withAnimation(BreezeMotion.resolved(BreezeMotion.categoryContent, reducedMotion: reducedMotion)) {
                            viewModel.selectedRadioCategory = category
                        }
                    }
                )
                .padding(.horizontal, adaptiveLayout.horizontalContentPadding)

                if visiblePlazaStations.isEmpty {
                    Text("当前分类暂无电台")
                        .font(.system(size: 13))
                        .foregroundStyle(palette.textSecondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 28)
                } else {
                    LazyVGrid(columns: stationColumns, spacing: 10) {
                        ForEach(visiblePlazaStations) { station in
                            radioStationCard(station)
                        }
                    }
                    .padding(.horizontal, adaptiveLayout.horizontalContentPadding)
                    .simultaneousGesture(
                        DragGesture(minimumDistance: 36)
                            .onEnded { value in
                                guard value.startLocation.x > 32 else { return }
                                let dx = value.translation.width
                                let dy = value.translation.height
                                guard abs(dx) > 54, abs(dx) > abs(dy) * 1.45 else { return }
                                let cats = viewModel.radioCategories
                                guard let idx = cats.firstIndex(of: viewModel.selectedRadioCategory) else { return }
                                let nextIdx = dx < 0 ? min(idx + 1, cats.count - 1) : max(idx - 1, 0)
                                guard nextIdx != idx else { return }
                                BreezeHaptics.selection()
                                withAnimation(BreezeMotion.resolved(BreezeMotion.categoryContent, reducedMotion: reducedMotion)) {
                                    viewModel.selectedRadioCategory = cats[nextIdx]
                                }
                            }
                    )

                    let hiddenCount = max(0, filteredStationsForDisplay.count - visiblePlazaStations.count)
                    if hiddenCount > 0 {
                        Button {
                            BreezeHaptics.selection()
                            withAnimation(BreezeMotion.resolved(BreezeMotion.curtainCollapse, reducedMotion: reducedMotion)) {
                                showAllStationsInAllTab = true
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Text("展开剩余 \(hiddenCount) 席全部官方电台")
                                    .font(.system(size: 13, weight: .bold))
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 11, weight: .bold))
                            }
                            .foregroundStyle(palette.brandPrimary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(
                                palette.brandPrimary.opacity(palette.isDark ? 0.14 : 0.09),
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                            )
                        }
                        .buttonStyle(.plain)
                        .padding(.horizontal, adaptiveLayout.horizontalContentPadding)
                    }
                }
            }
        }
    }

    private func radioStationCard(_ station: FmChannel) -> some View {
        let isSelected = station.id == currentStation.id
        let isLoadingThis = viewModel.loadingRadioStationId == station.id
        let accent = DiscoverFormatters.radioCategoryAccentColor(station.category, palette: palette)
        let coverShape = RoundedRectangle(cornerRadius: 16, style: .continuous)

        return Button {
            BreezeHaptics.mediumImpact()
            Task { await playStationImmediately(station) }
        } label: {
            VStack(alignment: .leading, spacing: 7) {
                GeometryReader { geo in
                    ZStack {
                        DiscoverArtworkView(
                            urlString: station.coverUrl,
                            width: geo.size.width,
                            height: geo.size.height,
                            cornerRadius: 16,
                            fallbackIcon: "radio.fill",
                            fallbackTint: accent
                        )

                        LinearGradient(
                            colors: [
                                Color.black.opacity(0.28),
                                Color.clear,
                                Color.black.opacity(0.58)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .clipShape(coverShape)

                        VStack {
                            HStack {
                                HStack(spacing: 4) {
                                    if isSelected {
                                        Image(systemName: "waveform")
                                            .font(.system(size: 9.5, weight: .bold))
                                        Text("正在调频")
                                            .font(.system(size: 10, weight: .heavy))
                                    } else {
                                        Circle()
                                            .fill(accent)
                                            .frame(width: 5.5, height: 5.5)
                                        Text(fmFrequencyLabel(for: station.id))
                                            .font(.system(size: 10, weight: .bold).monospacedDigit())
                                    }
                                }
                                .foregroundStyle(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3.5)
                                .background(
                                    isSelected ? accent.opacity(0.92) : Color.black.opacity(0.46),
                                    in: Capsule()
                                )

                                Spacer()
                            }

                            Spacer()

                            HStack(alignment: .bottom) {
                                Text(station.category)
                                    .font(.system(size: 10.5, weight: .bold))
                                    .foregroundStyle(.white.opacity(0.88))
                                    .lineLimit(1)

                                Spacer()

                                ZStack {
                                    Circle()
                                        .fill(accent)
                                        .frame(width: 30, height: 30)
                                        .shadow(color: accent.opacity(0.38), radius: 5, x: 0, y: 2)
                                    if isLoadingThis {
                                        ProgressView()
                                            .tint(.white)
                                            .scaleEffect(0.64)
                                    } else {
                                        Image(systemName: isSelected && isPlaying ? "waveform" : "play.fill")
                                            .font(.system(size: 11.5, weight: .bold))
                                            .foregroundStyle(.white)
                                            .offset(x: (isSelected && isPlaying) ? 0 : 0.6)
                                    }
                                }
                            }
                        }
                        .padding(9)
                    }
                }
                .aspectRatio(1.58, contentMode: .fit)
                .overlay(
                    coverShape
                        .strokeBorder(isSelected ? accent.opacity(0.65) : Color.clear, lineWidth: 1.6)
                )

                VStack(alignment: .leading, spacing: 2) {
                    Text(station.name)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(isSelected ? accent : palette.textPrimary)
                        .lineLimit(1)

                    Text(isLoadingThis ? "正在拉流起播..." : (station.desc.isEmpty ? station.category : station.desc))
                        .font(.system(size: 11.5))
                        .foregroundStyle(isLoadingThis ? accent : palette.textSecondary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 2)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.96, pressedOpacity: 0.92))
        .accessibilityLabel("播放电台 \(station.name)")
    }

    // MARK: - Current Station Track Preview List

    private var currentStationPreviewSection: some View {
        let sourceKey = "radio:\(currentStation.id)"
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("「\(currentStation.name)」精选曲目")
                        .font(.system(size: 16, weight: .heavy))
                        .foregroundStyle(palette.textPrimary)
                        .lineLimit(1)
                    Text("已加载 \(viewModel.radioStationSongs.count) 首 · 点击任意歌曲即刻收听电台")
                        .font(.system(size: 11.5))
                        .foregroundStyle(palette.textSecondary)
                }

                Spacer()

                Button {
                    BreezeHaptics.lightImpact()
                    Task {
                        _ = await viewModel.loadRadioStationSongs(
                            channelId: currentStation.id,
                            size: 20,
                            forceNextBatch: true
                        )
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11.5, weight: .bold))
                        Text("换一批")
                            .font(.system(size: 12, weight: .bold))
                    }
                    .foregroundStyle(currentCategoryAccent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(currentCategoryAccent.opacity(palette.isDark ? 0.16 : 0.10), in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(viewModel.radioStationLoading)
            }

            if viewModel.radioStationLoading && viewModel.radioStationSongs.isEmpty {
                VStack(spacing: 10) {
                    ProgressView()
                        .tint(currentCategoryAccent)
                    Text("正在调频至「\(currentStation.name)」...")
                        .font(.system(size: 13))
                        .foregroundStyle(palette.textSecondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 48)
            } else if viewModel.radioStationSongs.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "radio")
                        .font(.system(size: 30, weight: .light))
                        .foregroundStyle(palette.textTertiary)
                    Text("当前电台暂无可播曲目，请尝试换一批")
                        .font(.system(size: 13))
                        .foregroundStyle(palette.textSecondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 40)
            } else if adaptiveLayout.useTwoColumnSongOrCardGrid {
                let cols = [
                    GridItem(.flexible(), spacing: 10),
                    GridItem(.flexible(), spacing: 10)
                ]
                LazyVGrid(columns: cols, spacing: 6) {
                    ForEach(Array(viewModel.radioStationSongs.enumerated()), id: \.element.id) { idx, song in
                        DiscoverSongRow(
                            song: song,
                            orderIndex: idx + 1,
                            isPlaying: DiscoverFormatters.isSameSong(currentSong, song),
                            accentColor: currentCategoryAccent,
                            onTap: {
                                onPlaySongs(song, viewModel.radioStationSongs, sourceKey)
                            },
                            onMore: {
                                onSongMoreClick(song)
                            }
                        )
                    }
                }
            } else {
                LazyVStack(spacing: 4) {
                    ForEach(Array(viewModel.radioStationSongs.enumerated()), id: \.element.id) { idx, song in
                        DiscoverSongRow(
                            song: song,
                            orderIndex: idx + 1,
                            isPlaying: DiscoverFormatters.isSameSong(currentSong, song),
                            accentColor: currentCategoryAccent,
                            onTap: {
                                onPlaySongs(song, viewModel.radioStationSongs, sourceKey)
                            },
                            onMore: {
                                onSongMoreClick(song)
                            }
                        )
                    }
                }
            }
        }
    }

    // MARK: - Actions & Helpers

    private func bootstrapRadioState() async {
        viewModel.bootstrapIfNeeded()
        if !hasAppliedInitialChannel {
            hasAppliedInitialChannel = true
            let trimmed = initialChannelId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            isPlazaExpanded = true
            if trimmed.isEmpty || trimmed.lowercased() == "all" {
                showAllStationsInAllTab = trimmed.lowercased() == "all"
            } else {
                viewModel.selectedRadioStationId = trimmed
            }
        }
        await viewModel.loadRadioCatalog(forceRefresh: false)
        _ = await viewModel.loadRadioStationSongs(
            channelId: viewModel.selectedRadioStationId,
            size: 20,
            forceNextBatch: false
        )
    }

    private func playStationImmediately(_ station: FmChannel) async {
        let songs = await viewModel.fetchAndPlayRadioStation(station)
        if let first = songs.first {
            onPlaySongs(first, songs, "radio:\(station.id)")
        } else {
            viewModel.showToast("「\(station.name)」暂时没有可播曲目，请稍后重试")
        }
    }

    private func fmFrequencyLabel(for id: String) -> String {
        var acc: UInt64 = 5381
        for byte in id.utf8 {
            acc = ((acc << 5) &+ acc) &+ UInt64(byte)
        }
        let major = 88 + Int(acc % 20)
        let minor = Int((acc / 20) % 10)
        return "FM \(major).\(minor)"
    }
}
