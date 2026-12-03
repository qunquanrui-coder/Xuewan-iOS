import AVFoundation
import CoreGraphics
import CryptoKit
import Foundation
import UIKit

enum LightStudioSideMode: String, CaseIterable, Identifiable {
    case text = "text"
    case image = "image"
    case off = "off"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .text: return "文字"
        case .image: return "图片"
        case .off: return "关闭"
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

struct LightStudioSideConfig {
    var mode: LightStudioSideMode = .text
    var text: String = "LYNK & CO 900"
    var colorPresetId: String = "cyan"
    var motion: LightStudioMotion = .still
    var image: UIImage? = nil
    var imageRevision: Int = 0
    var imageScale: CGFloat = 1.0

    var accentUIColor: UIColor {
        LightStudioColorPreset.all.first(where: { $0.id == colorPresetId })?.uiColor ?? .cyan
    }

    var draftSignature: String {
        let scaleMilli = Int((imageScale * 1000).rounded())
        return "\(mode.rawValue)|\(text)|\(colorPresetId)|\(motion.rawValue)|\(imageRevision)|\(scaleMilli)"
    }
}

struct ReadyLightStudioPackage {
    let zipData: Data
    let kind: LightStudioWorkKind
    let singleSide: Bool
    let workName: String
    let duration: Double
    let draftSignature: String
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
    static func renderFrame(
        config: LightStudioSideConfig,
        width: Int,
        height: Int,
        progress: Double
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

            case .image:
                guard let img = config.image else { return }
                let imgSize = img.size
                guard imgSize.width > 0, imgSize.height > 0 else { return }
                let fitScale = max(size.width / imgSize.width, size.height / imgSize.height) * max(0.5, min(2.5, config.imageScale))
                let drawW = imgSize.width * fitScale
                let drawH = imgSize.height * fitScale
                var offsetX = (size.width - drawW) / 2.0
                if config.motion == .scrollLeft {
                    offsetX -= CGFloat(progress) * size.width * 0.4
                }
                let offsetY = (size.height - drawH) / 2.0
                let alpha: CGFloat = config.motion == .pulse ? CGFloat(0.45 + 0.55 * (0.5 + 0.5 * sin(progress * .pi * 2.0))) : 1.0
                cg.saveGState()
                cg.setAlpha(alpha)
                img.draw(in: CGRect(x: offsetX, y: offsetY, width: drawW, height: drawH))
                cg.restoreGState()

            case .text:
                let text = config.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { return }

                let color: UIColor
                switch config.motion {
                case .rainbow:
                    let hue = CGFloat(progress.truncatingRemainder(dividingBy: 1.0))
                    color = UIColor(hue: hue, saturation: 0.95, brightness: 1.0, alpha: 1.0)
                case .pulse:
                    let b = CGFloat(0.35 + 0.65 * (0.5 + 0.5 * sin(progress * .pi * 2.0)))
                    color = config.accentUIColor.withAlphaComponent(b)
                default:
                    color = config.accentUIColor
                }

                let fontSize = max(6.5, CGFloat(height) * 0.84)
                let font = UIFont.systemFont(ofSize: fontSize, weight: .bold)
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: font,
                    .foregroundColor: color
                ]
                let nsText = text as NSString
                let textSize = nsText.size(withAttributes: attrs)
                let y = (size.height - textSize.height) / 2.0

                if config.motion == .scrollLeft {
                    let span = size.width + textSize.width + 20.0
                    let x = size.width - CGFloat(progress) * span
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
        let singleSide = (front.mode == .off) || (rear.mode == .off)

        let frontData: Data
        let rearData: Data
        let frontFileName: String
        let rearFileName: String

        if kind == .staticImage {
            onProgress(0.25, "正在渲染前灯静态像素（\(LightStudioCanvasSpec.frontWidth)×\(LightStudioCanvasSpec.frontHeight)）…")
            let fImg = renderFrame(config: front, width: LightStudioCanvasSpec.frontWidth, height: LightStudioCanvasSpec.frontHeight, progress: 0)
            guard let fPng = fImg.pngData() else { throw LightStudioExportError.renderFailed }

            onProgress(0.60, "正在渲染后灯静态像素（\(LightStudioCanvasSpec.rearWidth)×\(LightStudioCanvasSpec.rearHeight)）…")
            let rImg = renderFrame(config: rear, width: LightStudioCanvasSpec.rearWidth, height: LightStudioCanvasSpec.rearHeight, progress: 0)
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

        for frameIdx in 0..<totalFrames {
            try Task.checkCancellation()
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(nanoseconds: 5_000_000)
            }
            let progress = Double(frameIdx) / Double(max(1, totalFrames - 1))
            let img = renderFrame(config: config, width: pixelWidth, height: pixelHeight, progress: progress)
            guard let pixelBuffer = makeLetterboxedPixelBuffer(
                from: img,
                videoWidth: videoWidth,
                videoHeight: videoHeight,
                activeBandHeight: activeBandHeight,
                pool: adaptor.pixelBufferPool
            ) else {
                throw LightStudioExportError.renderFailed
            }
            let pts = CMTime(value: CMTimeValue(frameIdx), timescale: fps)
            if !adaptor.append(pixelBuffer, withPresentationTime: pts) {
                throw LightStudioExportError.videoWriterFailed(writer.error?.localizedDescription ?? "写入帧失败")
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
