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

    var body: some View {
        List {
            if let vehicle = store.boundVehicle {
                Section("实时远程查看") {
                    videoPreviewCard
                        .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))

                    HStack {
                        Label(remote.phase.title, systemImage: phaseIcon)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(phaseColor)
                        Spacer()
                        Text("ICE: \(remote.iceStateSummary)")
                            .font(.caption.monospaced())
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
                                .font(.caption)
                                .foregroundStyle(.teal)
                            Spacer()
                            Label("今日剩余 \(formatSeconds(remote.dailyRemainingSec))", systemImage: "clock")
                                .font(.caption)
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
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.teal)
                        } else {
                            Button(role: .destructive) {
                                resetZoom()
                                remote.stop(reason: "USER_EXIT")
                            } label: {
                                Label("结束查看", systemImage: "stop.fill")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.red)

                            Button {
                                remote.requestCameraList()
                            } label: {
                                Label("刷新镜头", systemImage: "camera.rotate")
                            }
                            .buttonStyle(.bordered)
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
                                .frame(maxWidth: .infinity)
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
                                .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .tint(.teal)
                            .disabled(remote.isCapturingSnapshot)

                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                isFullscreen = true
                            } label: {
                                Label("全屏沉浸", systemImage: "arrow.up.left.and.arrow.down.right")
                                    .frame(maxWidth: .infinity)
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

                if !remote.cameras.isEmpty {
                    Section("摄像头切换") {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(remote.cameras) { cam in
                                    Button {
                                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                        resetZoom()
                                        remote.switchCamera(cam)
                                    } label: {
                                        HStack(spacing: 4) {
                                            Image(systemName: remote.activeCameraId == cam.id ? "video.fill" : "video")
                                            Text(cam.name)
                                        }
                                        .font(.caption.weight(.medium))
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 8)
                                        .background(
                                            remote.activeCameraId == cam.id ? Color.teal : Color.secondary.opacity(0.14),
                                            in: Capsule()
                                        )
                                        .foregroundStyle(remote.activeCameraId == cam.id ? Color.white : Color.primary)
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(!cam.isAvailable)
                                    .opacity(cam.isAvailable ? 1.0 : 0.45)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }

                pedestrianAlertSection

                Section("通道与手势说明") {
                    Text("画面支持双指缩放（最高 4 倍）、拖动查看细节、双击复位，以及横屏全屏查看与高清抓拍存相册。退出页面、切到后台或锁屏会自动结束查看，避免消耗每日时长。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        Label("尚未绑定车辆", systemImage: "video.slash")
                            .font(.headline)
                        Text("请先在「首页」扫描车机 LIGHTBOX MAX 中的绑定二维码，完成车辆绑定后即可使用远程查看。")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 8)
                }
            }
        }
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

    private var videoPreviewCard: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.black)
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(
                            remote.phase == .streaming
                                ? AuroraPalette.cyan.opacity(0.55)
                                : Color.white.opacity(0.12),
                            lineWidth: 1.2
                        )
                )
                .shadow(color: remote.phase == .streaming ? AuroraPalette.cyan.opacity(0.22) : .clear, radius: 10)

            #if canImport(WebRTC)
            if let track = remote.remoteVideoTrack, !isFullscreen {
                let unmirror: CGFloat = RemoteCameraInfo.requiresHorizontalUnmirror(cameraId: remote.activeCameraId) ? -1 : 1
                WebRTCVideoViewRepresentable(videoTrack: track)
                    .aspectRatio(16.0 / 9.0, contentMode: .fit)
                    .scaleEffect(x: unmirror * zoomScale, y: zoomScale)
                    .offset(panOffset)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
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
                    HStack {
                        if zoomScale > 1.05 {
                            Button {
                                withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                                    resetZoom()
                                }
                            } label: {
                                Text(String(format: "%.1fx · 点击复位", zoomScale))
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
                                .background(Color.black.opacity(0.6), in: Circle())
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                }
                .padding(8)
            }
        }
    }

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
            Text(remote.phase == .idle ? "点击下方按钮建立安全远程画面" : remote.statusDetail)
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

    private var phaseIcon: String {
        switch remote.phase {
        case .idle: return "video.slash"
        case .connecting, .waitingCar, .negotiating: return "dot.radiowaves.left.and.right"
        case .streaming: return "record.circle.fill"
        case .error: return "exclamationmark.triangle.fill"
        }
    }

    private var phaseColor: Color {
        switch remote.phase {
        case .idle: return .secondary
        case .connecting, .waitingCar, .negotiating: return .orange
        case .streaming: return .green
        case .error: return .red
        }
    }

    private func formatSeconds(_ total: Int) -> String {
        let mins = total / 60
        let secs = total % 60
        return String(format: "%02d:%02d", mins, secs)
    }

    // MARK: - Collapsible Pedestrian Dwell Alert (Synced with Android 3.6.7)

    private var pedestrianAlertSection: some View {
        Section {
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

                        Toggle(
                            "仅在锁车停放时触发",
                            isOn: Binding(
                                get: { store.pedestrianAlert?.lockedOnly ?? true },
                                set: { store.pedestrianAlert?.lockedOnly = $0 }
                            )
                        )
                        .font(.subheadline)

                        Toggle(
                            "仅识别制服/特殊目标（高精准）",
                            isOn: Binding(
                                get: { store.pedestrianAlert?.policeOnly ?? true },
                                set: { store.pedestrianAlert?.policeOnly = $0 }
                            )
                        )
                        .font(.subheadline)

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
                .padding(.top, 8)
            } label: {
                HStack(spacing: 10) {
                    AuroraIconBadge(
                        systemImage: "figure.walk.motion",
                        colors: [AuroraPalette.amber, Color.orange],
                        size: 32,
                        cornerRadius: 9
                    )
                    VStack(alignment: .leading, spacing: 2) {
                        Text("行人停留预警")
                            .font(.subheadline.weight(.semibold))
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
                        if !remote.cameras.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(remote.cameras) { cam in
                                        Button {
                                            remote.switchCamera(cam)
                                        } label: {
                                            Text(cam.name)
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(.white)
                                                .padding(.horizontal, 12)
                                                .padding(.vertical, 6)
                                                .background(
                                                    remote.activeCameraId == cam.id ? Color.teal : Color.black.opacity(0.65),
                                                    in: Capsule()
                                                )
                                        }
                                        .disabled(!cam.isAvailable)
                                    }
                                }
                                .padding(.horizontal)
                            }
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
