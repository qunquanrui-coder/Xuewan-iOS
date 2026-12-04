import SwiftUI

struct RemoteViewScreen: View {
    @ObservedObject var store: AppSessionStore
    @ObservedObject var remote: RemoteViewClient

    var body: some View {
        List {
            if let vehicle = store.boundVehicle {
                Section("实时远程查看") {
                    ZStack {
                        RoundedRectangle(cornerRadius: 14)
                            .fill(Color.black)
                            .aspectRatio(16.0 / 9.0, contentMode: .fit)

                        #if canImport(WebRTC)
                        if let track = remote.remoteVideoTrack {
                            WebRTCVideoViewRepresentable(videoTrack: track)
                                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                                // Android 2.5.0: the second cabin camera arrives mirrored and is flipped back.
                                .scaleEffect(x: RemoteCameraInfo.requiresHorizontalUnmirror(cameraId: remote.activeCameraId) ? -1 : 1, y: 1)
                                .clipShape(RoundedRectangle(cornerRadius: 14))
                        } else {
                            placeholderOverlay
                        }
                        #else
                        placeholderOverlay
                        #endif
                    }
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
                                store.startRemoteView()
                            } label: {
                                Label("开始查看（\(vehicle.vehicleName)）", systemImage: "video.fill")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.teal)
                        } else {
                            Button(role: .destructive) {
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

                Section("通道说明") {
                    Text("远程查看通过 api.xuewan.uk 官方 `/rtc-v2` 安全信令与车机直连/中继建立 WebRTC 会话，所有时长配额、清晰度与查看权限均由官方服务端与车机实时校验。退出页面、切到后台或锁屏会自动结束查看，避免消耗每日时长。")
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
        .onDisappear {
            if remote.phase != .idle {
                remote.stop(reason: "USER_EXIT")
            }
        }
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
}
