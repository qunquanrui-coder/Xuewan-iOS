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
    @Published var builtinLights: [BuiltinLightPreset] = []
    @Published var vehicleState: [String: String] = [:]
    @Published var vehicleTelemetry: VehicleTelemetrySnapshot = .empty
    @Published var telemetryMetrics: VehicleTelemetryNumericMetrics = .empty
    @Published var telemetryHistory: [VehicleTelemetryDailyRecord] = []
    @Published var alertThresholds: VehicleAlertThresholds = VehicleAlertThresholds.load() {
        didSet { alertThresholds.save() }
    }
    @Published var lastVehicleInfoUpdatedAt: Date?
    @Published var isShowingCachedTelemetry: Bool = false
    @Published var pendingCommandLabel: String?
    @Published var lastFeedback: String?
    @Published var lastFeedbackIsError = false

    private var webSocketTask: URLSessionWebSocketTask?
    private var urlSession: URLSession?
    private var connectTask: Task<Void, Never>?
    private var receiveTask: Task<Void, Never>?
    private var followUpTask: Task<Void, Never>?
    private var keepaliveTask: Task<Void, Never>?
    private var controlAuthSent = false
    private var sessionId: String = ""
    private var commandSeq: Int = 0
    private var pendingCommandId: String?
    private var pendingCommandCapability: String?
    private var pendingCommandAction: String?
    private var vehicleInfoRetryCount: Int = 0
    private var hasRefreshedWallpaperInSession: Bool = false
    private var activeBindingId: String?
    private var activeAttemptId: UUID?

    var connectedBindingId: String? {
        activeBindingId
    }

    func resetSessionData() {
        capabilities = ControlCapabilities()
        libraryRevision = ""
        lightLibrary = []
        builtinLights = []
        vehicleState = [:]
        vehicleTelemetry = .empty
        telemetryMetrics = .empty
        telemetryHistory = []
        lastVehicleInfoUpdatedAt = nil
        isShowingCachedTelemetry = false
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
        keepaliveTask?.cancel()
        keepaliveTask = nil
        controlAuthSent = false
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
        hasRefreshedWallpaperInSession = false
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
        // Mirror Android P3/A.java:33: "同步车辆状态" sends lights.status first; its ack chains
        // wallpaper.status -> vehicle_info.status and refreshes configRevision for scene/builtin commands.
        if capabilities.supports(capability: "lights", action: "status") {
            sendControl(capability: "lights", action: "status", args: [:], label: "同步车辆状态")
        } else if capabilities.supports(capability: "vehicle_info", action: "status") {
            requestVehicleInfoStatus()
        } else {
            lastFeedback = "当前车机未声明状态查询能力。"
            lastFeedbackIsError = true
        }
    }

    var currentConfigRevision: String? {
        ControlProtocolCodec.configRevision(in: vehicleState)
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
            guard let rev = currentConfigRevision, !rev.isEmpty else {
                lastFeedback = "正在同步车辆配置版本，请稍候再试一次。"
                lastFeedbackIsError = true
                if capabilities.supports(capability: "lights", action: "status") {
                    sendControl(capability: "lights", action: "status", args: [:], label: "同步车辆状态")
                }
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
                if !phase.isReady {
                    // Re-auth once the car comes online (an auth sent while it was offline may be dropped).
                    controlAuthSent = false
                    sendControlAuth()
                }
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
            let parsedCatalog = BuiltinLightPreset.parseCatalog(from: json["catalog"])
            if !parsedCatalog.isEmpty {
                builtinLights = parsedCatalog
            }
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

            // Follow Android Q3/p.java: catalog -> lights.status -> wallpaper.status -> vehicle_info.status
            let attemptId = activeAttemptId
            scheduleFollowUp(delayNs: 180_000_000, attemptId: attemptId) { [weak self] in
                guard let self else { return }
                if self.lightLibrary.isEmpty && self.capabilities.supports(capability: "lights.library", action: "catalog") {
                    self.refreshLightLibrary()
                } else if self.capabilities.supports(capability: "lights", action: "status") {
                    self.sendControl(capability: "lights", action: "status", args: [:], label: "同步车辆状态")
                } else if self.capabilities.supports(capability: "vehicle_info", action: "status") {
                    self.requestVehicleInfoStatus()
                }
            }
            startKeepalive(attemptId: attemptId)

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
                handleControlAckChaining(capability: ackCapability, action: ackAction, ok: true, latestFlat: flat)
            } else {
                lastFeedback = msg.isEmpty ? "\(label)被车机拒绝（请检查授权、P 挡与车速）。" : msg
                lastFeedbackIsError = true
                onLog?("车机拒绝指令：\(lastFeedback ?? "")", true)
                // Even if lights.status or wallpaper.status is declined, never block fetching vehicle_info.status.
                handleControlAckChaining(capability: ackCapability, action: ackAction, ok: false, latestFlat: flat)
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
        guard !controlAuthSent else { return }
        guard let msg = ControlProtocolCodec.controlAuthMessage(session: sessionId) else { return }
        controlAuthSent = true
        webSocketTask?.send(.string(msg)) { _ in }
    }

    /// 20s WebSocket ping so NAT / load balancers never silently drop an idle control channel.
    private func startKeepalive(attemptId: UUID?) {
        keepaliveTask?.cancel()
        keepaliveTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 20_000_000_000)
                guard !Task.isCancelled, let self, self.activeAttemptId == attemptId, let ws = self.webSocketTask else { return }
                ws.sendPing { _ in }
            }
        }
    }

    private static func telemetryCacheKey(for bindingId: String) -> String {
        "cached_vehicle_state_v1_\(bindingId)"
    }

    private static func telemetryCacheTimestampKey(for bindingId: String) -> String {
        "cached_vehicle_state_ts_v1_\(bindingId)"
    }

    /// Loads last-known vehicle telemetry from disk so the dashboard stays informative while the car is asleep.
    func loadCachedTelemetry(for bindingId: String) {
        if telemetryHistory.isEmpty {
            telemetryHistory = VehicleTelemetryHistoryStore.load(for: bindingId)
        }
        guard vehicleTelemetry.isEmpty else { return }
        guard let data = UserDefaults.standard.data(forKey: Self.telemetryCacheKey(for: bindingId)),
              let cached = try? JSONDecoder().decode([String: String].self, from: data),
              !cached.isEmpty else { return }
        vehicleState = cached
        vehicleTelemetry = VehicleTelemetrySnapshot.parse(from: cached)
        telemetryMetrics = VehicleTelemetryNumericMetrics.parse(from: cached)
        let ts = UserDefaults.standard.double(forKey: Self.telemetryCacheTimestampKey(for: bindingId))
        if ts > 0 {
            lastVehicleInfoUpdatedAt = Date(timeIntervalSince1970: ts)
        }
        isShowingCachedTelemetry = true
    }

    private func mergeVehicleState(_ flat: [String: String]) {
        guard !flat.isEmpty else { return }
        vehicleState.merge(flat) { _, new in new }
        vehicleTelemetry = VehicleTelemetrySnapshot.parse(from: vehicleState)
        telemetryMetrics = VehicleTelemetryNumericMetrics.parse(from: vehicleState)
        let now = Date()
        lastVehicleInfoUpdatedAt = now
        isShowingCachedTelemetry = false
        if let bindingId = activeBindingId,
           !vehicleTelemetry.isEmpty {
            if let encoded = try? JSONEncoder().encode(vehicleState) {
                UserDefaults.standard.set(encoded, forKey: Self.telemetryCacheKey(for: bindingId))
                UserDefaults.standard.set(now.timeIntervalSince1970, forKey: Self.telemetryCacheTimestampKey(for: bindingId))
            }
            telemetryHistory = VehicleTelemetryHistoryStore.recordSnapshot(
                bindingId: bindingId,
                flatState: vehicleState,
                date: now
            )
        }
    }

    private func scheduleFollowUp(delayNs: UInt64, attemptId: UUID?, action: @escaping @MainActor () -> Void) {
        followUpTask?.cancel()
        followUpTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: delayNs)
            guard !Task.isCancelled, let self, self.activeAttemptId == attemptId, self.phase.isReady else { return }
            action()
        }
    }

    /// Chains `lights.library.catalog` -> `lights.status` -> `vehicle_info.status` -> `wallpaper.status`,
    /// and retries `vehicle_info.status` up to 3 times at 1.4s intervals while CAN-bus sensors are warming up.
    private func handleControlAckChaining(capability: String?, action: String?, ok: Bool, latestFlat: [String: String]) {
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
            // Prioritize vehicle_info.status immediately after lights.status so wallpaper failures never block telemetry.
            if capabilities.supports(capability: "vehicle_info", action: "status") {
                scheduleFollowUp(delayNs: 120_000_000, attemptId: attemptId) { [weak self] in
                    self?.requestVehicleInfoStatus()
                }
            } else if ok && capabilities.supports(capability: "wallpaper", action: "status") {
                scheduleFollowUp(delayNs: 120_000_000, attemptId: attemptId) { [weak self] in
                    self?.refreshWallpaperStatus()
                }
            }
        } else if capability == "vehicle_info" && action == "status" {
            let latestCount = VehicleTelemetrySnapshot.officialAvailableSectionCount(in: latestFlat)
            let totalCount = max(latestCount, vehicleTelemetry.availableSectionCount)
            let hasCoreDrivingOrRange = vehicleTelemetry.odometerKm != nil
                || vehicleTelemetry.evRangeKm != nil
                || vehicleTelemetry.totalRangeKm != nil
                || vehicleTelemetry.fuelLevel != nil
            if ok && totalCount >= 3 && hasCoreDrivingOrRange {
                vehicleInfoRetryCount = 0
                if !hasRefreshedWallpaperInSession && capabilities.supports(capability: "wallpaper", action: "status") {
                    hasRefreshedWallpaperInSession = true
                    scheduleFollowUp(delayNs: 150_000_000, attemptId: attemptId) { [weak self] in
                        self?.refreshWallpaperStatus()
                    }
                }
            } else if vehicleInfoRetryCount < 3 {
                vehicleInfoRetryCount += 1
                scheduleFollowUp(delayNs: 1_400_000_000, attemptId: attemptId) { [weak self] in
                    self?.sendControl(capability: "vehicle_info", action: "status", args: [:], label: "补充读取车辆实时信息")
                }
            } else {
                vehicleInfoRetryCount = 0
            }
        }
    }

    var formattedRawTelemetryForDebug: String {
        vehicleState
            .sorted { $0.key < $1.key }
            .map { "\($0.key) = \($0.value)" }
            .joined(separator: "\n")
    }
}
