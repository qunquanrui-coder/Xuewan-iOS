import AVFoundation
import CoreImage
import Foundation
import Photos
import SwiftUI
import UIKit
#if canImport(WebRTC)
import WebRTC
#endif

@MainActor
final class RemoteViewClient: ObservableObject {
    enum Phase: Equatable {
        case idle
        case connecting
        case waitingCar
        case negotiating
        case streaming
        case error(String)

        var title: String {
            switch self {
            case .idle: return "未连接"
            case .connecting: return "连接信令中"
            case .waitingCar: return "等待车机响应"
            case .negotiating: return "建立视频通道"
            case .streaming: return "实时预览中"
            case .error: return "连接异常"
            }
        }
    }

    @Published var phase: Phase = .idle
    @Published var statusDetail: String = "点击开始远程查看，通过安全 WebRTC 通道查看车辆实时画面。"
    @Published var selectedQuality: Int = min(2, max(0, UserDefaults.standard.integer(forKey: "remote_quality"))) { // 0=流畅, 1=高清, 2=超清
        didSet { UserDefaults.standard.set(selectedQuality, forKey: "remote_quality") }
    }
    @Published var cameras: [RemoteCameraInfo] = []
    @Published var activeCameraId: String?
    @Published var preferredCameraRole: RemoteCameraRole?
    @Published var isRefreshingCameras: Bool = false
    @Published var iceServerCount: Int = 0
    @Published var iceStateSummary: String = "未建立"
    @Published var dailyRemainingSec: Int = 0
    @Published var sessionRemainingSec: Int = 0
    @Published var remotePlan: String = ""

    // Talkback / Intercom state
    @Published var isTalking: Bool = false
    @Published var talkSecondsRemaining: Int = 60
    @Published var talkStatus: String?
    @Published var remoteAudioEnabled: Bool = true
    @Published var snapshotFeedback: String?
    @Published var isCapturingSnapshot: Bool = false

    @Published var isWebRTCAvailable: Bool = {
        #if canImport(WebRTC)
        return true
        #else
        return false
        #endif
    }()

    #if canImport(WebRTC)
    @Published var remoteVideoTrack: RTCVideoTrack?
    private var rtcBridge: WebRTCPeerBridge?
    #endif

    private var webSocketTask: URLSessionWebSocketTask?
    private var urlSession: URLSession?
    private var connectTask: Task<Void, Never>?
    private var receiveTask: Task<Void, Never>?
    private var countdownTask: Task<Void, Never>?
    private var talkTimerTask: Task<Void, Never>?
    private var keepaliveTask: Task<Void, Never>?
    private var camListRetryTask: Task<Void, Never>?
    private var sessionId: String = ""
    private var activeBindingId: String?
    private var activeAttemptId: UUID?
    private var pendingIceServers: [RemoteICEServer] = []
    private var authSent = false
    private var logHandler: ((String, Bool) -> Void)?

    func start(bindingId: String, quality: Int, onLog: ((String, Bool) -> Void)? = nil) {
        stop(reason: "RESTART", sendBye: false)
        let attemptId = UUID()
        activeAttemptId = attemptId
        activeBindingId = bindingId
        selectedQuality = quality
        logHandler = onLog
        phase = .connecting
        statusDetail = "正在向云端申请一次性远程查看票据…"
        iceStateSummary = "申请中"
        cameras = []
        activeCameraId = nil
        talkStatus = nil
        authSent = false
        onLog?("发起远程查看会话（quality=\(quality)）…", false)

        connectTask = Task { [weak self] in
            guard let self else { return }
            do {
                let (ticket, _) = try await MobileAPIClient.shared.requestRTCSession(
                    bindingId: bindingId,
                    purpose: "view",
                    quality: quality
                )
                guard !Task.isCancelled, self.activeAttemptId == attemptId, self.activeBindingId == bindingId else { return }
                self.remotePlan = ticket.remotePlan
                self.dailyRemainingSec = ticket.dailyRemainingSec
                self.sessionRemainingSec = min(ticket.dailyRemainingSec, ticket.sessionLimitSec)
                self.sessionId = UUID().uuidString.lowercased()
                self.openWebSocket(url: ticket.wsURL, token: ticket.wsToken, attemptId: attemptId, onLog: onLog)
            } catch {
                guard !Task.isCancelled, self.activeAttemptId == attemptId else { return }
                self.phase = .error(error.localizedDescription)
                self.statusDetail = error.localizedDescription
                onLog?("远程查看票据申请失败：\(error.localizedDescription)", true)
            }
        }
    }

    func stop(reason: String = "USER_EXIT", sendBye: Bool = true) {
        stopTalkback(detail: nil)
        activeAttemptId = nil
        connectTask?.cancel()
        connectTask = nil
        keepaliveTask?.cancel()
        keepaliveTask = nil
        camListRetryTask?.cancel()
        camListRetryTask = nil
        isRefreshingCameras = false
        if sendBye, let ws = webSocketTask, !sessionId.isEmpty,
           let bye = ControlProtocolCodec.byeMessage(session: sessionId, reason: reason) {
            ws.send(.string(bye)) { _ in }
        }
        countdownTask?.cancel()
        countdownTask = nil
        receiveTask?.cancel()
        receiveTask = nil
        webSocketTask?.cancel(with: .normalClosure, reason: nil)
        webSocketTask = nil
        urlSession?.invalidateAndCancel()
        urlSession = nil
        activeBindingId = nil
        authSent = false

        releaseMediaAndAudio()

        if case .idle = phase { return }
        phase = .idle
        iceStateSummary = "已断开"
        statusDetail = "已释放车辆摄像头和喊话通道。"
    }

    var isActive: Bool {
        switch phase {
        case .idle, .error: return false
        default: return true
        }
    }

    /// Closes the WebRTC peer and hands the audio route back to music apps / car Bluetooth (A2DP).
    private func releaseMediaAndAudio() {
        talkTimerTask?.cancel()
        talkTimerTask = nil
        isTalking = false
        #if canImport(WebRTC)
        rtcBridge?.close()
        rtcBridge = nil
        remoteVideoTrack = nil
        #endif
        let session = AVAudioSession.sharedInstance()
        if (try? session.setActive(false, options: .notifyOthersOnDeactivation)) == nil {
            // WebRTC tears VoiceProcessingIO down asynchronously; retry once it has released the unit.
            Task {
                try? await Task.sleep(nanoseconds: 250_000_000)
                try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            }
        }
    }

    func switchCamera(_ camera: RemoteCameraInfo) {
        switchCameraById(camera.id, displayName: camera.name)
    }

    func switchCameraById(_ cameraId: String, displayName: String) {
        guard let ws = webSocketTask, !sessionId.isEmpty,
              let msg = RemoteViewCodec.switchCameraMessage(session: sessionId, cameraId: cameraId)
        else { return }
        activeCameraId = cameraId
        statusDetail = "正在切换至「\(displayName)」…"
        ws.send(.string(msg)) { _ in }
        logHandler?("已请求切换摄像头：\(displayName)（id=\(cameraId)）", false)
        if cameras.isEmpty {
            requestCameraList()
        }
    }

    var activeCameraRole: RemoteCameraRole? {
        if let activeId = activeCameraId {
            if let matched = cameras.first(where: { $0.id == activeId }) {
                return matched.role
            }
            return RemoteCameraInfo(id: activeId, name: "", isAvailable: true).role
        }
        return preferredCameraRole
    }

    var activeCameraDisplayName: String? {
        guard let activeId = activeCameraId else { return nil }
        if let matched = cameras.first(where: { $0.id == activeId }) {
            return matched.name
        }
        return RemoteCameraInfo.friendlyName(for: activeId, rawName: nil, fallbackIndex: 0)
    }

    /// Captures a crisp native-resolution frame directly from the live WebRTC video track and saves it to Photos.
    func captureSnapshotToPhotos(onLog: ((String, Bool) -> Void)? = nil) {
        guard !isCapturingSnapshot else { return }
        #if canImport(WebRTC)
        guard let track = remoteVideoTrack else {
            snapshotFeedback = "当前暂无视频画面，请等待画面加载后再抓拍。"
            return
        }
        isCapturingSnapshot = true
        snapshotFeedback = "正在抓拍当前视角画面…"
        let shouldUnmirror = RemoteCameraInfo.requiresHorizontalUnmirror(cameraId: activeCameraId)

        let tap = WebRTCFrameSnapshotTap(unmirrorHorizontally: shouldUnmirror)
        track.add(tap)

        Task { [weak self] in
            let captured = await tap.captureNextFrame(timeoutSeconds: 2.0)
            await MainActor.run {
                track.remove(tap)
            }
            guard let self else { return }
            guard let image = captured else {
                await MainActor.run {
                    self.isCapturingSnapshot = false
                    self.snapshotFeedback = "抓拍超时，请稍后再试。"
                }
                return
            }
            let auth = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard auth == .authorized || auth == .limited else {
                await MainActor.run {
                    self.isCapturingSnapshot = false
                    self.snapshotFeedback = "未获得相册写入权限，请在系统设置中允许「添加照片」。"
                }
                return
            }
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetChangeRequest.creationRequestForAsset(from: image)
                }
                await MainActor.run {
                    self.isCapturingSnapshot = false
                    self.snapshotFeedback = "已保存高清抓拍到系统相册。"
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    onLog?("远程查看抓拍已保存到相册（\(Int(image.size.width))×\(Int(image.size.height))）。", false)
                }
            } catch {
                await MainActor.run {
                    self.isCapturingSnapshot = false
                    self.snapshotFeedback = "保存相册失败：\(error.localizedDescription)"
                    onLog?("远程查看抓拍保存失败：\(error.localizedDescription)", true)
                }
            }
        }
        #else
        snapshotFeedback = "当前构建未包含 WebRTC 视频渲染模块。"
        #endif
    }

    func requestCameraList() {
        guard let ws = webSocketTask, !sessionId.isEmpty,
              let msg = RemoteViewCodec.getCamerasMessage(session: sessionId)
        else { return }
        isRefreshingCameras = true
        ws.send(.string(msg)) { _ in }
    }

    private func scheduleCamListRetryIfNeeded(attemptId: UUID) {
        guard cameras.isEmpty, camListRetryTask == nil else { return }
        camListRetryTask = Task { [weak self] in
            defer {
                Task { @MainActor [weak self] in
                    self?.camListRetryTask = nil
                }
            }
            for delayNs in [UInt64(900_000_000), UInt64(2_000_000_000)] {
                try? await Task.sleep(nanoseconds: delayNs)
                guard !Task.isCancelled, let self, self.activeAttemptId == attemptId, self.isActive else { return }
                if !self.cameras.isEmpty { return }
                self.requestCameraList()
            }
        }
    }

    func toggleRemoteAudio() {
        remoteAudioEnabled.toggle()
        #if canImport(WebRTC)
        rtcBridge?.setRemoteAudioEnabled(remoteAudioEnabled)
        #endif
    }

    // MARK: - WebRTC Intercom / Talkback (Reoffer + mobile_mic)

    func startTalkback() {
        guard phase == .streaming, !isTalking else { return }
        talkStatus = "正在请求麦克风权限并开启喊话通道…"

        Task {
            let granted = await requestMicrophonePermission()
            guard granted else {
                self.talkStatus = "未获得麦克风权限，请在 iPhone「设置 → 领驭 900 → 麦克风」中允许访问。"
                self.logHandler?("远程喊话被拒绝：无麦克风权限。", true)
                return
            }
            guard self.phase == .streaming else { return }
            do {
                let audioSession = AVAudioSession.sharedInstance()
                try audioSession.setCategory(
                    .playAndRecord,
                    mode: .voiceChat,
                    options: [.defaultToSpeaker, .allowBluetooth]
                )
                try audioSession.setActive(true)
            } catch {
                self.talkStatus = "音频会话初始化失败：\(error.localizedDescription)"
                self.logHandler?("AVAudioSession 初始化失败：\(error.localizedDescription)", true)
                return
            }

            #if canImport(WebRTC)
            self.rtcBridge?.enableLocalTalkback()
            self.isTalking = true
            self.talkSecondsRemaining = 60
            self.talkStatus = "正在向车机喊话（单次最长 60 秒）…"
            self.logHandler?("已开启远程喊话上行音频轨道（mobile_mic）。", false)
            self.startTalkCountdown()
            #else
            self.talkStatus = "当前构建未包含 WebRTC 音频库。"
            #endif
        }
    }

    func stopTalkback(detail: String? = "已结束喊话") {
        talkTimerTask?.cancel()
        talkTimerTask = nil
        #if canImport(WebRTC)
        rtcBridge?.disableLocalTalkback()
        #endif
        if isTalking {
            isTalking = false
            talkStatus = detail
            if let detail {
                logHandler?("远程喊话状态：\(detail)", false)
            }
            // Leave voice-chat (HFP) mode so car / headphone audio returns to high-quality A2DP playback.
            try? AVAudioSession.sharedInstance().setCategory(
                .playAndRecord,
                mode: .default,
                options: [.defaultToSpeaker, .allowBluetoothA2DP, .mixWithOthers]
            )
        }
    }

    private func startTalkCountdown() {
        talkTimerTask?.cancel()
        talkTimerTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let self, self.isTalking else { break }
                if self.talkSecondsRemaining > 1 {
                    self.talkSecondsRemaining -= 1
                } else {
                    self.stopTalkback(detail: "单次喊话已达到 60 秒自动停止")
                    break
                }
            }
        }
    }

    private func requestMicrophonePermission() async -> Bool {
        let session = AVAudioSession.sharedInstance()
        switch session.recordPermission {
        case .granted:
            return true
        case .denied:
            return false
        case .undetermined:
            return await withCheckedContinuation { continuation in
                session.requestRecordPermission { allowed in
                    continuation.resume(returning: allowed)
                }
            }
        @unknown default:
            return false
        }
    }

    // MARK: - WebSocket Signaling

    private func openWebSocket(url: URL, token: String, attemptId: UUID, onLog: ((String, Bool) -> Void)?) {
        guard activeAttemptId == attemptId else { return }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        let session = URLSession(configuration: config)
        self.urlSession = session

        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        let task = session.webSocketTask(with: request)
        self.webSocketTask = task
        statusDetail = "正在连接安全视频信令 \(url.host ?? "")…"
        task.resume()

        receiveTask = Task { [weak self] in
            await self?.receiveLoop(task: task, attemptId: attemptId, onLog: onLog)
        }
        keepaliveTask?.cancel()
        keepaliveTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 20_000_000_000)
                guard !Task.isCancelled, let self, self.activeAttemptId == attemptId, let ws = self.webSocketTask else { return }
                ws.sendPing { _ in }
            }
        }
    }

    private func receiveLoop(task: URLSessionWebSocketTask, attemptId: UUID, onLog: ((String, Bool) -> Void)?) async {
        while !Task.isCancelled && activeAttemptId == attemptId {
            do {
                let message = try await task.receive()
                guard !Task.isCancelled, activeAttemptId == attemptId else { break }
                switch message {
                case .string(let text):
                    handleIncomingText(text, onLog: onLog)
                case .data(let data):
                    if let text = String(data: data, encoding: .utf8) {
                        handleIncomingText(text, onLog: onLog)
                    }
                @unknown default:
                    break
                }
            } catch {
                if !Task.isCancelled, activeAttemptId == attemptId, activeBindingId != nil {
                    stopTalkback(detail: nil)
                    keepaliveTask?.cancel()
                    keepaliveTask = nil
                    releaseMediaAndAudio()
                    phase = .error("远程查看信令中断：\(error.localizedDescription)")
                    statusDetail = "视频信令已断开：\(error.localizedDescription)"
                    onLog?("远程查看信令断开：\(error.localizedDescription)", true)
                }
                break
            }
        }
    }

    private func handleIncomingText(_ text: String, onLog: ((String, Bool) -> Void)?) {
        guard let json = ControlProtocolCodec.unwrapRelayJSON(text),
              let type = json["t"] as? String
        else { return }

        if let incomingSession = json["session"] as? String,
           !incomingSession.isEmpty,
           incomingSession != sessionId {
            return
        }

        switch type {
        case "config":
            let version = (json["v"] as? NSNumber)?.intValue ?? -1
            let role = (json["role"] as? String) ?? ""
            guard version == 2, role == "viewer" else {
                phase = .error("远程查看信令版本不匹配（v=\(version)）。")
                statusDetail = "信令版本不匹配。"
                return
            }
            let servers = RemoteICEServer.parseList(from: json["iceServers"])
            pendingIceServers = servers
            iceServerCount = servers.count
            preparePeerConnection(iceServers: servers, onLog: onLog)

            if let ready = ControlProtocolCodec.readyMessage(session: sessionId) {
                webSocketTask?.send(.string(ready)) { _ in }
            }
            sendViewAuth(force: false)
            phase = .waitingCar
            statusDetail = "信令已就绪（ICE 服务器 \(servers.count) 组），等待车机推送视频流…"
            onLog?("远程查看 config v2 就绪，ICE 服务器 \(servers.count) 组。", false)

        case "peer":
            let carOnline = (json["car"] as? Bool) ?? false
            if carOnline {
                if let ready = ControlProtocolCodec.readyMessage(session: sessionId) {
                    webSocketTask?.send(.string(ready)) { _ in }
                }
                sendViewAuth(force: true)
                requestCameraList()
                if let attemptId = activeAttemptId {
                    scheduleCamListRetryIfNeeded(attemptId: attemptId)
                }
                statusDetail = "车机在线，正在请求摄像头列表与视频流…"
            } else {
                phase = .waitingCar
                statusDetail = "车机当前不在线，请确认车机已启动 LIGHTBOX MAX。"
            }

        case "authok":
            let embedded = RemoteCameraInfo.parseCamList(from: json)
            if !embedded.isEmpty {
                applyParsedCameras(embedded, json: json, onLog: onLog)
            } else if cameras.isEmpty {
                requestCameraList()
            }

        case "camlist", "cameras", "cam_list":
            let parsed = RemoteCameraInfo.parseCamList(from: json)
            applyParsedCameras(parsed, json: json, onLog: onLog)

        case "cam", "cam_ok", "cam_switched", "camera":
            if let current = RemoteCameraInfo.parseCurrentCameraId(from: json) {
                activeCameraId = current
                let label = activeCameraDisplayName ?? current
                statusDetail = "当前视角：\(label)"
                onLog?("车机已确认切换至视角：\(label)（id=\(current)）", false)
            }

        case "view_started":
            let daily = max(0, (json["daily_remaining_sec"] as? NSNumber)?.intValue ?? dailyRemainingSec)
            let sessionRem = max(0, (json["session_remaining_sec"] as? NSNumber)?.intValue ?? sessionRemainingSec)
            dailyRemainingSec = daily
            sessionRemainingSec = min(daily, sessionRem)
            let embedded = RemoteCameraInfo.parseCamList(from: json)
            if !embedded.isEmpty {
                applyParsedCameras(embedded, json: json, onLog: onLog)
            } else if cameras.isEmpty {
                requestCameraList()
                if let attemptId = activeAttemptId {
                    scheduleCamListRetryIfNeeded(attemptId: attemptId)
                }
            }
            startCountdownIfNeeded()

        case "offer":
            guard let sdp = json["sdp"] as? String, !sdp.isEmpty else { return }
            phase = .negotiating
            statusDetail = "已收到车机视频 Offer，正在协商 WebRTC 媒体通道…"
            onLog?("收到车机 SDP Offer（\(sdp.count) 字节）。", false)
            if cameras.isEmpty {
                requestCameraList()
            }
            handleRemoteOffer(sdp: sdp, onLog: onLog)

        case "answer":
            guard let sdp = json["sdp"] as? String, !sdp.isEmpty else { return }
            onLog?("收到车机喊话重协商 SDP Answer（\(sdp.count) 字节）。", false)
            #if canImport(WebRTC)
            rtcBridge?.handleRemoteAnswer(sdp: sdp) { [weak self] error in
                Task { @MainActor in
                    guard let self else { return }
                    if let error {
                        self.stopTalkback(detail: "喊话通道协商失败：\(error.localizedDescription)")
                        onLog?("喊话 Answer 设置失败：\(error.localizedDescription)", true)
                    } else {
                        self.talkStatus = "喊话通道已接通（剩余 \(self.talkSecondsRemaining)s）"
                        onLog?("喊话重协商成功，车机已接收语音流。", false)
                    }
                }
            }
            #endif

        case "ice":
            guard let candidate = json["candidate"] as? String, !candidate.isEmpty else { return }
            let sdpMid = json["sdpMid"] as? String
            let sdpMLineIndex = Int32((json["sdpMLineIndex"] as? NSNumber)?.intValue ?? 0)
            #if canImport(WebRTC)
            rtcBridge?.addRemoteCandidate(sdp: candidate, sdpMid: sdpMid, sdpMLineIndex: sdpMLineIndex)
            #endif

        case "authfail":
            let reason = (json["reason"] as? String) ?? (json["code"] as? String) ?? (json["message"] as? String) ?? "鉴权失败"
            stop(reason: "AUTH_FAILED", sendBye: false)
            phase = .error("远程查看鉴权失败：\(reason)")
            statusDetail = "车机拒绝远程查看：\(reason)"
            onLog?("远程查看 authfail：\(reason)", true)

        case "error":
            let code = (json["code"] as? String) ?? ""
            if code == "remote_time_limit_reached" {
                stop(reason: "DAILY_LIMIT", sendBye: false)
                phase = .error("今日远程查看时长已用完，请明天再试。")
                statusDetail = "今日远程查看时长已达上限。"
            } else {
                statusDetail = "信令返回错误：\(code)"
            }
            onLog?("远程查看错误：\(code)", true)

        case "bye":
            stop(reason: "REMOTE_BYE", sendBye: false)
            statusDetail = "车机已主动结束本次远程查看。"

        default:
            onLog?("收到其他远程查看信令消息：t=\(type)", false)
        }
    }

    private func applyParsedCameras(_ parsed: [RemoteCameraInfo], json: [String: Any], onLog: ((String, Bool) -> Void)?) {
        isRefreshingCameras = false
        camListRetryTask?.cancel()
        camListRetryTask = nil
        cameras = parsed
        if let current = RemoteCameraInfo.parseCurrentCameraId(from: json) {
            activeCameraId = current
        } else if activeCameraId == nil {
            activeCameraId = parsed.first(where: { $0.isAvailable })?.id ?? parsed.first?.id
        }
        onLog?("获取车机摄像头列表（\(parsed.count) 路）：\(parsed.map { "\($0.name)(\($0.id))" }.joined(separator: "、"))", false)

        // If user pre-selected a direction before connecting, switch right after camlist arrives.
        if let desiredRole = preferredCameraRole,
           let target = parsed.first(where: { $0.role == desiredRole && $0.isAvailable }),
           target.id != activeCameraId {
            preferredCameraRole = nil
            switchCamera(target)
        }
    }

    private func sendViewAuth(force: Bool) {
        guard !authSent || force else { return }
        authSent = true
        if let msg = RemoteViewCodec.viewAuthMessage(session: sessionId, quality: selectedQuality) {
            webSocketTask?.send(.string(msg)) { _ in }
        }
    }

    private func preparePeerConnection(iceServers: [RemoteICEServer], onLog: ((String, Bool) -> Void)?) {
        #if canImport(WebRTC)
        guard let attemptId = activeAttemptId else { return }
        rtcBridge?.close()
        let bridge = WebRTCPeerBridge(
            iceServers: iceServers,
            initialRemoteAudioEnabled: remoteAudioEnabled,
            onLocalCandidate: { [weak self] candidate, sdpMid, index in
                Task { @MainActor in
                    guard let self, self.activeAttemptId == attemptId, let ws = self.webSocketTask,
                          let msg = RemoteViewCodec.iceCandidateMessage(
                              session: self.sessionId,
                              candidate: candidate,
                              sdpMid: sdpMid,
                              sdpMLineIndex: index
                          )
                    else { return }
                    ws.send(.string(msg)) { _ in }
                }
            },
            onReoffer: { [weak self] sdp in
                Task { @MainActor in
                    guard let self, self.activeAttemptId == attemptId, let ws = self.webSocketTask,
                          let msg = RemoteViewCodec.reofferMessage(session: self.sessionId, sdp: sdp)
                    else { return }
                    ws.send(.string(msg)) { _ in }
                    onLog?("已发送喊话重协商 reoffer（\(sdp.count) 字节）。", false)
                }
            },
            onVideoTrack: { [weak self] track in
                Task { @MainActor in
                    guard let self, self.activeAttemptId == attemptId else { return }
                    self.remoteVideoTrack = track
                    self.phase = .streaming
                    self.statusDetail = "已接通实时视频流。"
                    onLog?("WebRTC 视频轨道已接通。", false)
                    if self.cameras.isEmpty {
                        self.requestCameraList()
                        self.scheduleCamListRetryIfNeeded(attemptId: attemptId)
                    }
                }
            },
            onIceStateChange: { [weak self] stateText, isConnected in
                Task { @MainActor in
                    guard let self, self.activeAttemptId == attemptId else { return }
                    self.iceStateSummary = stateText
                    if isConnected && self.phase == .negotiating {
                        self.phase = .streaming
                        self.statusDetail = "实时媒体连接已建立（\(stateText)）。"
                    } else if stateText == "ICE 失败" {
                        self.stop(reason: "ICE_FAILED", sendBye: true)
                        self.phase = .error("视频媒体通道建立失败（ICE 失败），请检查网络后重试。")
                        self.statusDetail = "WebRTC 媒体通道无法打通，已释放车机摄像头。"
                        onLog?("WebRTC ICE 失败，已自动结束远程查看。", true)
                    }
                }
            }
        )
        rtcBridge = bridge
        #else
        iceStateSummary = "仅信令模式（未链接 WebRTC）"
        #endif
    }

    private func handleRemoteOffer(sdp: String, onLog: ((String, Bool) -> Void)?) {
        #if canImport(WebRTC)
        guard let attemptId = activeAttemptId else { return }
        if rtcBridge == nil {
            preparePeerConnection(iceServers: pendingIceServers, onLog: onLog)
        }
        rtcBridge?.handleOffer(sdp: sdp) { [weak self] result in
            Task { @MainActor in
                guard let self, self.activeAttemptId == attemptId else { return }
                switch result {
                case .success(let answerSdp):
                    if let ws = self.webSocketTask,
                       let msg = RemoteViewCodec.answerMessage(session: self.sessionId, sdp: answerSdp) {
                        ws.send(.string(msg)) { _ in }
                        self.statusDetail = "已回复 SDP Answer，等待首帧视频渲染…"
                        onLog?("已发送 SDP Answer（\(answerSdp.count) 字节）。", false)
                    }
                case .failure(let error):
                    self.phase = .error("SDP 协商失败：\(error.localizedDescription)")
                    self.statusDetail = "WebRTC 协商失败：\(error.localizedDescription)"
                    onLog?("SDP 协商失败：\(error.localizedDescription)", true)
                }
            }
        }
        #else
        statusDetail = "已收到车机 SDP Offer，当前构建未包含 WebRTC 媒体渲染库。"
        #endif
    }

    private func startCountdownIfNeeded() {
        guard countdownTask == nil else { return }
        countdownTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let self else { break }
                if self.dailyRemainingSec > 0 { self.dailyRemainingSec -= 1 }
                if self.sessionRemainingSec > 0 { self.sessionRemainingSec -= 1 }
            }
        }
    }
}

#if canImport(WebRTC)
private final class WebRTCPeerBridge: NSObject, RTCPeerConnectionDelegate {
    private static let factory: RTCPeerConnectionFactory = {
        RTCInitializeSSL()
        let encoderFactory = RTCDefaultVideoEncoderFactory()
        let decoderFactory = RTCDefaultVideoDecoderFactory()
        return RTCPeerConnectionFactory(encoderFactory: encoderFactory, decoderFactory: decoderFactory)
    }()

    private let stateLock = NSLock()
    private var peerConnection: RTCPeerConnection?
    private var localAudioSource: RTCAudioSource?
    private var localAudioTrack: RTCAudioTrack?
    private var remoteAudioTrack: RTCAudioTrack?
    private var remoteAudioEnabled: Bool
    private var remoteDescriptionSet = false
    private var initialAnswerSent = false
    private var renegotiating = false
    private var queuedCandidates: [RTCIceCandidate] = []
    private let onLocalCandidate: (String, String?, Int32) -> Void
    private let onReoffer: (String) -> Void
    private let onVideoTrack: (RTCVideoTrack) -> Void
    private let onIceStateChange: (String, Bool) -> Void

    init(
        iceServers: [RemoteICEServer],
        initialRemoteAudioEnabled: Bool,
        onLocalCandidate: @escaping (String, String?, Int32) -> Void,
        onReoffer: @escaping (String) -> Void,
        onVideoTrack: @escaping (RTCVideoTrack) -> Void,
        onIceStateChange: @escaping (String, Bool) -> Void
    ) {
        self.remoteAudioEnabled = initialRemoteAudioEnabled
        self.onLocalCandidate = onLocalCandidate
        self.onReoffer = onReoffer
        self.onVideoTrack = onVideoTrack
        self.onIceStateChange = onIceStateChange
        super.init()

        let config = RTCConfiguration()
        config.iceServers = iceServers.map { server in
            RTCIceServer(
                urlStrings: server.urls,
                username: server.username,
                credential: server.credential
            )
        }
        config.sdpSemantics = .unifiedPlan
        config.continualGatheringPolicy = .gatherContinually

        let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        self.peerConnection = Self.factory.peerConnection(with: config, constraints: constraints, delegate: self)
    }

    func handleOffer(sdp: String, completion: @escaping (Result<String, Error>) -> Void) {
        guard let pc = peerConnection else {
            completion(.failure(NSError(domain: "WebRTC", code: -1, userInfo: [NSLocalizedDescriptionKey: "PeerConnection 未初始化"])))
            return
        }
        let offer = RTCSessionDescription(type: .offer, sdp: sdp)
        pc.setRemoteDescription(offer) { [weak self] error in
            guard let self else { return }
            if let error {
                completion(.failure(error))
                return
            }
            self.stateLock.lock()
            self.remoteDescriptionSet = true
            let pending = self.queuedCandidates
            self.queuedCandidates.removeAll()
            self.stateLock.unlock()
            for candidate in pending {
                pc.add(candidate) { _ in }
            }

            let constraints = RTCMediaConstraints(
                mandatoryConstraints: [
                    "OfferToReceiveVideo": "true",
                    "OfferToReceiveAudio": "true"
                ],
                optionalConstraints: nil
            )
            pc.answer(for: constraints) { answer, answerError in
                if let answerError {
                    completion(.failure(answerError))
                    return
                }
                guard let answer else {
                    completion(.failure(NSError(domain: "WebRTC", code: -2, userInfo: [NSLocalizedDescriptionKey: "未能生成 SDP Answer"])))
                    return
                }
                pc.setLocalDescription(answer) { localError in
                    if let localError {
                        completion(.failure(localError))
                    } else {
                        self.stateLock.lock()
                        self.initialAnswerSent = true
                        self.stateLock.unlock()
                        completion(.success(answer.sdp))
                    }
                }
            }
        }
    }

    func handleRemoteAnswer(sdp: String, completion: @escaping (Error?) -> Void) {
        guard let pc = peerConnection else {
            completion(NSError(domain: "WebRTC", code: -3, userInfo: [NSLocalizedDescriptionKey: "PeerConnection 未初始化"]))
            return
        }
        let answer = RTCSessionDescription(type: .answer, sdp: sdp)
        pc.setRemoteDescription(answer) { [weak self] error in
            if let self {
                self.stateLock.lock()
                self.renegotiating = false
                self.stateLock.unlock()
            }
            completion(error)
        }
    }

    func enableLocalTalkback() {
        guard let pc = peerConnection else { return }
        if localAudioTrack == nil {
            let constraints = RTCMediaConstraints(
                mandatoryConstraints: [
                    "googEchoCancellation": "true",
                    "googNoiseSuppression": "true",
                    "googAutoGainControl": "true"
                ],
                optionalConstraints: nil
            )
            let source = Self.factory.audioSource(with: constraints)
            let track = Self.factory.audioTrack(with: source, trackId: "mobile_mic")
            track.isEnabled = true
            self.localAudioSource = source
            self.localAudioTrack = track
            pc.add(track, streamIds: ["mobile"])
        } else {
            localAudioTrack?.isEnabled = true
        }
    }

    func disableLocalTalkback() {
        localAudioTrack?.isEnabled = false
    }

    func setRemoteAudioEnabled(_ enabled: Bool) {
        remoteAudioEnabled = enabled
        remoteAudioTrack?.isEnabled = enabled
    }

    func addRemoteCandidate(sdp: String, sdpMid: String?, sdpMLineIndex: Int32) {
        let candidate = RTCIceCandidate(sdp: sdp, sdpMLineIndex: sdpMLineIndex, sdpMid: sdpMid)
        stateLock.lock()
        let isReady = remoteDescriptionSet
        if !isReady {
            queuedCandidates.append(candidate)
        }
        stateLock.unlock()
        if isReady, let pc = peerConnection {
            pc.add(candidate) { _ in }
        }
    }

    func close() {
        stateLock.lock()
        queuedCandidates.removeAll()
        remoteDescriptionSet = false
        initialAnswerSent = false
        renegotiating = false
        stateLock.unlock()
        localAudioTrack?.isEnabled = false
        localAudioTrack = nil
        localAudioSource = nil
        remoteAudioTrack = nil
        peerConnection?.close()
        peerConnection = nil
    }

    // MARK: - RTCPeerConnectionDelegate

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}

    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {
        if let videoTrack = stream.videoTracks.first {
            onVideoTrack(videoTrack)
        }
        if let audioTrack = stream.audioTracks.first {
            remoteAudioTrack = audioTrack
            audioTrack.isEnabled = remoteAudioEnabled
        }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}

    func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {
        stateLock.lock()
        guard initialAnswerSent, !renegotiating else {
            stateLock.unlock()
            return
        }
        renegotiating = true
        stateLock.unlock()

        let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        peerConnection.offer(for: constraints) { [weak self] offer, error in
            guard let self else { return }
            guard let offer, error == nil else {
                self.stateLock.lock()
                self.renegotiating = false
                self.stateLock.unlock()
                return
            }
            peerConnection.setLocalDescription(offer) { [weak self] localErr in
                guard let self else { return }
                if localErr != nil {
                    self.stateLock.lock()
                    self.renegotiating = false
                    self.stateLock.unlock()
                    return
                }
                self.onReoffer(offer.sdp)
            }
        }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) {
        let label: String
        let connected: Bool
        switch newState {
        case .new: label = "初始化"; connected = false
        case .checking: label = "ICE 探测中"; connected = false
        case .connected: label = "已连接"; connected = true
        case .completed: label = "已连通"; connected = true
        case .disconnected: label = "临时断开"; connected = false
        case .failed: label = "ICE 失败"; connected = false
        case .closed: label = "已关闭"; connected = false
        case .count: label = "未知"; connected = false
        @unknown default: label = "状态 \(newState.rawValue)"; connected = false
        }
        onIceStateChange(label, connected)
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {}

    func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {
        onLocalCandidate(candidate.sdp, candidate.sdpMid, candidate.sdpMLineIndex)
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}

    func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {}

    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd rtpReceiver: RTCRtpReceiver, streams mediaStreams: [RTCMediaStream]) {
        if let videoTrack = rtpReceiver.track as? RTCVideoTrack {
            onVideoTrack(videoTrack)
        } else if let audioTrack = rtpReceiver.track as? RTCAudioTrack {
            remoteAudioTrack = audioTrack
            audioTrack.isEnabled = remoteAudioEnabled
        }
    }
}

struct WebRTCVideoViewRepresentable: UIViewRepresentable {
    let videoTrack: RTCVideoTrack?

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> RTCMTLVideoView {
        let view = RTCMTLVideoView(frame: .zero)
        view.videoContentMode = .scaleAspectFit
        view.backgroundColor = .black
        return view
    }

    func updateUIView(_ uiView: RTCMTLVideoView, context: Context) {
        if context.coordinator.attachedTrack !== videoTrack {
            context.coordinator.attachedTrack?.remove(uiView)
            videoTrack?.add(uiView)
            context.coordinator.attachedTrack = videoTrack
        }
    }

    static func dismantleUIView(_ uiView: RTCMTLVideoView, coordinator: Coordinator) {
        coordinator.attachedTrack?.remove(uiView)
        coordinator.attachedTrack = nil
    }

    final class Coordinator {
        var attachedTrack: RTCVideoTrack?
    }
}

/// On-demand single-frame RTCVideoRenderer tap for crisp, non-black Metal WebRTC snapshots.
final class WebRTCFrameSnapshotTap: NSObject, RTCVideoRenderer {
    private let unmirrorHorizontally: Bool
    private let lock = NSLock()
    private var continuation: CheckedContinuation<UIImage?, Never>?
    private var captured = false
    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    init(unmirrorHorizontally: Bool) {
        self.unmirrorHorizontally = unmirrorHorizontally
    }

    func captureNextFrame(timeoutSeconds: Double) async -> UIImage? {
        await withCheckedContinuation { cont in
            lock.lock()
            if captured {
                lock.unlock()
                cont.resume(returning: nil)
                return
            }
            self.continuation = cont
            lock.unlock()

            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + timeoutSeconds) { [weak self] in
                self?.finish(with: nil)
            }
        }
    }

    func setSize(_ size: CGSize) {}

    func renderFrame(_ frame: RTCVideoFrame?) {
        guard let frame else { return }
        lock.lock()
        guard !captured, continuation != nil else {
            lock.unlock()
            return
        }
        captured = true
        let cont = continuation
        continuation = nil
        lock.unlock()

        let image = makeUIImage(from: frame)
        cont?.resume(returning: image)
    }

    private func finish(with image: UIImage?) {
        lock.lock()
        guard !captured else {
            lock.unlock()
            return
        }
        captured = true
        let cont = continuation
        continuation = nil
        lock.unlock()
        cont?.resume(returning: image)
    }

    private func makeUIImage(from frame: RTCVideoFrame) -> UIImage? {
        var ciImage: CIImage?
        if let cvBuffer = frame.buffer as? RTCCVPixelBuffer {
            ciImage = CIImage(cvPixelBuffer: cvBuffer.pixelBuffer)
        } else {
            let i420 = frame.buffer.toI420()
            let width = Int(i420.width)
            let height = Int(i420.height)
            if width > 0, height > 0 {
                var pb: CVPixelBuffer?
                let attrs: [CFString: Any] = [
                    kCVPixelBufferCGImageCompatibilityKey: true,
                    kCVPixelBufferCGBitmapContextCompatibilityKey: true
                ]
                if CVPixelBufferCreate(
                    kCFAllocatorDefault,
                    width,
                    height,
                    kCVPixelFormatType_420YpCbCr8Planar,
                    attrs as CFDictionary,
                    &pb
                ) == kCVReturnSuccess, let pixelBuffer = pb {
                    CVPixelBufferLockBaseAddress(pixelBuffer, [])
                    defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }
                    let dstY = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 0)
                    let dstU = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 1)
                    let dstV = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 2)
                    let dstStrideY = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 0)
                    let dstStrideU = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 1)
                    let dstStrideV = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 2)
                    if let dstY, let dstU, let dstV {
                        let srcStrideY = Int(i420.strideY)
                        let srcStrideU = Int(i420.strideU)
                        let srcStrideV = Int(i420.strideV)
                        for row in 0..<height {
                            memcpy(dstY.advanced(by: row * dstStrideY), i420.dataY.advanced(by: row * srcStrideY), min(width, min(dstStrideY, srcStrideY)))
                        }
                        let chromaH = (height + 1) / 2
                        let chromaW = (width + 1) / 2
                        for row in 0..<chromaH {
                            memcpy(dstU.advanced(by: row * dstStrideU), i420.dataU.advanced(by: row * srcStrideU), min(chromaW, min(dstStrideU, srcStrideU)))
                            memcpy(dstV.advanced(by: row * dstStrideV), i420.dataV.advanced(by: row * srcStrideV), min(chromaW, min(dstStrideV, srcStrideV)))
                        }
                        ciImage = CIImage(cvPixelBuffer: pixelBuffer)
                    }
                }
            }
        }
        guard var image = ciImage else { return nil }
        switch frame.rotation {
        case ._90:
            image = image.oriented(.right)
        case ._180:
            image = image.oriented(.down)
        case ._270:
            image = image.oriented(.left)
        default:
            break
        }
        if unmirrorHorizontally {
            image = image.oriented(.upMirrored)
        }
        let extent = image.extent
        guard extent.width > 0, extent.height > 0,
              let cgImage = ciContext.createCGImage(image, from: extent) else {
            return nil
        }
        return UIImage(cgImage: cgImage)
    }
}
#endif
