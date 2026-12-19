import BreezeCore
import BreezeDesignSystem
import Foundation
import SwiftUI

// MARK: - Lyric Highlight Color Resolution

/// 统一歌词高亮配色对：支持 6 套主题，且在「封面随动」下自动绑定当前曲目 OKLab 高对比度色值。
public struct LyricThemeColorPair: Hashable, Sendable {
    public let primary: Color
    public let secondary: Color
    public let glow: Color
    public let unplayed: Color
    public let secondaryLine: Color
    public let primarySRGB: SRGBColor

    public init(
        primary: Color,
        secondary: Color,
        glow: Color,
        unplayed: Color,
        secondaryLine: Color,
        primarySRGB: SRGBColor = SRGBColor(rgbHex: 0x3898FF)
    ) {
        self.primary = primary
        self.secondary = secondary
        self.glow = glow
        self.unplayed = unplayed
        self.secondaryLine = secondaryLine
        self.primarySRGB = primarySRGB
    }

    public static func resolve(
        theme: LyricHighlightTheme,
        roles: CoverColorRoles,
        meshColors: CoverMeshColors
    ) -> LyricThemeColorPair {
        switch theme {
        case .dynamicCover:
            let pSRGB = CoverColorRolesEngine.readableOnDarkSurface(roles.stageLyricPrimarySRGB, minLuminance: 0.56)
            let sSRGB = CoverColorRolesEngine.readableOnDarkSurface(meshColors.secondaryAccentSRGB, minLuminance: 0.50)
            return LyricThemeColorPair(
                primary: pSRGB.swiftUIColor,
                secondary: sSRGB.swiftUIColor,
                glow: pSRGB.withAlpha(0.55).swiftUIColor,
                unplayed: Color.white.opacity(0.42),
                secondaryLine: Color.white.opacity(0.70),
                primarySRGB: pSRGB
            )
        default:
            let p = Color(argbHex: theme.primaryHex)
            let s = Color(argbHex: theme.secondaryHex)
            return LyricThemeColorPair(
                primary: p,
                secondary: s,
                glow: p.opacity(0.52),
                unplayed: Color.white.opacity(0.42),
                secondaryLine: Color.white.opacity(0.70),
                primarySRGB: SRGBColor(argbHex: theme.primaryHex)
            )
        }
    }
}

// MARK: - LyricInterludeDotsView (>5s Instrumental Interlude 3 Breathing Dots)

/// 超过 5 秒器乐前奏/间奏/尾奏呼吸波点：3 枚连续平滑充能光点，点击可跳转下一段人声开唱。
public struct LyricInterludeDotsView: View {
    public let progress: Double
    public let alignment: LyricAlignment
    public let primaryColor: Color
    public let secondaryColor: Color
    public let dotSize: CGFloat
    public let isActive: Bool
    public let onTapSkipToNextVocal: (() -> Void)?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.breezeIsEnglishUI) private var isEnglish

    public init(
        progress: Double,
        alignment: LyricAlignment = .left,
        primaryColor: Color = .white,
        secondaryColor: Color = Color(rgbHex: 0x3898FF),
        dotSize: CGFloat = 10,
        isActive: Bool = true,
        onTapSkipToNextVocal: (() -> Void)? = nil
    ) {
        self.progress = min(max(progress, 0), 1)
        self.alignment = alignment
        self.primaryColor = primaryColor
        self.secondaryColor = secondaryColor
        self.dotSize = dotSize
        self.isActive = isActive
        self.onTapSkipToNextVocal = onTapSkipToNextVocal
    }

    private var frameAlignment: Alignment {
        switch alignment {
        case .left: return .leading
        case .center: return .center
        case .right: return .trailing
        }
    }

    public var body: some View {
        let clamped = min(max(progress, 0), 1)

        HStack(spacing: dotSize * 1.15) {
            ForEach(0 ..< 3, id: \.self) { index in
                let segStart = Double(index) / 3.0
                let segEnd = Double(index + 1) / 3.0
                let rawFill = (clamped - segStart) / max(segEnd - segStart, 0.001)
                let fill = isActive ? min(max(rawFill, 0), 1) : 0.0
                let eased = fill * fill * (3.0 - 2.0 * fill)
                let isCurrentDot = isActive && clamped >= segStart && clamped < segEnd
                let pulse = (!reduceMotion && isCurrentDot)
                    ? (0.5 + 0.5 * sin(clamped * 3.0 * .pi * 2.0))
                    : 0.0
                let scale: CGFloat = isActive
                    ? CGFloat(0.82 + 0.28 * eased + 0.08 * pulse)
                    : 0.72
                let opacity = isActive
                    ? (0.28 + 0.72 * eased)
                    : 0.22

                Circle()
                    .fill(
                        LinearGradient(
                            colors: [primaryColor, secondaryColor],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: dotSize, height: dotSize)
                    .scaleEffect(scale)
                    .opacity(opacity)
                    .shadow(
                        color: primaryColor.opacity(isActive ? 0.55 * eased : 0),
                        radius: isActive ? 7 * CGFloat(eased) : 0
                    )
            }
        }
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: frameAlignment)
        .contentShape(Rectangle())
        .onTapGesture {
            if let onTapSkipToNextVocal {
                BreezeHaptics.selection()
                onTapSkipToNextVocal()
            }
        }
        .accessibilityLabel(breezeText("器乐间奏呼吸指示", "Instrumental interlude", isEnglish: isEnglish))
    }
}

// MARK: - Word-by-Word Karaoke Line View (Atomic Clusters + Spring Lift + Glow Sweep)

/// 单行统一逐字流光歌词视图：
/// - 支持 KRC 逐字渐进扫光、正在唱字物理 Smoothstep 轻抬/缩放与微光晕；
/// - 英文单词自动聚合为原子簇防半词换行，CJK 单字丝滑流淌；
/// - 非 KRC LRC 歌词平滑降级为整行柔和流光推进；
/// - 减弱动态效果或关闭 `wordByWord` 时自动切换纯净整行高亮。
private struct KaraokeLyricLineView: View {
    let line: LyricLine
    let nextLineStartMs: Int64?
    let isActive: Bool
    let isPast: Bool
    let effectivePositionMs: Int64
    let preferences: LyricDisplayPreferences
    let themeColors: LyricThemeColorPair
    let showTranslation: Bool
    let showPhonetic: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var horizontalAlign: HorizontalAlignment {
        switch preferences.alignment {
        case .left: return .leading
        case .center: return .center
        case .right: return .trailing
        }
    }

    private var textAlignment: TextAlignment {
        switch preferences.alignment {
        case .left: return .leading
        case .center: return .center
        case .right: return .trailing
        }
    }

    private var frameAlignment: Alignment {
        switch preferences.alignment {
        case .left: return .leading
        case .center: return .center
        case .right: return .trailing
        }
    }

    private var scaleAnchor: UnitPoint {
        switch preferences.alignment {
        case .left: return .leading
        case .center: return .center
        case .right: return .trailing
        }
    }

    var body: some View {
        // 统一字号排版 + GPU 合成 .scaleEffect 弹簧放大，彻底消除切句时因换行高度变化导致的整屏跳行抖动
        let baseFontSize = CGFloat(min(max(preferences.fontSize, 16), 34))
        let unifiedFontSize = baseFontSize * 0.94
        let transFontSize = max(12.5, baseFontSize * CGFloat(min(max(preferences.translationScale, 0.65), 1.0)) * 0.76)
        let phoneticFontSize = max(11.5, baseFontSize * 0.56)
        let targetScale: CGFloat = isActive ? 1.07 : 0.96
        let scaleAnim: Animation? = BreezeMotion.resolved(
            .spring(response: 0.34, dampingFraction: 0.78),
            reducedMotion: reduceMotion
        )

        VStack(alignment: horizontalAlign, spacing: 5) {
            // 1. 罗马音 / 音译注音行（位于主歌词上方，与 Android 保持一致）
            if showPhonetic, let phonetic = line.phonetic?.trimmingCharacters(in: .whitespacesAndNewlines), !phonetic.isEmpty {
                Text(phonetic)
                    .font(.system(size: phoneticFontSize, weight: .medium, design: .rounded))
                    .foregroundStyle(isActive ? themeColors.primary.opacity(0.86) : Color.white.opacity(0.36))
                    .multilineTextAlignment(textAlignment)
                    .frame(maxWidth: .infinity, alignment: frameAlignment)
            }

            // 2. 主歌词行（活跃行启用逐字流光扫光，非活跃行零逐字布局轻量绘制，统一字号防跳行）
            if isActive {
                activePrimaryLyric(fontSize: unifiedFontSize)
            } else {
                Text(line.text)
                    .font(.system(size: unifiedFontSize, weight: .semibold, design: .rounded))
                    .foregroundStyle(isPast ? Color.white.opacity(0.46) : themeColors.unplayed)
                    .multilineTextAlignment(textAlignment)
                    .frame(maxWidth: .infinity, alignment: frameAlignment)
            }

            // 3. 双语翻译行（位于主歌词下方）
            if showTranslation, let trans = line.translation?.trimmingCharacters(in: .whitespacesAndNewlines), !trans.isEmpty {
                Text(trans)
                    .font(.system(size: transFontSize, weight: isActive ? .medium : .regular, design: .rounded))
                    .foregroundStyle(isActive ? themeColors.secondaryLine : Color.white.opacity(0.34))
                    .multilineTextAlignment(textAlignment)
                    .frame(maxWidth: .infinity, alignment: frameAlignment)
            }
        }
        .frame(maxWidth: .infinity, alignment: frameAlignment)
        .scaleEffect(targetScale, anchor: scaleAnchor)
        .animation(scaleAnim, value: isActive)
    }

    @ViewBuilder
    private func activePrimaryLyric(fontSize: CGFloat) -> some View {
        let useWordSweep = preferences.wordByWord && !reduceMotion

        if useWordSweep && line.hasWordTiming {
            let clusters = LyricWordCluster.build(from: line.words)
            LyricFlowWordLayout(
                alignment: horizontalAlign,
                horizontalSpacing: 0,
                verticalSpacing: max(4, fontSize * 0.22)
            ) {
                ForEach(clusters) { cluster in
                    KaraokeWordClusterToken(
                        cluster: cluster,
                        positionMs: effectivePositionMs,
                        fontSize: fontSize,
                        themeColors: themeColors
                    )
                }
            }
            .frame(maxWidth: .infinity, alignment: frameAlignment)
        } else if useWordSweep {
            // 无逐字时间轴的 LRC：使用整行柔和流光遮罩扫光
            let lineProgress = Double(line.karaokeProgress(at: effectivePositionMs, nextLineStartMs: nextLineStartMs))
            LrcLineSweepText(
                text: line.text,
                progress: lineProgress,
                fontSize: fontSize,
                textAlignment: textAlignment,
                frameAlignment: frameAlignment,
                themeColors: themeColors
            )
        } else {
            // 减弱动态效果或关闭逐字时：纯净整行渐变高亮
            Text(line.text)
                .font(.system(size: fontSize, weight: .bold, design: .rounded))
                .foregroundStyle(
                    LinearGradient(
                        colors: [themeColors.primary, themeColors.secondary],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .shadow(color: themeColors.glow.opacity(0.45), radius: 10, x: 0, y: 0)
                .multilineTextAlignment(textAlignment)
                .frame(maxWidth: .infinity, alignment: frameAlignment)
        }
    }
}

/// 原子词簇：将 KRC 连续拉丁字母/数字拆字重新聚类，防止英文单词被拆断在两行。
private struct LyricWordCluster: Identifiable {
    let id: Int
    let text: String
    let startTimeMs: Int64
    let endTimeMs: Int64

    var durationMs: Int64 { max(1, endTimeMs - startTimeMs) }

    func progress(at positionMs: Int64) -> Double {
        if positionMs <= startTimeMs { return 0 }
        if positionMs >= endTimeMs { return 1 }
        return Double(positionMs - startTimeMs) / Double(durationMs)
    }

    static func build(from words: [LyricWord]) -> [LyricWordCluster] {
        guard !words.isEmpty else { return [] }
        var result: [LyricWordCluster] = []
        var bufferText = ""
        var bufferStart: Int64 = 0
        var bufferEnd: Int64 = 0
        var nextId = 0

        func flush() {
            guard !bufferText.isEmpty else { return }
            result.append(LyricWordCluster(id: nextId, text: bufferText, startTimeMs: bufferStart, endTimeMs: bufferEnd))
            nextId += 1
            bufferText = ""
        }

        for word in words {
            let text = word.text
            guard !text.isEmpty else { continue }
            let isLatinPiece = text.unicodeScalars.allSatisfy { scalar in
                let v = scalar.value
                return (v >= 0x0041 && v <= 0x005A)
                    || (v >= 0x0061 && v <= 0x007A)
                    || (v >= 0x0030 && v <= 0x0039)
                    || v == 0x0027 || v == 0x002D
            }
            if isLatinPiece {
                if bufferText.isEmpty {
                    bufferText = text
                    bufferStart = word.startTimeMs
                    bufferEnd = word.endTimeMs
                } else {
                    bufferText += text
                    bufferEnd = max(bufferEnd, word.endTimeMs)
                }
            } else {
                flush()
                result.append(LyricWordCluster(id: nextId, text: text, startTimeMs: word.startTimeMs, endTimeMs: word.endTimeMs))
                nextId += 1
            }
        }
        flush()
        return result
    }
}

/// 单个原子词簇的逐字流光扫光 + Smoothstep 物理微抬 + 微缩放 + 柔光渲染单元。
private struct KaraokeWordClusterToken: View {
    let cluster: LyricWordCluster
    let positionMs: Int64
    let fontSize: CGFloat
    let themeColors: LyricThemeColorPair

    var body: some View {
        let p = cluster.progress(at: positionMs)
        let isSinging = p > 0.001 && p < 0.999
        let isSung = p >= 0.999

        // Smoothstep 攻入与优雅释放曲线（模拟 LyricMotionEngine 的轻抬物理感）
        let liftProfile: Double = {
            if p <= 0.001 { return 0 }
            if p >= 0.999 { return 0.16 }
            let attack = min(p / 0.28, 1.0)
            let smoothAttack = attack * attack * (3.0 - 2.0 * attack)
            let sustain = 1.0 - 0.35 * max(0, (p - 0.65) / 0.35)
            return smoothAttack * sustain
        }()

        let yLift = -CGFloat(liftProfile) * 2.8
        let wordScale = 1.0 + CGFloat(liftProfile) * 0.045
        let glowStrength = isSinging ? (0.42 + 0.58 * liftProfile) : (isSung ? 0.24 : 0.0)

        let baseText = Text(cluster.text)
            .font(.system(size: fontSize, weight: .bold, design: .rounded))

        ZStack {
            // 底层未唱态柔白基字
            baseText
                .foregroundStyle(themeColors.unplayed)

            // 顶层已唱高亮渐进扫光遮罩
            if p > 0.001 {
                baseText
                    .foregroundStyle(
                        LinearGradient(
                            colors: [themeColors.primary, themeColors.secondary],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .mask {
                        GeometryReader { geo in
                            let softFeather = min(max(geo.size.width * 0.18, 4), 14)
                            let revealWidth = geo.size.width * CGFloat(p) + softFeather * (isSung ? 1.0 : 0.5)
                            HStack(spacing: 0) {
                                Rectangle()
                                    .fill(Color.white)
                                    .frame(width: max(0, revealWidth - softFeather))
                                LinearGradient(
                                    colors: [.white, .clear],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                                .frame(width: isSung ? 0 : softFeather)
                                Spacer(minLength: 0)
                            }
                        }
                    }
                    .shadow(
                        color: themeColors.glow.opacity(glowStrength),
                        radius: isSinging ? 9 : 4,
                        x: 0,
                        y: 0
                    )
            }
        }
        .scaleEffect(wordScale)
        .offset(y: yLift)
    }
}

/// 无逐字时间轴的 LRC 整行柔和渐变推进。
private struct LrcLineSweepText: View {
    let text: String
    let progress: Double
    let fontSize: CGFloat
    var fontWeight: Font.Weight = .bold
    var lineLimit: Int? = nil
    let textAlignment: TextAlignment
    let frameAlignment: Alignment
    let themeColors: LyricThemeColorPair

    var body: some View {
        let p = min(max(progress, 0), 1)
        let styled = Text(text)
            .font(.system(size: fontSize, weight: fontWeight, design: .rounded))
            .multilineTextAlignment(textAlignment)
            .lineLimit(lineLimit)
            .truncationMode(.tail)
            .frame(maxWidth: .infinity, alignment: frameAlignment)

        if p >= 0.999 {
            styled
                .foregroundStyle(
                    LinearGradient(
                        colors: [themeColors.primary, themeColors.secondary],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .shadow(color: themeColors.glow.opacity(0.34), radius: 8, x: 0, y: 0)
        } else {
            ZStack {
                styled.foregroundStyle(themeColors.unplayed)
                styled
                    .foregroundStyle(
                        LinearGradient(
                            colors: [themeColors.primary, themeColors.secondary],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .mask {
                        GeometryReader { geo in
                            let w = geo.size.width
                            let feather: CGFloat = 22
                            let fillW = w * CGFloat(p)
                            HStack(spacing: 0) {
                                Rectangle()
                                    .fill(Color.white)
                                    .frame(width: max(0, fillW))
                                LinearGradient(colors: [.white, .clear], startPoint: .leading, endPoint: .trailing)
                                    .frame(width: p >= 0.99 ? 0 : feather)
                                Spacer(minLength: 0)
                            }
                        }
                    }
                    .shadow(color: themeColors.glow.opacity(0.36), radius: 8, x: 0, y: 0)
            }
        }
    }
}

/// 自研 iOS 17+ `Layout` 协议流式词簇自动换行引擎，支持居左 / 居中 / 居右三种精准排版。
private struct LyricFlowWordLayout: Layout {
    var alignment: HorizontalAlignment
    var horizontalSpacing: CGFloat
    var verticalSpacing: CGFloat

    struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? 340
        let rows = computeRows(maxWidth: maxW, subviews: subviews)
        let totalH = rows.reduce(CGFloat(0)) { $0 + $1.height }
            + CGFloat(max(0, rows.count - 1)) * verticalSpacing
        let actualW = proposal.width ?? rows.map(\.width).max() ?? 0
        return CGSize(width: actualW, height: totalH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = computeRows(maxWidth: bounds.width, subviews: subviews)
        var cursorY = bounds.minY
        for row in rows {
            let startX: CGFloat
            switch alignment {
            case .leading:
                startX = bounds.minX
            case .center:
                startX = bounds.minX + max(0, (bounds.width - row.width) * 0.5)
            case .trailing:
                startX = bounds.maxX - row.width
            default:
                startX = bounds.minX
            }
            var cursorX = startX
            for idx in row.indices {
                let sz = subviews[idx].sizeThatFits(.unspecified)
                let yOffset = (row.height - sz.height) * 0.5
                subviews[idx].place(
                    at: CGPoint(x: cursorX, y: cursorY + yOffset),
                    anchor: .topLeading,
                    proposal: ProposedViewSize(sz)
                )
                cursorX += sz.width + horizontalSpacing
            }
            cursorY += row.height + verticalSpacing
        }
    }

    private func computeRows(maxWidth: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var current = Row()
        let safeMaxW = max(maxWidth, 60)

        for idx in subviews.indices {
            let sz = subviews[idx].sizeThatFits(.unspecified)
            let needed = current.indices.isEmpty ? sz.width : (current.width + horizontalSpacing + sz.width)
            if needed > safeMaxW && !current.indices.isEmpty {
                rows.append(current)
                current = Row(indices: [idx], width: sz.width, height: sz.height)
            } else {
                current.indices.append(idx)
                current.width = needed
                current.height = max(current.height, sz.height)
            }
        }
        if !current.indices.isEmpty {
            rows.append(current)
        }
        return rows
    }
}

// MARK: - PortraitLyricPreviewStrip (Left-Aligned Bold Cover Stage Preview Strip)

/// 竖屏封面页下方的左对齐大字实时歌词预览带（固定高度不抖动，点击展开全屏逐字歌词页）。
public struct PortraitLyricPreviewStrip: View {
    public let bindings: PlayerStageBindings
    public let roles: CoverColorRoles
    public let meshColors: CoverMeshColors
    public let primaryInk: Color
    public let secondaryInk: Color
    public let onTapOpenFullLyrics: () -> Void

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.breezeAdaptiveLayout) private var adaptiveLayout
    @Environment(\.breezeIsEnglishUI) private var isEnglish

    public init(
        bindings: PlayerStageBindings,
        roles: CoverColorRoles,
        meshColors: CoverMeshColors,
        primaryInk: Color = .white,
        secondaryInk: Color = Color.white.opacity(0.62),
        onTapOpenFullLyrics: @escaping () -> Void
    ) {
        self.bindings = bindings
        self.roles = roles
        self.meshColors = meshColors
        self.primaryInk = primaryInk
        self.secondaryInk = secondaryInk
        self.onTapOpenFullLyrics = onTapOpenFullLyrics
    }

    public var body: some View {
        let state = bindings.state
        let prefs = state.lyricPreferences
        let isLarge = adaptiveLayout.isLargeScreenDevice
        let containerHeight: CGFloat = isLarge ? 104 : 84
        let primaryFontSize: CGFloat = isLarge ? 23 : 19.5
        let secondaryFontSize: CGFloat = isLarge ? 17 : 15
        let themeColors = LyricThemeColorPair.resolve(theme: prefs.highlightTheme, roles: roles, meshColors: meshColors)
        let shouldTick = state.isPlaying && !state.lyricData.isEmpty && scenePhase == .active && !reduceMotion

        Button {
            BreezeHaptics.selection()
            onTapOpenFullLyrics()
        } label: {
            TimelineView(.animation(paused: !shouldTick)) { _ in
                let rawPos = state.isPlaying ? bindings.actions.livePositionMsProvider() : state.positionMs
                let effectivePos = max(0, rawPos + state.effectiveLyricOffsetMs)
                let lyricData = state.lyricData
                let activeIdx = lyricData.isEmpty ? -1 : lyricData.lineIndex(at: effectivePos)
                let interludeP: Float = lyricData.isEmpty
                    ? -1
                    : lyricData.interludeProgress(at: effectivePos, currentIndex: activeIdx, minGapMs: 5_000)
                let isInterlude = interludeP >= 0

                VStack(alignment: .leading, spacing: isLarge ? 6 : 4) {
                    if lyricData.isEmpty {
                        Text(breezeText("轻触展开全屏歌词", "Tap for full lyrics", isEnglish: isEnglish))
                            .font(.system(size: primaryFontSize, weight: .bold, design: .rounded))
                            .foregroundStyle(primaryInk)
                            .multilineTextAlignment(.leading)
                            .lineLimit(2)
                            .truncationMode(.tail)
                            .frame(maxWidth: .infinity, alignment: .leading)

                        if let song = state.currentSong,
                           !song.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Text(breezeText("《\(song.title)》", song.title, isEnglish: isEnglish))
                                .font(.system(size: secondaryFontSize, weight: .medium, design: .rounded))
                                .foregroundStyle(secondaryInk)
                                .multilineTextAlignment(.leading)
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    } else if isInterlude {
                        LyricInterludeDotsView(
                            progress: Double(interludeP),
                            alignment: .left,
                            primaryColor: primaryInk,
                            secondaryColor: roles.controlAccent,
                            dotSize: isLarge ? 11.5 : 9.5,
                            isActive: true
                        )

                        let upcomingLine: LyricLine? = {
                            if activeIdx < 0 {
                                return lyricData.lines.first
                            }
                            if (activeIdx + 1) < lyricData.lines.count {
                                return lyricData.lines[activeIdx + 1]
                            }
                            return nil
                        }()
                        if let nextLine = upcomingLine, !nextLine.text.isEmpty {
                            Text(nextLine.text)
                                .font(.system(size: secondaryFontSize, weight: .medium, design: .rounded))
                                .foregroundStyle(secondaryInk.opacity(0.76))
                                .multilineTextAlignment(.leading)
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    } else if activeIdx >= 0 && activeIdx < lyricData.lines.count {
                        let line = lyricData.lines[activeIdx]
                        let nextStart = (activeIdx + 1) < lyricData.lines.count ? lyricData.lines[activeIdx + 1].startTimeMs : nil
                        let lineProg = Double(line.karaokeProgress(at: effectivePos, nextLineStartMs: nextStart))
                        let previewColors = LyricThemeColorPair(
                            primary: primaryInk,
                            secondary: prefs.highlightTheme == .dynamicCover ? primaryInk : themeColors.primary,
                            glow: themeColors.glow.opacity(0.32),
                            unplayed: primaryInk.opacity(0.58),
                            secondaryLine: secondaryInk
                        )

                        LrcLineSweepText(
                            text: line.text,
                            progress: prefs.wordByWord && !reduceMotion ? lineProg : 1.0,
                            fontSize: primaryFontSize,
                            fontWeight: .heavy,
                            lineLimit: 2,
                            textAlignment: .leading,
                            frameAlignment: .leading,
                            themeColors: previewColors
                        )

                        let trimmedTrans = line.translation?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                        if prefs.showTranslation && !trimmedTrans.isEmpty {
                            Text(trimmedTrans)
                                .font(.system(size: secondaryFontSize, weight: .medium, design: .rounded))
                                .foregroundStyle(secondaryInk.opacity(0.76))
                                .multilineTextAlignment(.leading)
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        } else if (activeIdx + 1) < lyricData.lines.count {
                            Text(lyricData.lines[activeIdx + 1].text)
                                .font(.system(size: secondaryFontSize, weight: .medium, design: .rounded))
                                .foregroundStyle(secondaryInk.opacity(0.76))
                                .multilineTextAlignment(.leading)
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    } else if let first = lyricData.lines.first {
                        Text(first.text)
                            .font(.system(size: primaryFontSize, weight: .bold, design: .rounded))
                            .foregroundStyle(primaryInk)
                            .multilineTextAlignment(.leading)
                            .lineLimit(2)
                            .truncationMode(.tail)
                            .frame(maxWidth: .infinity, alignment: .leading)

                        if lyricData.lines.count > 1 {
                            Text(lyricData.lines[1].text)
                                .font(.system(size: secondaryFontSize, weight: .medium, design: .rounded))
                                .foregroundStyle(secondaryInk.opacity(0.76))
                                .multilineTextAlignment(.leading)
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: containerHeight, alignment: isInterlude ? .leading : .topLeading)
                .contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(breezeText("实时歌词预览，轻点进入全屏歌词", "Live lyrics preview, tap for full screen", isEnglish: isEnglish))
        .accessibilityAddTraits(.isButton)
    }
}

// MARK: - DedicatedLyricView (Full-Surface Karaoke Stage + Depth Blur + Drag-to-Scrub + Minimal Controls)

/// 旗舰全屏逐字流光歌词页（兼顾竖屏全屏歌词页与横屏/iPad 右栏歌词舞台）：
/// - 基于 `LyricData.buildTimeline(...)` 无缝整合人声行与 >5s 器乐间奏呼吸波点；
/// - 120Hz `TimelineView` 驱动逐字扫光、Smoothstep 物理轻抬与柔光晕；
/// - 按行距阶梯 `.blur()` 景深模糊（兼容减弱动态效果与开关）；
/// - 拖动歌词时实时在黄金中线浮现虚线准星 + 时间戳胶囊 + 一键 Seek 按钮；
/// - 竖屏右侧悬浮无边框磨砂工具栈（心 / 译 / 音 / 设置）+ 底部极简单行播控栏；
/// - 横屏/iPad 右栏悬浮纯净无底色微型工具栈（译 / 音 / 设置）。
public struct DedicatedLyricView: View {
    public let bindings: PlayerStageBindings
    public let roles: CoverColorRoles
    public let meshColors: CoverMeshColors
    public let isLandscapeCompactPane: Bool
    public let routeMonitor: PlayerAudioRouteMonitor?
    public let onTapReturnToCover: (() -> Void)?
    public let onOpenLyricSettings: () -> Void
    public let onOpenLyricPoster: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.breezeIsEnglishUI) private var isEnglish
    @Environment(\.scenePhase) private var scenePhase

    @State private var isUserScrubbing: Bool = false
    @State private var scrubTargetIndex: Int = 0
    @State private var scrubTargetTimeMs: Int64 = 0
    @State private var scrubHideTask: Task<Void, Never>?
    @State private var lastAutoScrolledKey: String = ""
    @State private var showOffsetAdjustPill: Bool = false

    public init(
        bindings: PlayerStageBindings,
        roles: CoverColorRoles,
        meshColors: CoverMeshColors,
        isLandscapeCompactPane: Bool = false,
        routeMonitor: PlayerAudioRouteMonitor? = nil,
        onTapReturnToCover: (() -> Void)? = nil,
        onOpenLyricSettings: @escaping () -> Void,
        onOpenLyricPoster: @escaping () -> Void
    ) {
        self.bindings = bindings
        self.roles = roles
        self.meshColors = meshColors
        self.isLandscapeCompactPane = isLandscapeCompactPane
        self.routeMonitor = routeMonitor
        self.onTapReturnToCover = onTapReturnToCover
        self.onOpenLyricSettings = onOpenLyricSettings
        self.onOpenLyricPoster = onOpenLyricPoster
    }

    public var body: some View {
        let state = bindings.state
        let prefs = state.lyricPreferences
        let themeColors = LyricThemeColorPair.resolve(theme: prefs.highlightTheme, roles: roles, meshColors: meshColors)
        let song = state.currentSong
        let durationMs = max(state.durationMs, song?.durationMs ?? 0)
        let timeline = state.lyricData.buildTimeline(
            songDurationMs: durationMs,
            minInterludeMs: LyricData.longInterludeThresholdMs,
            minOutroMs: LyricData.defaultOutroThresholdMs
        )
        let showTransBtn = song.map { PlayerFormatting.shouldShowTranslationButton(song: $0, lyricData: state.lyricData) } ?? false
        let showPhoneticBtn = song.map { PlayerFormatting.shouldShowPhoneticButton(song: $0, lyricData: state.lyricData) } ?? false
        let shouldTickActiveRow = state.isPlaying && !timeline.isEmpty && scenePhase == .active && !reduceMotion
        let coarseEffectivePos = max(0, state.positionMs + state.effectiveLyricOffsetMs)
        let activeTimelineIdx = timeline.itemIndex(at: coarseEffectivePos)
        let rowLeadingPadding: CGFloat = isLandscapeCompactPane ? 16 : 24
        let rowTrailingPadding: CGFloat = isLandscapeCompactPane ? 56 : (prefs.alignment == .center ? 24 : 64)
        let depthAnim: Animation? = BreezeMotion.resolved(.easeOut(duration: 0.28), reducedMotion: reduceMotion)

        VStack(spacing: 0) {
            // 1. 核心全表面歌词滚屏舞台（外层脱离高频 TimelineView，仅当前活跃卡拉 OK 行内部 120Hz 刷帧）
            GeometryReader { stageGeo in
                let stageHeight = max(stageGeo.size.height, 200)
                let verticalInset = stageHeight * 0.36

                ZStack {
                    if timeline.isEmpty {
                        emptyLyricPlaceholder(song: song)
                    } else {
                        ScrollViewReader { scrollProxy in
                            ScrollView(.vertical, showsIndicators: false) {
                                LazyVStack(spacing: CGFloat(max(8, prefs.lineSpacing))) {
                                    Color.clear.frame(height: verticalInset)

                                    ForEach(Array(timeline.items.enumerated()), id: \.element.id) { idx, item in
                                        let distance = activeTimelineIdx >= 0 ? abs(idx - activeTimelineIdx) : idx
                                        let isCurrent = idx == activeTimelineIdx
                                        let isPast = activeTimelineIdx >= 0 && idx < activeTimelineIdx
                                        let blurRadius = resolvedDepthBlur(
                                            distance: distance,
                                            prefs: prefs,
                                            isScrubbing: isUserScrubbing
                                        )

                                        timelineRowView(
                                            item: item,
                                            timeline: timeline,
                                            itemIndex: idx,
                                            isCurrent: isCurrent,
                                            isPast: isPast,
                                            coarseEffectivePositionMs: coarseEffectivePos,
                                            shouldTickActiveRow: shouldTickActiveRow,
                                            effectiveLyricOffsetMs: state.effectiveLyricOffsetMs,
                                            isPlaying: state.isPlaying,
                                            prefs: prefs,
                                            themeColors: themeColors,
                                            showTranslation: prefs.showTranslation && showTransBtn,
                                            showPhonetic: prefs.showPhonetic && showPhoneticBtn
                                        )
                                        .blur(radius: blurRadius)
                                        .opacity(isUserScrubbing ? (idx == scrubTargetIndex ? 1.0 : 0.62) : (isCurrent ? 1.0 : max(0.32, 0.78 - Double(distance) * 0.14)))
                                        .animation(depthAnim, value: activeTimelineIdx)
                                        .padding(.leading, rowLeadingPadding)
                                        .padding(.trailing, rowTrailingPadding)
                                        .background {
                                            if isUserScrubbing {
                                                GeometryReader { rowGeo in
                                                    Color.clear.preference(
                                                        key: LyricRowCenterPreferenceKey.self,
                                                        value: [LyricRowGeometryMetric(
                                                            index: idx,
                                                            startTimeMs: item.startTimeMs,
                                                            midY: rowGeo.frame(in: .named("breezeLyricStage")).midY
                                                        )]
                                                    )
                                                }
                                            }
                                        }
                                        .id(item.id)
                                    }

                                    Color.clear.frame(height: verticalInset)
                                }
                                .frame(minHeight: stageHeight)
                                .background {
                                    if onTapReturnToCover != nil || isUserScrubbing {
                                        Color.clear
                                            .contentShape(Rectangle())
                                            .onTapGesture {
                                                handleEmptyStageTap()
                                            }
                                    }
                                }
                            }
                            .coordinateSpace(name: "breezeLyricStage")
                            .simultaneousGesture(
                                DragGesture(minimumDistance: 8)
                                    .onChanged { _ in
                                        beginScrubMode()
                                    }
                                    .onEnded { _ in
                                        scheduleScrubExit()
                                    }
                            )
                            .onPreferenceChange(LyricRowCenterPreferenceKey.self) { metrics in
                                guard isUserScrubbing, !metrics.isEmpty else { return }
                                let targetY = stageHeight * 0.44
                                if let closest = metrics.min(by: { abs($0.midY - targetY) < abs($1.midY - targetY) }) {
                                    if closest.index != scrubTargetIndex {
                                        scrubTargetIndex = closest.index
                                        scrubTargetTimeMs = closest.startTimeMs
                                        BreezeHaptics.selection()
                                    }
                                }
                            }
                            .mask {
                                // 上下柔和羽化边缘，消除硬截断
                                LinearGradient(
                                    gradient: Gradient(stops: [
                                        .init(color: .clear, location: 0.00),
                                        .init(color: .white, location: 0.12),
                                        .init(color: .white, location: 0.86),
                                        .init(color: .clear, location: 1.00)
                                    ]),
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            }
                            .onChange(of: song?.id) { _, _ in
                                scrubHideTask?.cancel()
                                scrubHideTask = nil
                                isUserScrubbing = false
                                scrubTargetIndex = 0
                                scrubTargetTimeMs = 0
                                lastAutoScrolledKey = ""
                                if let firstKey = timeline.items.first?.id {
                                    scrollProxy.scrollTo(firstKey, anchor: UnitPoint(x: 0.5, y: 0.42))
                                }
                            }
                            .onChange(of: activeTimelineIdx) { _, newIdx in
                                guard !isUserScrubbing,
                                      newIdx >= 0,
                                      timeline.items.indices.contains(newIdx) else { return }
                                let key = timeline.items[newIdx].id
                                guard key != lastAutoScrolledKey else { return }
                                lastAutoScrolledKey = key
                                withAnimation(BreezeMotion.resolved(BreezeMotion.lyricSmoothScroll, reducedMotion: reduceMotion)) {
                                    scrollProxy.scrollTo(key, anchor: UnitPoint(x: 0.5, y: 0.42))
                                }
                            }
                            .onAppear {
                                if activeTimelineIdx >= 0, timeline.items.indices.contains(activeTimelineIdx) {
                                    let key = timeline.items[activeTimelineIdx].id
                                    lastAutoScrolledKey = key
                                    scrollProxy.scrollTo(key, anchor: UnitPoint(x: 0.5, y: 0.42))
                                }
                            }
                        }

                        // 拖动歌词实时中心定位虚线准星 + 时间戳 + 一键精准 Seek
                        if isUserScrubbing {
                            scrubCenterGuideOverlay(
                                stageHeight: stageHeight,
                                accentColor: themeColors.primary
                            )
                            .transition(.opacity.animation(.easeOut(duration: 0.18)))
                        }
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if !isLandscapeCompactPane && state.effectiveLyricOffsetMs != 0 {
                        Button {
                            BreezeHaptics.selection()
                            withAnimation(BreezeMotion.expressiveMicro) {
                                showOffsetAdjustPill.toggle()
                            }
                        } label: {
                            Text(formatOffsetLabel(state.effectiveLyricOffsetMs))
                                .font(.system(size: 11, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(themeColors.primary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4.5)
                                .background(Capsule().fill(Color.white.opacity(0.12)))
                        }
                        .buttonStyle(BreezeSoftPressButtonStyle())
                        .accessibilityLabel(
                            breezeText(
                                "歌词时间偏移 \(formatOffsetLabel(state.effectiveLyricOffsetMs))，点击微调",
                                "Lyric offset \(formatOffsetLabel(state.effectiveLyricOffsetMs)), tap to adjust",
                                isEnglish: isEnglish
                            )
                        )
                        .padding(.top, 6)
                        .padding(.trailing, 18)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if isLandscapeCompactPane {
                        landscapeRightMiniDock(
                            prefs: prefs,
                            themeColors: themeColors,
                            showTransBtn: showTransBtn,
                            showPhoneticBtn: showPhoneticBtn
                        )
                        .padding(.trailing, 18)
                        .padding(.bottom, 16)
                    } else {
                        portraitRightFrostedDock(
                            state: state,
                            prefs: prefs,
                            themeColors: themeColors,
                            showTransBtn: showTransBtn,
                            showPhoneticBtn: showPhoneticBtn
                        )
                        .padding(.trailing, 18)
                        .padding(.bottom, 16)
                    }
                }
            }

            // 2. 可展开式歌词偏移微调快捷胶囊（-0.5s / 归零 / +0.5s）
            if showOffsetAdjustPill {
                lyricOffsetQuickPill(prefs: prefs, accentColor: themeColors.primary)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 8)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            // 3. 竖屏专属底部极简单行播控栏（横屏/iPad双栏左侧已有完整播控 Dock）
            if !isLandscapeCompactPane {
                LyricPageMinimalBottomBar(
                    bindings: bindings,
                    accentColor: themeColors.primary
                )
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("breeze.player.lyric.stage")
        .onDisappear {
            scrubHideTask?.cancel()
        }
    }

    private func handleEmptyStageTap() {
        if isUserScrubbing {
            scrubHideTask?.cancel()
            withAnimation(.easeOut(duration: 0.18)) {
                isUserScrubbing = false
            }
        } else if let onTapReturnToCover {
            BreezeHaptics.selection()
            onTapReturnToCover()
        }
    }

    // MARK: - Portrait Right-Bottom Frosted Vertical Dock (1:1 Android)

    private func portraitRightFrostedDock(
        state: PlayerStageState,
        prefs: LyricDisplayPreferences,
        themeColors: LyricThemeColorPair,
        showTransBtn: Bool,
        showPhoneticBtn: Bool
    ) -> some View {
        let heartTintSRGB = SRGBColor(rgbHex: 0xFF4D6D)

        return BreezeGlassEffectContainer(spacing: 12) {
            VStack(spacing: 12) {
                LyricRightDockGlassButton(
                    active: state.isFavorite,
                    activeColor: Color(rgbHex: 0xFF4D6D),
                    activeTintSRGB: heartTintSRGB
                ) {
                    BreezeHaptics.favoritePop()
                    bindings.actions.onToggleFavorite()
                } content: {
                    PlumpHeartGlyph(
                        isFavorite: state.isFavorite,
                        color: state.isFavorite ? Color(rgbHex: 0xFF4D6D) : Color.white.opacity(0.90),
                        size: 20
                    )
                }
                .accessibilityLabel(
                    breezeText(
                        state.isFavorite ? "取消喜欢" : "喜欢此曲",
                        state.isFavorite ? "Remove from Favorites" : "Favorite",
                        isEnglish: isEnglish
                    )
                )

                if showTransBtn {
                    LyricRightDockGlassButton(
                        active: prefs.showTranslation,
                        activeColor: themeColors.primary,
                        activeTintSRGB: themeColors.primarySRGB
                    ) {
                        var next = prefs
                        next.showTranslation.toggle()
                        BreezeHaptics.selection()
                        bindings.actions.onUpdateLyricPreferences(next)
                    } content: {
                        ZStack {
                            Text("译")
                                .font(.system(size: 13.5, weight: .heavy, design: .rounded))
                                .foregroundStyle(prefs.showTranslation ? Color.white : Color.white.opacity(0.78))

                            if prefs.showTranslation {
                                VStack {
                                    Spacer(minLength: 0)
                                    Capsule(style: .continuous)
                                        .fill(themeColors.primary)
                                        .frame(width: 10, height: 2.5)
                                        .padding(.bottom, 5)
                                }
                            }
                        }
                    }
                    .accessibilityLabel(
                        breezeText(
                            prefs.showTranslation ? "关闭翻译" : "显示翻译",
                            prefs.showTranslation ? "Hide translation" : "Show translation",
                            isEnglish: isEnglish
                        )
                    )
                    .transition(.scale.combined(with: .opacity))
                }

                if showPhoneticBtn {
                    LyricRightDockGlassButton(
                        active: prefs.showPhonetic,
                        activeColor: themeColors.primary,
                        activeTintSRGB: themeColors.primarySRGB
                    ) {
                        var next = prefs
                        next.showPhonetic.toggle()
                        BreezeHaptics.selection()
                        bindings.actions.onUpdateLyricPreferences(next)
                    } content: {
                        ZStack {
                            Text("音")
                                .font(.system(size: 13.5, weight: .heavy, design: .rounded))
                                .foregroundStyle(prefs.showPhonetic ? Color.white : Color.white.opacity(0.78))

                            if prefs.showPhonetic {
                                VStack {
                                    Spacer(minLength: 0)
                                    Capsule(style: .continuous)
                                        .fill(themeColors.primary)
                                        .frame(width: 10, height: 2.5)
                                        .padding(.bottom, 5)
                                }
                            }
                        }
                    }
                    .accessibilityLabel(
                        breezeText(
                            prefs.showPhonetic ? "关闭注音" : "显示注音",
                            prefs.showPhonetic ? "Hide phonetic" : "Show phonetic",
                            isEnglish: isEnglish
                        )
                    )
                    .transition(.scale.combined(with: .opacity))
                }

                LyricRightDockGlassButton(
                    active: false,
                    activeColor: themeColors.primary,
                    activeTintSRGB: themeColors.primarySRGB
                ) {
                    BreezeHaptics.selection()
                    onOpenLyricSettings()
                } content: {
                    LyricSettingsSliderGlyph(
                        accentColor: themeColors.primary,
                        size: 19,
                        strokeWidth: 2.1,
                        knobRadius: 3.0,
                        lineOpacity: 0.92
                    )
                }
                .accessibilityLabel(
                    breezeText("歌词样式与校准设置", "Lyric style and sync settings", isEnglish: isEnglish)
                )
                .accessibilityIdentifier("breeze.player.lyric.settings")
            }
        }
    }

    // MARK: - Landscape / iPad Right-Bottom Pure Borderless Mini Dock (1:1 Android)

    private func landscapeRightMiniDock(
        prefs: LyricDisplayPreferences,
        themeColors: LyricThemeColorPair,
        showTransBtn: Bool,
        showPhoneticBtn: Bool
    ) -> some View {
        VStack(spacing: 16) {
            if showTransBtn {
                Button {
                    var next = prefs
                    next.showTranslation.toggle()
                    BreezeHaptics.selection()
                    bindings.actions.onUpdateLyricPreferences(next)
                } label: {
                    VStack(spacing: 3) {
                        Text("译")
                            .font(.system(size: 13.5, weight: .heavy, design: .rounded))
                            .foregroundStyle(prefs.showTranslation ? themeColors.primary : Color.white.opacity(0.72))
                        Capsule(style: .continuous)
                            .fill(prefs.showTranslation ? themeColors.primary : Color.clear)
                            .frame(width: 10, height: 2)
                    }
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
                }
                .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.82))
                .accessibilityLabel(
                    breezeText(
                        prefs.showTranslation ? "关闭翻译" : "显示翻译",
                        prefs.showTranslation ? "Hide translation" : "Show translation",
                        isEnglish: isEnglish
                    )
                )
                .transition(.scale.combined(with: .opacity))
            }

            if showPhoneticBtn {
                Button {
                    var next = prefs
                    next.showPhonetic.toggle()
                    BreezeHaptics.selection()
                    bindings.actions.onUpdateLyricPreferences(next)
                } label: {
                    VStack(spacing: 3) {
                        Text("音")
                            .font(.system(size: 13.5, weight: .heavy, design: .rounded))
                            .foregroundStyle(prefs.showPhonetic ? themeColors.primary : Color.white.opacity(0.72))
                        Capsule(style: .continuous)
                            .fill(prefs.showPhonetic ? themeColors.primary : Color.clear)
                            .frame(width: 10, height: 2)
                    }
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
                }
                .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.82))
                .accessibilityLabel(
                    breezeText(
                        prefs.showPhonetic ? "关闭注音" : "显示注音",
                        prefs.showPhonetic ? "Hide phonetic" : "Show phonetic",
                        isEnglish: isEnglish
                    )
                )
                .transition(.scale.combined(with: .opacity))
            }

            if let routeMonitor {
                let routeDisplayLabel = routeMonitor.displayLabel(isEnglish: isEnglish)
                ZStack {
                    Image(systemName: routeMonitor.routeSymbolName)
                        .font(.system(size: 17.5, weight: .semibold))
                        .foregroundStyle(
                            routeMonitor.isExternalBluetoothOrAirPlay
                                ? themeColors.primary
                                : Color.white.opacity(0.84)
                        )
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 36, height: 36)

                    BreezeAirPlayRoutePickerView(tintColor: .clear, activeTintColor: .clear)
                        .opacity(0.02)
                        .frame(width: 44, height: 44)
                }
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
                .accessibilityLabel(
                    breezeText(
                        "音频输出路由：\(routeDisplayLabel)",
                        "Audio output route: \(routeDisplayLabel)",
                        isEnglish: isEnglish
                    )
                )
                .accessibilityIdentifier("breeze.player.route")
            }

            Button {
                BreezeHaptics.selection()
                onOpenLyricSettings()
            } label: {
                LyricSettingsSliderGlyph(
                    accentColor: themeColors.primary,
                    size: 20,
                    strokeWidth: 2.0,
                    knobRadius: 2.8,
                    lineOpacity: 0.88
                )
                .frame(width: 36, height: 36)
                .contentShape(Rectangle())
            }
            .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.82))
            .accessibilityLabel(
                breezeText("歌词样式与校准设置", "Lyric style and sync settings", isEnglish: isEnglish)
            )
            .accessibilityIdentifier("breeze.player.lyric.settings")
        }
    }

    @ViewBuilder
    private func timelineRowView(
        item: LyricTimelineItem,
        timeline: LyricTimeline,
        itemIndex: Int,
        isCurrent: Bool,
        isPast: Bool,
        coarseEffectivePositionMs: Int64,
        shouldTickActiveRow: Bool,
        effectiveLyricOffsetMs: Int64,
        isPlaying: Bool,
        prefs: LyricDisplayPreferences,
        themeColors: LyricThemeColorPair,
        showTranslation: Bool,
        showPhonetic: Bool
    ) -> some View {
        switch item {
        case let .vocal(lyricLineIndex, line, endTimeMs):
            Group {
                if isCurrent {
                    ActiveKaraokeTimelineRow(
                        line: line,
                        nextLineStartMs: endTimeMs,
                        fallbackEffectivePositionMs: coarseEffectivePositionMs,
                        effectiveLyricOffsetMs: effectiveLyricOffsetMs,
                        isPlaying: isPlaying,
                        shouldTick: shouldTickActiveRow,
                        livePositionMsProvider: bindings.actions.livePositionMsProvider,
                        preferences: prefs,
                        themeColors: themeColors,
                        showTranslation: showTranslation,
                        showPhonetic: showPhonetic
                    )
                } else {
                    KaraokeLyricLineView(
                        line: line,
                        nextLineStartMs: endTimeMs,
                        isActive: false,
                        isPast: isPast,
                        effectivePositionMs: coarseEffectivePositionMs,
                        preferences: prefs,
                        themeColors: themeColors,
                        showTranslation: showTranslation,
                        showPhonetic: showPhonetic
                    )
                }
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
            .onTapGesture {
                BreezeHaptics.lightImpact(intensity: 0.65)
                isUserScrubbing = false
                scrubHideTask?.cancel()
                bindings.actions.onSeekToLyricLine(lyricLineIndex)
            }

        case let .interlude(_, _, _, endTimeMs, nextVocalLineIndex):
            if isCurrent {
                ActiveInterludeTimelineRow(
                    timeline: timeline,
                    itemIndex: itemIndex,
                    fallbackEffectivePositionMs: coarseEffectivePositionMs,
                    effectiveLyricOffsetMs: effectiveLyricOffsetMs,
                    isPlaying: isPlaying,
                    shouldTick: shouldTickActiveRow,
                    livePositionMsProvider: bindings.actions.livePositionMsProvider,
                    alignment: prefs.alignment,
                    primaryColor: themeColors.primary,
                    secondaryColor: themeColors.secondary
                ) {
                    isUserScrubbing = false
                    scrubHideTask?.cancel()
                    if let nextLine = nextVocalLineIndex {
                        bindings.actions.onSeekToLyricLine(nextLine)
                    } else {
                        bindings.actions.onSeekToMs(endTimeMs)
                    }
                }
            } else {
                LyricInterludeDotsView(
                    progress: isPast ? 1.0 : 0.0,
                    alignment: prefs.alignment,
                    primaryColor: themeColors.primary,
                    secondaryColor: themeColors.secondary,
                    dotSize: 8.5,
                    isActive: false
                ) {
                    isUserScrubbing = false
                    scrubHideTask?.cancel()
                    if let nextLine = nextVocalLineIndex {
                        bindings.actions.onSeekToLyricLine(nextLine)
                    } else {
                        bindings.actions.onSeekToMs(endTimeMs)
                    }
                }
            }
        }
    }

    private func emptyLyricPlaceholder(song: Song?) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "music.quarternote.3")
                .font(.system(size: 36, weight: .light))
                .foregroundStyle(Color.white.opacity(0.45))
            Text(
                song == nil
                    ? breezeText("暂无播放曲目", "No Track Playing", isEnglish: isEnglish)
                    : breezeText("纯音乐，请尽情欣赏", "Instrumental — Enjoy the music", isEnglish: isEnglish)
            )
            .font(.system(size: 16, weight: .medium, design: .rounded))
            .foregroundStyle(Color.white.opacity(0.76))
            Text(
                breezeText(
                    "轻点空白处返回封面，或点击右下角调整歌词样式",
                    "Tap empty space to return, or adjust lyric settings",
                    isEnglish: isEnglish
                )
            )
            .font(.system(size: 12.5))
            .foregroundStyle(Color.white.opacity(0.46))
            .multilineTextAlignment(.center)
            .padding(.horizontal, 32)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onTapGesture {
            if let onTapReturnToCover {
                BreezeHaptics.selection()
                onTapReturnToCover()
            }
        }
    }

    private func scrubCenterGuideOverlay(stageHeight: CGFloat, accentColor: Color) -> some View {
        GeometryReader { g in
            HStack(spacing: 10) {
                Text(PlayerFormatting.formatDuration(scrubTargetTimeMs))
                    .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.black.opacity(0.58)))

                Canvas { ctx, sz in
                    var path = Path()
                    path.move(to: CGPoint(x: 0, y: sz.height * 0.5))
                    path.addLine(to: CGPoint(x: sz.width, y: sz.height * 0.5))
                    ctx.stroke(
                        path,
                        with: .linearGradient(
                            Gradient(colors: [
                                accentColor.opacity(0.85),
                                Color.white.opacity(0.25),
                                Color.white.opacity(0.08),
                                Color.white.opacity(0.25),
                                accentColor.opacity(0.85)
                            ]),
                            startPoint: .zero,
                            endPoint: CGPoint(x: sz.width, y: 0)
                        ),
                        style: StrokeStyle(lineWidth: 1.1, dash: [4, 4])
                    )
                }
                .frame(height: 2)

                Button {
                    BreezeHaptics.mediumImpact(intensity: 0.78)
                    let seekMs = max(0, scrubTargetTimeMs - bindings.state.effectiveLyricOffsetMs)
                    isUserScrubbing = false
                    scrubHideTask?.cancel()
                    bindings.actions.onSeekToMs(seekMs)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 10, weight: .bold))
                        Text(breezeText("定位", "Seek", isEnglish: isEnglish))
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .foregroundStyle(Color(rgbHex: 0x0A101D))
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(accentColor))
                }
                .buttonStyle(BreezeSoftPressButtonStyle())
                .accessibilityLabel(breezeText("跳转到选中歌词时间", "Seek to selected lyric", isEnglish: isEnglish))
            }
            .padding(.horizontal, 16)
            .position(x: g.size.width * 0.5, y: stageHeight * 0.44)
        }
    }

    private func lyricOffsetQuickPill(prefs: LyricDisplayPreferences, accentColor: Color) -> some View {
        HStack(spacing: 12) {
            Text(breezeText("偏移微调", "Lyric Offset", isEnglish: isEnglish))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.75))

            Spacer(minLength: 4)

            Button {
                nudgeOffset(by: -500)
            } label: {
                Text("-0.5s")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(Color.white.opacity(0.14)))
            }
            .buttonStyle(BreezeSoftPressButtonStyle())

            Button {
                var next = prefs
                next.offsetMs = 0
                BreezeHaptics.selection()
                bindings.actions.onUpdateLyricPreferences(next)
            } label: {
                Text(formatOffsetLabel(prefs.offsetMs))
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(accentColor)
                    .frame(minWidth: 58)
            }
            .buttonStyle(BreezeSoftPressButtonStyle())

            Button {
                nudgeOffset(by: 500)
            } label: {
                Text("+0.5s")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(Color.white.opacity(0.14)))
            }
            .buttonStyle(BreezeSoftPressButtonStyle())
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(
            Capsule(style: .continuous)
                .fill(Color.black.opacity(0.45))
        )
    }

    private func nudgeOffset(by deltaMs: Int64) {
        var next = bindings.state.lyricPreferences
        next.offsetMs = min(
            max(next.offsetMs + deltaMs, LyricDisplayPreferences.manualOffsetMinMs),
            LyricDisplayPreferences.manualOffsetMaxMs
        )
        BreezeHaptics.selection()
        bindings.actions.onUpdateLyricPreferences(next)
    }

    private func beginScrubMode() {
        scrubHideTask?.cancel()
        if !isUserScrubbing {
            withAnimation(.easeOut(duration: 0.16)) {
                isUserScrubbing = true
            }
        }
    }

    private func scheduleScrubExit() {
        scrubHideTask?.cancel()
        scrubHideTask = Task {
            try? await Task.sleep(nanoseconds: 3_200_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.25)) {
                isUserScrubbing = false
            }
        }
    }

    private func resolvedDepthBlur(distance: Int, prefs: LyricDisplayPreferences, isScrubbing: Bool) -> CGFloat {
        guard prefs.blurEnabled && !reduceMotion && !isScrubbing else { return 0 }
        let intensity = CGFloat(min(max(prefs.blurIntensity, 0), 1.4))
        switch distance {
        case 0: return 0
        case 1: return 1.1 * intensity
        case 2: return 2.2 * intensity
        default: return 3.4 * intensity
        }
    }

    private func formatOffsetLabel(_ ms: Int64) -> String {
        if ms == 0 { return "0.0s" }
        let sec = Double(ms) / 1000.0
        return String(format: "%+.1fs", sec)
    }
}

private struct LyricRowGeometryMetric: Equatable, Sendable {
    let index: Int
    let startTimeMs: Int64
    let midY: CGFloat
}

private struct LyricRowCenterPreferenceKey: PreferenceKey {
    static var defaultValue: [LyricRowGeometryMetric] { [] }
    static func reduce(value: inout [LyricRowGeometryMetric], nextValue: () -> [LyricRowGeometryMetric]) {
        value.append(contentsOf: nextValue())
    }
}

// MARK: - Isolated High-Frequency Active Lyric & Interlude Rows (Zero Full-Scroll Redraw)

/// 仅对「当前活跃卡拉 OK 行」独立挂载 120Hz `TimelineView`，彻底解放外层 `ScrollView + LazyVStack`。
private struct ActiveKaraokeTimelineRow: View {
    let line: LyricLine
    let nextLineStartMs: Int64?
    let fallbackEffectivePositionMs: Int64
    let effectiveLyricOffsetMs: Int64
    let isPlaying: Bool
    let shouldTick: Bool
    let livePositionMsProvider: @MainActor () -> Int64
    let preferences: LyricDisplayPreferences
    let themeColors: LyricThemeColorPair
    let showTranslation: Bool
    let showPhonetic: Bool

    var body: some View {
        TimelineView(.animation(paused: !shouldTick)) { _ in
            let liveEffectivePos: Int64 = isPlaying
                ? max(0, livePositionMsProvider() + effectiveLyricOffsetMs)
                : fallbackEffectivePositionMs
            KaraokeLyricLineView(
                line: line,
                nextLineStartMs: nextLineStartMs,
                isActive: true,
                isPast: false,
                effectivePositionMs: liveEffectivePos,
                preferences: preferences,
                themeColors: themeColors,
                showTranslation: showTranslation,
                showPhonetic: showPhonetic
            )
        }
    }
}

/// 仅对「当前活跃器乐间奏行」独立驱动呼吸光点，非活跃间奏保持静态零重绘。
private struct ActiveInterludeTimelineRow: View {
    let timeline: LyricTimeline
    let itemIndex: Int
    let fallbackEffectivePositionMs: Int64
    let effectiveLyricOffsetMs: Int64
    let isPlaying: Bool
    let shouldTick: Bool
    let livePositionMsProvider: @MainActor () -> Int64
    let alignment: LyricAlignment
    let primaryColor: Color
    let secondaryColor: Color
    let onTapSkipToNextVocal: () -> Void

    var body: some View {
        TimelineView(.animation(paused: !shouldTick)) { _ in
            let liveEffectivePos: Int64 = isPlaying
                ? max(0, livePositionMsProvider() + effectiveLyricOffsetMs)
                : fallbackEffectivePositionMs
            let prog = Double(timeline.interludeProgress(atItemIndex: itemIndex, positionMs: liveEffectivePos))
            LyricInterludeDotsView(
                progress: prog,
                alignment: alignment,
                primaryColor: primaryColor,
                secondaryColor: secondaryColor,
                dotSize: 10.5,
                isActive: true,
                onTapSkipToNextVocal: onTapSkipToNextVocal
            )
        }
    }
}

// MARK: - Lyric Dock Components & Minimalist Single-Row Bottom Bar

/// 歌词页右下悬浮 Liquid Glass / 通透毛玻璃圆角控制按钮（44×44，连续圆角 16pt）。
private struct LyricRightDockGlassButton<Content: View>: View {
    let active: Bool
    let activeColor: Color
    let activeTintSRGB: SRGBColor
    let action: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        Button(action: action) {
            BreezeFrostedSurface(
                variant: .floatingCapsule,
                shape: shape,
                coverTint: active ? activeTintSRGB : nil,
                isInteractive: true
            ) {
                ZStack {
                    if active {
                        shape.fill(activeColor.opacity(0.24))
                    }
                    content()
                }
                .frame(width: 44, height: 44)
            }
            .frame(width: 44, height: 44)
            .contentShape(shape)
            .environment(\.breezeIsDarkTheme, true)
            .animation(.easeInOut(duration: 0.2), value: active)
        }
        .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.86))
    }
}

/// 圆润饱满红心矢量图元（与 Android `PlumpHeartCanvasIcon` 贝塞尔曲线 1:1 对齐）。
private struct PlumpHeartGlyph: View {
    let isFavorite: Bool
    let color: Color
    var size: CGFloat = 20

    var body: some View {
        Canvas { context, sz in
            let w = sz.width
            let h = sz.height
            var path = Path()
            path.move(to: CGPoint(x: w * 0.50, y: h * 0.85))
            path.addCurve(
                to: CGPoint(x: w * 0.28, y: h * 0.16),
                control1: CGPoint(x: w * 0.10, y: h * 0.60),
                control2: CGPoint(x: w * 0.06, y: h * 0.25)
            )
            path.addCurve(
                to: CGPoint(x: w * 0.50, y: h * 0.28),
                control1: CGPoint(x: w * 0.42, y: h * 0.10),
                control2: CGPoint(x: w * 0.50, y: h * 0.22)
            )
            path.addCurve(
                to: CGPoint(x: w * 0.72, y: h * 0.16),
                control1: CGPoint(x: w * 0.50, y: h * 0.22),
                control2: CGPoint(x: w * 0.58, y: h * 0.10)
            )
            path.addCurve(
                to: CGPoint(x: w * 0.50, y: h * 0.85),
                control1: CGPoint(x: w * 0.94, y: h * 0.25),
                control2: CGPoint(x: w * 0.90, y: h * 0.60)
            )
            path.closeSubpath()

            if isFavorite {
                context.fill(path, with: .color(color))
            } else {
                context.stroke(
                    path,
                    with: .color(color),
                    style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round)
                )
            }
        }
        .frame(width: size, height: size)
    }
}

/// 歌词设置双滑块矢量图元（双白圆头横线 + 主题色圆点滑钮，1:1 对齐 Android Canvas）。
private struct LyricSettingsSliderGlyph: View {
    let accentColor: Color
    var size: CGFloat = 19
    var strokeWidth: CGFloat = 2.1
    var knobRadius: CGFloat = 3.0
    var lineOpacity: Double = 0.90

    var body: some View {
        Canvas { context, sz in
            let w = sz.width
            let h = sz.height
            let lineColor = Color.white.opacity(lineOpacity)
            let strokeStyle = StrokeStyle(lineWidth: strokeWidth, lineCap: .round)

            var topLine = Path()
            topLine.move(to: CGPoint(x: w * 0.14, y: h * 0.32))
            topLine.addLine(to: CGPoint(x: w * 0.86, y: h * 0.32))
            context.stroke(topLine, with: .color(lineColor), style: strokeStyle)

            let topKnobRect = CGRect(
                x: w * 0.65 - knobRadius,
                y: h * 0.32 - knobRadius,
                width: knobRadius * 2,
                height: knobRadius * 2
            )
            context.fill(Path(ellipseIn: topKnobRect), with: .color(accentColor))

            var bottomLine = Path()
            bottomLine.move(to: CGPoint(x: w * 0.14, y: h * 0.68))
            bottomLine.addLine(to: CGPoint(x: w * 0.86, y: h * 0.68))
            context.stroke(bottomLine, with: .color(lineColor), style: strokeStyle)

            let bottomKnobRect = CGRect(
                x: w * 0.35 - knobRadius,
                y: h * 0.68 - knobRadius,
                width: knobRadius * 2,
                height: knobRadius * 2
            )
            context.fill(Path(ellipseIn: bottomKnobRect), with: .color(lineColor))
        }
        .frame(width: size, height: size)
    }
}

/// 竖屏全屏歌词页底部极简单行播控栏（无边框柔光圆钮 + 丝滑可拖进度轨，1:1 对齐 Android `LyricPageMinimalBottomBar`）。
private struct LyricPageMinimalBottomBar: View {
    let bindings: PlayerStageBindings
    let accentColor: Color

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.breezeAdaptiveLayout) private var adaptiveLayout
    @Environment(\.breezeIsEnglishUI) private var isEnglish

    @State private var isDragging: Bool = false
    @State private var dragFraction: Double = 0
    @State private var settledSeekTargetMs: Int64?
    @State private var settledSeekDeadline: Date = .distantPast

    var body: some View {
        let state = bindings.state
        let durationMs = max(state.durationMs, state.currentSong?.durationMs ?? 0)
        let shouldTick = state.isPlaying && !isDragging && scenePhase == .active
        let playButtonSize: CGFloat = adaptiveLayout.isLargeScreenDevice ? 52 : 46
        let playGlyphSize: CGFloat = adaptiveLayout.isLargeScreenDevice ? 22 : 19

        TimelineView(.animation(minimumInterval: 1.0 / 15.0, paused: !shouldTick)) { _ in
            let rawPos = state.isPlaying ? bindings.actions.livePositionMsProvider() : state.positionMs
            let displayPosMs = resolvedDisplayPositionMs(rawPos: rawPos, durationMs: durationMs)
            let effectiveFraction: Double = {
                if isDragging {
                    return min(max(dragFraction, 0), 1)
                }
                guard durationMs > 0 else { return 0 }
                return min(max(Double(displayPosMs) / Double(durationMs), 0), 1)
            }()

            HStack(spacing: 14) {
                Button {
                    BreezeHaptics.mediumImpact(intensity: 0.80)
                    bindings.actions.onTogglePlayPause()
                } label: {
                    ZStack {
                        Circle()
                            .fill(accentColor.opacity(0.26))
                            .frame(width: playButtonSize, height: playButtonSize)
                        PlayerPlayPauseMorphGlyph(
                            isPlaying: state.isPlaying,
                            color: .white,
                            size: playGlyphSize
                        )
                    }
                }
                .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.86))
                .accessibilityLabel(
                    breezeText(
                        state.isPlaying ? "暂停" : "播放",
                        state.isPlaying ? "Pause" : "Play",
                        isEnglish: isEnglish
                    )
                )

                VStack(spacing: 3) {
                    let elapsedSecBucket = Int(displayPosMs / 1000)
                    let numAnim: Animation? = reduceMotion ? nil : .snappy(duration: 0.16)
                    HStack {
                        Text(PlayerFormatting.formatDuration(displayPosMs))
                            .font(.system(size: 10.5, weight: isDragging ? .bold : .medium, design: .rounded))
                            .foregroundStyle(isDragging ? accentColor : Color.white.opacity(0.58))
                            .monospacedDigit()
                            .contentTransition(.numericText())
                            .animation(numAnim, value: elapsedSecBucket)

                        Spacer(minLength: 8)

                        Text(PlayerFormatting.formatDuration(durationMs))
                            .font(.system(size: 10.5, weight: .medium, design: .rounded))
                            .foregroundStyle(Color.white.opacity(0.44))
                            .monospacedDigit()
                    }
                    .padding(.horizontal, 2)

                    GeometryReader { railGeo in
                        let trackWidth = max(railGeo.size.width, 1)
                        let activeWidth = trackWidth * CGFloat(effectiveFraction)
                        let railHeight: CGFloat = isDragging ? 7.5 : 3.8
                        let cursorWidth: CGFloat = isDragging ? 13.0 : 0.01
                        let cursorHeight: CGFloat = isDragging ? 9.0 : 0.01
                        let cursorX = min(max(activeWidth - cursorWidth * 0.5, 0), max(0, trackWidth - cursorWidth))
                        let railAnimation: Animation? = reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.74)

                        ZStack(alignment: .leading) {
                            Capsule(style: .continuous)
                                .fill(Color.white.opacity(0.14))
                                .frame(width: trackWidth, height: railHeight)

                            if activeWidth > 0.5 {
                                Capsule(style: .continuous)
                                    .fill(
                                        LinearGradient(
                                            colors: [
                                                accentColor.opacity(0.58),
                                                accentColor,
                                                Color.white
                                            ],
                                            startPoint: .leading,
                                            endPoint: .trailing
                                        )
                                    )
                                    .frame(width: min(trackWidth, max(railHeight, activeWidth)), height: railHeight)
                            }

                            Capsule(style: .continuous)
                                .fill(Color.white)
                                .frame(width: cursorWidth, height: cursorHeight)
                                .opacity(isDragging ? 1.0 : 0.0)
                                .shadow(
                                    color: Color.white.opacity(isDragging ? 0.68 : 0.0),
                                    radius: isDragging ? 6 : 0,
                                    x: 0,
                                    y: 0
                                )
                                .offset(x: cursorX)
                        }
                        .frame(width: trackWidth, height: railGeo.size.height, alignment: .leading)
                        .animation(railAnimation, value: isDragging)
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 0, coordinateSpace: .local)
                                .onChanged { value in
                                    guard durationMs > 0 else { return }
                                    if !isDragging {
                                        BreezeHaptics.selection()
                                        isDragging = true
                                    }
                                    dragFraction = min(max(Double(value.location.x / trackWidth), 0), 1)
                                }
                                .onEnded { value in
                                    guard durationMs > 0 else {
                                        isDragging = false
                                        return
                                    }
                                    let f = min(max(Double(value.location.x / trackWidth), 0), 1)
                                    dragFraction = f
                                    let targetMs = min(max(Int64((f * Double(durationMs)).rounded()), 0), durationMs)
                                    settledSeekTargetMs = targetMs
                                    settledSeekDeadline = Date().addingTimeInterval(0.55)
                                    bindings.actions.onSeekToMs(targetMs)
                                    isDragging = false
                                }
                        )
                    }
                    .frame(height: 26)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(breezeText("播放进度", "Playback progress", isEnglish: isEnglish))
                    .accessibilityValue(
                        "\(PlayerFormatting.formatDuration(displayPosMs)) / \(PlayerFormatting.formatDuration(durationMs))"
                    )
                    .accessibilityAdjustableAction { direction in
                        guard durationMs > 0 else { return }
                        let stepMs: Int64 = 10_000
                        let nextMs: Int64
                        switch direction {
                        case .increment:
                            nextMs = min(durationMs, displayPosMs + stepMs)
                        case .decrement:
                            nextMs = max(0, displayPosMs - stepMs)
                        @unknown default:
                            return
                        }
                        settledSeekTargetMs = nextMs
                        settledSeekDeadline = Date().addingTimeInterval(0.55)
                        bindings.actions.onSeekToMs(nextMs)
                    }
                }
            }
            .frame(maxWidth: adaptiveLayout.isLargeScreenDevice ? 580 : .infinity)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 20)
            .padding(.top, 6)
            .padding(.bottom, 10)
        }
        .onChange(of: state.currentSong?.id) { _, _ in
            isDragging = false
            settledSeekTargetMs = nil
            settledSeekDeadline = .distantPast
        }
    }

    private func resolvedDisplayPositionMs(rawPos: Int64, durationMs: Int64) -> Int64 {
        if isDragging {
            return min(max(Int64((dragFraction * Double(max(0, durationMs))).rounded()), 0), max(0, durationMs))
        }
        if let target = settledSeekTargetMs, Date() < settledSeekDeadline {
            if abs(rawPos - target) <= 800 {
                return max(0, rawPos)
            }
            return target
        }
        return max(0, rawPos)
    }
}
