import AVFoundation
import CoreGraphics
import CoreText
import CryptoKit
import Foundation
import ImageIO
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct LightStudioImportedFont: Identifiable, Equatable {
    let id: String
    let path: String
    let displayName: String
}

enum LightStudioCustomFontManager {
    private static let cacheLock = NSLock()
    private static var descriptorCache: [String: UIFontDescriptor] = [:]

    private static var fontsDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("LightStudioFonts", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func listImportedFonts() -> [LightStudioImportedFont] {
        let dir = fontsDirectory
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        let filtered = urls.filter { LightStudioCustomFontValidation.allowedExtensions.contains($0.pathExtension.lowercased()) }
        let sorted = filtered.sorted { a, b in
            let da = (try? a.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let db = (try? b.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return da > db
        }
        return sorted.map { url in
            let name = displayName(forFontAt: url) ?? url.deletingPathExtension().lastPathComponent
            return LightStudioImportedFont(id: url.lastPathComponent, path: url.path, displayName: name)
        }
    }

    static func importFont(from sourceURL: URL) throws -> LightStudioImportedFont {
        let accessed = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if accessed { sourceURL.stopAccessingSecurityScopedResource() }
        }

        let filename = sourceURL.lastPathComponent
        let data = try Data(contentsOf: sourceURL, options: [.mappedIfSafe])
        if let errMsg = LightStudioCustomFontValidation.validate(filename: filename, byteCount: data.count) {
            throw NSError(domain: "LightStudioFont", code: 1, userInfo: [NSLocalizedDescriptionKey: errMsg])
        }

        guard let descriptors = CTFontManagerCreateFontDescriptorsFromData(data as CFData) as? [CTFontDescriptor],
              let first = descriptors.first else {
            throw NSError(
                domain: "LightStudioFont",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "无法解析该字体文件，请确认文件完整且为标准 TrueType / OpenType 字体。"]
            )
        }

        let displayName = extractDisplayName(from: first) ?? sourceURL.deletingPathExtension().lastPathComponent
        let ext = sourceURL.pathExtension.lowercased()
        let hashPrefix = SHA256.hash(data: data).prefix(6).map { String(format: "%02x", $0) }.joined()
        let safeStem = sourceURL.deletingPathExtension().lastPathComponent
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .prefix(32)
        let dest = fontsDirectory.appendingPathComponent("\(safeStem)-\(hashPrefix).\(ext)")
        try data.write(to: dest, options: .atomic)

        cacheLock.lock()
        descriptorCache[dest.path] = first as UIFontDescriptor
        cacheLock.unlock()

        return LightStudioImportedFont(id: dest.lastPathComponent, path: dest.path, displayName: displayName)
    }

    static func resolveFont(path: String?, size: CGFloat) -> UIFont {
        guard let path, !path.isEmpty else {
            return UIFont.systemFont(ofSize: size, weight: .bold)
        }
        cacheLock.lock()
        if let cached = descriptorCache[path] {
            cacheLock.unlock()
            return UIFont(descriptor: cached, size: size)
        }
        cacheLock.unlock()

        let url = URL(fileURLWithPath: path)
        guard FileManager.default.fileExists(atPath: path),
              let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor],
              let first = descriptors.first else {
            return UIFont.systemFont(ofSize: size, weight: .bold)
        }
        let uiDesc = first as UIFontDescriptor
        cacheLock.lock()
        descriptorCache[path] = uiDesc
        cacheLock.unlock()
        return UIFont(descriptor: uiDesc, size: size)
    }

    private static func displayName(forFontAt url: URL) -> String? {
        guard let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor],
              let first = descriptors.first else {
            return nil
        }
        return extractDisplayName(from: first)
    }

    private static func extractDisplayName(from descriptor: CTFontDescriptor) -> String? {
        if let display = CTFontDescriptorCopyAttribute(descriptor, kCTFontDisplayNameAttribute) as? String, !display.isEmpty {
            return display
        }
        if let family = CTFontDescriptorCopyAttribute(descriptor, kCTFontFamilyNameAttribute) as? String, !family.isEmpty {
            return family
        }
        if let name = CTFontDescriptorCopyAttribute(descriptor, kCTFontNameAttribute) as? String, !name.isEmpty {
            return name
        }
        return nil
    }
}

enum LightStudioSideMode: String, CaseIterable, Identifiable {
    case text = "text"
    case image = "image"
    case video = "video"
    case off = "off"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .text: return "文字"
        case .image: return "图片"
        case .video: return "视频"
        case .off: return "关闭"
        }
    }
}

struct LightStudioPickedMovie: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let dir = FileManager.default.temporaryDirectory
                .appendingPathComponent("LightStudioPickedVideos", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let ext = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
            let dest = dir.appendingPathComponent("clip-\(UUID().uuidString).\(ext)")
            try FileManager.default.copyItem(at: received.file, to: dest)
            return Self(url: dest)
        }
    }
}

struct LightStudioColorPreset: Identifiable, Equatable {
    let id: String
    let name: String
    let uiColor: UIColor

    static let all: [LightStudioColorPreset] = [
        .init(id: "cyan", name: "冰川青", uiColor: UIColor(red: 0.0, green: 0.90, blue: 1.0, alpha: 1.0)),
        .init(id: "white", name: "纯白", uiColor: .white),
        .init(id: "red", name: "炽热红", uiColor: UIColor(red: 1.0, green: 0.16, blue: 0.20, alpha: 1.0)),
        .init(id: "amber", name: "琥珀金", uiColor: UIColor(red: 1.0, green: 0.72, blue: 0.08, alpha: 1.0)),
        .init(id: "purple", name: "赛博紫", uiColor: UIColor(red: 0.74, green: 0.26, blue: 1.0, alpha: 1.0)),
        .init(id: "green", name: "极光绿", uiColor: UIColor(red: 0.12, green: 0.96, blue: 0.48, alpha: 1.0))
    ]
}

enum LightStudioRearLayout: String, CaseIterable, Identifiable {
    case sameBothSides = "same_both"
    case mirrored = "mirrored"
    case fullStrip = "full"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .sameBothSides: return "左右相同"
        case .mirrored: return "左右镜像"
        case .fullStrip: return "整条贯通"
        }
    }
}

struct LightStudioTemplate: Identifiable {
    let id: String
    let title: String
    let workName: String
    let frontText: String
    let frontColor: String
    let rearText: String
    let rearColor: String
    let motion: LightStudioMotion
    let kind: LightStudioWorkKind

    static let presets: [LightStudioTemplate] = [
        .init(id: "welcome", title: "欢迎回家", workName: "欢迎回家", frontText: "WELCOME HOME", frontColor: "cyan", rearText: "900", rearColor: "red", motion: .pulse, kind: .dynamicVideo),
        .init(id: "thanks", title: "谢谢让行", workName: "谢谢让行", frontText: "谢谢让行", frontColor: "amber", rearText: "感谢礼让", rearColor: "amber", motion: .still, kind: .staticImage),
        .init(id: "novice", title: "新手上路", workName: "新手多关照", frontText: "LYNK & CO 900", frontColor: "cyan", rearText: "新手多关照", rearColor: "amber", motion: .scrollLeft, kind: .dynamicVideo),
        .init(id: "baby", title: "宝宝在车内", workName: "宝宝在车内", frontText: "BABY IN CAR", frontColor: "green", rearText: "宝宝在车内", rearColor: "green", motion: .pulse, kind: .dynamicVideo),
        .init(id: "parking", title: "临时停车", workName: "临时停靠", frontText: "临时停靠 · 马上回来", frontColor: "white", rearText: "马上挪车", rearColor: "red", motion: .scrollLeft, kind: .dynamicVideo),
        .init(id: "newyear", title: "新年快乐", workName: "新年快乐", frontText: "HAPPY NEW YEAR", frontColor: "red", rearText: "新年快乐", rearColor: "amber", motion: .rainbow, kind: .dynamicVideo),
        .init(id: "birthday", title: "生日快乐", workName: "生日快乐", frontText: "HAPPY BIRTHDAY", frontColor: "purple", rearText: "生日快乐", rearColor: "purple", motion: .rainbow, kind: .dynamicVideo),
        .init(id: "club", title: "车友打招呼", workName: "领克900车友", frontText: "HI LYNK 900", frontColor: "cyan", rearText: "领克 900", rearColor: "cyan", motion: .scrollLeft, kind: .dynamicVideo),
        .init(id: "charging", title: "充电中勿拔枪", workName: "充电中", frontText: "CHARGING · 900", frontColor: "green", rearText: "充电中", rearColor: "green", motion: .pulse, kind: .dynamicVideo)
    ]
}

enum LightStudioGIFDecoder {
    struct DecodedGIF {
        let frames: [UIImage]
        let totalDuration: Double
    }

    static func decode(data: Data, maxFrames: Int = 120, maxPixelSize: Int = 420) -> DecodedGIF? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let count = CGImageSourceGetCount(source)
        guard count > 1 else { return nil }

        let strideStep = max(1, count / maxFrames)
        var frames: [UIImage] = []
        var totalDuration: Double = 0
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceShouldCacheImmediately: true
        ]

        var idx = 0
        while idx < count && frames.count < maxFrames {
            autoreleasepool {
                if let cg = CGImageSourceCreateThumbnailAtIndex(source, idx, options as CFDictionary) {
                    frames.append(UIImage(cgImage: cg))
                    totalDuration += frameDelay(source: source, index: idx) * Double(strideStep)
                }
            }
            idx += strideStep
        }

        guard frames.count > 1 else { return nil }
        return DecodedGIF(frames: frames, totalDuration: max(0.5, totalDuration))
    }

    private static func frameDelay(source: CGImageSource, index: Int) -> Double {
        guard let props = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
              let gifProps = props[kCGImagePropertyGIFDictionary] as? [CFString: Any] else {
            return 0.1
        }
        let unclamped = gifProps[kCGImagePropertyGIFUnclampedDelayTime] as? Double
        let clamped = gifProps[kCGImagePropertyGIFDelayTime] as? Double
        let delay = unclamped ?? clamped ?? 0.1
        return delay < 0.02 ? 0.1 : delay
    }
}

struct LightStudioSideConfig {
    var mode: LightStudioSideMode = .text
    var text: String = "LYNK & CO 900"
    var colorPresetId: String = "cyan"
    var motion: LightStudioMotion = .still
    var rearLayout: LightStudioRearLayout = .sameBothSides
    var customFontPath: String? = nil
    var customFontName: String? = nil
    var fontScale: CGFloat = 1.0
    var motionSpeed: Double = 1.0
    var image: UIImage? = nil
    var gifFrames: [UIImage] = []
    var gifTotalDuration: Double = 0
    var imageRevision: Int = 0
    var imageScale: CGFloat = 1.0
    var panX: CGFloat = 0.0
    var panY: CGFloat = 0.0
    var videoURL: URL? = nil
    var videoDuration: Double = 0
    var videoStartTime: Double = 0
    var videoEndBehavior: LightStudioVideoEndBehavior = .clampLastFrame
    var videoRevision: Int = 0
    var videoPreviewFrame: UIImage? = nil
    var videoPreviewBlackout: Bool = false

    var isAnimatedGIF: Bool { gifFrames.count > 1 }

    func gifFrame(atProgress progress: Double) -> UIImage? {
        guard !gifFrames.isEmpty else { return nil }
        let norm = progress.truncatingRemainder(dividingBy: 1.0)
        let positive = norm < 0 ? norm + 1.0 : norm
        let idx = min(gifFrames.count - 1, max(0, Int(floor(positive * Double(gifFrames.count)))))
        return gifFrames[idx]
    }

    var accentUIColor: UIColor {
        LightStudioColorPreset.all.first(where: { $0.id == colorPresetId })?.uiColor ?? .cyan
    }

    var draftSignature: String {
        let scaleMilli = Int((imageScale * 1000).rounded())
        let pxMilli = Int((panX * 1000).rounded())
        let pyMilli = Int((panY * 1000).rounded())
        let fontMilli = Int((fontScale * 1000).rounded())
        let speedMilli = Int((motionSpeed * 1000).rounded())
        let startDeci = Int((videoStartTime * 10).rounded())
        let fontKey = customFontPath ?? "sys"
        return "\(mode.rawValue)|\(text)|\(colorPresetId)|\(motion.rawValue)|\(rearLayout.rawValue)|FNT:\(fontKey):\(fontMilli):\(speedMilli)|\(imageRevision):G\(gifFrames.count)|\(scaleMilli):\(pxMilli):\(pyMilli)|V:\(videoRevision):\(startDeci):\(videoEndBehavior.rawValue)"
    }
}

@MainActor
final class LightStudioDraftStore: ObservableObject {
    @Published var workName = "星河领克"
    @Published var workKind: LightStudioWorkKind = .staticImage
    @Published var duration: Double = 5.0
    @Published var editingSide = 0
    @Published var frontConfig = LightStudioSideConfig(mode: .text, text: "LYNK & CO 900", colorPresetId: "cyan", motion: .still, rearLayout: .fullStrip)
    @Published var rearConfig = LightStudioSideConfig(mode: .text, text: "LIGHTBOX", colorPresetId: "red", motion: .still, rearLayout: .sameBothSides)
    @Published var savedWorks: [LightStudioSavedWork] = LightStudioSavedWorkStore.load()
    @Published var readyPackage: ReadyLightStudioPackage?
    @Published var exportStatus: String?
    @Published var exportIsError = false

    var currentDraftSignature: String {
        let trimmed = workName.trimmingCharacters(in: .whitespacesAndNewlines)
        let durKey = workKind == .staticImage ? "static" : String(format: "%.1f", duration)
        return "\(trimmed)|\(workKind.rawValue)|\(durKey)|F:\(frontConfig.draftSignature)|R:\(rearConfig.draftSignature)"
    }

    var activeReadyPackage: ReadyLightStudioPackage? {
        guard let pkg = readyPackage, pkg.draftSignature == currentDraftSignature else {
            return nil
        }
        return pkg
    }

    func applyTemplate(_ tpl: LightStudioTemplate) {
        workName = tpl.workName
        workKind = tpl.kind
        frontConfig.mode = .text
        frontConfig.text = tpl.frontText
        frontConfig.colorPresetId = tpl.frontColor
        frontConfig.motion = tpl.motion
        frontConfig.gifFrames = []
        rearConfig.mode = .text
        rearConfig.text = tpl.rearText
        rearConfig.colorPresetId = tpl.rearColor
        rearConfig.motion = tpl.motion
        rearConfig.rearLayout = .sameBothSides
        rearConfig.gifFrames = []
        readyPackage = nil
        exportIsError = false
        exportStatus = "已套用「\(tpl.title)」模板，可直接调整文字颜色后生成灯语包。"
    }

    func saveCurrentWorkToLibrary() {
        let trimmed = workName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            exportIsError = true
            exportStatus = "请先填写作品名称再保存到收藏夹。"
            return
        }
        let work = LightStudioSavedWork(
            workName: trimmed,
            workKindRaw: workKind.rawValue,
            duration: duration,
            front: .init(
                modeRaw: frontConfig.mode == .off ? LightStudioSideMode.off.rawValue : LightStudioSideMode.text.rawValue,
                text: frontConfig.text,
                colorPresetId: frontConfig.colorPresetId,
                motionRaw: frontConfig.motion.rawValue,
                rearLayoutRaw: frontConfig.rearLayout.rawValue
            ),
            rear: .init(
                modeRaw: rearConfig.mode == .off ? LightStudioSideMode.off.rawValue : LightStudioSideMode.text.rawValue,
                text: rearConfig.text,
                colorPresetId: rearConfig.colorPresetId,
                motionRaw: rearConfig.motion.rawValue,
                rearLayoutRaw: rearConfig.rearLayout.rawValue
            )
        )
        let hasMedia = (frontConfig.mode == .image || frontConfig.mode == .video || rearConfig.mode == .image || rearConfig.mode == .video)
        savedWorks = LightStudioSavedWorkStore.save(work)
        exportIsError = false
        exportStatus = hasMedia
            ? "已收藏文字与排版方案「\(trimmed)」（本地相册图片/视频需在载入后重新选取）。"
            : "已收藏灯语方案「\(trimmed)」（共 \(savedWorks.count) 个收藏），可随时一键切换。"
    }

    func loadSavedWork(_ work: LightStudioSavedWork) {
        workName = work.workName
        workKind = LightStudioWorkKind(rawValue: work.workKindRaw) ?? .staticImage
        duration = work.duration
        frontConfig.mode = LightStudioSideMode(rawValue: work.front.modeRaw) ?? .text
        frontConfig.text = work.front.text
        frontConfig.colorPresetId = work.front.colorPresetId
        frontConfig.motion = LightStudioMotion(rawValue: work.front.motionRaw) ?? .still
        frontConfig.gifFrames = []
        rearConfig.mode = LightStudioSideMode(rawValue: work.rear.modeRaw) ?? .text
        rearConfig.text = work.rear.text
        rearConfig.colorPresetId = work.rear.colorPresetId
        rearConfig.motion = LightStudioMotion(rawValue: work.rear.motionRaw) ?? .still
        rearConfig.rearLayout = LightStudioRearLayout(rawValue: work.rear.rearLayoutRaw) ?? .sameBothSides
        rearConfig.gifFrames = []
        readyPackage = nil
        exportIsError = false
        exportStatus = "已载入收藏方案「\(work.workName)」。"
    }

    func deleteSavedWork(id: String) {
        savedWorks = LightStudioSavedWorkStore.delete(id: id)
    }
}

struct ReadyLightStudioPackage {
    let zipData: Data
    let kind: LightStudioWorkKind
    let singleSide: Bool
    let workName: String
    let duration: Double
    let draftSignature: String
    let localShareURL: URL?
}

enum LightStudioExportError: LocalizedError {
    case invalidName
    case renderFailed
    case videoWriterFailed(String)
    case entryTooLarge
    case invalidQR
    case carRejected(String)
    case carStatusFailed(String)
    case uploadFailed(String)
    case pollTimedOut

    var errorDescription: String? {
        switch self {
        case .invalidName:
            return "请填写 1~20 字的新作品名称（不要使用“我的灯语”等默认名）。"
        case .renderFailed:
            return "灯语像素帧渲染失败。"
        case .videoWriterFailed(let msg):
            return "动态灯语视频编码失败：\(msg)"
        case .entryTooLarge:
            return "导出文件超出车机单文件 30 MB 上限，请缩短时长。"
        case .invalidQR:
            return "请扫描车机灯语创作里的「接收手机剪辑」二维码。"
        case .carRejected(let msg):
            return "车机校验未通过：\(msg)"
        case .carStatusFailed(let msg):
            return "车机接收服务状态异常：\(msg)"
        case .uploadFailed(let msg):
            return "上传到车机失败：\(msg)"
        case .pollTimedOut:
            return "等待车机校验超时，请在车机屏幕查看接收状态或重新扫码。"
        }
    }
}

enum LightStudioRenderer {
    static func inspectVideo(url: URL) async -> (duration: Double, previewFrame: UIImage?) {
        let asset = AVURLAsset(url: url)
        let durationSec: Double
        if let cmDur = try? await asset.load(.duration), cmDur.isNumeric {
            durationSec = max(0, CMTimeGetSeconds(cmDur))
        } else {
            durationSec = 0
        }
        let preview = extractVideoFrame(url: url, at: 0)
        return (durationSec, preview)
    }

    static func extractVideoFrame(url: URL, at seconds: Double) -> UIImage? {
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1040, height: 512)
        generator.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 30)
        generator.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 30)
        let time = CMTime(seconds: max(0, seconds), preferredTimescale: 600)
        guard let cg = try? generator.copyCGImage(at: time, actualTime: nil) else {
            return nil
        }
        return UIImage(cgImage: cg)
    }

    static func renderFrame(
        config: LightStudioSideConfig,
        width: Int,
        height: Int,
        progress: Double,
        isRearDualStrip: Bool = false,
        videoFrameOverride: UIImage? = nil,
        forceBlackVideoFrame: Bool = false
    ) -> UIImage {
        if isRearDualStrip && width == LightStudioCanvasSpec.rearWidth && config.rearLayout != .fullStrip && config.mode != .off {
            let halfW = width / 2
            let leftHalf = renderSingleCanvas(
                config: config,
                width: halfW,
                height: height,
                progress: progress,
                videoFrameOverride: videoFrameOverride,
                forceBlackVideoFrame: forceBlackVideoFrame
            )
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1.0
            format.opaque = true
            let fullSize = CGSize(width: width, height: height)
            return UIGraphicsImageRenderer(size: fullSize, format: format).image { ctx in
                let cg = ctx.cgContext
                cg.setFillColor(UIColor.black.cgColor)
                cg.fill(CGRect(origin: .zero, size: fullSize))
                leftHalf.draw(in: CGRect(x: 0, y: 0, width: halfW, height: height))
                if config.rearLayout == .mirrored {
                    cg.saveGState()
                    cg.translateBy(x: CGFloat(width), y: 0)
                    cg.scaleBy(x: -1, y: 1)
                    leftHalf.draw(in: CGRect(x: 0, y: 0, width: halfW, height: height))
                    cg.restoreGState()
                } else {
                    leftHalf.draw(in: CGRect(x: halfW, y: 0, width: halfW, height: height))
                }
            }
        }
        return renderSingleCanvas(
            config: config,
            width: width,
            height: height,
            progress: progress,
            videoFrameOverride: videoFrameOverride,
            forceBlackVideoFrame: forceBlackVideoFrame
        )
    }

    private static func renderSingleCanvas(
        config: LightStudioSideConfig,
        width: Int,
        height: Int,
        progress: Double,
        videoFrameOverride: UIImage? = nil,
        forceBlackVideoFrame: Bool = false
    ) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let size = CGSize(width: width, height: height)
        let renderer = UIGraphicsImageRenderer(size: size, format: format)

        return renderer.image { ctx in
            let cg = ctx.cgContext
            cg.setFillColor(UIColor.black.cgColor)
            cg.fill(CGRect(origin: .zero, size: size))

            switch config.mode {
            case .off:
                return

            case .image, .video:
                if config.mode == .video && (forceBlackVideoFrame || (videoFrameOverride == nil && config.videoPreviewBlackout)) {
                    return
                }
                let sourceImage: UIImage?
                if config.mode == .video {
                    sourceImage = videoFrameOverride ?? config.videoPreviewFrame
                } else if config.isAnimatedGIF {
                    sourceImage = config.gifFrame(atProgress: progress) ?? config.image
                } else {
                    sourceImage = config.image
                }
                guard let img = sourceImage else { return }
                let imgSize = img.size
                guard imgSize.width > 0, imgSize.height > 0 else { return }
                let fitScale = max(size.width / imgSize.width, size.height / imgSize.height) * max(0.5, min(2.5, config.imageScale))
                let drawW = imgSize.width * fitScale
                let drawH = imgSize.height * fitScale
                var offsetX = (size.width - drawW) / 2.0 + config.panX * size.width * 0.5
                let effectiveProgress = LightStudioCustomFontValidation.scaledProgress(progress, motionSpeed: config.motionSpeed)
                if config.mode == .image && config.motion == .scrollLeft {
                    offsetX -= CGFloat(effectiveProgress) * size.width * 0.4
                }
                let offsetY = (size.height - drawH) / 2.0 + config.panY * size.height * 0.5
                let alpha: CGFloat = (config.mode == .image && config.motion == .pulse)
                    ? CGFloat(0.45 + 0.55 * (0.5 + 0.5 * sin(effectiveProgress * .pi * 2.0)))
                    : 1.0
                cg.saveGState()
                cg.setAlpha(alpha)
                img.draw(in: CGRect(x: offsetX, y: offsetY, width: drawW, height: drawH))
                cg.restoreGState()

            case .text:
                let text = config.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { return }

                let effectiveProgress = LightStudioCustomFontValidation.scaledProgress(progress, motionSpeed: config.motionSpeed)
                let color: UIColor
                switch config.motion {
                case .rainbow:
                    let hue = CGFloat(effectiveProgress)
                    color = UIColor(hue: hue, saturation: 0.95, brightness: 1.0, alpha: 1.0)
                case .pulse:
                    let b = CGFloat(0.35 + 0.65 * (0.5 + 0.5 * sin(effectiveProgress * .pi * 2.0)))
                    color = config.accentUIColor.withAlphaComponent(b)
                default:
                    color = config.accentUIColor
                }

                let clampedFontScale = max(0.6, min(1.3, config.fontScale))
                let fontSize = max(6.0, CGFloat(height) * 0.84 * clampedFontScale)
                let font = LightStudioCustomFontManager.resolveFont(path: config.customFontPath, size: fontSize)
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: font,
                    .foregroundColor: color
                ]
                let nsText = text as NSString
                let textSize = nsText.size(withAttributes: attrs)
                let y = (size.height - textSize.height) / 2.0

                if config.motion == .scrollLeft {
                    let span = size.width + textSize.width + 20.0
                    let x = size.width - CGFloat(effectiveProgress) * span
                    nsText.draw(at: CGPoint(x: x, y: y), withAttributes: attrs)
                } else {
                    let x = (size.width - textSize.width) / 2.0
                    nsText.draw(at: CGPoint(x: x, y: y), withAttributes: attrs)
                }
            }
        }
    }

    static func exportPackage(
        name: String,
        kind: LightStudioWorkKind,
        duration: Double,
        front: LightStudioSideConfig,
        rear: LightStudioSideConfig,
        onProgress: @escaping @Sendable (Double, String) -> Void
    ) async throws -> (zipData: Data, singleSide: Bool) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard LightStudioReceiveEndpoint.isValidWorkName(trimmed) else {
            throw LightStudioExportError.invalidName
        }
        if front.mode == .image && front.image == nil {
            throw LightStudioExportError.videoWriterFailed("前灯已选择图片模式，请先从相册选择图片。")
        }
        if rear.mode == .image && rear.image == nil {
            throw LightStudioExportError.videoWriterFailed("后灯已选择图片模式，请先从相册选择图片。")
        }
        if front.mode == .video && front.videoURL == nil {
            throw LightStudioExportError.videoWriterFailed("前灯已选择视频模式，请先从相册选择视频。")
        }
        if rear.mode == .video && rear.videoURL == nil {
            throw LightStudioExportError.videoWriterFailed("后灯已选择视频模式，请先从相册选择视频。")
        }
        let singleSide = (front.mode == .off) || (rear.mode == .off)

        let frontData: Data
        let rearData: Data
        let frontFileName: String
        let rearFileName: String

        if kind == .staticImage {
            onProgress(0.25, "正在渲染前灯静态像素（\(LightStudioCanvasSpec.frontWidth)×\(LightStudioCanvasSpec.frontHeight)）…")
            let frontStaticFrame = (front.mode == .video)
                ? (front.videoURL.flatMap { extractVideoFrame(url: $0, at: front.videoStartTime) } ?? front.videoPreviewFrame)
                : nil
            let fImg = renderFrame(
                config: front,
                width: LightStudioCanvasSpec.frontWidth,
                height: LightStudioCanvasSpec.frontHeight,
                progress: 0,
                isRearDualStrip: false,
                videoFrameOverride: frontStaticFrame,
                forceBlackVideoFrame: false
            )
            guard let fPng = fImg.pngData() else { throw LightStudioExportError.renderFailed }

            onProgress(0.60, "正在渲染后灯静态像素（\(LightStudioCanvasSpec.rearWidth)×\(LightStudioCanvasSpec.rearHeight)）…")
            let rearStaticFrame = (rear.mode == .video)
                ? (rear.videoURL.flatMap { extractVideoFrame(url: $0, at: rear.videoStartTime) } ?? rear.videoPreviewFrame)
                : nil
            let rImg = renderFrame(
                config: rear,
                width: LightStudioCanvasSpec.rearWidth,
                height: LightStudioCanvasSpec.rearHeight,
                progress: 0,
                isRearDualStrip: true,
                videoFrameOverride: rearStaticFrame,
                forceBlackVideoFrame: false
            )
            guard let rPng = rImg.pngData() else { throw LightStudioExportError.renderFailed }

            frontData = fPng
            rearData = rPng
            frontFileName = "front.png"
            rearFileName = "rear.png"
        } else {
            let safeDuration = LightStudioCanvasSpec.supportedDurations.contains(duration) ? duration : 5.0
            onProgress(0.10, "正在编码前灯动态视频（\(LightStudioCanvasSpec.frontVideoWidth)×\(LightStudioCanvasSpec.frontVideoHeight)，\(safeDuration)s）…")
            frontData = try await encodeMP4(
                config: front,
                pixelWidth: LightStudioCanvasSpec.frontWidth,
                pixelHeight: LightStudioCanvasSpec.frontHeight,
                videoWidth: LightStudioCanvasSpec.frontVideoWidth,
                videoHeight: LightStudioCanvasSpec.frontVideoHeight,
                activeBandHeight: LightStudioCanvasSpec.frontVideoActiveHeight,
                duration: safeDuration
            ) { p in
                onProgress(0.10 + p * 0.40, "正在编码前灯动态视频…")
            }

            onProgress(0.50, "正在编码后灯动态视频（\(LightStudioCanvasSpec.rearVideoWidth)×\(LightStudioCanvasSpec.rearVideoHeight)，\(safeDuration)s）…")
            rearData = try await encodeMP4(
                config: rear,
                pixelWidth: LightStudioCanvasSpec.rearWidth,
                pixelHeight: LightStudioCanvasSpec.rearHeight,
                videoWidth: LightStudioCanvasSpec.rearVideoWidth,
                videoHeight: LightStudioCanvasSpec.rearVideoHeight,
                activeBandHeight: LightStudioCanvasSpec.rearVideoActiveHeight,
                duration: safeDuration
            ) { p in
                onProgress(0.50 + p * 0.40, "正在编码后灯动态视频…")
            }

            frontFileName = "front.mp4"
            rearFileName = "rear.mp4"
        }

        guard frontData.count <= LightStudioCanvasSpec.maxEntryBytes,
              rearData.count <= LightStudioCanvasSpec.maxEntryBytes
        else {
            throw LightStudioExportError.entryTooLarge
        }

        onProgress(0.92, "正在打包 edited-light.zip…")
        let frontSha = SHA256.hash(data: frontData).map { String(format: "%02x", $0) }.joined()
        let rearSha = SHA256.hash(data: rearData).map { String(format: "%02x", $0) }.joined()

        let manifest = LightStudioManifest(
            kind: kind,
            name: trimmed,
            seconds: kind == .staticImage ? 2.5 : duration,
            frontSha256: frontSha,
            rearSha256: rearSha,
            singleSide: singleSide
        )
        let manifestData = try manifest.encodeJSON()
        let zipData = MinimalZipArchive.build(entries: [
            .init(filename: "manifest.json", data: manifestData),
            .init(filename: frontFileName, data: frontData),
            .init(filename: rearFileName, data: rearData)
        ])
        onProgress(1.0, "作品包已生成（\(ByteCountFormatter.string(fromByteCount: Int64(zipData.count), countStyle: .file))）。")
        return (zipData, singleSide)
    }

    private static func encodeMP4(
        config: LightStudioSideConfig,
        pixelWidth: Int,
        pixelHeight: Int,
        videoWidth: Int,
        videoHeight: Int,
        activeBandHeight: Int,
        duration: Double,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> Data {
        let fps: Int32 = 30
        let totalFrames = max(1, Int((duration * Double(fps)).rounded()))
        let outURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("lightstudio-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: outURL) }

        let writer = try AVAssetWriter(outputURL: outURL, fileType: .mp4)
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: videoWidth,
            AVVideoHeightKey: videoHeight,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: 1_500_000,
                AVVideoMaxKeyFrameIntervalKey: 30
            ]
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        input.expectsMediaDataInRealTime = false

        let pixelAttrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
            kCVPixelBufferWidthKey as String: videoWidth,
            kCVPixelBufferHeightKey as String: videoHeight
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: pixelAttrs)

        guard writer.canAdd(input) else {
            throw LightStudioExportError.videoWriterFailed("无法添加视频轨道")
        }
        writer.add(input)
        guard writer.startWriting() else {
            throw LightStudioExportError.videoWriterFailed(writer.error?.localizedDescription ?? "启动写入失败")
        }
        writer.startSession(atSourceTime: .zero)

        let videoGenerator: AVAssetImageGenerator?
        if config.mode == .video, let vURL = config.videoURL {
            let asset = AVURLAsset(url: vURL)
            let gen = AVAssetImageGenerator(asset: asset)
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: videoWidth, height: max(256, activeBandHeight * 4))
            gen.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 60)
            gen.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 60)
            videoGenerator = gen
        } else {
            videoGenerator = nil
        }

        for frameIdx in 0..<totalFrames {
            try Task.checkCancellation()
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(nanoseconds: 5_000_000)
            }
            let isRearCanvas = (pixelWidth == LightStudioCanvasSpec.rearWidth)
            let progress = Double(frameIdx) / Double(max(1, totalFrames - 1))
            let pts = CMTime(value: CMTimeValue(frameIdx), timescale: fps)
            try autoreleasepool {
                var sampledVideoFrame: UIImage?
                var forceBlackVideo = false
                if let videoGenerator {
                    let elapsed = Double(frameIdx) / Double(fps)
                    if let sampleTimeSec = LightStudioVideoTimeline.sampleTime(
                        start: config.videoStartTime,
                        elapsed: elapsed,
                        sourceDuration: config.videoDuration,
                        endBehavior: config.videoEndBehavior
                    ) {
                        let cmTime = CMTime(seconds: max(0, sampleTimeSec), preferredTimescale: 600)
                        if let cg = try? videoGenerator.copyCGImage(at: cmTime, actualTime: nil) {
                            sampledVideoFrame = UIImage(cgImage: cg)
                        }
                    } else {
                        forceBlackVideo = true
                    }
                }
                let img = renderFrame(
                    config: config,
                    width: pixelWidth,
                    height: pixelHeight,
                    progress: progress,
                    isRearDualStrip: isRearCanvas,
                    videoFrameOverride: sampledVideoFrame,
                    forceBlackVideoFrame: forceBlackVideo
                )
                guard let pixelBuffer = makeLetterboxedPixelBuffer(
                    from: img,
                    videoWidth: videoWidth,
                    videoHeight: videoHeight,
                    activeBandHeight: activeBandHeight,
                    pool: adaptor.pixelBufferPool
                ) else {
                    throw LightStudioExportError.renderFailed
                }
                if !adaptor.append(pixelBuffer, withPresentationTime: pts) {
                    throw LightStudioExportError.videoWriterFailed(writer.error?.localizedDescription ?? "写入帧失败")
                }
            }
            if frameIdx % 10 == 0 || frameIdx == totalFrames - 1 {
                onProgress(Double(frameIdx + 1) / Double(totalFrames))
            }
        }

        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: CMTimeValue(totalFrames), timescale: fps))
        await withCheckedContinuation { continuation in
            writer.finishWriting {
                continuation.resume()
            }
        }
        guard writer.status == .completed else {
            throw LightStudioExportError.videoWriterFailed(writer.error?.localizedDescription ?? "编码未完成")
        }
        return try Data(contentsOf: outURL)
    }

    private static func makeLetterboxedPixelBuffer(
        from image: UIImage,
        videoWidth: Int,
        videoHeight: Int,
        activeBandHeight: Int,
        pool: CVPixelBufferPool?
    ) -> CVPixelBuffer? {
        var pixelBuffer: CVPixelBuffer?
        let status: CVReturn
        if let pool {
            status = CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixelBuffer)
        } else {
            let attrs: [String: Any] = [
                kCVPixelBufferCGImageCompatibilityKey as String: true,
                kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
            ]
            status = CVPixelBufferCreate(
                kCFAllocatorDefault,
                videoWidth,
                videoHeight,
                kCVPixelFormatType_32BGRA,
                attrs as CFDictionary,
                &pixelBuffer
            )
        }
        guard status == kCVReturnSuccess, let buffer = pixelBuffer, let cgImage = image.cgImage else {
            return nil
        }

        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let baseAddress = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let context = CGContext(
            data: baseAddress,
            width: videoWidth,
            height: videoHeight,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }
        // Black letterbox frame with centered active strip (matches Android U3/J.java & O2.java)
        context.setFillColor(UIColor.black.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: videoWidth, height: videoHeight))
        context.interpolationQuality = .none
        let bandY = CGFloat(videoHeight - activeBandHeight) / 2.0
        context.draw(cgImage, in: CGRect(x: 0, y: bandY, width: CGFloat(videoWidth), height: CGFloat(activeBandHeight)))
        return buffer
    }
}

final class LightStudioTransferClient {
    static let shared = LightStudioTransferClient()

    private lazy var lanSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.allowsCellularAccess = false
        config.waitsForConnectivity = false
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 120
        return URLSession(configuration: config)
    }()

    func sendToCar(
        endpoint: LightStudioReceiveEndpoint,
        zipData: Data,
        kind: LightStudioWorkKind,
        singleSide: Bool,
        onStatus: @escaping @Sendable (String) -> Void
    ) async throws -> String {
        if kind == .staticImage && !endpoint.supportsStatic {
            throw LightStudioExportError.carStatusFailed("当前车机接收端不支持静态创作，请切换动态灯语或更新车机。")
        }
        if singleSide && !endpoint.supportsSingleSide {
            throw LightStudioExportError.carStatusFailed("当前车机接收端不支持单侧关闭模式，请同时开启前灯与后灯。")
        }
        guard let statusURL = endpoint.statusURL, let uploadURL = endpoint.uploadURL else {
            throw LightStudioExportError.invalidQR
        }

        // 1. Pre-flight status check
        onStatus("正在检查车机接收窗口状态…")
        let statusObj = try await fetchJSON(url: statusURL)
        guard (statusObj["ok"] as? Bool) == true,
              (statusObj["kind"] as? String) == "video-light-pair"
        else {
            throw LightStudioExportError.invalidQR
        }
        let initialState = (statusObj["state"] as? String) ?? ""
        if initialState == "accepted" || initialState == "validating" {
            throw LightStudioExportError.carStatusFailed("该二维码已被使用，请在车机重新打开「接收手机剪辑」窗口。")
        }

        // 2. Multipart upload (`name="file"; filename="edited-light.zip"`)
        onStatus("正在通过热点上传 edited-light.zip（\(ByteCountFormatter.string(fromByteCount: Int64(zipData.count), countStyle: .file))）…")
        let boundary = "Boundary-\(UUID().uuidString)"
        var body = Data()
        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"file\"; filename=\"edited-light.zip\"\r\n".utf8))
        body.append(Data("Content-Type: application/zip\r\n\r\n".utf8))
        body.append(zipData)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))

        var uploadReq = URLRequest(url: uploadURL)
        uploadReq.httpMethod = "POST"
        uploadReq.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        uploadReq.httpBody = body

        let (upData, upResp) = try await lanSession.data(for: uploadReq)
        let upCode = (upResp as? HTTPURLResponse)?.statusCode ?? -1
        guard (200..<300).contains(upCode),
              let upJson = try? JSONSerialization.jsonObject(with: upData) as? [String: Any],
              (upJson["ok"] as? Bool) == true
        else {
            throw LightStudioExportError.uploadFailed("车机未确认收到整套文件（HTTP \(upCode)）")
        }

        // 3. Poll /status every 800ms up to 120s
        onStatus("传输完成，等待车机校验作品包…")
        let deadline = Date().addingTimeInterval(120)
        while Date() < deadline {
            try Task.checkCancellation()
            try await Task.sleep(nanoseconds: 800_000_000)
            let pollObj = try await fetchJSON(url: statusURL)
            let state = (pollObj["state"] as? String) ?? ""
            if state == "accepted" {
                return "车机已成功接收！请在车机屏幕确认生成并提交审核。"
            }
            if state == "rejected" {
                let msg = (pollObj["message"] as? String) ?? "车机校验失败"
                throw LightStudioExportError.carRejected(msg)
            }
        }
        throw LightStudioExportError.pollTimedOut
    }

    private func fetchJSON(url: URL) async throws -> [String: Any] {
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, resp) = try await lanSession.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
        guard (200..<300).contains(code),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            throw LightStudioExportError.carStatusFailed("无法连接车机接收端（HTTP \(code)），请确认已连车机热点。")
        }
        return json
    }
}
