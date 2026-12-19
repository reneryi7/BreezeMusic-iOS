import BreezeCore
import BreezeDesignSystem
import Foundation
import Photos
import SwiftUI
import UniformTypeIdentifiers
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Minimal Write-Only Photos Saver (NSPhotoLibraryAddUsageDescription Only)

/// 严格最小权限系统相册保存器：仅申请 `.addOnly` 写入权限，绝不读取用户系统相册。
internal enum BreezePhotoLibraryAddSaver {
    enum SaveError: LocalizedError {
        case privacyDisabled
        case permissionDenied
        case encodingFailed
        case systemFailed(String)

        var errorDescription: String? {
            switch self {
            case .privacyDisabled:
                return "已在「权限与隐私中心」关闭相册写入，可使用系统分享发送"
            case .permissionDenied:
                return "未授予「仅添加照片」权限，请在系统设置中开启或改用系统分享"
            case .encodingFailed:
                return "高清图像编码失败，请重试"
            case let .systemFailed(msg):
                return "保存失败：\(msg)"
            }
        }
    }

    @MainActor
    static func saveImage(
        _ uiImage: UIImage,
        isAllowedByAppPrivacy: Bool,
        preferPNG: Bool = true
    ) async -> Result<Void, SaveError> {
        guard isAllowedByAppPrivacy else {
            return .failure(.privacyDisabled)
        }

        let currentStatus = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        let finalStatus: PHAuthorizationStatus
        if currentStatus == .notDetermined {
            finalStatus = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        } else {
            finalStatus = currentStatus
        }

        guard finalStatus == .authorized || finalStatus == .limited else {
            return .failure(.permissionDenied)
        }

        let imageData: Data? = await Task.detached(priority: .userInitiated) {
            if preferPNG {
                return uiImage.pngData() ?? uiImage.jpegData(compressionQuality: 0.96)
            }
            return uiImage.jpegData(compressionQuality: 0.96) ?? uiImage.pngData()
        }.value

        guard let data = imageData else {
            return .failure(.encodingFailed)
        }

        do {
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                let options = PHAssetResourceCreationOptions()
                options.uniformTypeIdentifier = preferPNG ? UTType.png.identifier : UTType.jpeg.identifier
                request.addResource(with: .photo, data: data, options: options)
            }
            return .success(())
        } catch {
            return .failure(.systemFailed(error.localizedDescription))
        }
    }
}

/// 供 `ShareLink` 原生分享的 `Transferable` 图像包装体。
internal struct BreezeShareableImage: Transferable, Sendable {
    let pngData: Data
    let filename: String

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { item in
            item.pngData
        }
        .suggestedFileName { $0.filename }
    }
}

// MARK: - Lyric Poster Templates (5 Curated Styles)

public enum LyricPosterTemplate: String, CaseIterable, Identifiable, Hashable, Sendable {
    case editorialMagazine = "EDITORIAL_MAGAZINE"
    case watercolorPoem = "WATERCOLOR_POEM"
    case midnightFilm = "MIDNIGHT_FILM"
    case vinylArchive = "VINYL_ARCHIVE"
    case auroraGlass = "AURORA_GLASS"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .editorialMagazine: return "经典杂志"
        case .watercolorPoem: return "水彩诗笺"
        case .midnightFilm: return "暗夜胶片"
        case .vinylArchive: return "黑胶档案"
        case .auroraGlass: return "极光玻璃"
        }
    }

    public var tagline: String {
        switch self {
        case .editorialMagazine: return "大字排版 · 极简刊物"
        case .watercolorPoem: return "宣纸晕染 · 雅致留白"
        case .midnightFilm: return "35mm 暗房 · 胶片齿孔"
        case .vinylArchive: return "深海黑胶 · 唱片压纹"
        case .auroraGlass: return "封面极光 · 磨砂卡片"
        }
    }
}

// MARK: - LyricPosterCanvasCard (1:1 WYSIWYG Preview & 2K ImageRenderer Export)

/// 所见即所得 2K 歌词海报矢量视图：既用于实时预览，也直接喂给 `ImageRenderer` 导出 2K 超清图。
private struct LyricPosterCanvasCard: View {
    let song: Song
    let selectedLines: [LyricLine]
    let artworkImage: UIImage?
    let template: LyricPosterTemplate
    let meshColors: CoverMeshColors
    let roles: CoverColorRoles
    let showTranslation: Bool
    let showArtwork: Bool
    let showWatermark: Bool
    let baseWidth: CGFloat

    var body: some View {
        let scale = baseWidth / 340.0
        ZStack {
            backgroundLayer(scale: scale)

            VStack(alignment: .leading, spacing: 18 * scale) {
                if template == .midnightFilm {
                    filmSprocketStrip(scale: scale)
                }

                if showArtwork {
                    artworkHeader(scale: scale)
                }

                // 精选歌词主体
                VStack(alignment: .leading, spacing: 12 * scale) {
                    if template == .editorialMagazine || template == .watercolorPoem {
                        Text("“")
                            .font(.system(size: 46 * scale, weight: .bold, design: .serif))
                            .foregroundStyle(accentColor.opacity(0.42))
                            .frame(height: 24 * scale, alignment: .top)
                    }

                    ForEach(Array(selectedLines.enumerated()), id: \.offset) { _, line in
                        VStack(alignment: .leading, spacing: 4 * scale) {
                            Text(line.text)
                                .font(lyricFont(scale: scale))
                                .foregroundStyle(primaryInk)
                                .lineSpacing(5 * scale)
                                .fixedSize(horizontal: false, vertical: true)

                            if showTranslation,
                               let trans = line.translation?.trimmingCharacters(in: .whitespacesAndNewlines),
                               !trans.isEmpty {
                                Text(trans)
                                    .font(.system(size: 13 * scale, weight: .regular, design: .rounded))
                                    .foregroundStyle(secondaryInk)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
                .padding(template == .auroraGlass ? 18 * scale : 0)
                .background {
                    if template == .auroraGlass {
                        RoundedRectangle(cornerRadius: 20 * scale, style: .continuous)
                            .fill(Color.white.opacity(0.10))
                            .overlay(
                                RoundedRectangle(cornerRadius: 20 * scale, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.24), lineWidth: 1 * scale)
                            )
                    }
                }

                Rectangle()
                    .fill(primaryInk.opacity(0.14))
                    .frame(height: 0.8 * scale)

                // 底部曲目信息与微风印记
                HStack(alignment: .bottom, spacing: 10 * scale) {
                    VStack(alignment: .leading, spacing: 3 * scale) {
                        Text(song.title.isEmpty ? "未知曲目" : song.title)
                            .font(.system(size: 15 * scale, weight: .bold, design: .rounded))
                            .foregroundStyle(primaryInk)
                            .lineLimit(1)
                        let cleanAlbum = PlayerFormatting.sanitizeAlbumName(song.album)
                        Text(cleanAlbum.isEmpty ? song.artist : "\(song.artist) · 《\(cleanAlbum)》")
                            .font(.system(size: 11.5 * scale, weight: .medium))
                            .foregroundStyle(secondaryInk)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 6 * scale)
                    if showWatermark {
                        VStack(alignment: .trailing, spacing: 2 * scale) {
                            Text("BREEZE MUSIC")
                                .font(.system(size: 9.5 * scale, weight: .heavy, design: .monospaced))
                                .tracking(1.4 * scale)
                                .foregroundStyle(accentColor)
                            Text("微风音乐 · 诗意原声")
                                .font(.system(size: 9 * scale, weight: .medium))
                                .foregroundStyle(secondaryInk.opacity(0.85))
                        }
                    }
                }

                if template == .midnightFilm {
                    filmSprocketStrip(scale: scale)
                }
            }
            .padding(.horizontal, 24 * scale)
            .padding(.vertical, (template == .midnightFilm ? 18 : 26) * scale)
        }
        .frame(width: baseWidth)
        .clipShape(RoundedRectangle(cornerRadius: 24 * scale, style: .continuous))
    }

    private var primaryInk: Color {
        switch template {
        case .editorialMagazine: return Color(rgbHex: 0x111827)
        case .watercolorPoem: return Color(rgbHex: 0x1F2937)
        case .midnightFilm, .vinylArchive, .auroraGlass: return Color(rgbHex: 0xF8FAFC)
        }
    }

    private var secondaryInk: Color {
        switch template {
        case .editorialMagazine: return Color(rgbHex: 0x4B5563)
        case .watercolorPoem: return Color(rgbHex: 0x526072)
        case .midnightFilm, .vinylArchive, .auroraGlass: return Color.white.opacity(0.68)
        }
    }

    private var accentColor: Color {
        switch template {
        case .editorialMagazine, .watercolorPoem:
            return CoverColorRolesEngine.readableOnLightSurface(meshColors.dominantAccentSRGB, maxLuminance: 0.28).swiftUIColor
        case .midnightFilm:
            return Color(rgbHex: 0xF5B971)
        case .vinylArchive, .auroraGlass:
            return CoverColorRolesEngine.readableOnDarkSurface(meshColors.dominantAccentSRGB, minLuminance: 0.50).swiftUIColor
        }
    }

    private func lyricFont(scale: CGFloat) -> Font {
        switch template {
        case .editorialMagazine:
            return .system(size: 20 * scale, weight: .bold, design: .rounded)
        case .watercolorPoem:
            return .system(size: 19 * scale, weight: .semibold, design: .serif)
        case .midnightFilm:
            return .system(size: 18.5 * scale, weight: .medium, design: .serif)
        case .vinylArchive:
            return .system(size: 19 * scale, weight: .bold, design: .rounded)
        case .auroraGlass:
            return .system(size: 19.5 * scale, weight: .bold, design: .rounded)
        }
    }

    @ViewBuilder
    private func backgroundLayer(scale: CGFloat) -> some View {
        switch template {
        case .editorialMagazine:
            ZStack {
                Color(rgbHex: 0xFAF9F6)
                LinearGradient(
                    colors: [
                        meshColors.dominantAccent.opacity(0.11),
                        Color.clear,
                        meshColors.secondaryAccent.opacity(0.08)
                    ],
                    startPoint: .topTrailing,
                    endPoint: .bottomLeading
                )
            }

        case .watercolorPoem:
            ZStack {
                Color(rgbHex: 0xF7F4EC)
                RadialGradient(
                    colors: [meshColors.dominantAccent.opacity(0.24), Color.clear],
                    center: .topTrailing,
                    startRadius: 12 * scale,
                    endRadius: 260 * scale
                )
                RadialGradient(
                    colors: [meshColors.secondaryAccent.opacity(0.20), Color.clear],
                    center: .bottomLeading,
                    startRadius: 10 * scale,
                    endRadius: 240 * scale
                )
            }

        case .midnightFilm:
            ZStack {
                Color(rgbHex: 0x0C0E13)
                LinearGradient(
                    colors: [
                        meshColors.meshPrimary.opacity(0.55),
                        Color(rgbHex: 0x0A0C11),
                        meshColors.meshSecondary.opacity(0.45)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                RadialGradient(
                    colors: [Color(rgbHex: 0xF5B971, alpha: 0.14), Color.clear],
                    center: .topLeading,
                    startRadius: 10 * scale,
                    endRadius: 260 * scale
                )
            }

        case .vinylArchive:
            ZStack {
                LinearGradient(
                    colors: [
                        meshColors.meshPrimary,
                        Color(rgbHex: 0x0D1525),
                        meshColors.meshTertiary
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }

        case .auroraGlass:
            ZStack {
                LinearGradient(
                    colors: [
                        meshColors.meshPrimary,
                        meshColors.dominantAccent.opacity(0.58),
                        meshColors.meshSecondary,
                        meshColors.meshTertiary
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                Color.black.opacity(0.22)
            }
        }
    }

    @ViewBuilder
    private func artworkHeader(scale: CGFloat) -> some View {
        let artSize: CGFloat = template == .editorialMagazine ? 292 * scale : 152 * scale
        if template == .editorialMagazine {
            artworkView(size: artSize, cornerRadius: 16 * scale, isCircular: false)
                .shadow(color: Color.black.opacity(0.14), radius: 14 * scale, x: 0, y: 8 * scale)
        } else if template == .vinylArchive {
            HStack(spacing: 16 * scale) {
                ZStack {
                    Circle()
                        .fill(Color(rgbHex: 0x0B0D12))
                        .frame(width: 124 * scale, height: 124 * scale)
                        .overlay(Circle().stroke(Color.white.opacity(0.14), lineWidth: 1 * scale))
                        .overlay(Circle().inset(by: 12 * scale).stroke(Color.white.opacity(0.08), lineWidth: 0.8 * scale))
                    artworkView(size: 74 * scale, cornerRadius: 37 * scale, isCircular: true)
                    Circle().fill(Color(rgbHex: 0x0B0D12)).frame(width: 10 * scale, height: 10 * scale)
                }
                VStack(alignment: .leading, spacing: 5 * scale) {
                    Text("VINYL EDITION")
                        .font(.system(size: 10 * scale, weight: .bold, design: .monospaced))
                        .foregroundStyle(accentColor)
                    Text(song.title)
                        .font(.system(size: 16 * scale, weight: .bold, design: .rounded))
                        .foregroundStyle(primaryInk)
                        .lineLimit(2)
                    Text(song.artist)
                        .font(.system(size: 12 * scale))
                        .foregroundStyle(secondaryInk)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
        } else {
            HStack(spacing: 14 * scale) {
                artworkView(size: 76 * scale, cornerRadius: 14 * scale, isCircular: false)
                    .shadow(color: Color.black.opacity(0.24), radius: 10 * scale, x: 0, y: 5 * scale)
                VStack(alignment: .leading, spacing: 4 * scale) {
                    Text(template == .midnightFilm ? "35MM SOUNDTRACK" : "LYRIC NOTE")
                        .font(.system(size: 9.5 * scale, weight: .bold, design: .monospaced))
                        .foregroundStyle(accentColor)
                    Text(song.title)
                        .font(.system(size: 15 * scale, weight: .bold, design: .rounded))
                        .foregroundStyle(primaryInk)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
            }
        }
    }

    @ViewBuilder
    private func artworkView(size: CGFloat, cornerRadius: CGFloat, isCircular: Bool) -> some View {
        Group {
            if let img = artworkImage {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
            } else {
                LinearGradient(
                    colors: [meshColors.dominantAccent, meshColors.meshSecondary],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .overlay(
                    Image(systemName: "music.note")
                        .font(.system(size: size * 0.28, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.65))
                )
            }
        }
        .frame(width: size, height: size)
        .clipShape(isCircular ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)))
    }

    private func filmSprocketStrip(scale: CGFloat) -> some View {
        HStack(spacing: 8 * scale) {
            ForEach(0 ..< 11, id: \.self) { _ in
                RoundedRectangle(cornerRadius: 2 * scale, style: .continuous)
                    .fill(Color.white.opacity(0.18))
                    .frame(height: 8 * scale)
            }
        }
    }
}

// MARK: - LyricPosterStudioSheet (Sentence Picker + Multi-Template Live Studio + 2K ImageRenderer Export)

/// 2K 超清歌词海报工作台：支持多句勾选、5 套风格模板实时切换、`ImageRenderer` 2K 导出、`ShareLink` 与最小写权限存相册。
public struct LyricPosterStudioSheet: View {
    public let song: Song
    public let lyricData: LyricData
    public let currentLyricIndex: Int
    public let meshColors: CoverMeshColors
    public let roles: CoverColorRoles
    public let isPhotoLibraryAddAllowed: Bool
    public let onToast: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.breezeIsEnglishUI) private var isEnglish

    @State private var selectedLineIndices: Set<Int> = []
    @State private var selectedTemplate: LyricPosterTemplate = .editorialMagazine
    @State private var showTranslation: Bool = true
    @State private var showArtwork: Bool = true
    @State private var showWatermark: Bool = true
    @State private var showSentencePicker: Bool = false
    @State private var loadedArtwork: UIImage?
    @State private var isExporting: Bool = false
    @State private var preparedShareImage: BreezeShareableImage?

    public init(
        song: Song,
        lyricData: LyricData,
        currentLyricIndex: Int,
        meshColors: CoverMeshColors,
        roles: CoverColorRoles,
        isPhotoLibraryAddAllowed: Bool,
        onToast: @escaping (String) -> Void
    ) {
        self.song = song
        self.lyricData = lyricData
        self.currentLyricIndex = currentLyricIndex
        self.meshColors = meshColors
        self.roles = roles
        self.isPhotoLibraryAddAllowed = isPhotoLibraryAddAllowed
        self.onToast = onToast
    }

    private var activeSelectedLines: [LyricLine] {
        let valid = selectedLineIndices.sorted().compactMap { idx in
            lyricData.lines.indices.contains(idx) ? lyricData.lines[idx] : nil
        }
        if !valid.isEmpty {
            return valid
        }
        return [
            LyricLine(
                startTimeMs: 0,
                durationMs: 0,
                text: "「\(song.title)」\n戴上耳机，把此刻的微风留在旋律里。"
            )
        ]
    }

    public var body: some View {
        let primaryInk = roles.isDark ? Color.white : Color(rgbHex: 0x0F172A)
        let secondaryInk = roles.isDark ? Color.white.opacity(0.62) : Color(rgbHex: 0x475569)
        let cardFill = primaryInk.opacity(roles.isDark ? 0.08 : 0.05)

        BreezePlayerSheetScaffold(
            title: breezeText("2K 歌词海报工坊", "2K Lyric Poster Studio", isEnglish: isEnglish),
            subtitle: breezeText("所见即所得 · 2160px 超清矢量渲染", "WYSIWYG · 2160px Vector Export", isEnglish: isEnglish),
            roles: roles,
            onDismiss: { dismiss() },
            headerTrailing: {
                if !lyricData.lines.isEmpty {
                    Button {
                        BreezeHaptics.selection()
                        withAnimation(BreezeMotion.expressiveMicro) {
                            showSentencePicker.toggle()
                        }
                    } label: {
                        Text(showSentencePicker
                            ? breezeText("完成选句", "Done", isEnglish: isEnglish)
                            : breezeText("选句(\(selectedLineIndices.count))", "Lines (\(selectedLineIndices.count))", isEnglish: isEnglish)
                        )
                            .font(.system(size: 12.5, weight: .bold))
                            .foregroundStyle(roles.onPrimary)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 5.5)
                            .background(Capsule().fill(roles.controlAccent))
                    }
                    .buttonStyle(BreezeSoftPressButtonStyle())
                }
            }
        ) {
            VStack(spacing: 0) {
                if showSentencePicker && !lyricData.lines.isEmpty {
                    // 选句列表（最多选择 6 句）
                    ScrollView {
                        LazyVStack(spacing: 8) {
                            Text("点击勾选最多 6 句想印在海报上的歌词")
                                .font(.system(size: 12))
                                .foregroundStyle(secondaryInk)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.bottom, 4)

                            ForEach(Array(lyricData.lines.enumerated()), id: \.offset) { idx, line in
                                let picked = selectedLineIndices.contains(idx)
                                Button {
                                    BreezeHaptics.selection()
                                    if picked {
                                        if selectedLineIndices.count > 1 {
                                            selectedLineIndices.remove(idx)
                                        }
                                    } else if selectedLineIndices.count < 6 {
                                        selectedLineIndices.insert(idx)
                                    } else {
                                        onToast("单张海报最多勾选 6 句歌词")
                                    }
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: picked ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(picked ? roles.controlAccent : secondaryInk)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(line.text)
                                                .font(.system(size: 14.5, weight: picked ? .bold : .regular))
                                                .foregroundStyle(picked ? roles.controlAccent : primaryInk)
                                                .multilineTextAlignment(.leading)
                                            if let trans = line.translation, !trans.isEmpty {
                                                Text(trans)
                                                    .font(.system(size: 12))
                                                    .foregroundStyle(secondaryInk)
                                                    .multilineTextAlignment(.leading)
                                            }
                                        }
                                        Spacer()
                                    }
                                    .padding(12)
                                    .background(
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .fill(picked ? roles.controlAccent.opacity(0.15) : cardFill)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(18)
                    }
                } else {
                    // 实时预览区
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: 16) {
                            LyricPosterCanvasCard(
                                song: song,
                                selectedLines: activeSelectedLines,
                                artworkImage: loadedArtwork,
                                template: selectedTemplate,
                                meshColors: meshColors,
                                roles: roles,
                                showTranslation: showTranslation,
                                showArtwork: showArtwork,
                                showWatermark: showWatermark,
                                baseWidth: 324
                            )
                            .shadow(color: Color.black.opacity(0.32), radius: 22, x: 0, y: 12)
                            .padding(.top, 10)

                            // 模板选择器
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 10) {
                                    ForEach(LyricPosterTemplate.allCases) { tpl in
                                        let selected = selectedTemplate == tpl
                                        Button {
                                            BreezeHaptics.selection()
                                            withAnimation(BreezeMotion.expressiveMicro) {
                                                selectedTemplate = tpl
                                            }
                                        } label: {
                                            VStack(alignment: .leading, spacing: 3) {
                                                Text(tpl.label)
                                                    .font(.system(size: 13, weight: .bold, design: .rounded))
                                                    .foregroundStyle(selected ? roles.onPrimary : primaryInk)
                                                Text(tpl.tagline)
                                                    .font(.system(size: 10.5))
                                                    .foregroundStyle(selected ? roles.onPrimary.opacity(0.84) : secondaryInk)
                                            }
                                            .padding(.horizontal, 13)
                                            .padding(.vertical, 9)
                                            .background(
                                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                                    .fill(selected ? roles.controlAccent : cardFill)
                                            )
                                        }
                                        .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.95))
                                    }
                                }
                                .padding(.horizontal, 18)
                            }

                            // 开关微调条
                            HStack(spacing: 8) {
                                posterOptionChip("专辑封面", isOn: $showArtwork, primaryInk: primaryInk, cardFill: cardFill)
                                if lyricData.hasTranslation {
                                    posterOptionChip("双语译文", isOn: $showTranslation, primaryInk: primaryInk, cardFill: cardFill)
                                }
                                posterOptionChip("微风印记", isOn: $showWatermark, primaryInk: primaryInk, cardFill: cardFill)
                            }
                            .padding(.horizontal, 18)
                        }
                        .padding(.bottom, 16)
                    }

                    // 底部导出与 ShareLink 栏
                    HStack(spacing: 12) {
                        if let shareItem = preparedShareImage {
                            ShareLink(
                                item: shareItem,
                                preview: SharePreview("\(song.title) 歌词海报", image: Image(systemName: "photo.artframe"))
                            ) {
                                HStack(spacing: 6) {
                                    Image(systemName: "square.and.arrow.up")
                                    Text("分享海报")
                                }
                                .font(.system(size: 14.5, weight: .semibold, design: .rounded))
                                .foregroundStyle(primaryInk)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 13)
                                .background(Capsule().fill(cardFill))
                            }
                        } else {
                            Button {
                                BreezeHaptics.selection()
                                refreshShareSnapshot()
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "square.and.arrow.up")
                                    Text("生成分享图")
                                }
                                .font(.system(size: 14.5, weight: .semibold, design: .rounded))
                                .foregroundStyle(primaryInk)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 13)
                                .background(Capsule().fill(cardFill))
                            }
                            .buttonStyle(BreezeSoftPressButtonStyle())
                        }

                        Button {
                            exportAndSave2KPoster()
                        } label: {
                            HStack(spacing: 6) {
                                if isExporting {
                                    ProgressView()
                                        .tint(roles.onPrimary)
                                } else {
                                    Image(systemName: "arrow.down.to.line")
                                }
                                Text(isExporting ? "渲染 2K 中…" : "保存 2K 海报")
                            }
                            .font(.system(size: 14.5, weight: .bold, design: .rounded))
                            .foregroundStyle(roles.onPrimary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                            .background(Capsule().fill(roles.controlAccent))
                        }
                        .disabled(isExporting)
                        .buttonStyle(BreezeSoftPressButtonStyle())
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                }
            }
        }
        .task {
            initializeDefaultSelection()
            await loadHighResArtwork()
            refreshShareSnapshot()
        }
        .onChange(of: selectedTemplate) { _, _ in refreshShareSnapshot() }
        .onChange(of: selectedLineIndices) { _, _ in refreshShareSnapshot() }
        .onChange(of: showTranslation) { _, _ in refreshShareSnapshot() }
        .onChange(of: showArtwork) { _, _ in refreshShareSnapshot() }
        .onChange(of: showWatermark) { _, _ in refreshShareSnapshot() }
    }

    private func posterOptionChip(_ title: String, isOn: Binding<Bool>, primaryInk: Color, cardFill: Color) -> some View {
        Button {
            BreezeHaptics.selection()
            isOn.wrappedValue.toggle()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: isOn.wrappedValue ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 12))
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
            }
            .foregroundStyle(isOn.wrappedValue ? roles.controlAccent : primaryInk.opacity(0.75))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .background(
                Capsule().fill(isOn.wrappedValue ? roles.controlAccent.opacity(0.15) : cardFill)
            )
        }
        .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.95))
    }

    private func initializeDefaultSelection() {
        guard selectedLineIndices.isEmpty, !lyricData.lines.isEmpty else { return }
        let anchor = max(0, min(currentLyricIndex, lyricData.lines.count - 1))
        let end = min(lyricData.lines.count - 1, anchor + 3)
        selectedLineIndices = Set(anchor ... end)
    }

    private func loadHighResArtwork() async {
        let candidates = PlayerFormatting.buildHdArtworkCandidates(song.coverUrl)
        for url in candidates {
            if let img = await PlayerArtworkImage.loadImage(from: url.absoluteString) {
                guard !Task.isCancelled else { return }
                loadedArtwork = img
                return
            }
        }
    }

    @MainActor
    private func renderPosterUIImage(targetPixelWidth: CGFloat) -> UIImage? {
        let logicalWidth: CGFloat = 1080
        let card = LyricPosterCanvasCard(
            song: song,
            selectedLines: activeSelectedLines,
            artworkImage: loadedArtwork,
            template: selectedTemplate,
            meshColors: meshColors,
            roles: roles,
            showTranslation: showTranslation,
            showArtwork: showArtwork,
            showWatermark: showWatermark,
            baseWidth: logicalWidth
        )
        let renderer = ImageRenderer(content: card)
        renderer.scale = max(1.0, targetPixelWidth / logicalWidth)
        return renderer.uiImage
    }

    @MainActor
    private func refreshShareSnapshot() {
        guard let img = renderPosterUIImage(targetPixelWidth: 1620),
              let data = img.pngData() else { return }
        let safeName = song.title.isEmpty ? "BreezeLyricPoster" : song.title
        preparedShareImage = BreezeShareableImage(pngData: data, filename: "\(safeName)_歌词海报.png")
    }

    @MainActor
    private func exportAndSave2KPoster() {
        guard !isExporting else { return }
        isExporting = true
        BreezeHaptics.lightImpact()

        guard let image2K = renderPosterUIImage(targetPixelWidth: 2160) else {
            isExporting = false
            BreezeHaptics.error()
            onToast("2K 海报渲染失败，请重试")
            return
        }

        Task {
            let result = await BreezePhotoLibraryAddSaver.saveImage(
                image2K,
                isAllowedByAppPrivacy: isPhotoLibraryAddAllowed,
                preferPNG: true
            )
            isExporting = false
            switch result {
            case .success:
                BreezeHaptics.success()
                onToast("2K 超清歌词海报已保存至系统相册")
            case let .failure(err):
                BreezeHaptics.warning()
                onToast(err.localizedDescription)
            }
        }
    }
}

// MARK: - HdArtworkPreviewSheet (1000P HD Artwork Viewer + Pinch/Double-Tap Zoom + Add-Only Save + ShareLink)

/// 1000P 超清专辑封面预览器：支持多级高清自动寻源、手势双指缩放与拖动、最小 `.addOnly` 权限存相册及原生 `ShareLink`。
public struct HdArtworkPreviewSheet: View {
    public let song: Song
    public let roles: CoverColorRoles
    public let isPhotoLibraryAddAllowed: Bool
    public let onToast: (String) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var loadedImage: UIImage?
    @State private var isLoading: Bool = true
    @State private var isSaving: Bool = false
    @State private var zoomScale: CGFloat = 1.0
    @State private var baseZoomScale: CGFloat = 1.0
    @State private var panOffset: CGSize = .zero
    @State private var basePanOffset: CGSize = .zero
    @State private var shareItem: BreezeShareableImage?

    public init(
        song: Song,
        roles: CoverColorRoles,
        isPhotoLibraryAddAllowed: Bool,
        onToast: @escaping (String) -> Void
    ) {
        self.song = song
        self.roles = roles
        self.isPhotoLibraryAddAllowed = isPhotoLibraryAddAllowed
        self.onToast = onToast
    }

    public var body: some View {
        ZStack {
            Color(rgbHex: 0x060910)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                // 顶栏：曲目名 + 像素分辨率标牌 + 关闭按钮
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(song.title)
                            .font(.system(size: 16, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        HStack(spacing: 6) {
                            Text(song.artist)
                                .font(.system(size: 12))
                                .foregroundStyle(Color.white.opacity(0.66))
                                .lineLimit(1)
                            if let img = loadedImage {
                                Text("\(Int(img.size.width * img.scale))×\(Int(img.size.height * img.scale))")
                                    .font(.system(size: 10.5, weight: .bold, design: .rounded).monospacedDigit())
                                    .foregroundStyle(roles.controlAccent)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(roles.controlAccent.opacity(0.18)))
                            }
                        }
                    }
                    Spacer()
                    Button {
                        BreezeHaptics.selection()
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 34, height: 34)
                            .background(Circle().fill(Color.white.opacity(0.14)))
                    }
                    .buttonStyle(BreezeSoftPressButtonStyle())
                }
                .padding(.horizontal, 20)
                .padding(.top, 16)
                .padding(.bottom, 12)

                // 中央手势缩放高清封面画布
                GeometryReader { geo in
                    let side = min(geo.size.width - 28, geo.size.height - 24)
                    ZStack {
                        if let img = loadedImage {
                            Image(uiImage: img)
                                .resizable()
                                .scaledToFit()
                                .frame(maxWidth: side, maxHeight: side)
                                .clipShape(RoundedRectangle(cornerRadius: zoomScale > 1.05 ? 8 : 22, style: .continuous))
                                .scaleEffect(zoomScale)
                                .offset(panOffset)
                                .gesture(
                                    MagnifyGesture()
                                        .onChanged { value in
                                            let next = min(max(baseZoomScale * value.magnification, 1.0), 4.0)
                                            zoomScale = next
                                        }
                                        .onEnded { _ in
                                            baseZoomScale = zoomScale
                                            if zoomScale <= 1.02 {
                                                resetTransform()
                                            }
                                        }
                                )
                                .simultaneousGesture(
                                    DragGesture()
                                        .onChanged { value in
                                            guard zoomScale > 1.05 else { return }
                                            panOffset = CGSize(
                                                width: basePanOffset.width + value.translation.width,
                                                height: basePanOffset.height + value.translation.height
                                            )
                                        }
                                        .onEnded { _ in
                                            basePanOffset = panOffset
                                        }
                                )
                                .onTapGesture(count: 2) {
                                    BreezeHaptics.selection()
                                    if zoomScale > 1.15 {
                                        resetTransform()
                                    } else {
                                        withAnimation(BreezeMotion.spatialSheetEnter) {
                                            zoomScale = 2.4
                                            baseZoomScale = 2.4
                                        }
                                    }
                                }
                                .shadow(color: Color.black.opacity(0.55), radius: 26, x: 0, y: 14)
                        } else if isLoading {
                            ProgressView("正在加载 1000P 原图…")
                                .tint(.white)
                                .foregroundStyle(Color.white.opacity(0.75))
                        } else {
                            VStack(spacing: 10) {
                                Image(systemName: "photo")
                                    .font(.system(size: 38))
                                    .foregroundStyle(Color.white.opacity(0.42))
                                Text("暂无高清专辑封面")
                                    .font(.system(size: 14))
                                    .foregroundStyle(Color.white.opacity(0.65))
                            }
                        }
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                }

                // 底栏：原生 ShareLink + 最小写权限保存至相册
                HStack(spacing: 12) {
                    if let shareItem {
                        ShareLink(
                            item: shareItem,
                            preview: SharePreview("\(song.title) 专辑封面", image: Image(systemName: "photo"))
                        ) {
                            HStack(spacing: 6) {
                                Image(systemName: "square.and.arrow.up")
                                Text("分享原图")
                            }
                            .font(.system(size: 14.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                            .background(Capsule().fill(Color.white.opacity(0.14)))
                        }
                    }

                    Button {
                        saveArtworkToPhotos()
                    } label: {
                        HStack(spacing: 6) {
                            if isSaving {
                                ProgressView().tint(roles.onPrimary)
                            } else {
                                Image(systemName: "arrow.down.to.line")
                            }
                            Text(isSaving ? "保存中…" : "保存高清封面")
                        }
                        .font(.system(size: 14.5, weight: .bold, design: .rounded))
                        .foregroundStyle(roles.onPrimary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(Capsule().fill(roles.controlAccent))
                    }
                    .disabled(loadedImage == nil || isSaving)
                    .buttonStyle(BreezeSoftPressButtonStyle())
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
            }
        }
        .preferredColorScheme(.dark)
        .task {
            await loadBestArtwork()
        }
    }

    private func resetTransform() {
        withAnimation(BreezeMotion.gentleBounce) {
            zoomScale = 1.0
            baseZoomScale = 1.0
            panOffset = .zero
            basePanOffset = .zero
        }
    }

    private func loadBestArtwork() async {
        isLoading = true
        let candidates = PlayerFormatting.buildHdArtworkCandidates(song.coverUrl)
        for url in candidates {
            if let img = await PlayerArtworkImage.loadImage(from: url.absoluteString) {
                guard !Task.isCancelled else { return }
                loadedImage = img
                isLoading = false
                if let png = img.pngData() {
                    let safeTitle = song.title.isEmpty ? "Cover" : song.title
                    shareItem = BreezeShareableImage(pngData: png, filename: "\(safeTitle)_1000P.png")
                }
                return
            }
        }
        isLoading = false
    }

    @MainActor
    private func saveArtworkToPhotos() {
        guard let img = loadedImage, !isSaving else { return }
        isSaving = true
        BreezeHaptics.lightImpact()
        Task {
            let result = await BreezePhotoLibraryAddSaver.saveImage(
                img,
                isAllowedByAppPrivacy: isPhotoLibraryAddAllowed,
                preferPNG: false
            )
            isSaving = false
            switch result {
            case .success:
                BreezeHaptics.success()
                onToast("1000P 高清封面已保存至系统相册")
            case let .failure(err):
                BreezeHaptics.warning()
                onToast(err.localizedDescription)
            }
        }
    }
}
