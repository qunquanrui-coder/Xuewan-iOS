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
    @Published var vehicleTelemetry: VehicleTelemetrySnapshot = .empty
    @Published var lastVehicleInfoUpdatedAt: Date?
    @Published var pendingCommandLabel: String?
    @Published var lastFeedback: String?
    @Published var lastFeedbackIsError = false

    private var webSocketTask: URLSessionWebSocketTask?
    private var urlSession: URLSession?
    private var connectTask: Task<Void, Never>?
    private var receiveTask: Task<Void, Never>?
    private var followUpTask: Task<Void, Never>?
    private var sessionId: String = ""
    private var commandSeq: Int = 0
    private var pendingCommandId: String?
    private var pendingCommandCapability: String?
    private var pendingCommandAction: String?
    private var vehicleInfoRetryCount: Int = 0
    private var activeBindingId: String?
    private var activeAttemptId: UUID?

    var connectedBindingId: String? {
        activeBindingId
    }

    func resetSessionData() {
        capabilities = ControlCapabilities()
        libraryRevision = ""
        lightLibrary = []
        vehicleState = [:]
        vehicleTelemetry = .empty
        lastVehicleInfoUpdatedAt = nil
        lastFeedback = nil
        lastFeedbackIsError = false
    }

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
        followUpTask?.cancel()
        followUpTask = nil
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
        pendingCommandCapability = nil
        pendingCommandAction = nil
        pendingCommandLabel = nil
        vehicleInfoRetryCount = 0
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

    func pauseLights() {
        sendControl(capability: "lights", action: "pause", args: [:], label: "暂停当前灯语")
    }

    func resumeLights() {
        sendControl(capability: "lights", action: "resume", args: [:], label: "恢复灯语播放")
    }

    func applyBuiltinLight(key: String, label: String) {
        sendControl(capability: "lights", action: "apply_builtin", args: ["key": key], label: "应用内置灯语「\(label)」")
    }

    func clearLightScene() {
        sendControl(capability: "lights.scene", action: "clear", args: [:], label: "清除灯语场景")
    }

    func setGazeScene(enabled: Bool) {
        sendControl(
            capability: "lights.scene",
            action: "set_gaze",
            args: ["enabled": enabled],
            label: enabled ? "开启凝视场景" : "关闭凝视场景"
        )
    }

    func refreshWallpaperStatus() {
        sendControl(capability: "wallpaper", action: "status", args: [:], label: "查询车机壁纸状态")
    }

    func refreshDashcamRemoteStatus() {
        sendControl(capability: "dashcam", action: "status", args: [:], label: "查询车机记录仪状态")
    }

    func startDashcamRemote() {
        sendControl(capability: "dashcam", action: "start", args: [:], label: "远程启动记录仪热点服务")
    }

    func stopDashcamRemote() {
        sendControl(capability: "dashcam", action: "stop", args: [:], label: "远程停止记录仪热点服务")
    }

    func syncVehicleStatus() {
        if capabilities.supports(capability: "vehicle_info", action: "status") {
            requestVehicleInfoStatus()
        } else if capabilities.supports(capability: "lights", action: "status") {
            sendControl(capability: "lights", action: "status", args: [:], label: "同步灯语状态")
        } else {
            lastFeedback = "当前车机未声明状态查询能力。"
            lastFeedbackIsError = true
        }
    }

    func requestVehicleInfoStatus() {
        vehicleInfoRetryCount = 0
        sendControl(capability: "vehicle_info", action: "status", args: [:], label: "读取车辆实时信息")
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

        var finalArgs = args
        let requiresRevision = (capability == "lights" && action == "apply_builtin")
            || (capability == "lights.scene" && (action == "clear" || action == "set_gaze"))
        if requiresRevision {
            let rev = vehicleState["configRevision"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !rev.isEmpty else {
                lastFeedback = "尚未取得车辆配置版本（configRevision），请先点击「同步状态」后再试。"
                lastFeedbackIsError = true
                return
            }
            finalArgs["expectedRevision"] = rev
        }

        commandSeq += 1
        let cmdId = "ios-\(String(Int(Date().timeIntervalSince1970 * 1000), radix: 36))-\(commandSeq)"
        guard let payload = ControlProtocolCodec.controlCommandMessage(
            id: cmdId,
            session: sessionId,
            capability: capability,
            action: action,
            args: finalArgs
        ) else {
            return
        }

        pendingCommandId = cmdId
        pendingCommandCapability = capability
        pendingCommandAction = action
        pendingCommandLabel = label
        lastFeedback = "正在执行：\(label)…"
        lastFeedbackIsError = false

        ws.send(.string(payload)) { [weak self] error in
            Task { @MainActor in
                guard let self else { return }
                if let error {
                    self.pendingCommandId = nil
                    self.pendingCommandCapability = nil
                    self.pendingCommandAction = nil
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
            self.pendingCommandCapability = nil
            self.pendingCommandAction = nil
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
                mergeVehicleState(flat)
            }
            phase = .ready
            statusDetail = "已连接车机控制通道（灯语库 \(lightLibrary.count) 项）。"
            onLog?("车控握手成功：capabilities=\(capabilities.supported.keys.sorted().joined(separator: ",")), 灯语 \(lightLibrary.count) 项。", false)

            // Follow Android Q3/p.java: automatically fetch light catalog -> lights.status -> vehicle_info.status
            let attemptId = activeAttemptId
            scheduleFollowUp(delayNs: 180_000_000, attemptId: attemptId) { [weak self] in
                guard let self else { return }
                if self.lightLibrary.isEmpty && self.capabilities.supports(capability: "lights.library", action: "catalog") {
                    self.refreshLightLibrary()
                } else if self.capabilities.supports(capability: "vehicle_info", action: "status") {
                    self.requestVehicleInfoStatus()
                } else if self.capabilities.supports(capability: "lights", action: "status") {
                    self.sendControl(capability: "lights", action: "status", args: [:], label: "同步灯语状态")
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
            mergeVehicleState(flat)

        case "controlack":
            let ackId = ((json["id"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !ackId.isEmpty, let expectedId = pendingCommandId, ackId == expectedId else {
                onLog?("已忽略过期或不匹配的车控回执（ackId=\(ackId.isEmpty ? "empty" : ackId)）。", false)
                return
            }
            let label = pendingCommandLabel ?? "指令"
            let ackCapability = pendingCommandCapability
            let ackAction = pendingCommandAction
            pendingCommandId = nil
            pendingCommandCapability = nil
            pendingCommandAction = nil
            pendingCommandLabel = nil
            let ok = (json["ok"] as? Bool) ?? false
            let stateObj = json["state"] ?? json["status"]
            if let stateDict = stateObj as? [String: Any], let libObj = stateDict["lightLibrary"] {
                let parsed = LightLibraryItem.parseLibrary(from: libObj)
                libraryRevision = parsed.revision
                lightLibrary = parsed.items
            }
            let flat = ControlProtocolCodec.flattenState(stateObj)
            if !flat.isEmpty {
                mergeVehicleState(flat)
            }
            let msg = (json["message"] as? String) ?? (json["msg"] as? String) ?? (json["reason"] as? String) ?? ""
            if ok {
                lastFeedback = msg.isEmpty ? "\(label)已确认执行。" : msg
                lastFeedbackIsError = false
                onLog?("车机回执成功：\(lastFeedback ?? "")", false)
                handleControlAckChaining(capability: ackCapability, action: ackAction, latestFlat: flat)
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

    private func mergeVehicleState(_ flat: [String: String]) {
        guard !flat.isEmpty else { return }
        vehicleState.merge(flat) { _, new in new }
        vehicleTelemetry = VehicleTelemetrySnapshot.parse(from: vehicleState)
        lastVehicleInfoUpdatedAt = Date()
    }

    private func scheduleFollowUp(delayNs: UInt64, attemptId: UUID?, action: @escaping @MainActor () -> Void) {
        followUpTask?.cancel()
        followUpTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: delayNs)
            guard !Task.isCancelled, let self, self.activeAttemptId == attemptId, self.phase.isReady else { return }
            action()
        }
    }

    /// Mirrors Android `Q3/p.java:368-385`: chain `lights.library.catalog` -> `lights.status` -> `vehicle_info.status`,
    /// and retry `vehicle_info.status` up to 3 times at 1.2s intervals if sensor namespaces are still warming up.
    private func handleControlAckChaining(capability: String?, action: String?, latestFlat: [String: String]) {
        guard let capability, let action else { return }
        let attemptId = activeAttemptId
        if capability == "lights.library" && action == "catalog" {
            if capabilities.supports(capability: "lights", action: "status") {
                scheduleFollowUp(delayNs: 120_000_000, attemptId: attemptId) { [weak self] in
                    self?.sendControl(capability: "lights", action: "status", args: [:], label: "同步灯语状态")
                }
            } else if capabilities.supports(capability: "vehicle_info", action: "status") {
                scheduleFollowUp(delayNs: 120_000_000, attemptId: attemptId) { [weak self] in
                    self?.requestVehicleInfoStatus()
                }
            }
        } else if capability == "lights" && action == "status" {
            if capabilities.supports(capability: "wallpaper", action: "status") {
                scheduleFollowUp(delayNs: 120_000_000, attemptId: attemptId) { [weak self] in
                    self?.refreshWallpaperStatus()
                }
            } else if capabilities.supports(capability: "vehicle_info", action: "status") {
                scheduleFollowUp(delayNs: 120_000_000, attemptId: attemptId) { [weak self] in
                    self?.requestVehicleInfoStatus()
                }
            }
        } else if capability == "wallpaper" && action == "status" {
            if capabilities.supports(capability: "vehicle_info", action: "status") {
                scheduleFollowUp(delayNs: 120_000_000, attemptId: attemptId) { [weak self] in
                    self?.requestVehicleInfoStatus()
                }
            }
        } else if capability == "vehicle_info" && action == "status" {
            if VehicleTelemetrySnapshot.hasAnyOfficialSectionAvailable(in: latestFlat)
                || vehicleTelemetry.hasOfficialAvailability {
                vehicleInfoRetryCount = 0
            } else if vehicleInfoRetryCount < 3 {
                vehicleInfoRetryCount += 1
                scheduleFollowUp(delayNs: 1_200_000_000, attemptId: attemptId) { [weak self] in
                    self?.sendControl(capability: "vehicle_info", action: "status", args: [:], label: "重试读取车辆实时信息")
                }
            }
        }
    }
}
