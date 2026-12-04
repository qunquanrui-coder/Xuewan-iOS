import SwiftUI
import UIKit

struct VehicleInfoView: View {
    @ObservedObject var store: AppSessionStore
    @ObservedObject var control: VehicleControlClient

    @State private var searchText = ""
    @State private var autoRefreshEnabled = false
    @State private var showEngineeringSection = false
    @State private var copiedRawHint = false

    private static let timeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss"
        return df
    }()

    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: "zh_Hans_CN")
        f.unitsStyle = .short
        return f
    }()

    private var isSearching: Bool {
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var displayedPrimarySections: [VehicleTelemetrySection] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return control.vehicleTelemetry.primarySections }
        // When searching, search across all cleaned sections (both everyday & engineering)
        return control.vehicleTelemetry.sections.compactMap { section in
            if section.title.localizedCaseInsensitiveContains(q) {
                return section
            }
            let matched = section.metrics.filter {
                $0.label.localizedCaseInsensitiveContains(q)
                    || $0.value.localizedCaseInsensitiveContains(q)
                    || $0.rawKey.localizedCaseInsensitiveContains(q)
            }
            guard !matched.isEmpty else { return nil }
            return VehicleTelemetrySection(id: section.id, title: section.title, systemImage: section.systemImage, metrics: matched)
        }
    }

    private var engineeringMetricCount: Int {
        control.vehicleTelemetry.engineeringSections.reduce(0) { $0 + $1.metrics.count }
    }

    var body: some View {
        List {
            if let vehicle = store.boundVehicle {
                statusHeaderSection(vehicle: vehicle)

                if !control.vehicleTelemetry.isEmpty {
                    if !isSearching {
                        heroHighlightsSection(snapshot: control.vehicleTelemetry)

                        if control.vehicleTelemetry.tires.contains(where: \.hasData) {
                            tirePressureSection(tires: control.vehicleTelemetry.tires)
                        }
                    }

                    ForEach(displayedPrimarySections) { section in
                        Section {
                            ForEach(section.metrics) { metric in
                                metricRow(metric)
                            }
                        } header: {
                            Label(section.title, systemImage: section.systemImage)
                        }
                    }

                    if !isSearching && (!control.vehicleTelemetry.engineeringSections.isEmpty || !control.vehicleState.isEmpty) {
                        Section {
                            DisclosureGroup(
                                "更多专业 / 工程参数（\(engineeringMetricCount) 项）",
                                isExpanded: $showEngineeringSection
                            ) {
                                ForEach(control.vehicleTelemetry.engineeringSections) { section in
                                    Text(section.title)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.teal)
                                        .padding(.top, 6)
                                    ForEach(section.metrics) { metric in
                                        metricRow(metric)
                                    }
                                }

                                if !control.vehicleState.isEmpty {
                                    Button {
                                        UIPasteboard.general.string = control.formattedRawTelemetryForDebug
                                        copiedRawHint = true
                                    } label: {
                                        Label(
                                            copiedRawHint ? "已复制原始车况字段（可直接粘贴反馈）" : "复制原始车况字段（排障用）",
                                            systemImage: copiedRawHint ? "checkmark.circle.fill" : "doc.on.doc"
                                        )
                                        .font(.caption)
                                    }
                                    .padding(.top, 6)
                                }
                            }
                            .font(.subheadline)
                        } footer: {
                            Text("已自动隐藏无效/未初始化传感器参数，并将电芯电压、绝缘阻值、热管理等维修工程项收起在此处。")
                        }
                    }
                } else {
                    Section {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(control.phase.isReady
                                 ? "车控通道已连上，正在等待车机回报电量、续航、油量、里程与胎压等实时数据…"
                                 : "点击上方「连接并读取车辆信息」即可获取电量、纯电/综合续航、剩余油量、累计里程、四轮胎压与空调状态。")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                    }
                }
            } else {
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        Label("尚未绑定车辆", systemImage: "car.badge.gearshape")
                            .font(.headline)
                        Text("请先在「首页」扫描车机 LIGHTBOX MAX 中的绑定二维码，绑定后即可远程查看车辆续航、油量、里程、电量与胎压状态。")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 8)
                }
            }
        }
        .navigationTitle("车辆信息")
        .searchable(text: $searchText, prompt: "搜索指标，如 续航、油量、里程、胎压")
        .onAppear {
            copiedRawHint = false
            if let vehicle = store.boundVehicle {
                control.loadCachedTelemetry(for: vehicle.bindingId)
                if control.phase == .idle {
                    store.connectVehicleControl()
                } else if control.phase.isReady && (control.vehicleTelemetry.isEmpty || control.isShowingCachedTelemetry) {
                    control.requestVehicleInfoStatus()
                }
            }
        }
        .task(id: autoRefreshEnabled) {
            guard autoRefreshEnabled else { return }
            while !Task.isCancelled && autoRefreshEnabled {
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                guard !Task.isCancelled, autoRefreshEnabled else { break }
                if let vehicle = store.boundVehicle,
                   control.phase.isReady,
                   control.connectedBindingId == vehicle.bindingId,
                   control.pendingCommandLabel == nil {
                    control.requestVehicleInfoStatus()
                }
            }
        }
    }

    private func metricRow(_ metric: VehicleTelemetryMetric) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(metric.label)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer()
            Text(metric.value)
                .font(.subheadline.monospacedDigit().weight(.medium))
                .multilineTextAlignment(.trailing)
        }
    }

    // MARK: - Header & Refresh Controls

    private func statusHeaderSection(vehicle: BoundVehicle) -> some View {
        Section {
            HStack(spacing: 12) {
                Circle()
                    .fill(phaseColor)
                    .frame(width: 11, height: 11)
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(vehicle.vehicleName) · \(control.phase.title)")
                        .font(.headline)
                    Text(control.statusDetail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if let updated = control.lastVehicleInfoUpdatedAt {
                        HStack(spacing: 6) {
                            Text("最近同步：\(Self.timeFormatter.string(from: updated))（\(Self.relativeFormatter.localizedString(for: updated, relativeTo: Date()))）")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(control.isShowingCachedTelemetry ? .orange : .teal)
                            if control.isShowingCachedTelemetry {
                                Text("离线缓存")
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Color.orange.opacity(0.16), in: Capsule())
                                    .foregroundStyle(.orange)
                            }
                        }
                    }
                }
                Spacer()
            }

            if let feedback = control.lastFeedback {
                Text(feedback)
                    .font(.caption)
                    .foregroundStyle(control.lastFeedbackIsError ? Color.red : Color.teal)
            }

            let isMatchedReady = control.phase.isReady && control.connectedBindingId == vehicle.bindingId
            HStack(spacing: 10) {
                Button {
                    if isMatchedReady {
                        control.requestVehicleInfoStatus()
                    } else {
                        store.connectVehicleControl()
                    }
                } label: {
                    HStack(spacing: 6) {
                        if control.pendingCommandLabel != nil || control.phase == .connecting {
                            ProgressView()
                                .tint(.white)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                        Text(isMatchedReady ? "刷新车辆信息" : "连接并读取车辆信息")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.teal)
                .disabled(control.pendingCommandLabel != nil)

                if control.phase != .idle {
                    Button(role: .destructive) {
                        control.disconnect()
                    } label: {
                        Text("断开")
                    }
                    .buttonStyle(.bordered)
                }
            }

            Toggle("页面打开时每 15 秒自动刷新车况", isOn: $autoRefreshEnabled)
                .font(.caption)
        } header: {
            Text("实时车辆状态")
        } footer: {
            Text("默认仅展示车主日常关注的核心指标，自动过滤无效占位参数。如刚上车或车机刚唤醒，可稍等 2 秒再点一次刷新。")
        }
    }

    // MARK: - Hero KPI Grid

    private func heroHighlightsSection(snapshot: VehicleTelemetrySnapshot) -> some View {
        let cards = buildHeroCards(snapshot)
        return Group {
            if !cards.isEmpty {
                Section("核心车况速览") {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                        ForEach(cards) { card in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 5) {
                                    Image(systemName: card.icon)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(card.accent)
                                    Text(card.title)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Text(card.value)
                                    .font(.headline.monospacedDigit().weight(.bold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.75)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
    }

    // MARK: - Four-Wheel Visual Car Diagram

    private func tirePressureSection(tires: [VehicleTireReading]) -> some View {
        let fl = tires.first(where: { $0.id == "fl" }) ?? tires.first
        let fr = tires.first(where: { $0.id == "fr" }) ?? (tires.count > 1 ? tires[1] : nil)
        let rl = tires.first(where: { $0.id == "rl" }) ?? (tires.count > 2 ? tires[2] : nil)
        let rr = tires.first(where: { $0.id == "rr" }) ?? (tires.count > 3 ? tires[3] : nil)

        return Section("四轮胎压与胎温") {
            VStack(spacing: 12) {
                HStack(alignment: .center, spacing: 10) {
                    VStack(spacing: 14) {
                        if let fl { tireCalloutCard(fl, align: .leading) }
                        if let rl { tireCalloutCard(rl, align: .leading) }
                    }
                    .frame(maxWidth: .infinity)

                    VStack(spacing: 4) {
                        Text("↑ 车头")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                        ZStack {
                            RoundedRectangle(cornerRadius: 24, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [Color.teal.opacity(0.22), Color.blue.opacity(0.14)],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                                        .stroke(Color.teal.opacity(0.55), lineWidth: 1.5)
                                )
                            VStack(spacing: 10) {
                                RoundedRectangle(cornerRadius: 8)
                                    .fill(Color.primary.opacity(0.14))
                                    .frame(width: 44, height: 22)
                                Text("900")
                                    .font(.caption2.monospacedDigit().weight(.bold))
                                    .foregroundStyle(.teal)
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(Color.primary.opacity(0.12))
                                    .frame(width: 40, height: 14)
                            }
                        }
                        .frame(width: 68, height: 132)
                        Text("车尾")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    VStack(spacing: 14) {
                        if let fr { tireCalloutCard(fr, align: .trailing) }
                        if let rr { tireCalloutCard(rr, align: .trailing) }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(.vertical, 6)
        }
    }

    private func tireCalloutCard(_ tire: VehicleTireReading, align: HorizontalAlignment) -> some View {
        let abnormal = isTireAbnormal(tire.status)
        return VStack(alignment: align, spacing: 3) {
            Text(tire.positionTitle)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(tire.pressure ?? "--")
                .font(.caption.monospacedDigit().weight(.bold))
                .foregroundStyle(abnormal ? Color.red : Color.primary)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
            if let temp = tire.temperature {
                Text("胎温 \(temp)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            if let status = tire.status {
                Text(status)
                    .font(.caption2)
                    .foregroundStyle(abnormal ? Color.red : Color.teal)
            }
        }
        .frame(maxWidth: .infinity, alignment: align == .leading ? .leading : .trailing)
        .padding(8)
        .background(
            (abnormal ? Color.red.opacity(0.10) : Color(.tertiarySystemGroupedBackground)),
            in: RoundedRectangle(cornerRadius: 10)
        )
    }

    // MARK: - Helpers

    private struct HeroMetricCard: Identifiable {
        let id: String
        let title: String
        let value: String
        let icon: String
        let accent: Color
    }

    private func buildHeroCards(_ s: VehicleTelemetrySnapshot) -> [HeroMetricCard] {
        var list: [HeroMetricCard] = []
        if let v = s.batteryPercent {
            list.append(.init(id: "soc", title: "表显电量", value: v, icon: "battery.100.bolt", accent: .green))
        }
        if let v = s.evRangeKm {
            list.append(.init(id: "ev_range", title: "纯电续航", value: v, icon: "bolt.car.fill", accent: .teal))
        }
        if let v = s.fuelRangeKm {
            list.append(.init(id: "fuel_range", title: "燃油续航", value: v, icon: "fuelpump.circle.fill", accent: .orange))
        }
        if let v = s.totalRangeKm {
            list.append(.init(id: "total_range", title: "综合续航", value: v, icon: "map.fill", accent: .blue))
        }
        if let v = s.fuelLevel {
            list.append(.init(id: "fuel", title: "剩余油量", value: v, icon: "fuelpump.fill", accent: .orange))
        }
        if let v = s.odometerKm {
            list.append(.init(id: "odo", title: "累计里程", value: v, icon: "speedometer", accent: .indigo))
        }
        if let v = s.chargingState {
            list.append(.init(id: "charge", title: "充电状态", value: v, icon: "bolt.fill", accent: .green))
        }
        if let v = s.gear {
            list.append(.init(id: "gear", title: "当前挡位", value: v, icon: "gearshape.2.fill", accent: .purple))
        }
        if let v = s.driveMode {
            list.append(.init(id: "drive_mode", title: "驾驶模式", value: v, icon: "steeringwheel", accent: .blue))
        }
        if let v = s.cabinTemp {
            list.append(.init(id: "cabin", title: "车内温度", value: v, icon: "thermometer.medium", accent: .cyan))
        }
        if let v = s.outsideTemp {
            list.append(.init(id: "outside", title: "车外温度", value: v, icon: "cloud.sun.fill", accent: .mint))
        }
        if let v = s.suspensionHeight {
            list.append(.init(id: "susp", title: "空气悬架", value: v, icon: "arrow.up.and.down.circle", accent: .pink))
        }
        if let v = s.lowVoltageV {
            list.append(.init(id: "lv", title: "12V 小电瓶", value: v, icon: "car.battery", accent: .yellow))
        }
        return list
    }

    private func isTireAbnormal(_ status: String?) -> Bool {
        guard let s = status?.lowercased(), !s.isEmpty else { return false }
        return s.contains("warn") || s.contains("alarm") || s.contains("low") || s.contains("high") || s.contains("异常") || s.contains("警")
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
