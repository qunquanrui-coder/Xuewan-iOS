import Foundation

@MainActor
final class VehicleControlClient: ObservableObject {
    enum Phase: Equatable {
        case idle
        case connecting
        case waitingCar
        case ready
        case error(String)

        var title: String {
            switch self {
            case .idle: return "未连接"
            case .connecting: return "连接中"
            case .waitingCar: return "等待车机上线"
            case .ready: return "已就绪"
            case .error: return "连接异常"
            }
        }

        var isReady: Bool {
            if case .ready = self { return true }
            return false
        }
    }

    @Published var phase: Phase = .idle
    @Published var statusDetail: String = "请先绑定车辆后连接控制通道。"
    @Published var capabilities = ControlCapabilities()
    @Published var libraryRevision: String = ""
    @Published var lightLibrary: [LightLibraryItem] = []
    @Published var vehicleState: [String: String] = [:]
    @Published var pendingCommandLabel: String?
    @Published var lastFeedback: String?
    @Published var lastFeedbackIsError = false

    private var webSocketTask: URLSessionWebSocketTask?
    private var urlSession: URLSession?
    private var connectTask: Task<Void, Never>?
    private var receiveTask: Task<Void, Never>?
    private var sessionId: String = ""
    private var commandSeq: Int = 0
    private var pendingCommandId: String?
    private var activeBindingId: String?
    private var activeAttemptId: UUID?

    func connect(bindingId: String, onLog: ((String, Bool) -> Void)? = nil) {
        disconnect(sendBye: false)
        let attemptId = UUID()
        activeAttemptId = attemptId
        activeBindingId = bindingId
        phase = .connecting
        statusDetail = "正在申请一次性安全控制会话…"
        lastFeedback = nil
        lastFeedbackIsError = false
        onLog?("正在向云端申请车控与灯语会话（purpose=control）…", false)

        connectTask = Task { [weak self] in
            guard let self else { return }
            do {
                let (ticket, _) = try await MobileAPIClient.shared.requestRTCSession(
                    bindingId: bindingId,
                    purpose: "control",
                    quality: 0
                )
                guard !Task.isCancelled, self.activeAttemptId == attemptId, self.activeBindingId == bindingId else { return }
                self.sessionId = UUID().uuidString.lowercased()
                self.openWebSocket(url: ticket.wsURL, token: ticket.wsToken, attemptId: attemptId, onLog: onLog)
            } catch {
                guard !Task.isCancelled, self.activeAttemptId == attemptId else { return }
                self.phase = .error(error.localizedDescription)
                self.statusDetail = error.localizedDescription
                onLog?("车控会话申请失败：\(error.localizedDescription)", true)
            }
        }
    }

    func disconnect(sendBye: Bool = true) {
        activeAttemptId = nil
        connectTask?.cancel()
        connectTask = nil
        if sendBye, let ws = webSocketTask, !sessionId.isEmpty,
           let bye = ControlProtocolCodec.byeMessage(session: sessionId, reason: "CONTROL_EXIT") {
            ws.send(.string(bye)) { _ in }
        }
        receiveTask?.cancel()
        receiveTask = nil
        webSocketTask?.cancel(with: .normalClosure, reason: nil)
        webSocketTask = nil
        urlSession?.invalidateAndCancel()
        urlSession = nil
        pendingCommandId = nil
        pendingCommandLabel = nil
        activeBindingId = nil
        if case .idle = phase { return }
        phase = .idle
        statusDetail = "控制通道已断开。"
    }

    func refreshLightLibrary() {
        sendControl(capability: "lights.library", action: "catalog", args: [:], label: "刷新灯语库")
    }

    func playLightShow(_ item: LightLibraryItem) {
        sendControl(capability: "lights.library", action: "play", args: ["id": item.id], label: "播放「\(item.label)」")
    }

    func stopLightShow() {
        sendControl(capability: "lights.library", action: "stop", args: [:], label: "停止当前灯语")
    }

    func stopAllLights() {
        sendControl(capability: "lights", action: "stop_all", args: [:], label: "停止全部灯语")
    }

    func syncVehicleStatus() {
        if capabilities.supports(capability: "lights", action: "status") {
            sendControl(capability: "lights", action: "status", args: [:], label: "同步灯语与车辆状态")
        } else if capabilities.supports(capability: "vehicle_info", action: "status") {
            sendControl(capability: "vehicle_info", action: "status", args: [:], label: "同步车辆信息")
        } else {
            lastFeedback = "当前车机未声明状态查询能力。"
            lastFeedbackIsError = true
        }
    }

    func announceFindCar() {
        sendControl(capability: "find_car", action: "announce", args: [:], label: "寻车播报")
    }

    private func sendControl(capability: String, action: String, args: [String: Any], label: String) {
        guard phase.isReady, let ws = webSocketTask else {
            lastFeedback = "请等待车辆控制连接就绪。"
            lastFeedbackIsError = true
            return
        }
        guard ControlCapabilities.isWhitelisted(capability: capability, action: action) else {
            lastFeedback = "已拦截非白名单指令。"
            lastFeedbackIsError = true
            return
        }
        guard capabilities.supports(capability: capability, action: action) else {
            lastFeedback = "当前车机版本未声明支持「\(label)」。"
            lastFeedbackIsError = true
            return
        }
        guard pendingCommandId == nil else {
            lastFeedback = "上一条指令正在等待车机确认。"
            lastFeedbackIsError = true
            return
        }

        commandSeq += 1
        let cmdId = "ios-\(String(Int(Date().timeIntervalSince1970 * 1000), radix: 36))-\(commandSeq)"
        guard let payload = ControlProtocolCodec.controlCommandMessage(
            id: cmdId,
            session: sessionId,
            capability: capability,
            action: action,
            args: args
        ) else {
            return
        }

        pendingCommandId = cmdId
        pendingCommandLabel = label
        lastFeedback = "正在执行：\(label)…"
        lastFeedbackIsError = false

        ws.send(.string(payload)) { [weak self] error in
            Task { @MainActor in
                guard let self else { return }
                if let error {
                    self.pendingCommandId = nil
                    self.pendingCommandLabel = nil
                    self.lastFeedback = "发送失败：\(error.localizedDescription)"
                    self.lastFeedbackIsError = true
                }
            }
        }

        // 8s command timeout
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            guard let self, self.pendingCommandId == cmdId else { return }
            self.pendingCommandId = nil
            self.pendingCommandLabel = nil
            self.lastFeedback = "\(label)超时，未能确认车机是否执行。"
            self.lastFeedbackIsError = true
        }
    }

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
        statusDetail = "正在连接安全信令通道 \(url.host ?? "")…"
        task.resume()

        receiveTask = Task { [weak self] in
            await self?.receiveLoop(task: task, attemptId: attemptId, onLog: onLog)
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
                    phase = .error("信令连接中断：\(error.localizedDescription)")
                    statusDetail = "控制通道已断开：\(error.localizedDescription)"
                    pendingCommandId = nil
                    pendingCommandLabel = nil
                    onLog?("车控 WebSocket 中断：\(error.localizedDescription)", true)
                }
                break
            }
        }
    }

    private func handleIncomingText(_ text: String, onLog: ((String, Bool) -> Void)?) {
        guard let json = ControlProtocolCodec.unwrapRelayJSON(text),
              let type = json["t"] as? String
        else {
            return
        }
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
                phase = .error("服务端信令版本不匹配（v=\(version), role=\(role)）。")
                statusDetail = "安全信令握手版本不匹配。"
                return
            }
            if let ready = ControlProtocolCodec.readyMessage(session: sessionId) {
                webSocketTask?.send(.string(ready)) { _ in }
            }
            sendControlAuth()
            phase = .waitingCar
            statusDetail = "已连接安全信令，正在等待车机确认控制会话…"
            onLog?("车控信令 config v2 就绪，已发送 auth(control)。", false)

        case "peer":
            let carOnline = (json["car"] as? Bool) ?? false
            if carOnline {
                statusDetail = "车机在线，正在同步控制能力…"
                sendControlAuth()
            } else {
                phase = .waitingCar
                statusDetail = "车机当前不在线，请确认车机已启动 LIGHTBOX MAX。"
            }

        case "authok":
            let proto = (json["protocol"] as? NSNumber)?.intValue ?? -1
            guard proto == 2 else {
                phase = .error("车机控制协议版本不兼容（protocol=\(proto)）。")
                statusDetail = "车机控制协议版本不兼容。"
                return
            }
            capabilities = ControlCapabilities.parse(from: json["capabilities"])
            let parsedLibrary = LightLibraryItem.parseLibrary(from: json["library"])
            if !parsedLibrary.items.isEmpty {
                libraryRevision = parsedLibrary.revision
                lightLibrary = parsedLibrary.items
            }
            let stateObj = json["state"] ?? json["status"]
            let flat = ControlProtocolCodec.flattenState(stateObj)
            if !flat.isEmpty {
                vehicleState.merge(flat) { _, new in new }
            }
            phase = .ready
            statusDetail = "已连接车机控制通道（灯语库 \(lightLibrary.count) 项）。"
            onLog?("车控握手成功：capabilities=\(capabilities.supported.keys.sorted().joined(separator: ",")), 灯语 \(lightLibrary.count) 项。", false)

            // Automatically fetch light library if empty and supported
            if lightLibrary.isEmpty && capabilities.supports(capability: "lights.library", action: "catalog") {
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 200_000_000)
                    self.refreshLightLibrary()
                }
            }

        case "capabilities":
            capabilities = ControlCapabilities.parse(from: json["capabilities"] ?? json["value"] ?? json)

        case "library":
            let parsed = LightLibraryItem.parseLibrary(from: json["library"] ?? json["value"])
            libraryRevision = parsed.revision
            lightLibrary = parsed.items

        case "status", "state":
            let stateObj = json["state"] ?? json["status"] ?? json
            let flat = ControlProtocolCodec.flattenState(stateObj)
            vehicleState.merge(flat) { _, new in new }

        case "controlack":
            let ackId = (json["id"] as? String) ?? ""
            let label = pendingCommandLabel ?? "指令"
            if pendingCommandId == ackId || pendingCommandId == nil {
                pendingCommandId = nil
                pendingCommandLabel = nil
            }
            let ok = (json["ok"] as? Bool) ?? false
            let stateObj = json["state"] ?? json["status"]
            if let stateDict = stateObj as? [String: Any], let libObj = stateDict["lightLibrary"] {
                let parsed = LightLibraryItem.parseLibrary(from: libObj)
                libraryRevision = parsed.revision
                lightLibrary = parsed.items
            }
            let flat = ControlProtocolCodec.flattenState(stateObj)
            if !flat.isEmpty {
                vehicleState.merge(flat) { _, new in new }
            }
            let msg = (json["message"] as? String) ?? (json["msg"] as? String) ?? (json["reason"] as? String) ?? ""
            if ok {
                lastFeedback = msg.isEmpty ? "\(label)已确认执行。" : msg
                lastFeedbackIsError = false
                onLog?("车机回执成功：\(lastFeedback ?? "")", false)
            } else {
                lastFeedback = msg.isEmpty ? "\(label)被车机拒绝（请检查授权、P 挡与车速）。" : msg
                lastFeedbackIsError = true
                onLog?("车机拒绝指令：\(lastFeedback ?? "")", true)
            }

        case "authfail":
            let reason = (json["reason"] as? String) ?? (json["code"] as? String) ?? (json["message"] as? String) ?? "鉴权失败"
            phase = .error("车机拒绝控制授权：\(reason)")
            statusDetail = "控制鉴权失败：\(reason)"
            onLog?("车控 authfail：\(reason)", true)

        case "error":
            let code = (json["code"] as? String) ?? ""
            let friendly: String
            switch code.lowercased() {
            case "car_offline": friendly = "车机当前不在线，指令未执行。"
            case "control_rate_limited": friendly = "操作过于频繁，请稍后重试。"
            case "control_not_authorized": friendly = "当前绑定无权控制，请重新扫码绑定。"
            case "invalid_control": friendly = "车机暂未开放该控制项。"
            default: friendly = "控制信令返回错误：\(code)"
            }
            pendingCommandId = nil
            pendingCommandLabel = nil
            lastFeedback = friendly
            lastFeedbackIsError = true
            if code.lowercased() == "car_offline" {
                phase = .waitingCar
                statusDetail = friendly
            }
            onLog?("车控错误：\(friendly)", true)

        case "bye":
            phase = .waitingCar
            statusDetail = "车机主动结束了本次控制会话。"

        default:
            break
        }
    }

    private func sendControlAuth() {
        guard let msg = ControlProtocolCodec.controlAuthMessage(session: sessionId) else { return }
        webSocketTask?.send(.string(msg)) { _ in }
    }
}
