import BreezeCore
import BreezeKugouKit
import Foundation
import ObjectiveC
import Observation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - Parsed Share Preview Model

private enum ShareExtensionStage: Equatable {
    case loading
    case ready(ShareExtensionParsedContent)
    case empty(String)
    case importing
    case completed(String)
    case failed(String)
}

private struct ShareExtensionParsedContent: Equatable {
    let payload: BreezePendingSharePayload
    let badgeText: String
    let iconName: String
    let title: String
    let subtitle: String
    let detailLines: [String]
}

@Observable
@MainActor
private final class ShareExtensionViewModel {
    var stage: ShareExtensionStage = .loading
    var statusBanner: String?

    func extract(from extensionContext: NSExtensionContext?) async {
        guard let inputItems = extensionContext?.inputItems as? [NSExtensionItem], !inputItems.isEmpty else {
            stage = .empty("未检测到可导入的链接、文本或音频文件。")
            return
        }

        let providers = inputItems.compactMap(\.attachments).flatMap { $0 }
        guard !providers.isEmpty else {
            stage = .empty("当前分享内容中不包含支持的音频或链接附件。")
            return
        }

        var collectedTexts: [String] = []
        var collectedUrls: [String] = []
        var stagedAudioFiles: [BreezePendingAudioFileItem] = []

        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.audio.identifier) {
                if let audioItem = await Self.stageAudioFile(from: provider) {
                    stagedAudioFiles.append(audioItem)
                }
                continue
            }

            if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                if let url = await Self.loadURL(from: provider) {
                    if url.isFileURL {
                        if let audioItem = Self.stageFileURLIfAudio(url) {
                            stagedAudioFiles.append(audioItem)
                        }
                    } else {
                        collectedUrls.append(url.absoluteString)
                    }
                }
            }

            if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                if let text = await Self.loadPlainText(from: provider) {
                    collectedTexts.append(text)
                }
            }
        }

        // Priority 1: Local audio files staged into shared App Group inbox
        if !stagedAudioFiles.isEmpty {
            let totalBytes = stagedAudioFiles.reduce(Int64(0)) { $0 + $1.fileSizeBytes }
            let sizeText = ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)
            let previewTitle = stagedAudioFiles.count == 1
                ? stagedAudioFiles[0].originalFileName
                : "共 \(stagedAudioFiles.count) 个本地音频文件"
            let previewSubtitle = "已安全暂存至共享收件箱 · 合计 \(sizeText)"
            let payload = BreezePendingSharePayload(
                kind: .audioFiles,
                previewTitle: previewTitle,
                previewSubtitle: previewSubtitle,
                audioFiles: stagedAudioFiles
            )
            let detailLines = stagedAudioFiles.prefix(5).map { item in
                let itemSize = ByteCountFormatter.string(fromByteCount: item.fileSizeBytes, countStyle: .file)
                return "• \(item.originalFileName) (\(itemSize))"
            } + (stagedAudioFiles.count > 5 ? ["• 以及另外 \(stagedAudioFiles.count - 5) 个文件…"] : [])

            stage = .ready(
                ShareExtensionParsedContent(
                    payload: payload,
                    badgeText: "本地音频",
                    iconName: "waveform.badge.plus",
                    title: previewTitle,
                    subtitle: previewSubtitle,
                    detailLines: detailLines
                )
            )
            return
        }

        // Priority 2: URLs & shared text (zero-network offline Kugou link inspection)
        var combinedParts = collectedTexts
        for u in collectedUrls where !combinedParts.contains(where: { $0.contains(u) }) {
            combinedParts.append(u)
        }
        let rawCombined = SecurityGuards.sanitizeText(
            combinedParts.joined(separator: "\n"),
            maxLength: SecurityGuards.maxClipboardTextChars * 2
        )

        guard !rawCombined.isEmpty else {
            stage = .empty("未能从分享内容中读取到有效文本、链接或音频文件。")
            return
        }

        let extractedKugouUrls = KugouShareLinkParser.extractCandidateUrls(from: rawCombined)
        let isKugouSignal = KugouShareLinkParser.containsKugouShareSignal(rawCombined) || !extractedKugouUrls.isEmpty
        let offlineParsed = KugouShareLinkParser.parseShareTextDirectly(rawCombined)

        if let parsed = offlineParsed {
            switch parsed {
            case .singleSong(let songDesc):
                let title = songDesc.titleHint.isEmpty ? "酷狗分享单曲" : songDesc.titleHint
                let artist = songDesc.artistHint.isEmpty ? "离线已提取曲目标识，打开微风音乐即刻解析播放" : songDesc.artistHint
                var details: [String] = []
                if !songDesc.albumNameHint.isEmpty {
                    details.append("专辑：\(songDesc.albumNameHint)")
                }
                if !songDesc.hash.isEmpty {
                    details.append("音频指纹：\(String(songDesc.hash.prefix(12)))…")
                } else if !songDesc.albumAudioId.isEmpty {
                    details.append("曲目编号：\(songDesc.albumAudioId)")
                }
                if let firstUrl = extractedKugouUrls.first {
                    details.append(firstUrl)
                }

                let payload = BreezePendingSharePayload(
                    kind: .kugouLink,
                    rawText: rawCombined,
                    extractedUrls: extractedKugouUrls,
                    previewTitle: title,
                    previewSubtitle: artist
                )
                stage = .ready(
                    ShareExtensionParsedContent(
                        payload: payload,
                        badgeText: "酷狗单曲",
                        iconName: "music.note",
                        title: title,
                        subtitle: artist,
                        detailLines: details
                    )
                )
                return

            case .playlist(let playlistDesc):
                let title = playlistDesc.titleHint.isEmpty ? "酷狗分享歌单" : playlistDesc.titleHint
                let creatorPart = playlistDesc.creatorNameHint.isEmpty ? "外部歌单导入" : "创建者：\(playlistDesc.creatorNameHint)"
                let embeddedCountPart = playlistDesc.embeddedSongs.isEmpty ? "" : " · 已预览 \(playlistDesc.embeddedSongs.count) 首"
                let subtitle = creatorPart + embeddedCountPart

                var details: [String] = []
                if !playlistDesc.preferredPlaylistId.isEmpty {
                    details.append("歌单标识：\(playlistDesc.preferredPlaylistId)")
                }
                if !playlistDesc.embeddedSongs.isEmpty {
                    let names = playlistDesc.embeddedSongs.prefix(3).map {
                        $0.titleHint.isEmpty ? "未知曲目" : $0.titleHint
                    }
                    details.append("预览曲目：" + names.joined(separator: " / "))
                }
                if let firstUrl = extractedKugouUrls.first {
                    details.append(firstUrl)
                }

                let payload = BreezePendingSharePayload(
                    kind: .kugouLink,
                    rawText: rawCombined,
                    extractedUrls: extractedKugouUrls,
                    previewTitle: title,
                    previewSubtitle: subtitle
                )
                stage = .ready(
                    ShareExtensionParsedContent(
                        payload: payload,
                        badgeText: "酷狗歌单",
                        iconName: "music.note.list",
                        title: title,
                        subtitle: subtitle,
                        detailLines: details
                    )
                )
                return
            }
        }

        if isKugouSignal {
            let firstUrl = extractedKugouUrls.first ?? collectedUrls.first ?? rawCombined
            let payload = BreezePendingSharePayload(
                kind: .kugouLink,
                rawText: rawCombined,
                extractedUrls: extractedKugouUrls.isEmpty ? collectedUrls : extractedKugouUrls,
                previewTitle: "酷狗分享短链 / 口令",
                previewSubtitle: "将在微风音乐中通过 SSRF 安全通道展开并解析曲目或歌单"
            )
            stage = .ready(
                ShareExtensionParsedContent(
                    payload: payload,
                    badgeText: "酷狗短链",
                    iconName: "link.badge.plus",
                    title: payload.previewTitle,
                    subtitle: payload.previewSubtitle,
                    detailLines: [String(firstUrl.prefix(160))]
                )
            )
            return
        }

        // Fallback plain text or external URL search import
        let previewTitle = collectedUrls.first ?? String(rawCombined.prefix(48))
        let payload = BreezePendingSharePayload(
            kind: .plainText,
            rawText: rawCombined,
            extractedUrls: collectedUrls,
            previewTitle: previewTitle,
            previewSubtitle: "作为文本或搜索口令发送至微风音乐"
        )
        stage = .ready(
            ShareExtensionParsedContent(
                payload: payload,
                badgeText: "文本口令",
                iconName: "text.quote",
                title: previewTitle,
                subtitle: payload.previewSubtitle,
                detailLines: [String(rawCombined.prefix(140))]
            )
        )
    }

    // MARK: - NSItemProvider Async Loaders

    private static func stageAudioFile(from provider: NSItemProvider) async -> BreezePendingAudioFileItem? {
        let matchedType = provider.registeredTypeIdentifiers.first { id in
            UTType(id)?.conforms(to: .audio) == true
        } ?? UTType.audio.identifier
        let suggested = provider.suggestedName

        return await withCheckedContinuation { continuation in
            provider.loadFileRepresentation(forTypeIdentifier: matchedType) { tempURL, _ in
                guard let tempURL else {
                    continuation.resume(returning: nil)
                    return
                }
                let staged = try? BreezeAppGroupBridge.shared.stageSharedAudioFile(
                    from: tempURL,
                    originalFileName: suggested.flatMap { name in
                        let ext = tempURL.pathExtension
                        if ext.isEmpty || name.lowercased().hasSuffix(".\(ext.lowercased())") {
                            return name
                        }
                        return "\(name).\(ext)"
                    },
                    utTypeIdentifier: matchedType
                )
                continuation.resume(returning: staged)
            }
        }
    }

    private static func stageFileURLIfAudio(_ fileURL: URL) -> BreezePendingAudioFileItem? {
        let ext = fileURL.pathExtension.lowercased()
        let supportedAudioExts: Set<String> = [
            "flac", "wav", "mp3", "m4a", "aac", "alac", "ogg", "oga", "opus", "ape", "wv", "dsf", "dff", "aiff", "aif"
        ]
        guard supportedAudioExts.contains(ext) else { return nil }
        let accessed = fileURL.startAccessingSecurityScopedResource()
        defer {
            if accessed {
                fileURL.stopAccessingSecurityScopedResource()
            }
        }
        return try? BreezeAppGroupBridge.shared.stageSharedAudioFile(
            from: fileURL,
            originalFileName: fileURL.lastPathComponent,
            utTypeIdentifier: UTType(filenameExtension: ext)?.identifier ?? UTType.audio.identifier
        )
    }

    private static func loadURL(from provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil) { item, _ in
                if let url = item as? URL {
                    continuation.resume(returning: url)
                } else if let nsurl = item as? NSURL, let url = nsurl as URL? {
                    continuation.resume(returning: url)
                } else if let str = item as? String, let url = URL(string: str) {
                    continuation.resume(returning: url)
                } else if let data = item as? Data, let str = String(data: data, encoding: .utf8), let url = URL(string: str) {
                    continuation.resume(returning: url)
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    private static func loadPlainText(from provider: NSItemProvider) async -> String? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { item, _ in
                if let str = item as? String {
                    continuation.resume(returning: str)
                } else if let attr = item as? NSAttributedString {
                    continuation.resume(returning: attr.string)
                } else if let data = item as? Data, let str = String(data: data, encoding: .utf8) {
                    continuation.resume(returning: str)
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }
}

// MARK: - ShareViewController (Extension-Safe)

@objc
public final class ShareViewController: UIViewController {
    private let viewModel = ShareExtensionViewModel()

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        let rootView = ShareExtensionRootView(
            viewModel: viewModel,
            onConfirmImport: { [weak self] content in
                self?.commitAndOpenHostApp(content: content)
            },
            onCancel: { [weak self] in
                self?.dismissExtension()
            }
        )

        let hostingController = UIHostingController(rootView: rootView)
        hostingController.view.backgroundColor = .clear
        addChild(hostingController)
        hostingController.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(hostingController.view)
        NSLayoutConstraint.activate([
            hostingController.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            hostingController.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            hostingController.view.topAnchor.constraint(equalTo: view.topAnchor),
            hostingController.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        hostingController.didMove(toParent: self)

        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.viewModel.extract(from: self.extensionContext)
        }
    }

    private func commitAndOpenHostApp(content: ShareExtensionParsedContent) {
        viewModel.stage = .importing
        BreezeAppGroupBridge.shared.enqueuePendingSharePayload(content.payload)

        var components = URLComponents()
        components.scheme = BreezeBuildInfo.urlScheme
        components.host = "share-import"
        components.queryItems = [
            URLQueryItem(name: "id", value: content.payload.id)
        ]
        guard let deepLinkURL = components.url else {
            viewModel.stage = .completed("已保存至微风音乐收件箱，请手动打开应用查看。")
            return
        }

        openHostAppViaResponderChain(url: deepLinkURL) { [weak self] opened in
            guard let self else { return }
            if opened {
                self.viewModel.stage = .completed("正在跳转至微风音乐…")
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self] in
                    self?.dismissExtension()
                }
            } else {
                self.viewModel.stage = .completed("已加入微风音乐待导入队列，下次打开应用将自动接收。")
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                    self?.dismissExtension()
                }
            }
        }
    }

    /// Extension-safe host app wakeup via the UIResponder chain (fully compliant with APPLICATION_EXTENSION_API_ONLY).
    private func openHostAppViaResponderChain(url: URL, completion: @escaping @MainActor @Sendable (Bool) -> Void) {
        let modernSelector = NSSelectorFromString("openURL:options:completionHandler:")
        let legacySelector = NSSelectorFromString("openURL:")

        var currentResponder: UIResponder? = self
        while let responder = currentResponder {
            if responder.responds(to: modernSelector),
               let method = class_getInstanceMethod(type(of: responder), modernSelector) {
                typealias OpenURLFunc = @convention(c) (
                    AnyObject,
                    Selector,
                    NSURL,
                    NSDictionary,
                    (@convention(block) (Bool) -> Void)?
                ) -> Void
                let implementation = method_getImplementation(method)
                let openFunc = unsafeBitCast(implementation, to: OpenURLFunc.self)
                openFunc(responder, modernSelector, url as NSURL, NSDictionary()) { success in
                    Task { @MainActor in
                        completion(success)
                    }
                }
                return
            }

            if responder.responds(to: legacySelector) {
                _ = responder.perform(legacySelector, with: url)
                completion(true)
                return
            }
            currentResponder = responder.next
        }

        if let context = extensionContext {
            context.open(url) { success in
                Task { @MainActor in
                    completion(success)
                }
            }
        } else {
            completion(false)
        }
    }

    private func dismissExtension() {
        extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
    }
}

// MARK: - SwiftUI Share Confirmation Sheet

private struct ShareExtensionRootView: View {
    let viewModel: ShareExtensionViewModel
    let onConfirmImport: (ShareExtensionParsedContent) -> Void
    let onCancel: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    private var brandBlue: Color {
        colorScheme == .dark
            ? Color(red: 0.169, green: 0.549, blue: 1.0)
            : Color(red: 0.102, green: 0.451, blue: 0.910)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                switch viewModel.stage {
                case .loading:
                    Spacer()
                    ProgressView()
                        .controlSize(.large)
                        .tint(brandBlue)
                    Text("正在离线解析分享内容…")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()

                case .ready(let content):
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            HStack(spacing: 12) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .fill(brandBlue.opacity(0.16))
                                        .frame(width: 52, height: 52)
                                    Image(systemName: content.iconName)
                                        .font(.system(size: 22, weight: .bold))
                                        .foregroundStyle(brandBlue)
                                }

                                VStack(alignment: .leading, spacing: 4) {
                                    Text(content.badgeText)
                                        .font(.caption2.weight(.bold))
                                        .foregroundStyle(brandBlue)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2)
                                        .background(brandBlue.opacity(0.14), in: Capsule())

                                    Text(content.title)
                                        .font(.headline)
                                        .lineLimit(2)

                                    Text(content.subtitle)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .padding(14)
                            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))

                            if !content.detailLines.isEmpty {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text("解析摘要")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                    ForEach(Array(content.detailLines.enumerated()), id: \.offset) { _, line in
                                        Text(line)
                                            .font(.footnote)
                                            .foregroundStyle(.primary.opacity(0.86))
                                            .lineLimit(2)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(14)
                                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                    }

                    VStack(spacing: 10) {
                        Button {
                            onConfirmImport(content)
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "arrow.down.circle.fill")
                                    .font(.system(size: 17, weight: .bold))
                                Text("导入并打开微风音乐")
                                    .font(.headline)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .foregroundStyle(.white)
                            .background(brandBlue, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        }
                        .buttonStyle(.plain)

                        Text("仅在设备本地离线预检，音频文件与分享链接通过 App Group 安全交接。")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 16)

                case .importing:
                    Spacer()
                    ProgressView()
                        .controlSize(.large)
                        .tint(brandBlue)
                    Text("正在安全交接至微风音乐…")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()

                case .completed(let message):
                    Spacer()
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 46))
                        .foregroundStyle(.green)
                    Text(message)
                        .font(.subheadline.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                    Spacer()

                case .empty(let message), .failed(let message):
                    Spacer()
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 40))
                        .foregroundStyle(.orange)
                    Text(message)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                    Button("关闭", action: onCancel)
                        .buttonStyle(.borderedProminent)
                        .tint(brandBlue)
                    Spacer()
                }
            }
            .navigationTitle("导入到\(BreezeBuildInfo.appDisplayName)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", action: onCancel)
                }
            }
        }
    }
}
