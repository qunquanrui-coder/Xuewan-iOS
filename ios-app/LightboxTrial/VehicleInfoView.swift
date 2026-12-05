import Charts
import Photos
import SwiftUI
import UIKit

struct VehicleInfoView: View {
    @ObservedObject var store: AppSessionStore
    @ObservedObject var control: VehicleControlClient
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @State private var searchText = ""
    @State private var autoRefreshEnabled = false
    @State private var showEngineeringSection = false
    @State private var copiedRawHint = false
    @State private var showThresholdSheet = false
    @State private var showPosterSheet = false
    @State private var selectedTrendTab = 0
    @State private var scrubbedDay: String? = nil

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

    private var heroGridColumns: [GridItem] {
        if horizontalSizeClass == .regular {
            return Array(repeating: GridItem(.flexible(), spacing: 10), count: 4)
        }
        return [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if let vehicle = store.boundVehicle {
                    statusHeaderCard(vehicle: vehicle)

                    if !control.vehicleTelemetry.isEmpty {
                        if !isSearching {
                            if !activeAlerts.isEmpty {
                                activeAlertsCard(alerts: activeAlerts)
                            }

                            flagshipEnergyBannerSection(
                                snapshot: control.vehicleTelemetry,
                                metrics: control.telemetryMetrics
                            )

                            heroHighlightsCard(
                                snapshot: control.vehicleTelemetry,
                                metrics: control.telemetryMetrics
                            )

                            if control.vehicleTelemetry.tires.contains(where: \.hasData) {
                                tirePressureCard(
                                    tires: control.vehicleTelemetry.tires,
                                    metrics: control.telemetryMetrics
                                )
                            }

                            if let share = control.telemetryMetrics.powertrainShare {
                                powertrainShareCard(share: share)
                            }

                            if !control.telemetryHistory.isEmpty {
                                telemetryTrendsCard(records: control.telemetryHistory)
                            }
                        }

                        ForEach(displayedPrimarySections) { section in
                            primaryMetricsCard(section)
                        }

                        if !isSearching && (!control.vehicleTelemetry.engineeringSections.isEmpty || !control.vehicleState.isEmpty) {
                            engineeringParametersCard
                        }
                    } else {
                        waitingTelemetryCard
                    }
                } else {
                    unboundVehicleCard
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 28)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("车辆信息")
        .searchable(text: $searchText, prompt: "搜索指标，如 续航、油量、里程、胎压")
        .toolbar {
            if store.boundVehicle != nil && !control.vehicleTelemetry.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        showPosterSheet = true
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                            .foregroundStyle(.teal)
                    }
                    .accessibilityLabel("生成车况分享海报")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showThresholdSheet = true
                } label: {
                    Image(systemName: activeAlerts.isEmpty ? "bell.badge" : "bell.badge.fill")
                        .foregroundStyle(activeAlerts.isEmpty ? Color.teal : Color.orange)
                }
                .accessibilityLabel("提醒阈值")
            }
        }
        .sheet(isPresented: $showThresholdSheet) {
            VehicleAlertThresholdSheet(thresholds: $control.alertThresholds)
        }
        .sheet(isPresented: $showPosterSheet) {
            if let vehicle = store.boundVehicle {
                VehiclePosterPreviewSheet(
                    vehicleName: vehicle.vehicleName,
                    snapshot: control.vehicleTelemetry,
                    metrics: control.telemetryMetrics,
                    thresholds: control.alertThresholds,
                    updatedAt: control.lastVehicleInfoUpdatedAt ?? Date()
                )
            }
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
        .onChange(of: selectedTrendTab) { _ in
            scrubbedDay = nil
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

    // MARK: - Header & Refresh Controls Card

    private func statusHeaderCard(vehicle: BoundVehicle) -> some View {
        let isMatchedReady = control.phase.isReady && control.connectedBindingId == vehicle.bindingId
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                AuroraIconBadge(
                    systemImage: "gauge.with.dots.needle.67percent",
                    colors: isMatchedReady ? [AuroraPalette.emerald, AuroraPalette.cyan] : [AuroraPalette.cyan, AuroraPalette.electricBlue],
                    size: 42,
                    cornerRadius: 12
                )
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(vehicle.vehicleName)
                            .font(.headline.weight(.bold))
                        AuroraStatusPill(text: control.phase.title, tint: phaseColor)
                    }
                    Text(control.statusDetail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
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
                                .controlSize(.small)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                        Text(isMatchedReady ? "刷新实时车况" : "连接并读取车况")
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(AuroraPalette.buttonGradient, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(control.pendingCommandLabel != nil)

                if control.phase != .idle {
                    Button(role: .destructive) {
                        control.disconnect()
                    } label: {
                        Text("断开")
                            .font(.subheadline.weight(.medium))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                    }
                    .buttonStyle(.bordered)
                }
            }

            Toggle("页面打开时每 15 秒自动同步车况", isOn: $autoRefreshEnabled)
                .font(.caption)
                .tint(.teal)
        }
        .padding(16)
        .auroraCard(cornerRadius: 18, accent: AuroraPalette.cyan)
    }

    // MARK: - Custom Threshold Alerts Card

    private func activeAlertsCard(alerts: [VehicleTelemetryAlertItem]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("车况异常提醒（\(alerts.count)）", systemImage: "bell.badge.fill")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.orange)
                Spacer()
                Button("调整阈值") {
                    showThresholdSheet = true
                }
                .font(.caption2.weight(.semibold))
            }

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
                    Spacer(minLength: 0)
                }
                .padding(10)
                .background(
                    (alert.severity == .critical ? Color.red : Color.orange).opacity(0.09),
                    in: RoundedRectangle(cornerRadius: 11, style: .continuous)
                )
            }
        }
        .padding(15)
        .auroraCard(cornerRadius: 18, accent: .orange)
    }

    // MARK: - Flagship Dual-Segment EV + Fuel Energy Banner

    @ViewBuilder
    private func flagshipEnergyBannerSection(
        snapshot: VehicleTelemetrySnapshot,
        metrics: VehicleTelemetryNumericMetrics
    ) -> some View {
        let hasEnergyBanner = metrics.totalRangeKm != nil || metrics.evRangeKm != nil || metrics.batterySocPct != nil || metrics.fuelPct != nil
        if hasEnergyBanner {
            VehicleDualEnergyCard(snapshot: snapshot, metrics: metrics, thresholds: control.alertThresholds)
        }
    }

    // MARK: - Hero KPI Grid

    @ViewBuilder
    private func heroHighlightsCard(
        snapshot: VehicleTelemetrySnapshot,
        metrics: VehicleTelemetryNumericMetrics
    ) -> some View {
        let cards = buildHeroCards(snapshot, metrics: metrics)
        if !cards.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("核心车况速览")
                    .font(.subheadline.weight(.bold))
                    .padding(.horizontal, 4)

                LazyVGrid(columns: heroGridColumns, spacing: 10) {
                    ForEach(cards) { card in
                        VStack(alignment: .leading, spacing: 7) {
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
                        .padding(13)
                        .auroraCard(cornerRadius: 15, accent: card.isAlert ? .orange : card.accent)
                    }
                }
            }
        }
    }

    // MARK: - Four-Wheel Visual Car Diagram Card

    private func tirePressureCard(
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

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("四轮胎压与胎温", systemImage: "car.top.radiowaves.rear.left.and.rear.right")
                    .font(.subheadline.weight(.bold))
                Spacer()
                Text(String(format: "安全 %.1f~%.1f bar", control.alertThresholds.minTirePressureBar, control.alertThresholds.maxTirePressureBar))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            HStack(alignment: .center, spacing: 8) {
                VStack(spacing: 28) {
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

                VStack(spacing: 28) {
                    if let fr { tireCalloutCard(fr, severity: frSev, align: .trailing) }
                    if let rr { tireCalloutCard(rr, severity: rrSev, align: .trailing) }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding(16)
        .auroraCard(cornerRadius: 18, accent: AuroraPalette.cyan)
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

    private func powertrainShareCard(share: VehiclePowertrainShare) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("油电出行分析", systemImage: "chart.pie.fill")
                .font(.subheadline.weight(.bold))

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
                        .fill(AuroraPalette.evGradient)
                        .frame(width: min(totalW - 6, evW))
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(AuroraPalette.fuelGradient)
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
        .padding(16)
        .auroraCard(cornerRadius: 18, accent: AuroraPalette.emerald)
    }

    // MARK: - Interactive Touch-Scrubbing Swift Charts Card

    private struct TrendChartPoint: Identifiable {
        var id: String { day }
        let day: String
        let val: Double
    }

    private func currentTrendSeries(records: [VehicleTelemetryDailyRecord]) -> (points: [TrendChartPoint], unit: String, title: String, tint: Color, isBar: Bool, emptyMessage: String) {
        let slice = Array(records.suffix(30))
        switch selectedTrendTab {
        case 0:
            let pts = slice.compactMap { rec -> TrendChartPoint? in
                guard let v = rec.lowVoltageSohPct else { return nil }
                return TrendChartPoint(day: shortDay(rec.day), val: v)
            }
            return (pts, "%", "12V 健康度", AuroraPalette.emerald, false, "暂未采集到 12V 小电瓶健康度数据")
        case 1:
            let pts = slice.compactMap { rec -> TrendChartPoint? in
                guard let v = rec.cellDeltaMv else { return nil }
                return TrendChartPoint(day: shortDay(rec.day), val: v)
            }
            return (pts, "mV", "电芯压差", AuroraPalette.cyan, false, "暂未采集到高压电芯压差数据")
        case 2:
            let deltas = VehicleTelemetryHistoryStore.dailyMileageDeltas(from: slice)
            let pts = deltas.map { TrendChartPoint(day: shortDay($0.day), val: $0.deltaKm) }
            return (pts, "km", "单日行驶", AuroraPalette.electricBlue, true, "至少需要连续 2 天里程快照即可自动计算每日行驶里程")
        default:
            let pts = slice.compactMap { rec -> TrendChartPoint? in
                guard let v = rec.odometerKm else { return nil }
                return TrendChartPoint(day: shortDay(rec.day), val: v)
            }
            return (pts, "km", "累计里程", AuroraPalette.violet, true, "暂未采集到累计里程数据")
        }
    }

    private func telemetryTrendsCard(records: [VehicleTelemetryDailyRecord]) -> some View {
        let series = currentTrendSeries(records: records)
        let activePoint = scrubbedDay.flatMap { d in series.points.first(where: { $0.day == d }) }

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("车况长期趋势", systemImage: "chart.xyaxis.line")
                    .font(.subheadline.weight(.bold))
                Spacer()
                if let pt = activePoint {
                    Text("\(pt.day) · \(formatChartValue(pt.val, unit: series.unit))")
                        .font(.caption.monospacedDigit().weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(series.tint, in: Capsule())
                } else {
                    Text("按住图表拖动查看读数")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            Picker("趋势指标", selection: $selectedTrendTab) {
                Text("12V 健康").tag(0)
                Text("电芯压差").tag(1)
                Text("每日里程").tag(2)
                Text("累计里程").tag(3)
            }
            .pickerStyle(.segmented)

            if series.points.isEmpty {
                emptyChartPlaceholder(series.emptyMessage)
                    .frame(height: 165)
            } else {
                Chart(series.points) { item in
                    if series.isBar {
                        BarMark(
                            x: .value("日期", item.day),
                            y: .value(series.title, item.val)
                        )
                        .foregroundStyle(
                            scrubbedDay == nil || scrubbedDay == item.day
                                ? AnyShapeStyle(LinearGradient(colors: [series.tint.opacity(0.75), series.tint], startPoint: .bottom, endPoint: .top))
                                : AnyShapeStyle(series.tint.opacity(0.28))
                        )
                        .cornerRadius(4)
                    } else {
                        AreaMark(
                            x: .value("日期", item.day),
                            y: .value(series.title, item.val)
                        )
                        .foregroundStyle(LinearGradient(colors: [series.tint.opacity(0.30), .clear], startPoint: .top, endPoint: .bottom))

                        LineMark(
                            x: .value("日期", item.day),
                            y: .value(series.title, item.val)
                        )
                        .foregroundStyle(series.tint)
                        .lineStyle(StrokeStyle(lineWidth: 2.2))
                        .interpolationMethod(.catmullRom)

                        PointMark(
                            x: .value("日期", item.day),
                            y: .value(series.title, item.val)
                        )
                        .foregroundStyle(scrubbedDay == item.day ? .white : series.tint)
                        .symbolSize(scrubbedDay == item.day ? 64 : 28)
                    }

                    if let active = activePoint, active.day == item.day {
                        RuleMark(x: .value("日期", active.day))
                            .foregroundStyle(series.tint.opacity(0.55))
                            .lineStyle(StrokeStyle(lineWidth: 1.2, dash: [4, 3]))
                    }
                }
                .chartYScale(domain: .automatic(includesZero: series.isBar && selectedTrendTab == 2))
                .chartYAxisLabel(series.unit)
                .chartOverlay { proxy in
                    GeometryReader { geo in
                        Rectangle()
                            .fill(.clear)
                            .contentShape(Rectangle())
                            .gesture(
                                DragGesture(minimumDistance: 0)
                                    .onChanged { value in
                                        let plotFrame = geo[proxy.plotAreaFrame]
                                        let relX = value.location.x - plotFrame.origin.x
                                        guard relX >= 0, relX <= plotFrame.width else { return }
                                        if let day: String = proxy.value(atX: relX) {
                                            if scrubbedDay != day {
                                                scrubbedDay = day
                                                UISelectionFeedbackGenerator().selectionChanged()
                                            }
                                        }
                                    }
                                    .onEnded { _ in
                                        scrubbedDay = nil
                                    }
                            )
                    }
                }
                .frame(height: 175)
            }

            if records.count < 2 {
                Text("已自动记录今日车况快照（\(records.last?.day ?? "--")），后续每天同步将自动绘制多日趋势曲线与每日行驶柱状图。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else {
                Text("已本地归档 \(records.count) 天记录（\(records.first?.day ?? "") ~ \(records.last?.day ?? "")），仅保存在本机，不上传云端。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .auroraCard(cornerRadius: 18, accent: series.tint)
    }

    private func formatChartValue(_ value: Double, unit: String) -> String {
        if abs(value.rounded() - value) < 0.05 {
            return String(format: "%.0f %@", value, unit)
        }
        return String(format: "%.1f %@", value, unit)
    }

    // MARK: - Primary Metrics & Engineering Cards

    private func primaryMetricsCard(_ section: VehicleTelemetrySection) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(section.title, systemImage: section.systemImage)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.teal)

            ForEach(Array(section.metrics.enumerated()), id: \.element.id) { idx, metric in
                metricRow(metric)
                if idx < section.metrics.count - 1 {
                    Divider().opacity(0.55)
                }
            }
        }
        .padding(16)
        .auroraCard(cornerRadius: 18)
    }

    private var engineeringParametersCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            DisclosureGroup(
                "更多专业 / 工程参数（\(engineeringMetricCount) 项）",
                isExpanded: $showEngineeringSection
            ) {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(control.vehicleTelemetry.engineeringSections) { section in
                        Text(section.title)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.teal)
                            .padding(.top, 8)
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
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .tint(.teal)
                        .padding(.top, 6)
                    }
                }
            }
            .font(.subheadline.weight(.semibold))
        }
        .padding(16)
        .auroraCard(cornerRadius: 18)
    }

    private var waitingTelemetryCard: some View {
        VStack(spacing: 10) {
            Image(systemName: "waveform.path.ecg")
                .font(.title)
                .foregroundStyle(.teal)
            Text(control.phase.isReady
                 ? "车控通道已连上，正在等待车机回报电量、续航、油量、里程与胎压等实时数据…"
                 : "点击上方「连接并读取车况」或下拉刷新即可获取电量、纯电/综合续航、剩余油量、累计里程、四轮胎压与空调状态。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(24)
        .auroraCard()
    }

    private var unboundVehicleCard: some View {
        VStack(spacing: 12) {
            AuroraIconBadge(systemImage: "car.badge.gearshape", colors: [AuroraPalette.cyan, AuroraPalette.electricBlue], size: 50, cornerRadius: 15)
            Text("尚未绑定车辆")
                .font(.headline)
            Text("请先在「首页」扫描车机 LIGHTBOX MAX 中的绑定二维码，绑定后即可远程查看车辆续航、油量、里程、电量与胎压状态。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(24)
        .auroraCard()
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

    private func emptyChartPlaceholder(_ message: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: "chart.line.uptrend.xyaxis")
                .font(.title2)
                .foregroundStyle(.secondary.opacity(0.6))
            Text(message)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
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
            list.append(.init(id: "odo", title: "累计里程", value: v, icon: "speedometer", accent: AuroraPalette.violet, isAlert: false))
        }
        if let v = s.chargingState {
            list.append(.init(id: "charge", title: "充电状态", value: v, icon: "bolt.fill", accent: AuroraPalette.emerald, isAlert: false))
        }
        if let v = s.gear {
            list.append(.init(id: "gear", title: "当前挡位", value: v, icon: "gearshape.2.fill", accent: .purple, isAlert: false))
        }
        if let v = s.driveMode {
            list.append(.init(id: "drive_mode", title: "驾驶模式", value: v, icon: "steeringwheel", accent: AuroraPalette.electricBlue, isAlert: false))
        }
        if let v = s.cabinTemp {
            list.append(.init(id: "cabin", title: "车内温度", value: v, icon: "thermometer.medium", accent: AuroraPalette.cyan, isAlert: false))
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
                accent: AuroraPalette.amber,
                isAlert: control.alertThresholds.isLowVoltageAlert(metrics.lowVoltageV)
            ))
        }
        return list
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

// MARK: - 1-Tap Shareable Car Status Poster Sheet

private struct VehiclePosterPreviewSheet: View {
    let vehicleName: String
    let snapshot: VehicleTelemetrySnapshot
    let metrics: VehicleTelemetryNumericMetrics
    let thresholds: VehicleAlertThresholds
    let updatedAt: Date

    @Environment(\.dismiss) private var dismiss
    @State private var renderedImage: UIImage?
    @State private var shareFileURL: URL?
    @State private var saveFeedback: String?
    @State private var saveIsError = false
    @State private var isSaving = false

    private var posterView: some View {
        VehicleSharePosterCard(
            vehicleName: vehicleName,
            snapshot: snapshot,
            metrics: metrics,
            thresholds: thresholds,
            updatedAt: updatedAt
        )
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    posterView
                        .shadow(color: AuroraPalette.cyan.opacity(0.24), radius: 18, x: 0, y: 8)

                    if let saveFeedback {
                        Label(saveFeedback, systemImage: saveIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(saveIsError ? Color.red : Color.teal)
                    }

                    HStack(spacing: 12) {
                        Button {
                            savePosterToPhotos()
                        } label: {
                            Label(isSaving ? "保存中…" : "保存到相册", systemImage: "square.and.arrow.down")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(AuroraPalette.buttonGradient, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(isSaving || renderedImage == nil)

                        if let url = shareFileURL {
                            ShareLink(item: url, preview: SharePreview("\(vehicleName) 车况海报")) {
                                Label("分享给车友", systemImage: "square.and.arrow.up")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                    .padding(.horizontal, 4)
                }
                .padding(20)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("车况分享海报")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .onAppear {
                renderPosterImage()
            }
        }
    }

    @MainActor
    private func renderPosterImage() {
        let renderer = ImageRenderer(content: posterView.padding(14).background(Color(red: 0.02, green: 0.07, blue: 0.12)))
        renderer.scale = 3.0
        guard let uiImage = renderer.uiImage else { return }
        renderedImage = uiImage
        if let png = uiImage.pngData() {
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("LynkPulse-Status-\(Int(Date().timeIntervalSince1970)).png")
            try? png.write(to: url, options: .atomic)
            shareFileURL = url
        }
    }

    private func savePosterToPhotos() {
        guard let image = renderedImage, !isSaving else { return }
        isSaving = true
        saveFeedback = nil
        Task {
            defer { Task { @MainActor in self.isSaving = false } }
            let status: PHAuthorizationStatus
            let current = PHPhotoLibrary.authorizationStatus(for: .addOnly)
            if current != .notDetermined {
                status = current
            } else {
                status = await withCheckedContinuation { cont in
                    PHPhotoLibrary.requestAuthorization(for: .addOnly) { cont.resume(returning: $0) }
                }
            }
            guard status == .authorized || status == .limited else {
                await MainActor.run {
                    saveIsError = true
                    saveFeedback = "未获得相册写入权限，请在「设置 → 领驭 900 → 照片」中允许添加照片。"
                }
                return
            }
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetChangeRequest.creationRequestForAsset(from: image)
                }
                await MainActor.run {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    saveIsError = false
                    saveFeedback = "高清车况海报已保存到 iPhone 系统相册。"
                }
            } catch {
                await MainActor.run {
                    saveIsError = true
                    saveFeedback = "保存失败：\(error.localizedDescription)"
                }
            }
        }
    }
}

private struct VehicleSharePosterCard: View {
    let vehicleName: String
    let snapshot: VehicleTelemetrySnapshot
    let metrics: VehicleTelemetryNumericMetrics
    let thresholds: VehicleAlertThresholds
    let updatedAt: Date

    private static let stampFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm"
        return df
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("领驭 900 · LYNKPULSE")
                        .font(.caption2.weight(.bold))
                        .tracking(1.6)
                        .foregroundStyle(AuroraPalette.cyan)
                    Text(vehicleName)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.white)
                }
                Spacer()
                Text(Self.stampFormatter.string(from: updatedAt))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.68))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Color.white.opacity(0.08), in: Capsule())
            }

            VehicleDualEnergyCard(snapshot: snapshot, metrics: metrics, thresholds: thresholds)

            // Key summary grid
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                posterStatTile("累计里程", snapshot.odometerKm ?? "--", icon: "speedometer", tint: AuroraPalette.cyan)
                posterStatTile("纯电出行占比", metrics.powertrainShare?.evPercentText ?? (snapshot.chargingState ?? "--"), icon: "bolt.fill", tint: AuroraPalette.emerald)
                posterStatTile("12V 小电瓶", snapshot.lowVoltageV ?? "--", icon: "battery.100", tint: AuroraPalette.amber)
                posterStatTile("车内 / 车外温度", "\(snapshot.cabinTemp ?? "--") / \(snapshot.outsideTemp ?? "--")", icon: "thermometer.medium", tint: AuroraPalette.electricBlue)
            }

            if snapshot.tires.contains(where: \.hasData) {
                HStack(spacing: 8) {
                    ForEach(snapshot.tires) { tire in
                        VStack(spacing: 3) {
                            Text(tire.positionTitle)
                                .font(.caption2)
                                .foregroundStyle(.white.opacity(0.62))
                            Text(tire.pressure ?? "--")
                                .font(.caption2.monospacedDigit().weight(.bold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }
            }

            AuroraLightbarAccent()

            HStack {
                Text("本机实时直采 · 领驭 900 极光座舱")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.55))
                Spacer()
                Text("v\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.2.1")")
                    .font(.caption2.monospaced())
                    .foregroundStyle(AuroraPalette.cyan.opacity(0.85))
            }
        }
        .padding(20)
        .frame(width: 348)
        .background(
            LinearGradient(
                colors: [
                    Color(red: 0.03, green: 0.09, blue: 0.15),
                    Color(red: 0.04, green: 0.15, blue: 0.22),
                    Color(red: 0.04, green: 0.08, blue: 0.16)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 24, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .stroke(AuroraPalette.cyan.opacity(0.35), lineWidth: 1.2)
        )
    }

    private func posterStatTile(_ title: String, _ value: String, icon: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.caption2)
                    .foregroundStyle(tint)
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.68))
            }
            Text(value)
                .font(.system(.subheadline, design: .rounded).monospacedDigit().weight(.bold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(11)
        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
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

// MARK: - Animated 3D Top-Down Lynk & Co 900 Studio Car for Four-Wheel TPMS

private struct Lynk900TopDownSilhouette: View {
    let flSeverity: TelemetryAlertSeverity
    let frSeverity: TelemetryAlertSeverity
    let rlSeverity: TelemetryAlertSeverity
    let rrSeverity: TelemetryAlertSeverity

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    @State private var isBreathing = false
    @State private var scanProgress: CGFloat = -0.35
    @State private var welcomeFlash = false

    private var hasCritical: Bool {
        [flSeverity, frSeverity, rlSeverity, rrSeverity].contains(.critical)
    }

    private var hasWarning: Bool {
        [flSeverity, frSeverity, rlSeverity, rrSeverity].contains(.warning)
    }

    private var ambientTint: Color {
        if hasCritical { return .red }
        if hasWarning { return AuroraPalette.amber }
        return AuroraPalette.cyan
    }

    var body: some View {
        VStack(spacing: 4) {
            Text("↑ 车头")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)

            ZStack {
                // 1. Soft breathing aurora underbody ambient glow
                Ellipse()
                    .fill(
                        RadialGradient(
                            colors: [
                                ambientTint.opacity(isBreathing ? (colorScheme == .dark ? 0.34 : 0.22) : (colorScheme == .dark ? 0.16 : 0.09)),
                                Color.clear
                            ],
                            center: .center,
                            startRadius: 8,
                            endRadius: 68
                        )
                    )
                    .frame(width: 112, height: 196)

                // 2. Front headlight welcome beam cone (subtly breathing, bursts on tap)
                TriangleBeam()
                    .fill(
                        LinearGradient(
                            colors: [
                                AuroraPalette.cyan.opacity(welcomeFlash ? 0.62 : (isBreathing ? 0.26 : 0.10)),
                                Color.clear
                            ],
                            startPoint: .bottom,
                            endPoint: .top
                        )
                    )
                    .frame(width: 72, height: 28)
                    .blur(radius: welcomeFlash ? 4 : 6)
                    .offset(y: -96)

                // 3. Four-wheel animated TPMS status indicators + outward telemetry ticks
                VStack(spacing: 74) {
                    HStack(spacing: 78) {
                        wheelIndicator(flSeverity, isLeft: true)
                        wheelIndicator(frSeverity, isLeft: false)
                    }
                    HStack(spacing: 78) {
                        wheelIndicator(rlSeverity, isLeft: true)
                        wheelIndicator(rrSeverity, isLeft: false)
                    }
                }
                .offset(y: 4)

                // 4. High-res 3D orthographic Lynk & Co 900 studio render + masked dynamic scanline
                ZStack {
                    Image("Lynk900TopDown")
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                        .frame(width: 96, height: 184)
                        .shadow(
                            color: Color.black.opacity(colorScheme == .dark ? 0.55 : 0.28),
                            radius: colorScheme == .dark ? 10 : 7,
                            x: 0,
                            y: 5
                        )

                    // Masked aurora laser scanline sweeping cleanly across the 3D bodywork
                    if !reduceMotion {
                        GeometryReader { geo in
                            let h = geo.size.height
                            VStack(spacing: 0) {
                                LinearGradient(
                                    colors: [
                                        Color.clear,
                                        ambientTint.opacity(welcomeFlash ? 0.42 : 0.16),
                                        Color.white.opacity(welcomeFlash ? 0.90 : 0.55),
                                        ambientTint.opacity(welcomeFlash ? 0.50 : 0.22),
                                        Color.clear
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                                .frame(height: 30)
                                .offset(y: scanProgress * (h + 44) - 22)
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        }
                        .frame(width: 96, height: 184)
                        .mask(
                            Image("Lynk900TopDown")
                                .resizable()
                                .scaledToFit()
                                .frame(width: 96, height: 184)
                        )
                        .allowsHitTesting(false)
                    }

                    // Breathing front LED signature glow
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [
                                    AuroraPalette.cyan.opacity(0.1),
                                    Color.white.opacity(welcomeFlash ? 0.95 : (isBreathing ? 0.85 : 0.45)),
                                    AuroraPalette.cyan.opacity(0.1)
                                ],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: 54, height: 2.5)
                        .blur(radius: welcomeFlash ? 2.5 : 1.8)
                        .offset(y: -85)

                    // Breathing crimson full-width tail lightbar glow
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color.red.opacity(0.15),
                                    Color.red.opacity(isBreathing ? 0.92 : 0.48),
                                    Color.red.opacity(0.15)
                                ],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: 58, height: 2.5)
                        .blur(radius: 2.2)
                        .offset(y: 85)
                }
            }
            .frame(width: 112, height: 196)
            .contentShape(Rectangle())
            .onTapGesture {
                triggerWelcomeSweep()
            }
            .accessibilityLabel("领克 900 动态俯视模型，轻点触发迎宾扫光")

            Text("车尾")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 2.2).repeatForever(autoreverses: true)) {
                isBreathing = true
            }
            scanProgress = -0.25
            withAnimation(.linear(duration: 3.4).repeatForever(autoreverses: false)) {
                scanProgress = 1.25
            }
        }
    }

    private func triggerWelcomeSweep() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        withAnimation(.easeOut(duration: 0.22)) {
            welcomeFlash = true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) {
            withAnimation(.easeInOut(duration: 0.45)) {
                welcomeFlash = false
            }
        }
    }

    private func wheelIndicator(_ sev: TelemetryAlertSeverity, isLeft: Bool) -> some View {
        let color: Color = {
            switch sev {
            case .normal: return AuroraPalette.cyan
            case .warning: return AuroraPalette.amber
            case .critical: return .red
            }
        }()
        let isAlert = sev != .normal

        return HStack(spacing: 2) {
            if isLeft {
                Capsule()
                    .fill(color.opacity(isBreathing ? 0.85 : 0.35))
                    .frame(width: 7, height: 1.5)
            }
            ZStack {
                // Pulsing halo behind each wheel
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(color.opacity(isBreathing ? (isAlert ? 0.55 : 0.28) : 0.08))
                    .frame(width: 12, height: 32)
                    .scaleEffect(isBreathing ? (isAlert ? 1.38 : 1.15) : 0.92)
                    .blur(radius: isAlert ? 3 : 2)

                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(color)
                    .frame(width: 5.5, height: 26)
                    .shadow(color: color.opacity(isAlert ? 0.85 : 0.45), radius: isAlert ? 5 : 2.5)
            }
            if !isLeft {
                Capsule()
                    .fill(color.opacity(isBreathing ? 0.85 : 0.35))
                    .frame(width: 7, height: 1.5)
            }
        }
    }
}

private struct TriangleBeam: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.midX + rect.width * 0.26, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.midX - rect.width * 0.26, y: rect.maxY))
        path.closeSubpath()
        return path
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
