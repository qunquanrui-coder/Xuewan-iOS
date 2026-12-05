import Charts
import SwiftUI
import UIKit

struct VehicleInfoView: View {
    @ObservedObject var store: AppSessionStore
    @ObservedObject var control: VehicleControlClient

    @State private var searchText = ""
    @State private var autoRefreshEnabled = false
    @State private var showEngineeringSection = false
    @State private var copiedRawHint = false
    @State private var showThresholdSheet = false
    @State private var selectedTrendTab = 0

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

    private var activeAlerts: [VehicleTelemetryAlertItem] {
        control.alertThresholds.evaluateAlerts(
            metrics: control.telemetryMetrics,
            tires: control.vehicleTelemetry.tires
        )
    }

    var body: some View {
        List {
            if let vehicle = store.boundVehicle {
                statusHeaderSection(vehicle: vehicle)

                if !control.vehicleTelemetry.isEmpty {
                    if !isSearching {
                        if !activeAlerts.isEmpty {
                            activeAlertsSection(alerts: activeAlerts)
                        }

                        flagshipEnergyBannerSection(
                            snapshot: control.vehicleTelemetry,
                            metrics: control.telemetryMetrics
                        )

                        heroHighlightsSection(
                            snapshot: control.vehicleTelemetry,
                            metrics: control.telemetryMetrics
                        )

                        if control.vehicleTelemetry.tires.contains(where: \.hasData) {
                            tirePressureSection(
                                tires: control.vehicleTelemetry.tires,
                                metrics: control.telemetryMetrics
                            )
                        }

                        if let share = control.telemetryMetrics.powertrainShare {
                            powertrainShareSection(share: share)
                        }

                        if !control.telemetryHistory.isEmpty {
                            telemetryTrendsSection(records: control.telemetryHistory)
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
                                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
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
                        }
                    }
                } else {
                    Section {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(control.phase.isReady
                                 ? "车控通道已连上，正在等待车机回报电量、续航、油量、里程与胎压等实时数据…"
                                 : "点击上方「连接并读取车辆信息」或下拉刷新即可获取电量、纯电/综合续航、剩余油量、累计里程、四轮胎压与空调状态。")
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
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showThresholdSheet = true
                } label: {
                    Label("提醒阈值", systemImage: activeAlerts.isEmpty ? "bell.badge" : "bell.badge.fill")
                        .foregroundStyle(activeAlerts.isEmpty ? Color.teal : Color.orange)
                }
            }
        }
        .sheet(isPresented: $showThresholdSheet) {
            VehicleAlertThresholdSheet(thresholds: $control.alertThresholds)
        }
        .refreshable {
            guard let vehicle = store.boundVehicle else { return }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            if control.phase.isReady && control.connectedBindingId == vehicle.bindingId {
                control.requestVehicleInfoStatus()
            } else {
                store.connectVehicleControl()
            }
            try? await Task.sleep(nanoseconds: 600_000_000)
        }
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
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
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
            Text("支持下拉刷新。点击右上角铃铛可自定义胎压、12V 电瓶与低续航提醒阈值。")
        }
    }

    // MARK: - Custom Threshold Alerts Banner

    private func activeAlertsSection(alerts: [VehicleTelemetryAlertItem]) -> some View {
        Section {
            ForEach(alerts) { alert in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: alert.severity == .critical ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(alert.severity == .critical ? Color.red : Color.orange)
                        .font(.subheadline)
                        .padding(.top, 1)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(alert.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(alert.severity == .critical ? Color.red : Color.orange)
                        Text(alert.detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 2)
            }
        } header: {
            Label("车况提醒（\(alerts.count)）", systemImage: "bell.badge.fill")
                .foregroundStyle(.orange)
        }
    }

    // MARK: - Flagship Dual-Segment EV + Fuel Energy Banner

    private func flagshipEnergyBannerSection(
        snapshot: VehicleTelemetrySnapshot,
        metrics: VehicleTelemetryNumericMetrics
    ) -> some View {
        let hasEnergyBanner = metrics.totalRangeKm != nil || metrics.evRangeKm != nil || metrics.batterySocPct != nil || metrics.fuelPct != nil
        return Group {
            if hasEnergyBanner {
                Section {
                    VehicleDualEnergyCard(snapshot: snapshot, metrics: metrics, thresholds: control.alertThresholds)
                        .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                        .listRowBackground(Color.clear)
                }
            }
        }
    }

    // MARK: - Hero KPI Grid

    private func heroHighlightsSection(
        snapshot: VehicleTelemetrySnapshot,
        metrics: VehicleTelemetryNumericMetrics
    ) -> some View {
        let cards = buildHeroCards(snapshot, metrics: metrics)
        return Group {
            if !cards.isEmpty {
                Section("核心车况速览") {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                        ForEach(cards) { card in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 5) {
                                    Image(systemName: card.icon)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(card.isAlert ? Color.orange : card.accent)
                                    Text(card.title)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Spacer(minLength: 0)
                                    if card.isAlert {
                                        Image(systemName: "exclamationmark.circle.fill")
                                            .font(.caption2)
                                            .foregroundStyle(.orange)
                                    }
                                }
                                Text(card.value)
                                    .font(.system(.headline, design: .rounded).monospacedDigit().weight(.bold))
                                    .foregroundStyle(card.isAlert ? Color.orange : Color.primary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.75)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .background(
                                card.isAlert ? Color.orange.opacity(0.10) : Color(.tertiarySystemGroupedBackground),
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .stroke(card.isAlert ? Color.orange.opacity(0.45) : Color.primary.opacity(0.05), lineWidth: 1)
                            )
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
    }

    // MARK: - Four-Wheel Visual Car Diagram

    private func tirePressureSection(
        tires: [VehicleTireReading],
        metrics: VehicleTelemetryNumericMetrics
    ) -> some View {
        let fl = tires.first(where: { $0.id == "fl" }) ?? tires.first
        let fr = tires.first(where: { $0.id == "fr" }) ?? (tires.count > 1 ? tires[1] : nil)
        let rl = tires.first(where: { $0.id == "rl" }) ?? (tires.count > 2 ? tires[2] : nil)
        let rr = tires.first(where: { $0.id == "rr" }) ?? (tires.count > 3 ? tires[3] : nil)

        let flSev = control.alertThresholds.tireSeverity(pressureBar: metrics.tirePressuresBar["fl"], rawStatus: fl?.status)
        let frSev = control.alertThresholds.tireSeverity(pressureBar: metrics.tirePressuresBar["fr"], rawStatus: fr?.status)
        let rlSev = control.alertThresholds.tireSeverity(pressureBar: metrics.tirePressuresBar["rl"], rawStatus: rl?.status)
        let rrSev = control.alertThresholds.tireSeverity(pressureBar: metrics.tirePressuresBar["rr"], rawStatus: rr?.status)

        return Section("四轮胎压与胎温") {
            VStack(spacing: 10) {
                HStack(alignment: .center, spacing: 10) {
                    VStack(spacing: 14) {
                        if let fl { tireCalloutCard(fl, severity: flSev, align: .leading) }
                        if let rl { tireCalloutCard(rl, severity: rlSev, align: .leading) }
                    }
                    .frame(maxWidth: .infinity)

                    Lynk900TopDownSilhouette(
                        flSeverity: flSev,
                        frSeverity: frSev,
                        rlSeverity: rlSev,
                        rrSeverity: rrSev
                    )

                    VStack(spacing: 14) {
                        if let fr { tireCalloutCard(fr, severity: frSev, align: .trailing) }
                        if let rr { tireCalloutCard(rr, severity: rrSev, align: .trailing) }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(.vertical, 6)
        }
    }

    private func tireCalloutCard(
        _ tire: VehicleTireReading,
        severity: TelemetryAlertSeverity,
        align: HorizontalAlignment
    ) -> some View {
        let accent: Color = {
            switch severity {
            case .normal: return .teal
            case .warning: return .orange
            case .critical: return .red
            }
        }()
        return VStack(alignment: align, spacing: 3) {
            Text(tire.positionTitle)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(tire.pressure ?? "--")
                .font(.system(.caption, design: .rounded).monospacedDigit().weight(.bold))
                .foregroundStyle(severity == .normal ? Color.primary : accent)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
            if let temp = tire.temperature {
                Text("胎温 \(temp)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            if let status = tire.status {
                Text(severity == .warning && status == "正常" ? "偏离阈值" : status)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(accent)
            }
        }
        .frame(maxWidth: .infinity, alignment: align == .leading ? .leading : .trailing)
        .padding(9)
        .background(
            (severity == .normal ? Color(.tertiarySystemGroupedBackground) : accent.opacity(0.11)),
            in: RoundedRectangle(cornerRadius: 11, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .stroke(severity == .normal ? Color.primary.opacity(0.05) : accent.opacity(0.45), lineWidth: 1)
        )
    }

    // MARK: - EV vs Engine Mileage Share Card

    private func powertrainShareSection(share: VehiclePowertrainShare) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("纯电出行占比")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(share.evPercentText)
                            .font(.system(.title2, design: .rounded).monospacedDigit().weight(.bold))
                            .foregroundStyle(.teal)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("燃油占比 \(share.enginePercentText)")
                            .font(.caption.monospacedDigit().weight(.medium))
                            .foregroundStyle(.orange)
                        Text(String(format: "合计 %.0f km", share.combinedKm))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }

                GeometryReader { geo in
                    let totalW = max(1, geo.size.width)
                    let evW = max(6, totalW * CGFloat(share.evRatio))
                    HStack(spacing: 3) {
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(LinearGradient(colors: [.teal, .cyan], startPoint: .leading, endPoint: .trailing))
                            .frame(width: min(totalW - 6, evW))
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(LinearGradient(colors: [.orange, .yellow], startPoint: .leading, endPoint: .trailing))
                    }
                }
                .frame(height: 10)

                HStack {
                    Label(String(format: "纯电 %.0f km", share.evTotalKm), systemImage: "bolt.fill")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.teal)
                    Spacer()
                    Label(String(format: "燃油 %.0f km", share.engineTotalKm), systemImage: "fuelpump.fill")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.orange)
                }
            }
            .padding(.vertical, 4)
        } header: {
            Label("油电出行分析", systemImage: "chart.pie.fill")
        }
    }

    // MARK: - Local Daily Trends (Swift Charts)

    private func telemetryTrendsSection(records: [VehicleTelemetryDailyRecord]) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 12) {
                Picker("趋势指标", selection: $selectedTrendTab) {
                    Text("12V 健康").tag(0)
                    Text("电芯压差").tag(1)
                    Text("累计里程").tag(2)
                }
                .pickerStyle(.segmented)

                trendChartContent(records: records)
                    .frame(height: 165)

                if records.count < 2 {
                    Text("已自动记录今日车况快照（\(records.last?.day ?? "--")），后续每天同步将自动绘制多日健康趋势折线。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else {
                    Text("已本地归档 \(records.count) 天记录（\(records.first?.day ?? "") ~ \(records.last?.day ?? "")），仅保存在本机，不上传云端。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 4)
        } header: {
            Label("车况长期趋势", systemImage: "chart.xyaxis.line")
        }
    }

    @ViewBuilder
    private func trendChartContent(records: [VehicleTelemetryDailyRecord]) -> some View {
        let slice = Array(records.suffix(30))
        if selectedTrendTab == 0 {
            let points = slice.compactMap { rec -> (day: String, val: Double)? in
                guard let v = rec.lowVoltageSohPct else { return nil }
                return (shortDay(rec.day), v)
            }
            if points.isEmpty {
                emptyChartPlaceholder("暂未采集到 12V 小电瓶健康度数据")
            } else {
                Chart(points, id: \.day) { item in
                    AreaMark(
                        x: .value("日期", item.day),
                        y: .value("健康度", item.val)
                    )
                    .foregroundStyle(LinearGradient(colors: [.green.opacity(0.28), .clear], startPoint: .top, endPoint: .bottom))
                    LineMark(
                        x: .value("日期", item.day),
                        y: .value("健康度", item.val)
                    )
                    .foregroundStyle(.green)
                    .interpolationMethod(.catmullRom)
                    PointMark(
                        x: .value("日期", item.day),
                        y: .value("健康度", item.val)
                    )
                    .foregroundStyle(.green)
                }
                .chartYScale(domain: .automatic(includesZero: false))
                .chartYAxisLabel("%")
            }
        } else if selectedTrendTab == 1 {
            let points = slice.compactMap { rec -> (day: String, val: Double)? in
                guard let v = rec.cellDeltaMv else { return nil }
                return (shortDay(rec.day), v)
            }
            if points.isEmpty {
                emptyChartPlaceholder("暂未采集到高压电芯压差数据")
            } else {
                Chart(points, id: \.day) { item in
                    AreaMark(
                        x: .value("日期", item.day),
                        y: .value("压差", item.val)
                    )
                    .foregroundStyle(LinearGradient(colors: [.teal.opacity(0.28), .clear], startPoint: .top, endPoint: .bottom))
                    LineMark(
                        x: .value("日期", item.day),
                        y: .value("压差", item.val)
                    )
                    .foregroundStyle(.teal)
                    .interpolationMethod(.catmullRom)
                    PointMark(
                        x: .value("日期", item.day),
                        y: .value("压差", item.val)
                    )
                    .foregroundStyle(.teal)
                }
                .chartYScale(domain: .automatic(includesZero: false))
                .chartYAxisLabel("mV")
            }
        } else {
            let points = slice.compactMap { rec -> (day: String, val: Double)? in
                guard let v = rec.odometerKm else { return nil }
                return (shortDay(rec.day), v)
            }
            if points.isEmpty {
                emptyChartPlaceholder("暂未采集到累计里程数据")
            } else {
                Chart(points, id: \.day) { item in
                    BarMark(
                        x: .value("日期", item.day),
                        y: .value("里程", item.val)
                    )
                    .foregroundStyle(LinearGradient(colors: [.indigo, .teal], startPoint: .bottom, endPoint: .top))
                    .cornerRadius(4)
                }
                .chartYScale(domain: .automatic(includesZero: false))
                .chartYAxisLabel("km")
            }
        }
    }

    private func emptyChartPlaceholder(_ message: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: "chart.line.uptrend.xyaxis")
                .font(.title2)
                .foregroundStyle(.secondary.opacity(0.6))
            Text(message)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func shortDay(_ yyyyMMdd: String) -> String {
        if yyyyMMdd.count >= 10 {
            return String(yyyyMMdd.suffix(5))
        }
        return yyyyMMdd
    }

    // MARK: - Helpers

    private struct HeroMetricCard: Identifiable {
        let id: String
        let title: String
        let value: String
        let icon: String
        let accent: Color
        let isAlert: Bool
    }

    private func buildHeroCards(
        _ s: VehicleTelemetrySnapshot,
        metrics: VehicleTelemetryNumericMetrics
    ) -> [HeroMetricCard] {
        var list: [HeroMetricCard] = []
        if let v = s.odometerKm {
            list.append(.init(id: "odo", title: "累计里程", value: v, icon: "speedometer", accent: .indigo, isAlert: false))
        }
        if let v = s.chargingState {
            list.append(.init(id: "charge", title: "充电状态", value: v, icon: "bolt.fill", accent: .green, isAlert: false))
        }
        if let v = s.gear {
            list.append(.init(id: "gear", title: "当前挡位", value: v, icon: "gearshape.2.fill", accent: .purple, isAlert: false))
        }
        if let v = s.driveMode {
            list.append(.init(id: "drive_mode", title: "驾驶模式", value: v, icon: "steeringwheel", accent: .blue, isAlert: false))
        }
        if let v = s.cabinTemp {
            list.append(.init(id: "cabin", title: "车内温度", value: v, icon: "thermometer.medium", accent: .cyan, isAlert: false))
        }
        if let v = s.outsideTemp {
            list.append(.init(id: "outside", title: "车外温度", value: v, icon: "cloud.sun.fill", accent: .mint, isAlert: false))
        }
        if let v = s.suspensionHeight {
            list.append(.init(id: "susp", title: "空气悬架", value: v, icon: "arrow.up.and.down.circle", accent: .pink, isAlert: false))
        }
        if let v = s.lowVoltageV {
            list.append(.init(
                id: "lv",
                title: "12V 小电瓶",
                value: v,
                icon: "battery.100",
                accent: .yellow,
                isAlert: control.alertThresholds.isLowVoltageAlert(metrics.lowVoltageV)
            ))
        }
        return list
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

// MARK: - Reusable Flagship Dual-Energy Hero Banner (Shared by VehicleInfoView & DashboardView)

struct VehicleDualEnergyCard: View {
    let snapshot: VehicleTelemetrySnapshot
    let metrics: VehicleTelemetryNumericMetrics
    let thresholds: VehicleAlertThresholds

    var body: some View {
        let evKm = max(0, metrics.evRangeKm ?? 0)
        let fuelKm = max(0, metrics.fuelRangeKm ?? 0)
        let totalKm = max(evKm + fuelKm, metrics.totalRangeKm ?? 0)
        let evShare = totalKm > 0 ? min(1.0, max(0.0, evKm / totalKm)) : 0.0
        let evLow = thresholds.isLowEvRangeAlert(metrics.evRangeKm)
        let fuelLow = thresholds.isLowFuelAlert(metrics.fuelPct)

        ZStack(alignment: .topTrailing) {
            Circle()
                .fill(AuroraPalette.cyan.opacity(0.22))
                .frame(width: 160, height: 160)
                .blur(radius: 44)
                .offset(x: 40, y: -45)

            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 2) {
                        let hasRange = snapshot.totalRangeKm != nil || snapshot.evRangeKm != nil
                        Text(hasRange ? "综合续航里程" : "当前表显电量")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.white.opacity(0.75))
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text(snapshot.totalRangeKm ?? snapshot.evRangeKm ?? snapshot.batteryPercent ?? "--")
                                .font(.system(size: 32, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(.white)
                        }
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 4) {
                        if let gear = snapshot.gear {
                            Text(gear)
                                .font(.caption.weight(.bold))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 3)
                                .background(Color.white.opacity(0.18), in: Capsule())
                                .foregroundStyle(.white)
                        }
                        if let odo = snapshot.odometerKm {
                            Text("总里程 \(odo)")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.white.opacity(0.75))
                        }
                    }
                }

                AuroraLightbarAccent()

                // Dual-segment EV (teal) + Fuel (orange) range bar
                if totalKm > 0 {
                    VStack(spacing: 6) {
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
                        .frame(height: 8)
                        .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 4))

                        HStack {
                            if let evText = snapshot.evRangeKm {
                                HStack(spacing: 4) {
                                    Circle().fill(AuroraPalette.cyan).frame(width: 7, height: 7)
                                    Text("纯电 \(evText)")
                                        .font(.caption.monospacedDigit().weight(.semibold))
                                        .foregroundStyle(evLow ? Color.yellow : Color.white)
                                }
                            }
                            Spacer()
                            if let fuelText = snapshot.fuelRangeKm {
                                HStack(spacing: 4) {
                                    Circle().fill(AuroraPalette.amber).frame(width: 7, height: 7)
                                    Text("燃油 \(fuelText)")
                                        .font(.caption.monospacedDigit().weight(.semibold))
                                        .foregroundStyle(.white.opacity(0.92))
                                }
                            }
                        }
                    }
                }

                // Battery SOC % + Remaining Fuel % / L progress pills
                HStack(spacing: 10) {
                    if let socText = snapshot.batteryPercent {
                        energyMiniGauge(
                            icon: "battery.100.bolt",
                            title: "表显电量",
                            value: socText,
                            progress: min(1, max(0, (metrics.batterySocPct ?? 0) / 100.0)),
                            tint: AuroraPalette.emerald,
                            isAlert: false
                        )
                    }
                    if let fuelText = snapshot.fuelLevel {
                        energyMiniGauge(
                            icon: "fuelpump.fill",
                            title: "剩余油量",
                            value: fuelText,
                            progress: min(1, max(0, (metrics.fuelPct ?? 0) / 100.0)),
                            tint: fuelLow ? .yellow : AuroraPalette.amber,
                            isAlert: fuelLow
                        )
                    }
                }
            }
            .padding(16)
        }
        .background(AuroraPalette.heroGradient, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(
                    LinearGradient(
                        colors: [AuroraPalette.cyan.opacity(0.45), Color.white.opacity(0.10)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.1
                )
        )
        .shadow(color: AuroraPalette.cyan.opacity(0.14), radius: 12, x: 0, y: 5)
    }

    private func energyMiniGauge(
        icon: String,
        title: String,
        value: String,
        progress: Double,
        tint: Color,
        isAlert: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(tint)
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.75))
                Spacer(minLength: 0)
                Text(value)
                    .font(.system(.caption, design: .rounded).monospacedDigit().weight(.bold))
                    .foregroundStyle(isAlert ? Color.yellow : Color.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.16))
                    Capsule().fill(tint)
                        .frame(width: max(4, geo.size.width * CGFloat(progress)))
                }
            }
            .frame(height: 5)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

// MARK: - Top-Down Lynk & Co 900 Vector Silhouette for Four-Wheel TPMS

private struct Lynk900TopDownSilhouette: View {
    let flSeverity: TelemetryAlertSeverity
    let frSeverity: TelemetryAlertSeverity
    let rlSeverity: TelemetryAlertSeverity
    let rrSeverity: TelemetryAlertSeverity

    var body: some View {
        VStack(spacing: 4) {
            Text("↑ 车头")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)

            ZStack {
                // Four wheel indicators outside the body contour
                VStack(spacing: 48) {
                    HStack(spacing: 62) {
                        wheelPill(flSeverity)
                        wheelPill(frSeverity)
                    }
                    HStack(spacing: 62) {
                        wheelPill(rlSeverity)
                        wheelPill(rrSeverity)
                    }
                }

                // SUV body contour
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color.teal.opacity(0.28), Color.blue.opacity(0.16)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 24, style: .continuous)
                            .stroke(Color.teal.opacity(0.65), lineWidth: 1.5)
                    )
                    .frame(width: 68, height: 138)

                // Front light bar, windshield, panoramic roof, tail light bar
                VStack(spacing: 7) {
                    Capsule()
                        .fill(Color.cyan.opacity(0.85))
                        .frame(width: 44, height: 3)
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.primary.opacity(0.16))
                        .frame(width: 48, height: 22)
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.primary.opacity(0.10))
                        .overlay(
                            Text("900")
                                .font(.system(size: 11, weight: .bold, design: .rounded))
                                .foregroundStyle(.teal)
                        )
                        .frame(width: 46, height: 42)
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(Color.primary.opacity(0.14))
                        .frame(width: 44, height: 14)
                    Capsule()
                        .fill(Color.red.opacity(0.75))
                        .frame(width: 46, height: 3)
                }
            }
            .frame(width: 82, height: 144)

            Text("车尾")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private func wheelPill(_ sev: TelemetryAlertSeverity) -> some View {
        let color: Color = {
            switch sev {
            case .normal: return .teal
            case .warning: return .orange
            case .critical: return .red
            }
        }()
        return RoundedRectangle(cornerRadius: 3, style: .continuous)
            .fill(color)
            .frame(width: 7, height: 26)
            .shadow(color: color.opacity(0.45), radius: sev == .normal ? 0 : 4)
    }
}

// MARK: - Custom Alert Thresholds Settings Sheet

private struct VehicleAlertThresholdSheet: View {
    @Binding var thresholds: VehicleAlertThresholds
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("启用本地车况异常提醒", isOn: $thresholds.enabled)
                } footer: {
                    Text("开启后，若胎压、12V 蓄电池电压、纯电续航或油量触发下方阈值，车辆信息页将自动高亮提醒。")
                }

                if thresholds.enabled {
                    Section("四轮胎压安全区间（bar）") {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("低胎压提醒阈值")
                                Spacer()
                                Text(String(format: "%.2f bar", thresholds.minTirePressureBar))
                                    .monospacedDigit()
                                    .foregroundStyle(.teal)
                            }
                            Slider(value: $thresholds.minTirePressureBar, in: 1.80...2.65, step: 0.05)
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("高胎压提醒阈值")
                                Spacer()
                                Text(String(format: "%.2f bar", thresholds.maxTirePressureBar))
                                    .monospacedDigit()
                                    .foregroundStyle(.teal)
                            }
                            Slider(value: $thresholds.maxTirePressureBar, in: 2.75...3.60, step: 0.05)
                        }
                    }

                    Section("蓄电池与能源提醒") {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("12V 小电瓶低电压阈值")
                                Spacer()
                                Text(String(format: "%.1f V", thresholds.minLowVoltageV))
                                    .monospacedDigit()
                                    .foregroundStyle(.teal)
                            }
                            Slider(value: $thresholds.minLowVoltageV, in: 11.0...13.0, step: 0.1)
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("纯电低续航提醒（0 为关闭）")
                                Spacer()
                                Text(thresholds.minEvRangeKm <= 0 ? "已关闭" : String(format: "%.0f km", thresholds.minEvRangeKm))
                                    .monospacedDigit()
                                    .foregroundStyle(.teal)
                            }
                            Slider(value: $thresholds.minEvRangeKm, in: 0...100, step: 5)
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("低油量提醒（0 为关闭）")
                                Spacer()
                                Text(thresholds.minFuelPct <= 0 ? "已关闭" : String(format: "%.0f%%", thresholds.minFuelPct))
                                    .monospacedDigit()
                                    .foregroundStyle(.teal)
                            }
                            Slider(value: $thresholds.minFuelPct, in: 0...40, step: 5)
                        }
                    }

                    Section {
                        Button("恢复默认推荐阈值") {
                            thresholds = .default
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        }
                    }
                }
            }
            .navigationTitle("车况提醒阈值")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}
