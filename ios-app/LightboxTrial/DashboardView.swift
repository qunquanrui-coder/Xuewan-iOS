import SwiftUI
import UIKit

struct DashboardView: View {
    @ObservedObject var store: AppSessionStore
    let onNavigate: (AppDestination) -> Void

    @State private var showScanner = false
    @State private var showUnbindConfirm = false

    private let gridColumns = [
        GridItem(.adaptive(minimum: 158), spacing: 12)
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    cockpitHeroSection

                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("车控与互联")
                                .font(.headline.weight(.bold))
                            Spacer()
                            Text("LYNK PULSE")
                                .font(.caption2.weight(.bold))
                                .tracking(1.4)
                                .foregroundStyle(AuroraPalette.cyan.opacity(0.85))
                        }
                        .padding(.horizontal, 4)

                        LazyVGrid(columns: gridColumns, spacing: 12) {
                            VehicleInfoQuickCard(
                                control: store.vehicleControl,
                                isBound: store.boundVehicle != nil
                            ) {
                                onNavigate(.vehicleInfo)
                            }

                            AuroraActionCard(
                                title: "远程查看 / 喊话",
                                subtitle: store.boundVehicle == nil ? "绑定车辆后可用" : "WebRTC 实时视角、4x 缩放与抓拍",
                                systemImage: "video.fill",
                                colors: [AuroraPalette.amber, Color.red.opacity(0.85)]
                            ) {
                                store.remoteHubTab = 1
                                onNavigate(.remote)
                            }

                            AuroraActionCard(
                                title: "远程灯语",
                                subtitle: store.boundVehicle == nil ? "绑定车辆后可用" : "灯语库、内置灯效与凝视控制",
                                systemImage: "sparkles",
                                colors: [AuroraPalette.violet, AuroraPalette.electricBlue]
                            ) {
                                store.remoteHubTab = 0
                                onNavigate(.remote)
                            }

                            AuroraActionCard(
                                title: "灯语创作工作室",
                                subtitle: "364×28 / 246×8 · GIF / 视频 / 收藏夹",
                                systemImage: "wand.and.stars",
                                colors: [.pink, AuroraPalette.violet]
                            ) {
                                onNavigate(.lightStudio)
                            }

                            AuroraActionCard(
                                title: "行车记录仪",
                                subtitle: store.dashcamEndpoint == nil ? "热点扫码下载到相册" : "已连 \(store.dashcamEndpoint!.host)",
                                systemImage: "video.badge.waveform.fill",
                                colors: [AuroraPalette.electricBlue, AuroraPalette.cyan]
                            ) {
                                onNavigate(.dashcam)
                            }

                            AuroraActionCard(
                                title: "车机安装",
                                subtitle: adbSubtitle,
                                systemImage: "arrow.down.app.fill",
                                colors: [AuroraPalette.cyan, Color.teal]
                            ) {
                                onNavigate(.installer)
                            }

                            AuroraActionCard(
                                title: "车机应用市场",
                                subtitle: "音乐、影视与车机工具",
                                systemImage: "bag.fill",
                                colors: [.cyan, AuroraPalette.electricBlue]
                            ) {
                                onNavigate(.carMarket)
                            }

                            AuroraActionCard(
                                title: "车机应用管理",
                                subtitle: "多屏空间体检、清数据与权限",
                                systemImage: "square.grid.2x2.fill",
                                colors: [.purple, .indigo]
                            ) {
                                onNavigate(.carApps)
                            }
                        }
                    }

                    adbAndToolsSection
                }
                .padding()
            }
            .background(Color(.systemGroupedBackground))
            .refreshable {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                if store.boundVehicle != nil {
                    store.syncBoundVehicleStatus()
                    if store.vehicleControl.phase.isReady {
                        store.vehicleControl.requestVehicleInfoStatus()
                    }
                }
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
            .onAppear {
                if let vehicle = store.boundVehicle {
                    store.vehicleControl.loadCachedTelemetry(for: vehicle.bindingId)
                }
            }
            .navigationTitle("领驭 900")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        showScanner = true
                    } label: {
                        Label("扫一扫", systemImage: "qrcode.viewfinder")
                            .foregroundStyle(AuroraPalette.cyan)
                    }
                }
            }
            .sheet(isPresented: $showScanner) {
                QRScannerSheet { code in
                    store.handleUniversalQRCode(code, onNavigate: onNavigate)
                }
            }
            .confirmationDialog(
                "确认解除本机与该车辆的绑定？",
                isPresented: $showUnbindConfirm,
                titleVisibility: .visible
            ) {
                Button("解除绑定", role: .destructive) {
                    store.unbindCurrentVehicle()
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("解绑后将断开远程灯语与远程查看，可随时重新扫码绑定。")
            }
        }
    }

    // MARK: - Aurora Flagship Cockpit Hero Card

    private var cockpitHeroSection: some View {
        DashboardCockpitHeroCard(
            store: store,
            control: store.vehicleControl,
            onOpenVehicleInfo: {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                onNavigate(.vehicleInfo)
            },
            onOpenInstaller: {
                onNavigate(.installer)
            },
            onScan: {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                showScanner = true
            },
            onRequestUnbind: {
                showUnbindConfirm = true
            }
        )
    }

    // MARK: - ADB Channel & Diagnostics Strip

    private var adbAndToolsSection: some View {
        VStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    AuroraIconBadge(
                        systemImage: "wifi",
                        colors: store.connectedDeviceInfo == nil ? [.gray, .secondary] : [AuroraPalette.emerald, .teal],
                        size: 34,
                        cornerRadius: 10
                    )
                    VStack(alignment: .leading, spacing: 2) {
                        Text("车机热点 ADB 调试通道")
                            .font(.subheadline.weight(.semibold))
                        Text(adbDetailText)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    AuroraStatusPill(
                        text: adbBadgeText,
                        tint: store.connectedDeviceInfo == nil ? .secondary : AuroraPalette.emerald
                    )
                }
            }
            .padding(14)
            .auroraCard(cornerRadius: 16, accent: store.connectedDeviceInfo == nil ? .gray : AuroraPalette.emerald)

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                onNavigate(.tools)
            } label: {
                HStack(spacing: 12) {
                    AuroraIconBadge(
                        systemImage: "wrench.and.screwdriver.fill",
                        colors: [.slateAccent, .indigo],
                        size: 34,
                        cornerRadius: 10
                    )
                    VStack(alignment: .leading, spacing: 2) {
                        Text("诊断工具与运行日志")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text("二维码解析、APK 指纹校验、RSA 密钥与日志（\(store.logs.count) 条）")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(14)
                .auroraCard(cornerRadius: 16, accent: .indigo)
            }
            .buttonStyle(.plain)
        }
    }

    private var adbSubtitle: String {
        if let info = store.connectedDeviceInfo {
            return "已连 \(info.model)"
        }
        return "OTA 与自定义 APK 推装"
    }

    private var adbDetailText: String {
        if let info = store.connectedDeviceInfo {
            let targetLabel = store.selectedUserId == AppSessionStore.defaultUserSentinel
                ? "默认空间"
                : "user \(store.selectedUserId)"
            return "\(info.manufacturer) \(info.model) · Android \(info.androidVersion) · \(targetLabel)"
        }
        return "连接车机热点后支持一键推送自定义 APK 与多屏管理"
    }

    private var adbBadgeText: String {
        switch store.connectionState {
        case .connected: return "已连接"
        case .connecting: return "连接中"
        case .failed: return "连接失败"
        case .disconnected: return "未连接"
        }
    }
}

private extension Color {
    static let slateAccent = Color(red: 0.34, green: 0.42, blue: 0.56)
}

// MARK: - Unified Aurora Cockpit Hero Card

private struct DashboardCockpitHeroCard: View {
    @ObservedObject var store: AppSessionStore
    @ObservedObject var control: VehicleControlClient
    let onOpenVehicleInfo: () -> Void
    let onOpenInstaller: () -> Void
    let onScan: () -> Void
    let onRequestUnbind: () -> Void

    var body: some View {
        let hasTelemetry = control.telemetryMetrics.totalRangeKm != nil
            || control.telemetryMetrics.evRangeKm != nil
            || control.telemetryMetrics.batterySocPct != nil
        let alerts = control.alertThresholds.evaluateAlerts(
            metrics: control.telemetryMetrics,
            tires: control.vehicleTelemetry.tires
        )

        ZStack(alignment: .topTrailing) {
            // Subtle aurora ambient glow orbs
            Circle()
                .fill(AuroraPalette.cyan.opacity(0.22))
                .frame(width: 180, height: 180)
                .blur(radius: 48)
                .offset(x: 45, y: -55)

            Circle()
                .fill(AuroraPalette.electricBlue.opacity(0.18))
                .frame(width: 150, height: 150)
                .blur(radius: 44)
                .offset(x: -110, y: 110)

            VStack(alignment: .leading, spacing: 14) {
                // Top brand & vehicle header
                HStack(alignment: .center, spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Color.white.opacity(0.12))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .stroke(AuroraPalette.cyan.opacity(0.45), lineWidth: 1)
                            )
                            .frame(width: 46, height: 46)
                        Image(systemName: store.boundVehicle == nil ? "car.badge.gearshape" : "car.fill")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(AuroraPalette.cyan)
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 7) {
                            Text(store.boundVehicle?.vehicleName ?? "领驭 900 智能座舱")
                                .font(.title3.weight(.bold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            if store.boundVehicle != nil {
                                AuroraStatusPill(
                                    text: control.phase.isReady ? "实时在线" : "已绑定",
                                    tint: control.phase.isReady ? AuroraPalette.emerald : AuroraPalette.cyan,
                                    darkSurface: true
                                )
                            }
                        }

                        if let vehicle = store.boundVehicle {
                            Text(vehicle.lightboxVersion.isEmpty
                                 ? "绑定 ID · \(vehicle.bindingId.prefix(10))…"
                                 : "车机服务 v\(vehicle.lightboxVersion) · LynkPulse")
                                .font(.caption2.monospaced())
                                .foregroundStyle(.white.opacity(0.68))
                        } else {
                            Text("扫描车机绑定二维码，解锁旗舰车况、远程看车与灯语创作")
                                .font(.caption2)
                                .foregroundStyle(.white.opacity(0.72))
                        }
                    }

                    Spacer(minLength: 4)

                    if store.boundVehicles.count > 1 {
                        Menu {
                            ForEach(store.boundVehicles) { vehicle in
                                Button {
                                    store.selectBoundVehicle(vehicle)
                                } label: {
                                    if vehicle.bindingId == store.boundVehicle?.bindingId {
                                        Label(vehicle.vehicleName, systemImage: "checkmark")
                                    } else {
                                        Text(vehicle.vehicleName)
                                    }
                                }
                            }
                        } label: {
                            Image(systemName: "arrow.left.arrow.right.circle.fill")
                                .font(.title3)
                                .foregroundStyle(.white.opacity(0.82))
                        }
                    }
                }

                AuroraLightbarAccent()

                // Embedded Dual-Segment EV + Fuel Range & Energy readout
                if store.boundVehicle != nil && hasTelemetry {
                    Button(action: onOpenVehicleInfo) {
                        VStack(alignment: .leading, spacing: 12) {
                            let evKm = max(0, control.telemetryMetrics.evRangeKm ?? 0)
                            let fuelKm = max(0, control.telemetryMetrics.fuelRangeKm ?? 0)
                            let totalKm = max(evKm + fuelKm, control.telemetryMetrics.totalRangeKm ?? 0)
                            let evShare = totalKm > 0 ? min(1.0, max(0.0, evKm / totalKm)) : 0.0

                            HStack(alignment: .bottom) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(totalKm > 0 ? "综合续航里程" : "当前表显电量")
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(.white.opacity(0.70))
                                    Text(control.vehicleTelemetry.totalRangeKm
                                         ?? control.vehicleTelemetry.evRangeKm
                                         ?? control.vehicleTelemetry.batteryPercent
                                         ?? "--")
                                        .font(.system(size: 32, weight: .bold, design: .rounded).monospacedDigit())
                                        .foregroundStyle(.white)
                                }
                                Spacer()
                                VStack(alignment: .trailing, spacing: 4) {
                                    if let gear = control.vehicleTelemetry.gear {
                                        Text(gear)
                                            .font(.caption.weight(.bold))
                                            .padding(.horizontal, 9)
                                            .padding(.vertical, 3)
                                            .background(Color.white.opacity(0.16), in: Capsule())
                                            .foregroundStyle(.white)
                                    }
                                    if let odo = control.vehicleTelemetry.odometerKm {
                                        Text("总里程 \(odo)")
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(.white.opacity(0.72))
                                    }
                                }
                            }

                            if totalKm > 0 {
                                VStack(spacing: 5) {
                                    GeometryReader { geo in
                                        let w = max(1, geo.size.width)
                                        HStack(spacing: 3) {
                                            if evKm > 0 {
                                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                                    .fill(AuroraPalette.evGradient)
                                                    .frame(width: max(8, w * CGFloat(evShare)))
                                            }
                                            if fuelKm > 0 {
                                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                                    .fill(AuroraPalette.fuelGradient)
                                            }
                                        }
                                    }
                                    .frame(height: 7)
                                    .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 4))

                                    HStack {
                                        if let ev = control.vehicleTelemetry.evRangeKm {
                                            Label("纯电 \(ev)", systemImage: "bolt.fill")
                                                .font(.caption2.monospacedDigit().weight(.semibold))
                                                .foregroundStyle(AuroraPalette.cyan)
                                        }
                                        Spacer()
                                        if let fuel = control.vehicleTelemetry.fuelRangeKm {
                                            Label("燃油 \(fuel)", systemImage: "fuelpump.fill")
                                                .font(.caption2.monospacedDigit().weight(.semibold))
                                                .foregroundStyle(AuroraPalette.amber)
                                        }
                                    }
                                }
                            }

                            // Micro telemetry chips
                            HStack(spacing: 8) {
                                if let soc = control.vehicleTelemetry.batteryPercent {
                                    heroMiniChip(icon: "battery.100.bolt", label: "电量", value: soc, tint: AuroraPalette.emerald)
                                }
                                if let fuel = control.vehicleTelemetry.fuelLevel {
                                    heroMiniChip(icon: "fuelpump.fill", label: "油量", value: fuel, tint: AuroraPalette.amber)
                                }
                                if let cabin = control.vehicleTelemetry.cabinTemp {
                                    heroMiniChip(icon: "thermometer.medium", label: "车内", value: cabin, tint: AuroraPalette.cyan)
                                }
                            }

                            HStack {
                                if let firstAlert = alerts.first {
                                    Label("\(firstAlert.title)（共 \(alerts.count) 项）", systemImage: "exclamationmark.triangle.fill")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(AuroraPalette.gold)
                                } else {
                                    Label(
                                        control.isShowingCachedTelemetry ? "显示最近缓存 · 点击查看详情与刷新" : "点击查看四轮胎压、油电占比与趋势图表",
                                        systemImage: "chart.xyaxis.line"
                                    )
                                    .font(.caption2)
                                    .foregroundStyle(.white.opacity(0.75))
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(.white.opacity(0.65))
                            }
                        }
                        .padding(12)
                        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(Color.white.opacity(0.12), lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }

                // OTA update notice banner
                if let vehicle = store.boundVehicle, vehicle.lightboxUpdateAvailable {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.up.circle.fill")
                            .foregroundStyle(AuroraPalette.amber)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("车机端有可用更新 v\(vehicle.lightboxLatestVersion)")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                            if !vehicle.lightboxLatestNotes.isEmpty {
                                Text(vehicle.lightboxLatestNotes)
                                    .font(.caption2)
                                    .foregroundStyle(.white.opacity(0.72))
                                    .lineLimit(1)
                            }
                        }
                        Spacer()
                        Button("去更新", action: onOpenInstaller)
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(AuroraPalette.amber, in: Capsule())
                            .foregroundStyle(.black)
                    }
                    .padding(10)
                    .background(AuroraPalette.amber.opacity(0.16), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                if let msg = store.vehicleBindingStatus {
                    Text(msg)
                        .font(.caption2)
                        .foregroundStyle(store.vehicleBindingError ? Color.red.opacity(0.95) : .white.opacity(0.75))
                }

                // Bottom frosted action bar
                HStack(spacing: 10) {
                    if store.boundVehicle != nil {
                        Button {
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                            store.syncBoundVehicleStatus()
                            if control.phase.isReady {
                                control.requestVehicleInfoStatus()
                            }
                        } label: {
                            HStack(spacing: 6) {
                                if store.isSyncingVehicle {
                                    ProgressView()
                                        .controlSize(.small)
                                        .tint(.white)
                                } else {
                                    Image(systemName: "arrow.clockwise")
                                }
                                Text("同步车况")
                                    .font(.subheadline.weight(.semibold))
                            }
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(AuroraPalette.buttonGradient, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .disabled(store.isSyncingVehicle)

                        Button(action: onScan) {
                            Image(systemName: "qrcode.viewfinder")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                                .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }

                        Button(action: onRequestUnbind) {
                            Image(systemName: "link.badge.minus")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Color.red.opacity(0.9))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                                .background(Color.red.opacity(0.18), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                    } else {
                        Button(action: onScan) {
                            HStack(spacing: 6) {
                                if store.isSyncingVehicle {
                                    ProgressView().tint(.white)
                                } else {
                                    Image(systemName: "qrcode.viewfinder")
                                }
                                Text(store.isSyncingVehicle ? "正在绑定…" : "扫码绑定车辆 / 记录仪")
                                    .font(.subheadline.weight(.semibold))
                            }
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .background(AuroraPalette.buttonGradient, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .disabled(store.isSyncingVehicle)

                        Button {
                            store.fetchBoundVehiclesFromCloud()
                        } label: {
                            Label("云端恢复", systemImage: "icloud.and.arrow.down")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 11)
                                .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .disabled(store.isSyncingVehicle)
                    }
                }
            }
            .padding(18)
        }
        .background(AuroraPalette.heroGradient, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(
                    LinearGradient(
                        colors: [AuroraPalette.cyan.opacity(0.45), Color.white.opacity(0.10)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.1
                )
        )
        .shadow(color: AuroraPalette.cyan.opacity(0.16), radius: 14, x: 0, y: 6)
    }

    private func heroMiniChip(icon: String, label: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(tint)
                Text(label)
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.68))
            }
            Text(value)
                .font(.system(.caption, design: .rounded).monospacedDigit().weight(.bold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

// MARK: - Aurora Quick Action Cards

private struct VehicleInfoQuickCard: View {
    @ObservedObject var control: VehicleControlClient
    let isBound: Bool
    let action: () -> Void

    var body: some View {
        AuroraActionCard(
            title: "车辆信息",
            subtitle: control.vehicleTelemetry.compactSummary
                ?? (isBound ? "续航、胎压、油电占比与趋势" : "绑定车辆后可用"),
            systemImage: "gauge.with.dots.needle.67percent",
            colors: [AuroraPalette.emerald, AuroraPalette.cyan],
            action: action
        )
    }
}

private struct AuroraActionCard: View {
    let title: String
    let subtitle: String
    let systemImage: String
    let colors: [Color]
    let action: () -> Void

    var body: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            VStack(alignment: .leading, spacing: 11) {
                HStack {
                    AuroraIconBadge(systemImage: systemImage, colors: colors, size: 40, cornerRadius: 12)
                    Spacer()
                    Image(systemName: "arrow.up.right")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary.opacity(0.55))
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 112, alignment: .topLeading)
            .padding(14)
            .auroraCard(cornerRadius: 18, accent: colors.first)
        }
        .buttonStyle(.plain)
    }
}
