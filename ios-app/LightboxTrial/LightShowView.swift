import SwiftUI

struct LightShowView: View {
    @ObservedObject var store: AppSessionStore
    @ObservedObject var control: VehicleControlClient

    @State private var searchText = ""
    @State private var typeFilter = "全部"
    @State private var confirmPlayItem: LightLibraryItem?
    @State private var confirmBuiltin: BuiltinLightPreset?
    @State private var confirmFindCar = false

    private let typeOptions = ["全部", "动态", "静态", "实时", "爆闪"]

    private var filteredItems: [LightLibraryItem] {
        control.lightLibrary.filter { item in
            let matchesType = (typeFilter == "全部") || (item.typeLabel == typeFilter)
            let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
            let matchesQuery = trimmed.isEmpty
                || item.label.localizedCaseInsensitiveContains(trimmed)
                || item.sourceLabel.localizedCaseInsensitiveContains(trimmed)
                || item.key.localizedCaseInsensitiveContains(trimmed)
            return matchesType && matchesQuery
        }
    }

    var body: some View {
        List {
            if let vehicle = store.boundVehicle {
                Section("车控安全通道") {
                    HStack(spacing: 12) {
                        Circle()
                            .fill(phaseColor)
                            .frame(width: 12, height: 12)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("\(vehicle.vehicleName) · \(control.phase.title)")
                                .font(.headline)
                            Text(control.statusDetail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }

                    if let feedback = control.lastFeedback {
                        Text(feedback)
                            .font(.caption)
                            .foregroundStyle(control.lastFeedbackIsError ? .red : .teal)
                    }

                    let isMatchedReady = control.phase.isReady && control.connectedBindingId == vehicle.bindingId
                    HStack(spacing: 10) {
                        if control.phase == .idle || isErrorPhase || (control.connectedBindingId != nil && control.connectedBindingId != vehicle.bindingId) {
                            Button {
                                store.connectVehicleControl()
                            } label: {
                                Label("连接车辆控制", systemImage: "bolt.horizontal.circle.fill")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.teal)
                        } else {
                            Button {
                                control.refreshLightLibrary()
                            } label: {
                                Label("刷新灯语库", systemImage: "arrow.clockwise")
                            }
                            .buttonStyle(.bordered)
                            .disabled(!isMatchedReady || control.pendingCommandLabel != nil)

                            Button {
                                control.stopLightShow()
                            } label: {
                                Label("停止播放", systemImage: "stop.circle")
                            }
                            .buttonStyle(.bordered)
                            .tint(.orange)
                            .disabled(!isMatchedReady || control.pendingCommandLabel != nil)

                            Button(role: .destructive) {
                                control.disconnect()
                            } label: {
                                Text("断开")
                            }
                            .buttonStyle(.bordered)
                        }
                    }

                    if isMatchedReady {
                        HStack(spacing: 10) {
                            Button {
                                control.syncVehicleStatus()
                            } label: {
                                Label("同步状态", systemImage: "arrow.triangle.2.circlepath")
                                    .font(.caption)
                            }
                            .buttonStyle(.bordered)
                            .disabled(control.pendingCommandLabel != nil)

                            if control.capabilities.supports(capability: "find_car", action: "announce") {
                                Button {
                                    confirmFindCar = true
                                } label: {
                                    Label("寻车播报", systemImage: "speaker.wave.2")
                                        .font(.caption)
                                }
                                .buttonStyle(.bordered)
                                .disabled(control.pendingCommandLabel != nil)
                            }

                            if control.capabilities.supports(capability: "lights", action: "pause") {
                                Button {
                                    control.pauseLights()
                                } label: {
                                    Label("暂停", systemImage: "pause.circle")
                                        .font(.caption)
                                }
                                .buttonStyle(.bordered)
                                .disabled(control.pendingCommandLabel != nil)
                            }

                            if control.capabilities.supports(capability: "lights", action: "resume") {
                                Button {
                                    control.resumeLights()
                                } label: {
                                    Label("恢复", systemImage: "play.circle")
                                        .font(.caption)
                                }
                                .buttonStyle(.bordered)
                                .tint(.teal)
                                .disabled(control.pendingCommandLabel != nil)
                            }

                            if control.capabilities.supports(capability: "lights", action: "stop_all") {
                                Button(role: .destructive) {
                                    control.stopAllLights()
                                } label: {
                                    Label("全停", systemImage: "power")
                                        .font(.caption)
                                }
                                .buttonStyle(.bordered)
                                .disabled(control.pendingCommandLabel != nil)
                            }
                        }

                        if control.capabilities.supports(capability: "lights.scene", action: "clear")
                            || control.capabilities.supports(capability: "lights.scene", action: "set_gaze")
                            || control.capabilities.supports(capability: "wallpaper", action: "status")
                            || control.capabilities.supports(capability: "dashcam", action: "status")
                            || control.capabilities.supports(capability: "dashcam", action: "start")
                        {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    if control.capabilities.supports(capability: "lights.scene", action: "set_gaze") {
                                        Button {
                                            control.setGazeScene(enabled: true)
                                        } label: {
                                            Label("开启凝视", systemImage: "eye.fill")
                                                .font(.caption)
                                        }
                                        .buttonStyle(.bordered)
                                        Button {
                                            control.setGazeScene(enabled: false)
                                        } label: {
                                            Label("关闭凝视", systemImage: "eye.slash")
                                                .font(.caption)
                                        }
                                        .buttonStyle(.bordered)
                                    }
                                    if control.capabilities.supports(capability: "lights.scene", action: "clear") {
                                        Button {
                                            control.clearLightScene()
                                        } label: {
                                            Label("清除场景", systemImage: "xmark.circle")
                                                .font(.caption)
                                        }
                                        .buttonStyle(.bordered)
                                    }
                                    if control.capabilities.supports(capability: "wallpaper", action: "status") {
                                        Button {
                                            control.refreshWallpaperStatus()
                                        } label: {
                                            Label("壁纸状态", systemImage: "photo.on.rectangle")
                                                .font(.caption)
                                        }
                                        .buttonStyle(.bordered)
                                    }
                                    if control.capabilities.supports(capability: "dashcam", action: "status") {
                                        Button {
                                            control.refreshDashcamRemoteStatus()
                                        } label: {
                                            Label("记录仪状态", systemImage: "video.badge.checkmark")
                                                .font(.caption)
                                        }
                                        .buttonStyle(.bordered)
                                    }
                                    if control.capabilities.supports(capability: "dashcam", action: "start") {
                                        Button {
                                            control.startDashcamRemote()
                                        } label: {
                                            Label("开启记录仪", systemImage: "video.fill")
                                                .font(.caption)
                                        }
                                        .buttonStyle(.bordered)
                                        .tint(.teal)
                                    }
                                    if control.capabilities.supports(capability: "dashcam", action: "stop") {
                                        Button(role: .destructive) {
                                            control.stopDashcamRemote()
                                        } label: {
                                            Label("停止记录仪", systemImage: "video.slash")
                                                .font(.caption)
                                        }
                                        .buttonStyle(.bordered)
                                    }
                                }
                                .disabled(control.pendingCommandLabel != nil)
                            }
                        }
                    }
                }

                if control.phase.isReady,
                   control.connectedBindingId == vehicle.bindingId,
                   !control.builtinLights.isEmpty,
                   control.capabilities.supports(capability: "lights", action: "apply_builtin") {
                    Section {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(control.builtinLights) { preset in
                                    Button {
                                        confirmBuiltin = preset
                                    } label: {
                                        Label(preset.label, systemImage: "lightbulb.led")
                                            .font(.caption.weight(.medium))
                                    }
                                    .buttonStyle(.bordered)
                                    .tint(.indigo)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                        .disabled(control.pendingCommandLabel != nil)
                    } header: {
                        Text("车机内置灯效（\(control.builtinLights.count)）")
                    } footer: {
                        Text("内置灯效由车机 LIGHTBOX MAX 声明，切换前会自动附带车辆配置版本，避免覆盖车机上的最新设置。")
                    }
                }

                Section {
                    Picker("灯语类型", selection: $typeFilter) {
                        ForEach(typeOptions, id: \.self) { opt in
                            Text(opt).tag(opt)
                        }
                    }
                    .pickerStyle(.segmented)

                    if !control.phase.isReady && control.lightLibrary.isEmpty {
                        Text("点击上方「连接车辆控制」后，将从已授权车机读取灯语库目录。")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else if filteredItems.isEmpty {
                        Text(control.lightLibrary.isEmpty ? "当前车机暂未返回灯语列表，请确认车机 LIGHTBOX MAX 版本并点击刷新。" : "没有匹配当前筛选条件的灯语。")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(filteredItems) { item in
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.label)
                                        .font(.subheadline.weight(.semibold))
                                    HStack(spacing: 6) {
                                        Text(item.typeLabel)
                                            .font(.caption2.weight(.medium))
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Color.indigo.opacity(0.14), in: Capsule())
                                            .foregroundStyle(.indigo)
                                        Text(item.sourceLabel)
                                            .font(.caption2)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Color.secondary.opacity(0.12), in: Capsule())
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                Button {
                                    confirmPlayItem = item
                                } label: {
                                    Label("播放", systemImage: "play.fill")
                                        .font(.caption.weight(.semibold))
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(.teal)
                                .disabled(!control.phase.isReady || control.connectedBindingId != vehicle.bindingId || control.pendingCommandLabel != nil)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                } header: {
                    Text("车机灯语库（\(filteredItems.count)）")
                } footer: {
                    Text("手机仅发送灯语编号，素材留在车机端；播放前车机会独立校验官方授权、P 挡与安全车速。")
                }

                if !control.vehicleState.isEmpty {
                    Section {
                        ForEach(snapshotKeys, id: \.self) { key in
                            let parts = key.split(separator: ".", maxSplits: 1).map(String.init)
                            let namespace = parts.count == 2 ? parts[0] : ""
                            let subKey = parts.count == 2 ? parts[1] : key
                            HStack {
                                Text(VehicleTelemetrySnapshot.friendlyMetricLabel(namespace: namespace, subKey: subKey))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text(VehicleTelemetrySnapshot.friendlyMetricValue(subKey: subKey, value: control.vehicleState[key] ?? ""))
                                    .font(.caption.monospacedDigit())
                                    .lineLimit(1)
                            }
                        }
                    } header: {
                        Text("车机灯语与场景状态")
                    } footer: {
                        Text("完整的电池、胎压、里程等数据请查看「车辆信息」。")
                    }
                }
            } else {
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        Label("尚未绑定车辆", systemImage: "car.badge.gearshape")
                            .font(.headline)
                        Text("请先在「首页」扫描车机 LIGHTBOX MAX 中的绑定二维码，完成安全绑定后再使用远程灯语与控制功能。")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 8)
                }
            }
        }
        .searchable(text: $searchText, prompt: "搜索灯语名称或来源")
        .refreshable {
            guard store.boundVehicle != nil else { return }
            if control.phase.isReady {
                control.refreshLightLibrary()
            } else {
                store.connectVehicleControl()
            }
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        .confirmationDialog(
            "确认在车机播放灯语？",
            isPresented: Binding(
                get: { confirmPlayItem != nil },
                set: { if !$0 { confirmPlayItem = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let item = confirmPlayItem {
                Button("确认播放「\(item.label)」") {
                    control.playLightShow(item)
                    confirmPlayItem = nil
                }
            }
            Button("取消", role: .cancel) {
                confirmPlayItem = nil
            }
        } message: {
            Text("请确保车辆已停稳并挂 P 挡，播放前车机会自动复核授权与安全条件。")
        }
        .confirmationDialog(
            "确认切换车机内置灯效？",
            isPresented: Binding(
                get: { confirmBuiltin != nil },
                set: { if !$0 { confirmBuiltin = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let preset = confirmBuiltin {
                Button("应用「\(preset.label)」") {
                    control.applyBuiltinLight(key: preset.key, label: preset.label)
                    confirmBuiltin = nil
                }
            }
            Button("取消", role: .cancel) { confirmBuiltin = nil }
        }
        .confirmationDialog("确认寻车播报？", isPresented: $confirmFindCar, titleVisibility: .visible) {
            Button("确认播报") { control.announceFindCar() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("车机将通过车外扬声器播报提示音，请注意周围环境与公共场所规定。")
        }
        .onAppear {
            if let vehicle = store.boundVehicle,
               control.phase == .idle,
               control.connectedBindingId != vehicle.bindingId {
                store.connectVehicleControl()
            }
        }
    }

    /// Explicit whitelist for light/wallpaper/find-car/dashcam status only; all vehicle telemetry lives in VehicleInfoView.
    private var snapshotKeys: [String] {
        let allowedPrefixes = ["lights.", "wallpaper.", "find_car.", "dashcam."]
        return control.vehicleState.keys
            .filter { key in
                let lk = key.lowercased()
                guard allowedPrefixes.contains(where: { lk.hasPrefix($0) }) else { return false }
                let val = control.vehicleState[key]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard !val.isEmpty else { return false }
                // Hide unconfigured empty light scene placeholders (`lights.scenes.*.configured = 0`)
                if lk.hasPrefix("lights.scenes.") && (val == "0" || val.lowercased() == "false") {
                    return false
                }
                let leaf = lk.split(separator: ".").last.map(String.init) ?? lk
                return !["available", "supported", "revision", "configrevision", "config_revision", "t", "read_only"].contains(leaf)
            }
            .sorted()
            .prefix(24)
            .map { $0 }
    }

    private var isErrorPhase: Bool {
        if case .error = control.phase { return true }
        return false
    }

    private var phaseColor: Color {
        switch control.phase {
        case .idle: return .gray
        case .connecting, .waitingCar: return .orange
        case .ready: return .green
        case .error: return .red
        }
    }
}
