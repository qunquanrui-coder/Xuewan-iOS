import SwiftUI

struct VehicleInfoView: View {
    @ObservedObject var store: AppSessionStore
    @ObservedObject var control: VehicleControlClient

    private static let timeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss"
        return df
    }()

    var body: some View {
        List {
            if let vehicle = store.boundVehicle {
                statusHeaderSection(vehicle: vehicle)

                if !control.vehicleTelemetry.isEmpty {
                    heroHighlightsSection(snapshot: control.vehicleTelemetry)

                    if control.vehicleTelemetry.tires.contains(where: \.hasData) {
                        tirePressureSection(tires: control.vehicleTelemetry.tires)
                    }

                    ForEach(control.vehicleTelemetry.sections) { section in
                        Section {
                            ForEach(section.metrics) { metric in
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
                        } header: {
                            Label(section.title, systemImage: section.systemImage)
                        }
                    }
                } else {
                    Section {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(control.phase.isReady
                                 ? "车控通道已连上，正在等待车机回报里程、电量、胎压等实时数据…"
                                 : "点击上方「读取 / 刷新车辆信息」即可连接车机实时获取电量、续航、总里程、四轮胎压、车内外温度与空悬状态。")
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
                        Text("请先在「首页」扫描车机 LIGHTBOX MAX 中的绑定二维码，绑定后即可远程查看车辆里程、电量、胎压与空调状态。")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 8)
                }
            }
        }
        .navigationTitle("车辆信息")
        .onAppear {
            if store.boundVehicle != nil && control.phase == .idle && control.vehicleTelemetry.isEmpty {
                store.connectVehicleControl()
            } else if control.phase.isReady && control.vehicleTelemetry.isEmpty {
                control.requestVehicleInfoStatus()
            }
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
                        Text("最近同步：\(Self.timeFormatter.string(from: updated))")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.teal)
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
        } header: {
            Text("实时车辆遥测（vehicle_info）")
        } footer: {
            Text("通过官方 /rtc-v2 安全信令向车机 LIGHTBOX MAX 请求实时车况；具体显示项取决于车机版本与当前车况传感器状态。")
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

    // MARK: - Four-Wheel Tire Pressure Grid

    private func tirePressureSection(tires: [VehicleTireReading]) -> some View {
        Section("四轮胎压与胎温") {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(tires) { tire in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(tire.positionTitle)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text(tire.pressure ?? "--")
                            .font(.subheadline.monospacedDigit().weight(.bold))
                            .foregroundStyle(isTireAbnormal(tire.status) ? Color.red : Color.primary)
                        if let temp = tire.temperature {
                            Text("胎温 \(temp)")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        if let status = tire.status {
                            Text(status)
                                .font(.caption2)
                                .foregroundStyle(isTireAbnormal(status) ? Color.red : Color.teal)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
                }
            }
            .padding(.vertical, 4)
        }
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
            list.append(.init(id: "soc", title: "剩余电量", value: v, icon: "battery.100.bolt", accent: .green))
        }
        if let v = s.evRangeKm {
            list.append(.init(id: "ev_range", title: "纯电续航", value: v, icon: "bolt.car.fill", accent: .teal))
        }
        if let v = s.totalRangeKm {
            list.append(.init(id: "total_range", title: "综合续航", value: v, icon: "map.fill", accent: .blue))
        }
        if let v = s.fuelLevel {
            list.append(.init(id: "fuel", title: "燃油液位", value: v, icon: "fuelpump.fill", accent: .orange))
        }
        if let v = s.odometerKm {
            list.append(.init(id: "odo", title: "总里程", value: v, icon: "speedometer", accent: .indigo))
        }
        if let v = s.gear {
            list.append(.init(id: "gear", title: "当前档位", value: v, icon: "gearshape.2.fill", accent: .purple))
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
