import SwiftUI
import UIKit

struct LightShowView: View {
    @ObservedObject var store: AppSessionStore
    @ObservedObject var control: VehicleControlClient
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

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

    private var gridColumns: [GridItem] {
        if horizontalSizeClass == .regular {
            return [GridItem(.adaptive(minimum: 200, maximum: 280), spacing: 12)]
        }
        return [
            GridItem(.flexible(), spacing: 10),
            GridItem(.flexible(), spacing: 10)
        ]
    }

    private var isMatchedReady: Bool {
        guard let vehicle = store.boundVehicle else { return false }
        return control.phase.isReady && control.connectedBindingId == vehicle.bindingId
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if let vehicle = store.boundVehicle {
                    controlHeroCard(vehicle: vehicle)

                    if isMatchedReady,
                       !control.builtinLights.isEmpty,
                       control.capabilities.supports(capability: "lights", action: "apply_builtin") {
                        builtinLightsSection
                    }

                    lightLibrarySection(vehicle: vehicle)

                    if !control.vehicleState.isEmpty && !snapshotKeys.isEmpty {
                        sceneStatusCard
                    }
                } else {
                    unboundCard
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, isMatchedReady ? 92 : 28)
        }
        .background(Color(.systemGroupedBackground))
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
        .safeAreaInset(edge: .bottom) {
            if isMatchedReady {
                floatingQuickControlDock
            }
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
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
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
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    control.applyBuiltinLight(key: preset.key, label: preset.label)
                    confirmBuiltin = nil
                }
            }
            Button("取消", role: .cancel) { confirmBuiltin = nil }
        }
        .confirmationDialog("确认寻车播报？", isPresented: $confirmFindCar, titleVisibility: .visible) {
            Button("确认播报") {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                control.announceFindCar()
            }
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

    // MARK: - Aurora Control Hero

    private func controlHeroCard(vehicle: BoundVehicle) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                AuroraIconBadge(
                    systemImage: "sparkles",
                    colors: isMatchedReady
                        ? [AuroraPalette.cyan, AuroraPalette.electricBlue]
                        : [AuroraPalette.violet, AuroraPalette.electricBlue],
                    size: 46,
                    cornerRadius: 14
                )

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(vehicle.vehicleName)
                            .font(.headline.weight(.bold))
                            .foregroundStyle(.white)
                        AuroraStatusPill(text: control.phase.title, tint: phaseColor, showDot: true, darkSurface: true)
                    }
                    Text(control.statusDetail)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.75))
                        .lineLimit(2)
                }
                Spacer()
            }

            AuroraLightbarAccent()

            if let feedback = control.lastFeedback {
                HStack(spacing: 6) {
                    Image(systemName: control.lastFeedbackIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(control.lastFeedbackIsError ? AuroraPalette.amber : AuroraPalette.emerald)
                    Text(feedback)
                        .font(.caption)
                        .foregroundStyle(control.lastFeedbackIsError ? AuroraPalette.amber : .white.opacity(0.9))
                }
            }

            HStack(spacing: 10) {
                if control.phase == .idle || isErrorPhase || (control.connectedBindingId != nil && control.connectedBindingId != vehicle.bindingId) {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        store.connectVehicleControl()
                    } label: {
                        Label("连接车辆控制", systemImage: "bolt.horizontal.circle.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(AuroraPalette.buttonGradient, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                } else {
                    Button {
                        control.refreshLightLibrary()
                    } label: {
                        Label("刷新灯语库", systemImage: "arrow.clockwise")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(AuroraPalette.buttonGradient, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(!isMatchedReady || control.pendingCommandLabel != nil)

                    Button {
                        control.syncVehicleStatus()
                    } label: {
                        Label("同步状态", systemImage: "arrow.triangle.2.circlepath")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(!isMatchedReady || control.pendingCommandLabel != nil)

                    Button {
                        control.disconnect()
                    } label: {
                        Text("断开")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.9))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background(Color.red.opacity(0.32), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }

            if isMatchedReady && hasExtraSceneControls {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        if control.capabilities.supports(capability: "lights.scene", action: "set_gaze") {
                            heroChip("开启凝视", icon: "eye.fill") { control.setGazeScene(enabled: true) }
                            heroChip("关闭凝视", icon: "eye.slash") { control.setGazeScene(enabled: false) }
                        }
                        if control.capabilities.supports(capability: "lights.scene", action: "clear") {
                            heroChip("清除场景", icon: "xmark.circle") { control.clearLightScene() }
                        }
                        if control.capabilities.supports(capability: "wallpaper", action: "status") {
                            heroChip("壁纸状态", icon: "photo.on.rectangle") { control.refreshWallpaperStatus() }
                        }
                        if control.capabilities.supports(capability: "dashcam", action: "status") {
                            heroChip("记录仪状态", icon: "video.badge.checkmark") { control.refreshDashcamRemoteStatus() }
                        }
                        if control.capabilities.supports(capability: "dashcam", action: "start") {
                            heroChip("开启记录仪", icon: "video.fill", tint: AuroraPalette.cyan) { control.startDashcamRemote() }
                        }
                        if control.capabilities.supports(capability: "dashcam", action: "stop") {
                            heroChip("停止记录仪", icon: "video.slash", tint: AuroraPalette.amber) { control.stopDashcamRemote() }
                        }
                    }
                    .disabled(control.pendingCommandLabel != nil)
                }
            }
        }
        .padding(18)
        .background(AuroraPalette.heroGradient, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(AuroraPalette.cyan.opacity(0.32), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.24), radius: 14, x: 0, y: 6)
    }

    private var hasExtraSceneControls: Bool {
        control.capabilities.supports(capability: "lights.scene", action: "clear")
            || control.capabilities.supports(capability: "lights.scene", action: "set_gaze")
            || control.capabilities.supports(capability: "wallpaper", action: "status")
            || control.capabilities.supports(capability: "dashcam", action: "status")
            || control.capabilities.supports(capability: "dashcam", action: "start")
    }

    private func heroChip(_ title: String, icon: String, tint: Color = .white, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(tint)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.white.opacity(0.12), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Builtin Light Effects Carousel

    private var builtinLightsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("车机内置灯效（\(control.builtinLights.count)）")
                    .font(.subheadline.weight(.bold))
                Spacer()
                Text("自动校验配置版本")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 4)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(control.builtinLights) { preset in
                        Button {
                            confirmBuiltin = preset
                        } label: {
                            HStack(spacing: 8) {
                                AuroraIconBadge(
                                    systemImage: "lightbulb.led.fill",
                                    colors: [AuroraPalette.violet, AuroraPalette.electricBlue],
                                    size: 32,
                                    cornerRadius: 9
                                )
                                Text(preset.label)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.primary)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .auroraCard(cornerRadius: 14, accent: AuroraPalette.violet)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 2)
            }
            .disabled(control.pendingCommandLabel != nil)
        }
    }

    // MARK: - Visual 2-Column Light Show Library Grid

    private func lightLibrarySection(vehicle: BoundVehicle) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("车机灯语库（\(filteredItems.count)）")
                    .font(.subheadline.weight(.bold))
                Spacer()
                Text("安全 P 挡校验")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 4)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(typeOptions, id: \.self) { opt in
                        let selected = typeFilter == opt
                        Button {
                            typeFilter = opt
                        } label: {
                            Text(opt)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(selected ? .white : .primary)
                                .padding(.horizontal, 13)
                                .padding(.vertical, 7)
                                .background(
                                    selected ? AnyShapeStyle(AuroraPalette.buttonGradient) : AnyShapeStyle(Color(.secondarySystemGroupedBackground)),
                                    in: Capsule()
                                )
                                .overlay(
                                    Capsule().stroke(selected ? Color.clear : Color.primary.opacity(0.08), lineWidth: 1)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if !control.phase.isReady && control.lightLibrary.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "sparkles.tv")
                        .font(.title)
                        .foregroundStyle(.teal)
                    Text("点击上方「连接车辆控制」读取车机灯语库")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(24)
                .auroraCard()
            } else if filteredItems.isEmpty {
                Text(control.lightLibrary.isEmpty ? "当前车机暂未返回灯语列表，请确认车机 LIGHTBOX MAX 版本并点击刷新。" : "没有匹配当前筛选条件的灯语。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .auroraCard()
            } else {
                LazyVGrid(columns: gridColumns, spacing: 12) {
                    ForEach(filteredItems) { item in
                        let accent = accentColor(for: item.typeLabel)
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(alignment: .top) {
                                AuroraIconBadge(
                                    systemImage: iconName(for: item.typeLabel),
                                    colors: [accent, AuroraPalette.electricBlue],
                                    size: 36,
                                    cornerRadius: 11
                                )
                                Spacer()
                                Text(item.typeLabel)
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(accent)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(accent.opacity(0.14), in: Capsule())
                            }

                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.label)
                                    .font(.subheadline.weight(.bold))
                                    .lineLimit(2)
                                    .fixedSize(horizontal: false, vertical: true)
                                Text(item.sourceLabel)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }

                            Spacer(minLength: 0)

                            Button {
                                confirmPlayItem = item
                            } label: {
                                Label("点亮播放", systemImage: "play.fill")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8)
                                    .background(
                                        isMatchedReady && control.pendingCommandLabel == nil
                                            ? AnyShapeStyle(AuroraPalette.buttonGradient)
                                            : AnyShapeStyle(Color.secondary.opacity(0.35)),
                                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    )
                            }
                            .buttonStyle(.plain)
                            .disabled(!isMatchedReady || control.pendingCommandLabel != nil)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, minHeight: 146, alignment: .topLeading)
                        .auroraCard(cornerRadius: 16, accent: accent)
                    }
                }
            }

            Text("手机仅发送灯语编号，素材留在车机端；播放前车机会独立校验官方授权、P 挡与安全车速。")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
        }
    }

    // MARK: - Scene Status Card

    private var sceneStatusCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("车机灯语与场景状态")
                .font(.subheadline.weight(.bold))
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
                        .font(.caption.monospacedDigit().weight(.medium))
                        .lineLimit(1)
                }
                if key != snapshotKeys.last {
                    Divider().opacity(0.5)
                }
            }
        }
        .padding(16)
        .auroraCard(cornerRadius: 18)
    }

    // MARK: - Floating Bottom Quick Control Dock

    private var floatingQuickControlDock: some View {
        HStack(spacing: 8) {
            if control.capabilities.supports(capability: "lights", action: "pause") {
                dockButton("暂停", icon: "pause.fill", tint: .orange) {
                    control.pauseLights()
                }
            }
            if control.capabilities.supports(capability: "lights", action: "resume") {
                dockButton("恢复", icon: "play.fill", tint: .teal) {
                    control.resumeLights()
                }
            }
            dockButton("停止", icon: "stop.fill", tint: .orange) {
                control.stopLightShow()
            }
            if control.capabilities.supports(capability: "lights", action: "stop_all") {
                dockButton("全停", icon: "power", tint: .red) {
                    control.stopAllLights()
                }
            }
            if control.capabilities.supports(capability: "find_car", action: "announce") {
                dockButton("寻车", icon: "speaker.wave.2.fill", tint: AuroraPalette.electricBlue) {
                    confirmFindCar = true
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(.ultraThinMaterial)
        .overlay(alignment: .top) { Divider() }
        .disabled(control.pendingCommandLabel != nil)
    }

    private func dockButton(_ title: String, icon: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.caption.weight(.bold))
                Text(title)
                    .font(.caption2.weight(.semibold))
            }
            .foregroundStyle(tint)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var unboundCard: some View {
        VStack(spacing: 12) {
            AuroraIconBadge(systemImage: "car.badge.gearshape", colors: [AuroraPalette.cyan, AuroraPalette.electricBlue], size: 50, cornerRadius: 15)
            Text("尚未绑定车辆")
                .font(.headline)
            Text("请先在「首页」扫描车机 LIGHTBOX MAX 中的绑定二维码，完成安全绑定后再使用远程灯语与控制功能。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(24)
        .auroraCard()
    }

    private func accentColor(for typeLabel: String) -> Color {
        switch typeLabel {
        case "动态": return AuroraPalette.cyan
        case "静态": return AuroraPalette.violet
        case "实时": return AuroraPalette.emerald
        case "爆闪": return AuroraPalette.amber
        default: return .teal
        }
    }

    private func iconName(for typeLabel: String) -> String {
        switch typeLabel {
        case "动态": return "sparkles"
        case "静态": return "photo.artframe"
        case "实时": return "waveform.path.ecg"
        case "爆闪": return "bolt.fill"
        default: return "lightbulb.led.fill"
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
        case .connecting, .waitingCar: return AuroraPalette.amber
        case .ready: return AuroraPalette.emerald
        case .error: return .red
        }
    }
}
