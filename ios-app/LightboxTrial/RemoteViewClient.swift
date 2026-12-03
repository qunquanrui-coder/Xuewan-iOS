import Foundation
import SwiftUI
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
    @Published var selectedQuality: Int = 0 // 0=流畅, 1=标清, 2=高清
    @Published var cameras: [RemoteCameraInfo] = []
    @Published var activeCameraId: String?
    @Published var iceServerCount: Int = 0
    @Published var iceStateSummary: String = "未建立"
    @Published var dailyRemainingSec: Int = 0
    @Published var sessionRemainingSec: Int = 0
    @Published var remotePlan: String = ""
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
    private var receiveTask: Task<Void, Never>?
    private var countdownTask: Task<Void, Never>?
    private var sessionId: String = ""
    private var activeBindingId: String?
    private var pendingIceServers: [RemoteICEServer] = []
    private var authSent = false

    func start(bindingId: String, quality: Int, onLog: ((String, Bool) -> Void)? = nil) {
        stop(reason: "RESTART", sendBye: false)
        activeBindingId = bindingId
        selectedQuality = quality
        phase = .connecting
        statusDetail = "正在向云端申请一次性远程查看票据…"
        iceStateSummary = "申请中"
        cameras = []
        activeCameraId = nil
        authSent = false
        onLog?("发起远程查看会话（quality=\(quality)）…", false)

        Task {
            do {
                let (ticket, _) = try await MobileAPIClient.shared.requestRTCSession(
                    bindingId: bindingId,
                    purpose: "view",
                    quality: quality
                )
                guard self.activeBindingId == bindingId else { return }
                self.remotePlan = ticket.remotePlan
                self.dailyRemainingSec = ticket.dailyRemainingSec
                self.sessionRemainingSec = min(ticket.dailyRemainingSec, ticket.sessionLimitSec)
                self.sessionId = UUID().uuidString.lowercased()
                self.openWebSocket(url: ticket.wsURL, token: ticket.wsToken, onLog: onLog)
            } catch {
                self.phase = .error(error.localizedDescription)
                self.statusDetail = error.localizedDescription
                onLog?("远程查看票据申请失败：\(error.localizedDescription)", true)
            }
        }
    }

    func stop(reason: String = "USER_EXIT", sendBye: Bool = true) {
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

        #if canImport(WebRTC)
        rtcBridge?.close()
        rtcBridge = nil
        remoteVideoTrack = nil
        #endif

        if case .idle = phase { return }
        phase = .idle
        iceStateSummary = "已断开"
        statusDetail = "已释放车辆摄像头与远程查看会话。"
    }

    func switchCamera(_ camera: RemoteCameraInfo) {
        guard let ws = webSocketTask, !sessionId.isEmpty,
              let msg = RemoteViewCodec.switchCameraMessage(session: sessionId, cameraId: camera.id)
        else { return }
        activeCameraId = camera.id
        statusDetail = "正在切换至「\(camera.name)」…"
        ws.send(.string(msg)) { _ in }
    }

    func requestCameraList() {
        guard let ws = webSocketTask, !sessionId.isEmpty,
              let msg = RemoteViewCodec.getCamerasMessage(session: sessionId)
        else { return }
        ws.send(.string(msg)) { _ in }
    }

    private func openWebSocket(url: URL, token: String, onLog: ((String, Bool) -> Void)?) {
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
            await self?.receiveLoop(task: task, onLog: onLog)
        }
    }

    private func receiveLoop(task: URLSessionWebSocketTask, onLog: ((String, Bool) -> Void)?) async {
        while !Task.isCancelled {
            do {
                let message = try await task.receive()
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
                if !Task.isCancelled, activeBindingId != nil {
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
                statusDetail = "车机在线，正在请求摄像头列表与视频流…"
            } else {
                phase = .waitingCar
                statusDetail = "车机当前不在线，请确认车机已启动 LIGHTBOX MAX。"
            }

        case "camlist":
            let parsed = RemoteCameraInfo.parseCamList(from: json)
            cameras = parsed
            if let current = json["current"] as? String, !current.isEmpty {
                activeCameraId = current
            } else if activeCameraId == nil {
                activeCameraId = parsed.first(where: { $0.isAvailable })?.id ?? parsed.first?.id
            }
            onLog?("获取车机摄像头列表：\(parsed.map { $0.name }.joined(separator: "、"))", false)

        case "view_started":
            let daily = max(0, (json["daily_remaining_sec"] as? NSNumber)?.intValue ?? dailyRemainingSec)
            let sessionRem = max(0, (json["session_remaining_sec"] as? NSNumber)?.intValue ?? sessionRemainingSec)
            dailyRemainingSec = daily
            sessionRemainingSec = min(daily, sessionRem)
            startCountdownIfNeeded()

        case "offer":
            guard let sdp = json["sdp"] as? String, !sdp.isEmpty else { return }
            phase = .negotiating
            statusDetail = "已收到车机视频 Offer，正在协商 WebRTC 媒体通道…"
            onLog?("收到车机 SDP Offer（\(sdp.count) 字节）。", false)
            handleRemoteOffer(sdp: sdp, onLog: onLog)

        case "ice":
            guard let candidate = json["candidate"] as? String, !candidate.isEmpty else { return }
            let sdpMid = json["sdpMid"] as? String
            let sdpMLineIndex = Int32((json["sdpMLineIndex"] as? NSNumber)?.intValue ?? 0)
            #if canImport(WebRTC)
            rtcBridge?.addRemoteCandidate(sdp: candidate, sdpMid: sdpMid, sdpMLineIndex: sdpMLineIndex)
            #endif

        case "authfail":
            let reason = (json["reason"] as? String) ?? (json["code"] as? String) ?? (json["message"] as? String) ?? "鉴权失败"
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
            break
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
        rtcBridge?.close()
        let bridge = WebRTCPeerBridge(
            iceServers: iceServers,
            onLocalCandidate: { [weak self] candidate, sdpMid, index in
                Task { @MainActor in
                    guard let self, let ws = self.webSocketTask,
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
            onVideoTrack: { [weak self] track in
                Task { @MainActor in
                    guard let self else { return }
                    self.remoteVideoTrack = track
                    self.phase = .streaming
                    self.statusDetail = "已接通实时视频流。"
                    onLog?("WebRTC 视频轨道已接通。", false)
                }
            },
            onIceStateChange: { [weak self] stateText, isConnected in
                Task { @MainActor in
                    guard let self else { return }
                    self.iceStateSummary = stateText
                    if isConnected && self.phase == .negotiating {
                        self.phase = .streaming
                        self.statusDetail = "实时媒体连接已建立（\(stateText)）。"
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
        if rtcBridge == nil {
            preparePeerConnection(iceServers: pendingIceServers, onLog: onLog)
        }
        rtcBridge?.handleOffer(sdp: sdp) { [weak self] result in
            Task { @MainActor in
                guard let self else { return }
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

    private var peerConnection: RTCPeerConnection?
    private var remoteDescriptionSet = false
    private var queuedCandidates: [RTCIceCandidate] = []
    private let onLocalCandidate: (String, String?, Int32) -> Void
    private let onVideoTrack: (RTCVideoTrack) -> Void
    private let onIceStateChange: (String, Bool) -> Void

    init(
        iceServers: [RemoteICEServer],
        onLocalCandidate: @escaping (String, String?, Int32) -> Void,
        onVideoTrack: @escaping (RTCVideoTrack) -> Void,
        onIceStateChange: @escaping (String, Bool) -> Void
    ) {
        self.onLocalCandidate = onLocalCandidate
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
            self.remoteDescriptionSet = true
            let pending = self.queuedCandidates
            self.queuedCandidates.removeAll()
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
                        completion(.success(answer.sdp))
                    }
                }
            }
        }
    }

    func addRemoteCandidate(sdp: String, sdpMid: String?, sdpMLineIndex: Int32) {
        let candidate = RTCIceCandidate(sdp: sdp, sdpMLineIndex: sdpMLineIndex, sdpMid: sdpMid)
        if remoteDescriptionSet, let pc = peerConnection {
            pc.add(candidate) { _ in }
        } else {
            queuedCandidates.append(candidate)
        }
    }

    func close() {
        queuedCandidates.removeAll()
        remoteDescriptionSet = false
        peerConnection?.close()
        peerConnection = nil
    }

    // MARK: - RTCPeerConnectionDelegate

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}

    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {
        if let videoTrack = stream.videoTracks.first {
            onVideoTrack(videoTrack)
        }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}

    func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}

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
#endif
