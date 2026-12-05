import SwiftUI
import UIKit

struct RemoteViewScreen: View {
    @ObservedObject var store: AppSessionStore
    @ObservedObject var remote: RemoteViewClient

    @State private var isFullscreen = false
    @State private var zoomScale: CGFloat = 1.0
    @State private var lastZoomScale: CGFloat = 1.0
    @State private var panOffset: CGSize = .zero
    @State private var lastPanOffset: CGSize = .zero
    @State private var pedestrianAlertExpanded = false

    private var effectiveCameras: [RemoteCameraInfo] {
        remote.cameras.isEmpty ? RemoteCameraInfo.lynk900FallbackCameras : remote.cameras
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if let vehicle = store.boundVehicle {
                    videoPreviewCard
                    camera360SelectorCard
                    controlsCard(vehicle: vehicle)
                    pedestrianAlertCard
                    gesturesTipCard
                } else {
                    unboundCard
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 28)
        }
        .background(Color(.systemGroupedBackground))
        .fullScreenCover(isPresented: $isFullscreen) {
            RemoteFullscreenOverlay(store: store, remote: remote, isPresented: $isFullscreen)
        }
        .onDisappear {
            // Do not tear down the stream while presenting the fullscreen viewer cover
            if !isFullscreen && remote.phase != .idle {
                remote.stop(reason: "USER_EXIT")
            }
        }
    }

    // MARK: - Live Video Preview Card

    private var videoPreviewCard: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.black)
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(
                            remote.phase == .streaming
                                ? AuroraPalette.cyan.opacity(0.60)
                                : Color.white.opacity(0.14),
                            lineWidth: 1.2
                        )
                )
                .shadow(color: remote.phase == .streaming ? AuroraPalette.cyan.opacity(0.24) : Color.black.opacity(0.20), radius: 12, y: 4)

            #if canImport(WebRTC)
            if let track = remote.remoteVideoTrack, !isFullscreen {
                let unmirror: CGFloat = RemoteCameraInfo.requiresHorizontalUnmirror(cameraId: remote.activeCameraId) ? -1 : 1
                WebRTCVideoViewRepresentable(videoTrack: track)
                    .aspectRatio(16.0 / 9.0, contentMode: .fit)
                    .scaleEffect(x: unmirror * zoomScale, y: zoomScale)
                    .offset(panOffset)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .contentShape(Rectangle())
                    .gesture(zoomGesture.simultaneously(with: panGesture))
                    .onTapGesture(count: 2) {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                            resetZoom()
                        }
                    }
            } else {
                placeholderOverlay
            }
            #else
            placeholderOverlay
            #endif

            if remote.phase == .streaming {
                VStack {
                    HStack(spacing: 8) {
                        if let camName = remote.activeCameraDisplayName {
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(AuroraPalette.emerald)
                                    .frame(width: 6, height: 6)
                                Text(camName)
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(.white)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(Color.black.opacity(0.65), in: Capsule())
                        }

                        if zoomScale > 1.05 {
                            Button {
                                withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                                    resetZoom()
                                }
                            } label: {
                                Text(String(format: "%.1fx · 复位", zoomScale))
                                    .font(.caption2.monospacedDigit().weight(.semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(Color.black.opacity(0.65), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }

                        Spacer()

                        Button {
                            isFullscreen = true
                        } label: {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                                .padding(7)
                                .background(Color.black.opacity(0.65), in: Circle())
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                }
                .padding(10)
            }
        }
    }

    // MARK: - 360° Around-Car Camera Selector Card

    private var camera360SelectorCard: some View {
        let cams = effectiveCameras
        let frontCam = cams.first(where: { $0.role == .front })
        let rearCam = cams.first(where: { $0.role == .rear })
        let leftCam = cams.first(where: { $0.role == .left })
        let rightCam = cams.first(where: { $0.role == .right })
        let cabinAndExtras = cams.filter { ![RemoteCameraRole.front, .rear, .left, .right].contains($0.role) }
        let activeRole = remote.activeCameraRole

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("360° 摄像头视角选择", systemImage: "camera.aperture")
                    .font(.subheadline.weight(.bold))
                Spacer()
                if remote.isActive {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        remote.requestCameraList()
                    } label: {
                        HStack(spacing: 4) {
                            if remote.isRefreshingCameras {
                                ProgressView()
                                    .controlSize(.mini)
                            } else {
                                Image(systemName: "arrow.clockwise")
                            }
                            Text(remote.cameras.isEmpty ? "获取镜头" : "\(remote.cameras.count) 路镜头")
                        }
                        .font(.caption2.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .tint(.teal)
                } else {
                    Text(remote.preferredCameraRole.map { "已预设：\($0.defaultTitle)" } ?? "点击方位预设视角")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            // Visual 360° Lynk & Co 900 directional picker (Front / Left / Car / Right / Rear)
            VStack(spacing: 10) {
                cameraDirectionButton(role: .front, camera: frontCam, icon: "arrow.up.circle.fill")
                    .frame(maxWidth: 148)

                HStack(spacing: 10) {
                    cameraDirectionButton(role: .left, camera: leftCam, icon: "arrow.left.circle.fill")
                        .frame(maxWidth: .infinity)

                    Lynk900MiniCameraStage(activeRole: activeRole, isStreaming: remote.phase == .streaming)

                    cameraDirectionButton(role: .right, camera: rightCam, icon: "arrow.right.circle.fill")
                        .frame(maxWidth: .infinity)
                }

                cameraDirectionButton(role: .rear, camera: rearCam, icon: "arrow.down.circle.fill")
                    .frame(maxWidth: 148)
            }
            .padding(.vertical, 4)

            // Cabin & additional cameras
            if !cabinAndExtras.isEmpty {
                Divider().opacity(0.5)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(cabinAndExtras) { cam in
                            let isSelected = isCameraSelected(role: cam.role, camera: cam)
                            Button {
                                handleSelectCamera(role: cam.role, camera: cam)
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: cam.role == .cabin1 || cam.role == .cabin2 ? "person.2.fill" : "video.fill")
                                        .font(.caption2)
                                    Text(cam.name)
                                        .font(.caption.weight(.semibold))
                                    if !cam.isAvailable && !remote.cameras.isEmpty {
                                        Text("离线")
                                            .font(.caption2)
                                    }
                                }
                                .foregroundStyle(isSelected ? .white : .primary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(
                                    isSelected ? AnyShapeStyle(AuroraPalette.buttonGradient) : AnyShapeStyle(Color(.tertiarySystemGroupedBackground)),
                                    in: Capsule()
                                )
                                .overlay(
                                    Capsule().stroke(isSelected ? AuroraPalette.cyan.opacity(0.7) : Color.primary.opacity(0.08), lineWidth: 1)
                                )
                            }
                            .buttonStyle(.plain)
                            .disabled(remote.isActive && !remote.cameras.isEmpty && !cam.isAvailable)
                            .opacity((!remote.cameras.isEmpty && !cam.isAvailable) ? 0.45 : 1.0)
                        }
                    }
                }
            }

            if remote.phase == .streaming && remote.cameras.isEmpty {
                Text("当前正在使用标准领克 900 镜头编号快捷切换，可点右上角「获取镜头」同步车机实报列表。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .auroraCard(cornerRadius: 18, accent: AuroraPalette.cyan)
    }

    private func isCameraSelected(role: RemoteCameraRole, camera: RemoteCameraInfo?) -> Bool {
        if let activeId = remote.activeCameraId {
            if let cam = camera, cam.id == activeId { return true }
            return remote.activeCameraRole == role
        }
        return remote.preferredCameraRole == role
    }

    private func handleSelectCamera(role: RemoteCameraRole, camera: RemoteCameraInfo?) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if remote.isActive {
            resetZoom()
            if let cam = camera {
                remote.switchCamera(cam)
            } else if let fallbackId = role.fallbackCameraId {
                remote.switchCameraById(fallbackId, displayName: role.defaultTitle)
            }
        } else {
            remote.preferredCameraRole = role
        }
    }

    private func cameraDirectionButton(role: RemoteCameraRole, camera: RemoteCameraInfo?, icon: String) -> some View {
        let isSelected = isCameraSelected(role: role, camera: camera)
        let title = camera?.name ?? role.defaultTitle
        let unavailable = !remote.cameras.isEmpty && (camera == nil || camera?.isAvailable == false)

        return Button {
            handleSelectCamera(role: role, camera: camera)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.subheadline)
                Text(title)
                    .font(.caption.weight(.bold))
                    .lineLimit(1)
            }
            .foregroundStyle(isSelected ? .white : .primary)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 10)
            .padding(.vertical, 10)
            .background(
                isSelected ? AnyShapeStyle(AuroraPalette.buttonGradient) : AnyShapeStyle(Color(.tertiarySystemGroupedBackground)),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(isSelected ? AuroraPalette.cyan.opacity(0.8) : Color.primary.opacity(0.08), lineWidth: 1)
            )
            .shadow(color: isSelected ? AuroraPalette.cyan.opacity(0.28) : .clear, radius: 6, y: 2)
        }
        .buttonStyle(.plain)
        .disabled(remote.isActive && unavailable)
        .opacity(unavailable ? 0.42 : 1.0)
    }

    // MARK: - Controls & Audio/Snapshot Card

    private func controlsCard(vehicle: BoundVehicle) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                AuroraStatusPill(text: remote.phase.title, tint: phaseColor)
                Spacer()
                Text("ICE: \(remote.iceStateSummary)")
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
            }

            Text(remote.statusDetail)
                .font(.caption)
                .foregroundStyle(.secondary)

            if let snapMsg = remote.snapshotFeedback {
                Label(snapMsg, systemImage: "camera.viewfinder")
                    .font(.caption)
                    .foregroundStyle(.teal)
            }

            if remote.sessionRemainingSec > 0 || remote.dailyRemainingSec > 0 {
                HStack(spacing: 12) {
                    Label("本次剩余 \(formatSeconds(remote.sessionRemainingSec))", systemImage: "timer")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.teal)
                    Spacer()
                    Label("今日剩余 \(formatSeconds(remote.dailyRemainingSec))", systemImage: "clock")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            Picker("清晰度", selection: $remote.selectedQuality) {
                Text("流畅").tag(0)
                Text("高清").tag(1)
                Text("超清").tag(2)
            }
            .pickerStyle(.segmented)
            .disabled(remote.phase != .idle && !isErrorPhase)

            HStack(spacing: 10) {
                if remote.phase == .idle || isErrorPhase {
                    Button {
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        store.startRemoteView()
                    } label: {
                        Label("开始查看（\(vehicle.vehicleName)）", systemImage: "video.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .background(AuroraPalette.buttonGradient, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                } else {
                    Button(role: .destructive) {
                        resetZoom()
                        remote.stop(reason: "USER_EXIT")
                    } label: {
                        Label("结束查看", systemImage: "stop.fill")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                }
            }

            if remote.phase == .streaming {
                HStack(spacing: 10) {
                    Button {
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        if remote.isTalking {
                            remote.stopTalkback()
                        } else {
                            remote.startTalkback()
                        }
                    } label: {
                        Label(
                            remote.isTalking ? "结束喊话（\(remote.talkSecondsRemaining)s）" : "开始远程喊话",
                            systemImage: remote.isTalking ? "mic.fill" : "mic"
                        )
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(remote.isTalking ? .orange : .indigo)

                    Button {
                        remote.toggleRemoteAudio()
                    } label: {
                        Label(
                            remote.remoteAudioEnabled ? "车内音" : "已静音",
                            systemImage: remote.remoteAudioEnabled ? "speaker.wave.2.fill" : "speaker.slash.fill"
                        )
                        .font(.caption.weight(.semibold))
                        .padding(.vertical, 4)
                    }
                    .buttonStyle(.bordered)
                }

                HStack(spacing: 10) {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        remote.captureSnapshotToPhotos { msg, isErr in
                            store.appendLog(msg, isError: isErr)
                        }
                    } label: {
                        Label(
                            remote.isCapturingSnapshot ? "正在抓拍…" : "抓拍存相册",
                            systemImage: "camera.fill"
                        )
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                    }
                    .buttonStyle(.bordered)
                    .tint(.teal)
                    .disabled(remote.isCapturingSnapshot)

                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        isFullscreen = true
                    } label: {
                        Label("全屏沉浸", systemImage: "arrow.up.left.and.arrow.down.right")
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                    }
                    .buttonStyle(.bordered)
                }

                if let talkStatus = remote.talkStatus {
                    Text(talkStatus)
                        .font(.caption)
                        .foregroundStyle(remote.isTalking ? Color.orange : Color.secondary)
                }
            }
        }
        .padding(16)
        .auroraCard(cornerRadius: 18)
    }

    // MARK: - Collapsible Pedestrian Dwell Alert Card

    private var pedestrianAlertCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            DisclosureGroup(isExpanded: $pedestrianAlertExpanded) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        if store.isLoadingPedestrianAlert {
                            ProgressView()
                                .controlSize(.small)
                            Text("正在同步云端配置…")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else if let state = store.pedestrianAlert {
                            AuroraStatusPill(
                                text: state.allowed ? (state.enabled ? "哨兵预警已开启" : "预警已关闭") : "暂未开放",
                                tint: state.allowed ? (state.enabled ? AuroraPalette.emerald : .secondary) : .orange
                            )
                        } else {
                            Text("点击右侧按钮从云端同步行人停留预警设置")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button {
                            store.refreshPedestrianAlert()
                        } label: {
                            Label("刷新", systemImage: "arrow.clockwise")
                                .font(.caption)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(store.isLoadingPedestrianAlert)
                    }

                    if let msg = store.pedestrianAlertMessage {
                        Text(msg)
                            .font(.caption)
                            .foregroundStyle(store.pedestrianAlertIsError ? Color.red : Color.teal)
                    }

                    if let state = store.pedestrianAlert, state.allowed {
                        if let incident = state.incidentId {
                            HStack(spacing: 10) {
                                Label("检测到未确认停留事件（#\(incident.prefix(8))）", systemImage: "figure.stand.line.dotted.figure.stand")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.orange)
                                Spacer()
                                Button("确认已知") {
                                    store.ackPedestrianIncident()
                                }
                                .font(.caption.weight(.semibold))
                                .buttonStyle(.borderedProminent)
                                .tint(.orange)
                                .disabled(store.isLoadingPedestrianAlert)
                            }
                            .padding(10)
                            .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }

                        Toggle(
                            "开启行人停留预警",
                            isOn: Binding(
                                get: { store.pedestrianAlert?.enabled ?? false },
                                set: { store.pedestrianAlert?.enabled = $0 }
                            )
                        )
                        .font(.subheadline)
                        .tint(.teal)

                        Toggle(
                            "仅在锁车停放时触发",
                            isOn: Binding(
                                get: { store.pedestrianAlert?.lockedOnly ?? true },
                                set: { store.pedestrianAlert?.lockedOnly = $0 }
                            )
                        )
                        .font(.subheadline)
                        .tint(.teal)

                        Toggle(
                            "仅识别制服/特殊目标（高精准）",
                            isOn: Binding(
                                get: { store.pedestrianAlert?.policeOnly ?? true },
                                set: { store.pedestrianAlert?.policeOnly = $0 }
                            )
                        )
                        .font(.subheadline)
                        .tint(.teal)

                        ForEach(state.numericFields.indices, id: \.self) { idx in
                            let field = state.numericFields[idx]
                            Stepper(
                                value: Binding(
                                    get: { store.pedestrianAlert?.numericFields[idx].value ?? field.value },
                                    set: { store.pedestrianAlert?.numericFields[idx].value = $0 }
                                ),
                                in: 0...86400,
                                step: field.stepSize
                            ) {
                                HStack {
                                    Text(field.label)
                                        .font(.caption)
                                    Spacer()
                                    Text("\(field.value)")
                                        .font(.caption.monospacedDigit().weight(.semibold))
                                        .foregroundStyle(.teal)
                                }
                            }
                        }

                        HStack(spacing: 8) {
                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                store.savePedestrianAlert()
                            } label: {
                                Label("保存预警设置", systemImage: "checkmark.circle.fill")
                                    .font(.caption.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.teal)
                            .disabled(store.isLoadingPedestrianAlert)

                            Button("暂停 30 分") {
                                store.pausePedestrianAlert(minutes: 30)
                            }
                            .font(.caption)
                            .buttonStyle(.bordered)
                            .disabled(store.isLoadingPedestrianAlert)

                            Button("恢复") {
                                store.pausePedestrianAlert(minutes: 0)
                            }
                            .font(.caption)
                            .buttonStyle(.bordered)
                            .disabled(store.isLoadingPedestrianAlert)
                        }
                    }
                }
                .padding(.top, 12)
            } label: {
                HStack(spacing: 10) {
                    AuroraIconBadge(
                        systemImage: "figure.walk.motion",
                        colors: [AuroraPalette.amber, Color.orange],
                        size: 34,
                        cornerRadius: 10
                    )
                    VStack(alignment: .leading, spacing: 2) {
                        Text("行人停留预警")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text("与远程监控联动的驻车哨兵提醒配置")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .onChange(of: pedestrianAlertExpanded) { expanded in
                if expanded && store.pedestrianAlert == nil && !store.isLoadingPedestrianAlert {
                    store.refreshPedestrianAlert()
                }
            }
        }
        .padding(16)
        .auroraCard(cornerRadius: 18, accent: AuroraPalette.amber)
    }

    private var gesturesTipCard: some View {
        Text("画面支持双指缩放（最高 4 倍）、拖动查看细节、双击复位，以及横屏全屏查看与高清抓拍存相册。退出页面、切到后台或锁屏会自动结束查看，避免消耗每日时长。")
            .font(.caption2)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 4)
    }

    private var unboundCard: some View {
        VStack(spacing: 12) {
            AuroraIconBadge(systemImage: "video.slash", colors: [AuroraPalette.cyan, AuroraPalette.electricBlue], size: 50, cornerRadius: 15)
            Text("尚未绑定车辆")
                .font(.headline)
            Text("请先在「首页」扫描车机 LIGHTBOX MAX 中的绑定二维码，完成车辆绑定后即可使用远程查看。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(24)
        .auroraCard()
    }

    // MARK: - Gestures & Helpers

    private var zoomGesture: some Gesture {
        MagnificationGesture()
            .onChanged { value in
                let next = min(4.0, max(1.0, lastZoomScale * value))
                zoomScale = next
                if next <= 1.01 {
                    panOffset = .zero
                    lastPanOffset = .zero
                }
            }
            .onEnded { _ in
                lastZoomScale = zoomScale
            }
    }

    private var panGesture: some Gesture {
        DragGesture()
            .onChanged { value in
                guard zoomScale > 1.05 else { return }
                let maxShift = 180.0 * (zoomScale - 1.0)
                let nx = min(maxShift, max(-maxShift, lastPanOffset.width + value.translation.width))
                let ny = min(maxShift, max(-maxShift, lastPanOffset.height + value.translation.height))
                panOffset = CGSize(width: nx, height: ny)
            }
            .onEnded { _ in
                lastPanOffset = panOffset
            }
    }

    private func resetZoom() {
        zoomScale = 1.0
        lastZoomScale = 1.0
        panOffset = .zero
        lastPanOffset = .zero
    }

    private var placeholderOverlay: some View {
        VStack(spacing: 10) {
            if remote.phase == .connecting || remote.phase == .waitingCar || remote.phase == .negotiating {
                ProgressView()
                    .tint(.white)
            } else {
                Image(systemName: "car.front.waves.up")
                    .font(.largeTitle)
                    .foregroundStyle(.white.opacity(0.75))
            }
            Text(remote.phase == .idle ? "点击下方「开始查看」建立安全远程画面" : remote.statusDetail)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.85))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
        }
    }

    private var isErrorPhase: Bool {
        if case .error = remote.phase { return true }
        return false
    }

    private var phaseColor: Color {
        switch remote.phase {
        case .idle: return .secondary
        case .connecting, .waitingCar, .negotiating: return AuroraPalette.amber
        case .streaming: return AuroraPalette.emerald
        case .error: return .red
        }
    }

    private func formatSeconds(_ total: Int) -> String {
        let mins = total / 60
        let secs = total % 60
        return String(format: "%02d:%02d", mins, secs)
    }
}

// MARK: - 3D Lynk & Co 900 Mini Camera Direction Radar Stage

private struct Lynk900MiniCameraStage: View {
    let activeRole: RemoteCameraRole?
    let isStreaming: Bool

    private var coneAngle: Double? {
        switch activeRole {
        case .front: return 0
        case .right: return 90
        case .rear: return 180
        case .left: return 270
        default: return nil
        }
    }

    var body: some View {
        ZStack {
            // Directional FOV cone beam pointing toward selected camera angle
            if let angle = coneAngle {
                CameraFOVCone()
                    .fill(
                        LinearGradient(
                            colors: [
                                AuroraPalette.cyan.opacity(isStreaming ? 0.55 : 0.35),
                                Color.clear
                            ],
                            startPoint: .bottom,
                            endPoint: .top
                        )
                    )
                    .frame(width: 52, height: 34)
                    .offset(y: -38)
                    .rotationEffect(.degrees(angle))
                    .animation(.spring(response: 0.35, dampingFraction: 0.78), value: angle)
            } else if activeRole == .cabin1 || activeRole == .cabin2 {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [AuroraPalette.cyan.opacity(0.55), Color.clear],
                            center: .center,
                            startRadius: 2,
                            endRadius: 26
                        )
                    )
                    .frame(width: 52, height: 52)
            }

            Image("Lynk900TopDown")
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: 48, height: 92)
                .shadow(color: .black.opacity(0.28), radius: 5, y: 3)
        }
        .frame(width: 96, height: 108)
    }
}

private struct CameraFOVCone: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY),
            control: CGPoint(x: rect.midX, y: rect.minY - 8)
        )
        path.closeSubpath()
        return path
    }
}

// MARK: - Fullscreen Immersive WebRTC Viewer

private struct RemoteFullscreenOverlay: View {
    @ObservedObject var store: AppSessionStore
    @ObservedObject var remote: RemoteViewClient
    @Binding var isPresented: Bool

    @State private var showControls = true
    @State private var zoomScale: CGFloat = 1.0
    @State private var lastZoomScale: CGFloat = 1.0
    @State private var panOffset: CGSize = .zero
    @State private var lastPanOffset: CGSize = .zero

    private var fullscreenCameras: [RemoteCameraInfo] {
        remote.cameras.isEmpty ? RemoteCameraInfo.lynk900FallbackCameras : remote.cameras
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            #if canImport(WebRTC)
            if let track = remote.remoteVideoTrack {
                let unmirror: CGFloat = RemoteCameraInfo.requiresHorizontalUnmirror(cameraId: remote.activeCameraId) ? -1 : 1
                WebRTCVideoViewRepresentable(videoTrack: track)
                    .scaleEffect(x: unmirror * zoomScale, y: zoomScale)
                    .offset(panOffset)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .gesture(
                        MagnificationGesture()
                            .onChanged { value in
                                let next = min(4.0, max(1.0, lastZoomScale * value))
                                zoomScale = next
                                if next <= 1.01 {
                                    panOffset = .zero
                                    lastPanOffset = .zero
                                }
                            }
                            .onEnded { _ in lastZoomScale = zoomScale }
                            .simultaneously(with: DragGesture()
                                .onChanged { value in
                                    guard zoomScale > 1.05 else { return }
                                    let limit = 260.0 * (zoomScale - 1.0)
                                    panOffset = CGSize(
                                        width: min(limit, max(-limit, lastPanOffset.width + value.translation.width)),
                                        height: min(limit, max(-limit, lastPanOffset.height + value.translation.height))
                                    )
                                }
                                .onEnded { _ in lastPanOffset = panOffset }
                            )
                    )
                    .onTapGesture(count: 2) {
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                            zoomScale = 1.0
                            lastZoomScale = 1.0
                            panOffset = .zero
                            lastPanOffset = .zero
                        }
                    }
                    .onTapGesture {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            showControls.toggle()
                        }
                    }
            }
            #endif

            if showControls {
                VStack {
                    HStack(spacing: 12) {
                        Button {
                            isPresented = false
                        } label: {
                            Label("退出全屏", systemImage: "xmark.circle.fill")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(Color.black.opacity(0.65), in: Capsule())
                        }

                        if let camName = remote.activeCameraDisplayName {
                            Text(camName)
                                .font(.caption.weight(.bold))
                                .foregroundStyle(AuroraPalette.cyan)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Color.black.opacity(0.65), in: Capsule())
                        }

                        Spacer()

                        if zoomScale > 1.05 {
                            Button {
                                withAnimation {
                                    zoomScale = 1.0
                                    lastZoomScale = 1.0
                                    panOffset = .zero
                                    lastPanOffset = .zero
                                }
                            } label: {
                                Text(String(format: "%.1fx 复位", zoomScale))
                                    .font(.caption.monospacedDigit().weight(.semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(Color.black.opacity(0.65), in: Capsule())
                            }
                        }

                        if remote.sessionRemainingSec > 0 {
                            Text(String(format: "%02d:%02d", remote.sessionRemainingSec / 60, remote.sessionRemainingSec % 60))
                                .font(.caption.monospacedDigit().weight(.semibold))
                                .foregroundStyle(.teal)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Color.black.opacity(0.65), in: Capsule())
                        }
                    }
                    .padding()

                    Spacer()

                    if let snapMsg = remote.snapshotFeedback {
                        Text(snapMsg)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Color.teal.opacity(0.85), in: Capsule())
                            .padding(.bottom, 6)
                    }

                    VStack(spacing: 10) {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(fullscreenCameras) { cam in
                                    let isActive = remote.activeCameraId == cam.id || (remote.activeCameraId != nil && remote.activeCameraRole == cam.role)
                                    Button {
                                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                        zoomScale = 1.0
                                        lastZoomScale = 1.0
                                        panOffset = .zero
                                        lastPanOffset = .zero
                                        remote.switchCamera(cam)
                                    } label: {
                                        Text(cam.name)
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 13)
                                            .padding(.vertical, 7)
                                            .background(
                                                isActive ? AnyShapeStyle(AuroraPalette.buttonGradient) : AnyShapeStyle(Color.black.opacity(0.65)),
                                                in: Capsule()
                                            )
                                            .overlay(
                                                Capsule().stroke(isActive ? AuroraPalette.cyan : Color.white.opacity(0.18), lineWidth: 1)
                                            )
                                    }
                                    .disabled(!remote.cameras.isEmpty && !cam.isAvailable)
                                    .opacity((!remote.cameras.isEmpty && !cam.isAvailable) ? 0.45 : 1.0)
                                }
                            }
                            .padding(.horizontal)
                        }

                        HStack(spacing: 14) {
                            Button {
                                remote.captureSnapshotToPhotos { msg, isErr in
                                    store.appendLog(msg, isError: isErr)
                                }
                            } label: {
                                Label(remote.isCapturingSnapshot ? "抓拍中…" : "抓拍", systemImage: "camera.fill")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 10)
                                    .background(Color.teal, in: Capsule())
                            }
                            .disabled(remote.isCapturingSnapshot)

                            Button {
                                if remote.isTalking {
                                    remote.stopTalkback()
                                } else {
                                    remote.startTalkback()
                                }
                            } label: {
                                Label(remote.isTalking ? "结束喊话" : "喊话", systemImage: remote.isTalking ? "mic.fill" : "mic")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 10)
                                    .background(remote.isTalking ? Color.orange : Color.indigo, in: Capsule())
                            }

                            Button {
                                remote.toggleRemoteAudio()
                            } label: {
                                Image(systemName: remote.remoteAudioEnabled ? "speaker.wave.2.fill" : "speaker.slash.fill")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .padding(11)
                                    .background(Color.black.opacity(0.65), in: Circle())
                            }
                        }
                    }
                    .padding(.bottom, 22)
                }
                .transition(.opacity)
            }
        }
        .statusBarHidden(true)
        .onChange(of: remote.phase) { newPhase in
            if newPhase != .streaming {
                isPresented = false
            }
        }
    }
}
