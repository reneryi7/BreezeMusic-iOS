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
                secondaryLine: Color.white.opacity(0.70)
            )
        default:
            let p = Color(argbHex: theme.primaryHex)
            let s = Color(argbHex: theme.secondaryHex)
            return LyricThemeColorPair(
                primary: p,
                secondary: s,
                glow: p.opacity(0.52),
                unplayed: Color.white.opacity(0.42),
                secondaryLine: Color.white.opacity(0.70)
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
        .accessibilityLabel("器乐间奏呼吸指示")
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

    var body: some View {
        let baseFontSize = CGFloat(min(max(preferences.fontSize, 16), 34))
        let displayFontSize = isActive ? baseFontSize * 1.06 : baseFontSize * 0.88
        let transFontSize = max(12.5, baseFontSize * CGFloat(min(max(preferences.translationScale, 0.65), 1.0)) * 0.76)
        let phoneticFontSize = max(11.5, baseFontSize * 0.56)

        VStack(alignment: horizontalAlign, spacing: 5) {
            // 1. 罗马音 / 音译注音行（位于主歌词上方，与 Android 保持一致）
            if showPhonetic, let phonetic = line.phonetic?.trimmingCharacters(in: .whitespacesAndNewlines), !phonetic.isEmpty {
                Text(phonetic)
                    .font(.system(size: phoneticFontSize, weight: .medium, design: .rounded))
                    .foregroundStyle(isActive ? themeColors.primary.opacity(0.86) : Color.white.opacity(0.36))
                    .multilineTextAlignment(textAlignment)
                    .frame(maxWidth: .infinity, alignment: frameAlignment)
            }

            // 2. 主歌词行（活跃行启用逐字流光扫光，非活跃行零逐字布局轻量绘制）
            if isActive {
                activePrimaryLyric(fontSize: displayFontSize)
            } else {
                Text(line.text)
                    .font(.system(size: displayFontSize, weight: .semibold, design: .rounded))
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
    let textAlignment: TextAlignment
    let frameAlignment: Alignment
    let themeColors: LyricThemeColorPair

    var body: some View {
        let p = min(max(progress, 0), 1)
        let styled = Text(text)
            .font(.system(size: fontSize, weight: .bold, design: .rounded))
            .multilineTextAlignment(textAlignment)
            .frame(maxWidth: .infinity, alignment: frameAlignment)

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

// MARK: - PortraitLyricPreviewStrip (3-Line Cover Stage Preview Strip)

/// 竖屏封面页下方的轻量 2–3 行实时歌词预览带（点击展开全屏逐字歌词页）。
public struct PortraitLyricPreviewStrip: View {
    public let bindings: PlayerStageBindings
    public let roles: CoverColorRoles
    public let meshColors: CoverMeshColors
    public let primaryInk: Color
    public let secondaryInk: Color
    public let onTapOpenFullLyrics: () -> Void

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
        let shouldTick = state.isPlaying && !state.lyricData.isEmpty && scenePhase == .active && !reduceMotion

        TimelineView(.animation(paused: !shouldTick)) { _ in
            let rawPos = state.isPlaying ? bindings.actions.livePositionMsProvider() : state.positionMs
            let effectivePos = max(0, rawPos + state.effectiveLyricOffsetMs)
            let lyricData = state.lyricData

            VStack(alignment: .center, spacing: 4) {
                if lyricData.isEmpty {
                    Text(state.currentSong == nil ? "轻点探索心仪好歌" : "纯音乐，请尽情欣赏")
                        .font(.system(size: 14.5, weight: .medium, design: .rounded))
                        .foregroundStyle(secondaryInk)
                        .lineLimit(1)
                } else {
                    let activeIdx = lyricData.lineIndex(at: effectivePos)
                    let interludeP = lyricData.interludeProgress(at: effectivePos, currentIndex: activeIdx, minGapMs: 5_000)

                    if interludeP >= 0 {
                        LyricInterludeDotsView(
                            progress: Double(interludeP),
                            alignment: .center,
                            primaryColor: primaryInk,
                            secondaryColor: roles.controlAccent,
                            dotSize: 8.5,
                            isActive: true
                        )
                        if let nextLine = (activeIdx + 1) < lyricData.lines.count ? lyricData.lines[max(0, activeIdx + 1)] : lyricData.lines.first {
                            Text(nextLine.text)
                                .font(.system(size: 13, weight: .regular, design: .rounded))
                                .foregroundStyle(secondaryInk.opacity(0.82))
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                    } else if activeIdx >= 0 && activeIdx < lyricData.lines.count {
                        let line = lyricData.lines[activeIdx]
                        let nextStart = (activeIdx + 1) < lyricData.lines.count ? lyricData.lines[activeIdx + 1].startTimeMs : nil
                        let lineProg = Double(line.karaokeProgress(at: effectivePos, nextLineStartMs: nextStart))

                        LrcLineSweepText(
                            text: line.text,
                            progress: state.lyricPreferences.wordByWord && !reduceMotion ? lineProg : 1.0,
                            fontSize: 15.5,
                            textAlignment: .center,
                            frameAlignment: .center,
                            themeColors: LyricThemeColorPair(
                                primary: primaryInk,
                                secondary: roles.controlAccent,
                                glow: roles.controlAccent.opacity(0.35),
                                unplayed: secondaryInk.opacity(0.76),
                                secondaryLine: secondaryInk
                            )
                        )
                        .lineLimit(1)

                        let showTrans = state.lyricPreferences.showTranslation
                            && !(line.translation?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
                        if showTrans, let trans = line.translation {
                            Text(trans)
                                .font(.system(size: 12.5, weight: .regular, design: .rounded))
                                .foregroundStyle(secondaryInk)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        } else if (activeIdx + 1) < lyricData.lines.count {
                            Text(lyricData.lines[activeIdx + 1].text)
                                .font(.system(size: 12.5, weight: .regular, design: .rounded))
                                .foregroundStyle(secondaryInk.opacity(0.75))
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                    } else if let first = lyricData.lines.first {
                        Text(first.text)
                            .font(.system(size: 14.5, weight: .medium, design: .rounded))
                            .foregroundStyle(secondaryInk)
                            .lineLimit(1)
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 54)
            .contentShape(Rectangle())
            .onTapGesture {
                BreezeHaptics.selection()
                onTapOpenFullLyrics()
            }
        }
        .accessibilityLabel("实时歌词预览，轻点进入全屏歌词")
    }
}

// MARK: - DedicatedLyricView (Full-Surface Karaoke Stage + Depth Blur + Drag-to-Scrub + Controls)

/// 旗舰全屏逐字流光歌词页（兼顾竖屏全屏歌词页与横屏/iPad 右栏歌词舞台）：
/// - 基于 `LyricData.buildTimeline(...)` 无缝整合人声行与 >5s 器乐间奏呼吸波点；
/// - 120Hz `TimelineView` 驱动逐字扫光、Smoothstep 物理轻抬与柔光晕；
/// - 按行距阶梯 `.blur()` 景深模糊（兼容减弱动态效果与开关）；
/// - 拖动歌词时实时在黄金中线浮现虚线准星 + 时间戳胶囊 + 一键 Seek 按钮；
/// - 底部集齐歌词设置、PiP 悬浮歌词、译/音独立开关、偏移微调与 2K 歌词海报入口。
public struct DedicatedLyricView: View {
    public let bindings: PlayerStageBindings
    public let roles: CoverColorRoles
    public let meshColors: CoverMeshColors
    public let isLandscapeCompactPane: Bool
    public let onTapReturnToCover: (() -> Void)?
    public let onOpenLyricSettings: () -> Void
    public let onOpenLyricPoster: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
        onTapReturnToCover: (() -> Void)? = nil,
        onOpenLyricSettings: @escaping () -> Void,
        onOpenLyricPoster: @escaping () -> Void
    ) {
        self.bindings = bindings
        self.roles = roles
        self.meshColors = meshColors
        self.isLandscapeCompactPane = isLandscapeCompactPane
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
        let shouldTick = state.isPlaying && !timeline.isEmpty && scenePhase == .active && !reduceMotion

        VStack(spacing: 0) {
            // 1. 顶部歌词快捷头部（仅竖屏独立歌词页显示微型曲目头 + 偏移标识）
            if !isLandscapeCompactPane, let song {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(song.title)
                            .font(.system(size: 15, weight: .semibold, design: .rounded))
                            .foregroundStyle(Color.white.opacity(0.92))
                            .lineLimit(1)
                        Text(song.artist)
                            .font(.system(size: 12, weight: .regular))
                            .foregroundStyle(Color.white.opacity(0.60))
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    if state.effectiveLyricOffsetMs != 0 {
                        Button {
                            BreezeHaptics.selection()
                            withAnimation(BreezeMotion.expressiveMicro) {
                                showOffsetAdjustPill.toggle()
                            }
                        } label: {
                            Text(formatOffsetLabel(state.effectiveLyricOffsetMs))
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .foregroundStyle(themeColors.primary)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(Capsule().fill(Color.white.opacity(0.12)))
                        }
                        .buttonStyle(BreezeSoftPressButtonStyle())
                    }
                }
                .padding(.horizontal, 22)
                .padding(.top, 4)
                .padding(.bottom, 8)
            }

            // 2. 核心全表面歌词滚屏舞台 + 拖动定位虚线准星
            GeometryReader { stageGeo in
                let stageHeight = max(stageGeo.size.height, 200)
                let verticalInset = stageHeight * 0.36

                ZStack {
                    if timeline.isEmpty {
                        emptyLyricPlaceholder(song: song)
                    } else {
                        TimelineView(.animation(paused: !shouldTick)) { _ in
                            let rawPos = state.isPlaying ? bindings.actions.livePositionMsProvider() : state.positionMs
                            let effectivePos = max(0, rawPos + state.effectiveLyricOffsetMs)
                            let activeTimelineIdx = timeline.itemIndex(at: effectivePos)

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
                                                effectivePositionMs: effectivePos,
                                                prefs: prefs,
                                                themeColors: themeColors,
                                                showTranslation: prefs.showTranslation && showTransBtn,
                                                showPhonetic: prefs.showPhonetic && showPhoneticBtn
                                            )
                                            .blur(radius: blurRadius)
                                            .opacity(isUserScrubbing ? (idx == scrubTargetIndex ? 1.0 : 0.62) : (isCurrent ? 1.0 : max(0.36, 0.78 - Double(distance) * 0.14)))
                                            .padding(.horizontal, isLandscapeCompactPane ? 16 : 24)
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
            }

            // 3. 可展开式歌词偏移微调快捷胶囊（-0.5s / 归零 / +0.5s）
            if showOffsetAdjustPill {
                lyricOffsetQuickPill(prefs: prefs, accentColor: themeColors.primary)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 8)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            // 4. 底部歌词功能控台
            DedicatedLyricBottomControls(
                bindings: bindings,
                themeColors: themeColors,
                showTranslationButton: showTransBtn,
                showPhoneticButton: showPhoneticBtn,
                isLandscapeCompactPane: isLandscapeCompactPane,
                showOffsetAdjustPill: $showOffsetAdjustPill,
                onTapReturnToCover: onTapReturnToCover,
                onOpenLyricSettings: onOpenLyricSettings,
                onOpenLyricPoster: onOpenLyricPoster
            )
        }
        .onDisappear {
            scrubHideTask?.cancel()
        }
    }

    @ViewBuilder
    private func timelineRowView(
        item: LyricTimelineItem,
        timeline: LyricTimeline,
        itemIndex: Int,
        isCurrent: Bool,
        isPast: Bool,
        effectivePositionMs: Int64,
        prefs: LyricDisplayPreferences,
        themeColors: LyricThemeColorPair,
        showTranslation: Bool,
        showPhonetic: Bool
    ) -> some View {
        switch item {
        case let .vocal(lyricLineIndex, line, endTimeMs):
            KaraokeLyricLineView(
                line: line,
                nextLineStartMs: endTimeMs,
                isActive: isCurrent,
                isPast: isPast,
                effectivePositionMs: effectivePositionMs,
                preferences: prefs,
                themeColors: themeColors,
                showTranslation: showTranslation,
                showPhonetic: showPhonetic
            )
            .padding(.vertical, isCurrent ? 8 : 5)
            .contentShape(Rectangle())
            .onTapGesture {
                BreezeHaptics.lightImpact(intensity: 0.65)
                isUserScrubbing = false
                scrubHideTask?.cancel()
                bindings.actions.onSeekToLyricLine(lyricLineIndex)
            }

        case let .interlude(_, _, _, endTimeMs, nextVocalLineIndex):
            let prog = Double(timeline.interludeProgress(atItemIndex: itemIndex, positionMs: effectivePositionMs))
            LyricInterludeDotsView(
                progress: isCurrent ? prog : (isPast ? 1.0 : 0.0),
                alignment: prefs.alignment,
                primaryColor: themeColors.primary,
                secondaryColor: themeColors.secondary,
                dotSize: isCurrent ? 10.5 : 8.0,
                isActive: isCurrent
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

    private func emptyLyricPlaceholder(song: Song?) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "music.quarternote.3")
                .font(.system(size: 36, weight: .light))
                .foregroundStyle(Color.white.opacity(0.45))
            Text(song == nil ? "暂无播放曲目" : "纯音乐，请尽情欣赏")
                .font(.system(size: 16, weight: .medium, design: .rounded))
                .foregroundStyle(Color.white.opacity(0.76))
            Text("或轻点下方「设置」调整歌词偏移与显示样式")
                .font(.system(size: 12.5))
                .foregroundStyle(Color.white.opacity(0.46))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onTapGesture {
            onTapReturnToCover?()
        }
    }

    private func scrubCenterGuideOverlay(stageHeight: CGFloat, accentColor: Color) -> some View {
        GeometryReader { g in
            HStack(spacing: 10) {
                Text(PlayerFormatting.formatDuration(scrubTargetTimeMs))
                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.black.opacity(0.58)))
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.25), lineWidth: 0.7))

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
                        Text("定位")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .foregroundStyle(Color(rgbHex: 0x0A101D))
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(accentColor))
                }
                .buttonStyle(BreezeSoftPressButtonStyle())
            }
            .padding(.horizontal, 16)
            .position(x: g.size.width * 0.5, y: stageHeight * 0.44)
        }
    }

    private func lyricOffsetQuickPill(prefs: LyricDisplayPreferences, accentColor: Color) -> some View {
        HStack(spacing: 12) {
            Text("偏移微调")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.75))

            Spacer(minLength: 4)

            Button {
                nudgeOffset(by: -500)
            } label: {
                Text("-0.5s")
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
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
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                    .foregroundStyle(accentColor)
                    .frame(minWidth: 58)
            }
            .buttonStyle(BreezeSoftPressButtonStyle())

            Button {
                nudgeOffset(by: 500)
            } label: {
                Text("+0.5s")
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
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
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.7))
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
        let intensity = CGFloat(min(max(prefs.blurIntensity, 0), 1.6))
        switch distance {
        case 0: return 0
        case 1: return 1.1 * intensity
        case 2: return 2.3 * intensity
        default: return 3.6 * intensity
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

// MARK: - DedicatedLyricBottomControls

/// 全屏独立歌词页底部精巧控台：集成 译 / 音 / PiP 悬浮歌词 / 偏移微调 / 2K 歌词海报 / 歌词设置 + 播停。
private struct DedicatedLyricBottomControls: View {
    let bindings: PlayerStageBindings
    let themeColors: LyricThemeColorPair
    let showTranslationButton: Bool
    let showPhoneticButton: Bool
    let isLandscapeCompactPane: Bool
    @Binding var showOffsetAdjustPill: Bool
    let onTapReturnToCover: (() -> Void)?
    let onOpenLyricSettings: () -> Void
    let onOpenLyricPoster: () -> Void

    var body: some View {
        let state = bindings.state
        let prefs = state.lyricPreferences

        VStack(spacing: 12) {
            // 工具徽章栏：译、音、PiP、偏移、海报、设置
            HStack(spacing: 8) {
                if showTranslationButton {
                    lyricPillButton(
                        title: "译",
                        systemImage: nil,
                        isSelected: prefs.showTranslation
                    ) {
                        var next = prefs
                        next.showTranslation.toggle()
                        BreezeHaptics.selection()
                        bindings.actions.onUpdateLyricPreferences(next)
                    }
                }

                if showPhoneticButton {
                    lyricPillButton(
                        title: "音",
                        systemImage: nil,
                        isSelected: prefs.showPhonetic
                    ) {
                        var next = prefs
                        next.showPhonetic.toggle()
                        BreezeHaptics.selection()
                        bindings.actions.onUpdateLyricPreferences(next)
                    }
                }

                lyricPillButton(
                    title: "悬浮",
                    systemImage: "pip.enter",
                    isSelected: state.lyricSyncExtras.pipFloatingLyricEnabled
                ) {
                    BreezeHaptics.lightImpact(intensity: 0.70)
                    bindings.actions.onTogglePipFloatingLyric()
                }

                lyricPillButton(
                    title: "偏移",
                    systemImage: "clock.arrow.2.circlepath",
                    isSelected: showOffsetAdjustPill || prefs.offsetMs != 0
                ) {
                    BreezeHaptics.selection()
                    withAnimation(BreezeMotion.expressiveMicro) {
                        showOffsetAdjustPill.toggle()
                    }
                }

                Spacer(minLength: 2)

                lyricPillButton(
                    title: "海报",
                    systemImage: "photo.artframe",
                    isSelected: false
                ) {
                    BreezeHaptics.lightImpact(intensity: 0.70)
                    onOpenLyricPoster()
                }

                lyricPillButton(
                    title: nil,
                    systemImage: "slider.horizontal.3",
                    isSelected: false
                ) {
                    BreezeHaptics.selection()
                    onOpenLyricSettings()
                }
                .accessibilityLabel("歌词样式与校准设置")
            }
            .padding(.horizontal, isLandscapeCompactPane ? 14 : 20)

            // 竖屏独立歌词页底部内置轻量化播控（横屏双栏左侧已有完整 Dock，此处不重复）
            if !isLandscapeCompactPane {
                HStack(spacing: 28) {
                    if let onTapReturnToCover {
                        Button {
                            BreezeHaptics.selection()
                            onTapReturnToCover()
                        } label: {
                            Image(systemName: "record.circle")
                                .font(.system(size: 20, weight: .medium))
                                .foregroundStyle(Color.white.opacity(0.82))
                                .frame(width: 40, height: 40)
                        }
                        .buttonStyle(BreezeSoftPressButtonStyle())
                        .accessibilityLabel("返回唱片封面")
                    }

                    Button {
                        BreezeHaptics.lightImpact(intensity: 0.72)
                        bindings.actions.onPrevious()
                    } label: {
                        Image(systemName: "backward.end.fill")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.90))
                            .frame(width: 42, height: 42)
                    }
                    .buttonStyle(BreezeSoftPressButtonStyle())
                    .accessibilityLabel("上一首")

                    Button {
                        BreezeHaptics.mediumImpact(intensity: 0.80)
                        bindings.actions.onTogglePlayPause()
                    } label: {
                        ZStack {
                            Circle()
                                .fill(Color.white.opacity(0.18))
                                .overlay(Circle().strokeBorder(Color.white.opacity(0.28), lineWidth: 0.8))
                                .frame(width: 54, height: 54)
                            PlayerPlayPauseMorphGlyph(isPlaying: state.isPlaying, color: .white, size: 20)
                        }
                    }
                    .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.90))
                    .accessibilityLabel(state.isPlaying ? "暂停" : "播放")

                    Button {
                        BreezeHaptics.lightImpact(intensity: 0.72)
                        bindings.actions.onNext()
                    } label: {
                        Image(systemName: "forward.end.fill")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.90))
                            .frame(width: 42, height: 42)
                    }
                    .buttonStyle(BreezeSoftPressButtonStyle())
                    .accessibilityLabel("下一首")

                    Button {
                        BreezeHaptics.favoritePop()
                        bindings.actions.onToggleFavorite()
                    } label: {
                        Image(systemName: state.isFavorite ? "heart.fill" : "heart")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(state.isFavorite ? Color(rgbHex: 0xFF4D79) : Color.white.opacity(0.82))
                            .frame(width: 40, height: 40)
                    }
                    .buttonStyle(BreezeSoftPressButtonStyle())
                    .accessibilityLabel(state.isFavorite ? "取消喜欢" : "喜欢此曲")
                }
                .padding(.bottom, 6)
            }
        }
        .padding(.top, 8)
        .padding(.bottom, isLandscapeCompactPane ? 8 : 12)
    }

    private func lyricPillButton(
        title: String?,
        systemImage: String?,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 12, weight: .semibold))
                }
                if let title {
                    Text(title)
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                }
            }
            .foregroundStyle(isSelected ? Color(rgbHex: 0x0A101D) : Color.white.opacity(0.84))
            .padding(.horizontal, title == nil ? 9 : 11)
            .padding(.vertical, 6)
            .background(
                Capsule(style: .continuous)
                    .fill(isSelected ? themeColors.primary : Color.white.opacity(0.13))
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(Color.white.opacity(isSelected ? 0.0 : 0.16), lineWidth: 0.65)
            )
        }
        .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.92))
    }
}
