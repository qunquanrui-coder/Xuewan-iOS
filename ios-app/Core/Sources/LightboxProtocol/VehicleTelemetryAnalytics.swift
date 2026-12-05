import Foundation

// MARK: - Structured Numeric Telemetry Extraction (for Gauges, Charts & Threshold Alerts)

public struct VehicleTelemetryNumericMetrics: Equatable, Sendable {
    public let batterySocPct: Double?
    public let evRangeKm: Double?
    public let fuelRangeKm: Double?
    public let totalRangeKm: Double?
    public let fuelPct: Double?
    public let fuelLiters: Double?
    public let odometerKm: Double?
    public let evTotalKm: Double?
    public let engineTotalKm: Double?
    public let lowVoltageV: Double?
    public let lowVoltageSohPct: Double?
    public let lowVoltageResistanceMohm: Double?
    public let cellDeltaMv: Double?
    /// Wheel ID ("fl", "fr", "rl", "rr") -> tire pressure in bar.
    public let tirePressuresBar: [String: Double]

    public static let empty = VehicleTelemetryNumericMetrics(
        batterySocPct: nil,
        evRangeKm: nil,
        fuelRangeKm: nil,
        totalRangeKm: nil,
        fuelPct: nil,
        fuelLiters: nil,
        odometerKm: nil,
        evTotalKm: nil,
        engineTotalKm: nil,
        lowVoltageV: nil,
        lowVoltageSohPct: nil,
        lowVoltageResistanceMohm: nil,
        cellDeltaMv: nil,
        tirePressuresBar: [:]
    )

    public var powertrainShare: VehiclePowertrainShare? {
        guard let ev = evTotalKm, let eng = engineTotalKm, ev >= 0, eng >= 0, (ev + eng) > 0 else {
            return nil
        }
        return VehiclePowertrainShare(evTotalKm: ev, engineTotalKm: eng)
    }

    public static func parse(from flatState: [String: String]) -> VehicleTelemetryNumericMetrics {
        guard !flatState.isEmpty else { return .empty }
        let lowerMap = Dictionary(
            flatState.map { ($0.key.lowercased(), $0.value.trimmingCharacters(in: .whitespacesAndNewlines)) },
            uniquingKeysWith: { _, new in new }
        )

        func number(exact keys: [String], validRange: ClosedRange<Double>) -> Double? {
            for key in keys {
                guard let raw = lowerMap[key.lowercased()],
                      let val = Double(raw),
                      val.isFinite,
                      validRange.contains(val) else { continue }
                return val
            }
            return nil
        }

        let soc = number(exact: [
            "battery.high_voltage.display_soc_pct",
            "battery.display_soc_pct",
            "battery.high_voltage.soc_pct",
            "battery.soc_pct",
            "battery.soc"
        ], validRange: 0...105)

        let evRange = number(exact: [
            "trip.range.electric_km",
            "trip.range.ev_km",
            "trip.ev_range_km",
            "battery.high_voltage.ev_range_km",
            "battery.ev_range_km",
            "powertrain.range.ev_km",
            "powertrain.ev_range_km"
        ], validRange: 0...2000)

        let fuelRange = number(exact: [
            "trip.range.fuel_km",
            "trip.fuel.range_km",
            "trip.fuel_range_km",
            "powertrain.range.fuel_km",
            "powertrain.fuel_range_km"
        ], validRange: 0...3000)

        let rawTotalRange = number(exact: [
            "trip.range.combined_km",
            "trip.range.total_km",
            "trip.total_range_km",
            "powertrain.total_range_km",
            "driving.total_range_km"
        ], validRange: 0...5000)
        let totalRange: Double?
        if let rawTotalRange {
            totalRange = rawTotalRange
        } else if let evRange, let fuelRange, (evRange + fuelRange) > 0 {
            totalRange = evRange + fuelRange
        } else {
            totalRange = nil
        }

        let fuelPct = number(exact: [
            "trip.fuel.level_pct",
            "trip.fuel.remaining_pct",
            "powertrain.fuel_level_pct",
            "powertrain.fuel.level_pct",
            "fuel.level_pct"
        ], validRange: 0...105)

        let fuelLiters = number(exact: [
            "trip.fuel.level_l",
            "trip.fuel.remaining_l",
            "powertrain.fuel_remaining_l",
            "powertrain.fuel.remaining_l",
            "fuel.level_l"
        ], validRange: 0...200)

        let odo = number(exact: [
            "trip.trip.total_odometer_km",
            "trip.total_odometer_km",
            "trip.odometer_km",
            "driving.odometer_km",
            "driving.total_mileage_km"
        ], validRange: 0...2_000_000)

        let evTotal = number(exact: [
            "trip.trip.electric_total_km",
            "trip.electric_total_km"
        ], validRange: 0...2_000_000)

        let engTotal = number(exact: [
            "trip.trip.engine_total_km",
            "trip.engine_total_km"
        ], validRange: 0...2_000_000)

        let lvVoltage = number(exact: [
            "battery.low_voltage.voltage_v",
            "battery.low_voltage_v",
            "battery.12v_voltage_v"
        ], validRange: 5...20)

        let lvSoh = number(exact: [
            "battery.low_voltage.soh_pct",
            "battery.low_voltage.soh"
        ], validRange: 0...105)

        let lvRes = number(exact: [
            "owner_insights.low_voltage_lifetime.internal_resistance_mohm"
        ], validRange: 0...500)

        let cellDelta = number(exact: [
            "battery.high_voltage.cell_delta_mv",
            "battery.high_voltage.cell_diff_mv"
        ], validRange: 0...2000)

        // Four-wheel tire pressure normalized to bar (kPa > 20 divided by 100)
        var tireBars: [String: Double] = [:]
        let tireCandidates: [(id: String, keys: [String])] = [
            ("fl", ["tires.front_left.pressure_kpa", "tires.front_left.pressure_bar", "tires.fl.pressure_kpa", "tires.fl.pressure_bar", "tires.fl.pressure"]),
            ("fr", ["tires.front_right.pressure_kpa", "tires.front_right.pressure_bar", "tires.fr.pressure_kpa", "tires.fr.pressure_bar", "tires.fr.pressure"]),
            ("rl", ["tires.rear_left.pressure_kpa", "tires.rear_left.pressure_bar", "tires.rl.pressure_kpa", "tires.rl.pressure_bar", "tires.rl.pressure"]),
            ("rr", ["tires.rear_right.pressure_kpa", "tires.rear_right.pressure_bar", "tires.rr.pressure_kpa", "tires.rr.pressure_bar", "tires.rr.pressure"])
        ]
        for wheel in tireCandidates {
            if let raw = number(exact: wheel.keys, validRange: 0.5...600) {
                let bar = raw > 20 ? (raw / 100.0) : raw
                if bar >= 0.5 && bar <= 6.0 {
                    tireBars[wheel.id] = (bar * 100).rounded() / 100.0
                }
            }
        }

        return VehicleTelemetryNumericMetrics(
            batterySocPct: soc,
            evRangeKm: evRange,
            fuelRangeKm: fuelRange,
            totalRangeKm: totalRange,
            fuelPct: fuelPct,
            fuelLiters: fuelLiters,
            odometerKm: odo,
            evTotalKm: evTotal,
            engineTotalKm: engTotal,
            lowVoltageV: lvVoltage,
            lowVoltageSohPct: lvSoh,
            lowVoltageResistanceMohm: lvRes,
            cellDeltaMv: cellDelta,
            tirePressuresBar: tireBars
        )
    }
}

// MARK: - EV vs Engine Mileage Share

public struct VehiclePowertrainShare: Equatable, Sendable {
    public let evTotalKm: Double
    public let engineTotalKm: Double

    public init(evTotalKm: Double, engineTotalKm: Double) {
        self.evTotalKm = max(0, evTotalKm)
        self.engineTotalKm = max(0, engineTotalKm)
    }

    public var combinedKm: Double { evTotalKm + engineTotalKm }

    public var evRatio: Double {
        guard combinedKm > 0 else { return 0 }
        return evTotalKm / combinedKm
    }

    public var engineRatio: Double {
        guard combinedKm > 0 else { return 0 }
        return engineTotalKm / combinedKm
    }

    public var evPercentText: String {
        String(format: "%.1f%%", evRatio * 100.0)
    }

    public var enginePercentText: String {
        String(format: "%.1f%%", engineRatio * 100.0)
    }
}

// MARK: - Custom Owner Alert Thresholds

public enum TelemetryAlertSeverity: Equatable, Sendable {
    case normal
    case warning
    case critical
}

public struct VehicleTelemetryAlertItem: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let detail: String
    public let severity: TelemetryAlertSeverity

    public init(id: String, title: String, detail: String, severity: TelemetryAlertSeverity) {
        self.id = id
        self.title = title
        self.detail = detail
        self.severity = severity
    }
}

public struct VehicleAlertThresholds: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var minTirePressureBar: Double
    public var maxTirePressureBar: Double
    public var minLowVoltageV: Double
    public var minEvRangeKm: Double
    public var minFuelPct: Double

    public static let `default` = VehicleAlertThresholds(
        enabled: true,
        minTirePressureBar: 2.30,
        maxTirePressureBar: 3.10,
        minLowVoltageV: 12.0,
        minEvRangeKm: 30.0,
        minFuelPct: 15.0
    )

    public init(
        enabled: Bool = true,
        minTirePressureBar: Double = 2.30,
        maxTirePressureBar: Double = 3.10,
        minLowVoltageV: Double = 12.0,
        minEvRangeKm: Double = 30.0,
        minFuelPct: Double = 15.0
    ) {
        self.enabled = enabled
        self.minTirePressureBar = min(max(minTirePressureBar, 1.5), 3.0)
        self.maxTirePressureBar = min(max(maxTirePressureBar, 2.5), 4.0)
        self.minLowVoltageV = min(max(minLowVoltageV, 10.5), 13.5)
        self.minEvRangeKm = min(max(minEvRangeKm, 0), 200)
        self.minFuelPct = min(max(minFuelPct, 0), 50)
    }

    public func tireSeverity(pressureBar: Double?, rawStatus: String?) -> TelemetryAlertSeverity {
        if let s = rawStatus?.lowercased(), !s.isEmpty {
            let criticalTokens = ["warn", "alarm", "fault", "异常", "警", "漏气", "故障"]
            if criticalTokens.contains(where: { s.contains($0) }) {
                return .critical
            }
            let warnTokens = ["low", "high", "低电", "偏低", "偏高"]
            if warnTokens.contains(where: { s.contains($0) }) {
                return .warning
            }
        }
        guard enabled, let bar = pressureBar else { return .normal }
        if bar < minTirePressureBar - 0.30 || bar > maxTirePressureBar + 0.30 {
            return .critical
        }
        if bar < minTirePressureBar || bar > maxTirePressureBar {
            return .warning
        }
        return .normal
    }

    public func isLowVoltageAlert(_ voltageV: Double?) -> Bool {
        guard enabled, let v = voltageV else { return false }
        return v < minLowVoltageV
    }

    public func isLowEvRangeAlert(_ evRangeKm: Double?) -> Bool {
        guard enabled, minEvRangeKm > 0, let km = evRangeKm else { return false }
        return km < minEvRangeKm
    }

    public func isLowFuelAlert(_ fuelPct: Double?) -> Bool {
        guard enabled, minFuelPct > 0, let pct = fuelPct else { return false }
        return pct < minFuelPct
    }

    public func evaluateAlerts(metrics: VehicleTelemetryNumericMetrics, tires: [VehicleTireReading]) -> [VehicleTelemetryAlertItem] {
        guard enabled else { return [] }
        var alerts: [VehicleTelemetryAlertItem] = []

        for tire in tires {
            let bar = metrics.tirePressuresBar[tire.id]
            let sev = tireSeverity(pressureBar: bar, rawStatus: tire.status)
            if sev != .normal {
                let detail: String
                if let bar {
                    if bar < minTirePressureBar {
                        detail = String(format: "当前 %.2f bar，低于提醒阈值 %.2f bar", bar, minTirePressureBar)
                    } else if bar > maxTirePressureBar {
                        detail = String(format: "当前 %.2f bar，高于提醒阈值 %.2f bar", bar, maxTirePressureBar)
                    } else {
                        detail = tire.status ?? "胎压异常"
                    }
                } else {
                    detail = tire.status ?? "胎压异常"
                }
                alerts.append(.init(id: "tire_\(tire.id)", title: "\(tire.positionTitle)胎压提醒", detail: detail, severity: sev))
            }
        }

        if let v = metrics.lowVoltageV, isLowVoltageAlert(v) {
            alerts.append(.init(
                id: "lv_voltage",
                title: "12V 小电瓶电压偏低",
                detail: String(format: "当前 %.2f V，低于阈值 %.1f V，建议关注电瓶状态", v, minLowVoltageV),
                severity: v < (minLowVoltageV - 0.5) ? .critical : .warning
            ))
        }

        if let km = metrics.evRangeKm, isLowEvRangeAlert(km) {
            alerts.append(.init(
                id: "ev_range",
                title: "纯电续航偏低",
                detail: String(format: "当前 %.0f km，低于提醒阈值 %.0f km", km, minEvRangeKm),
                severity: .warning
            ))
        }

        if let pct = metrics.fuelPct, isLowFuelAlert(pct) {
            alerts.append(.init(
                id: "fuel_pct",
                title: "剩余油量偏低",
                detail: String(format: "当前 %.0f%%，低于提醒阈值 %.0f%%", pct, minFuelPct),
                severity: .warning
            ))
        }

        return alerts
    }

    private static let storageKey = "vehicle_alert_thresholds_v1"

    public static func load(from defaults: UserDefaults = .standard) -> VehicleAlertThresholds {
        guard let data = defaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode(VehicleAlertThresholds.self, from: data) else {
            return .default
        }
        return decoded
    }

    public func save(to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }
}

// MARK: - Local Daily Telemetry History Store (for Swift Charts Trend Graphs)

public struct VehicleTelemetryDailyRecord: Codable, Equatable, Identifiable, Sendable {
    public var id: String { day }
    public let day: String
    public let odometerKm: Double?
    public let evTotalKm: Double?
    public let engineTotalKm: Double?
    public let cellDeltaMv: Double?
    public let lowVoltageSohPct: Double?
    public let lowVoltageResistanceMohm: Double?
    public let lowVoltageV: Double?
    public let batterySocPct: Double?
    public let evRangeKm: Double?
    public let fuelPct: Double?
    public let recordedAt: TimeInterval

    public init(
        day: String,
        odometerKm: Double? = nil,
        evTotalKm: Double? = nil,
        engineTotalKm: Double? = nil,
        cellDeltaMv: Double? = nil,
        lowVoltageSohPct: Double? = nil,
        lowVoltageResistanceMohm: Double? = nil,
        lowVoltageV: Double? = nil,
        batterySocPct: Double? = nil,
        evRangeKm: Double? = nil,
        fuelPct: Double? = nil,
        recordedAt: TimeInterval = Date().timeIntervalSince1970
    ) {
        self.day = day
        self.odometerKm = odometerKm
        self.evTotalKm = evTotalKm
        self.engineTotalKm = engineTotalKm
        self.cellDeltaMv = cellDeltaMv
        self.lowVoltageSohPct = lowVoltageSohPct
        self.lowVoltageResistanceMohm = lowVoltageResistanceMohm
        self.lowVoltageV = lowVoltageV
        self.batterySocPct = batterySocPct
        self.evRangeKm = evRangeKm
        self.fuelPct = fuelPct
        self.recordedAt = recordedAt
    }

    public var hasTrendMetrics: Bool {
        odometerKm != nil || cellDeltaMv != nil || lowVoltageSohPct != nil
            || lowVoltageResistanceMohm != nil || batterySocPct != nil
    }
}

public struct VehicleDailyMileageDelta: Equatable, Identifiable, Sendable {
    public var id: String { day }
    public let day: String
    public let deltaKm: Double

    public init(day: String, deltaKm: Double) {
        self.day = day
        self.deltaKm = deltaKm
    }
}

public enum VehicleTelemetryHistoryStore {
    public static let maxRetentionDays = 90

    /// Computes non-negative day-over-day odometer deltas for bar-chart visualization.
    /// Skips records without odometer or implausible single-step jumps (> 3000 km).
    public static func dailyMileageDeltas(from records: [VehicleTelemetryDailyRecord]) -> [VehicleDailyMileageDelta] {
        let sorted = records
            .filter { $0.odometerKm != nil }
            .sorted { $0.day < $1.day }
        guard sorted.count >= 2 else { return [] }
        var deltas: [VehicleDailyMileageDelta] = []
        for idx in 1..<sorted.count {
            guard let prev = sorted[idx - 1].odometerKm,
                  let curr = sorted[idx].odometerKm else { continue }
            let diff = curr - prev
            if diff >= 0 && diff <= 3000 {
                let rounded = (diff * 10).rounded() / 10.0
                deltas.append(VehicleDailyMileageDelta(day: sorted[idx].day, deltaKm: rounded))
            }
        }
        return deltas
    }

    private static func storageKey(for bindingId: String) -> String {
        "vehicle_telemetry_history_v1_\(bindingId)"
    }

    public static func dayString(from date: Date) -> String {
        let df = DateFormatter()
        df.calendar = Calendar(identifier: .gregorian)
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd"
        return df.string(from: date)
    }

    public static func makeRecord(
        from flatState: [String: String],
        date: Date = Date()
    ) -> VehicleTelemetryDailyRecord? {
        let metrics = VehicleTelemetryNumericMetrics.parse(from: flatState)
        let record = VehicleTelemetryDailyRecord(
            day: dayString(from: date),
            odometerKm: metrics.odometerKm,
            evTotalKm: metrics.evTotalKm,
            engineTotalKm: metrics.engineTotalKm,
            cellDeltaMv: metrics.cellDeltaMv,
            lowVoltageSohPct: metrics.lowVoltageSohPct,
            lowVoltageResistanceMohm: metrics.lowVoltageResistanceMohm,
            lowVoltageV: metrics.lowVoltageV,
            batterySocPct: metrics.batterySocPct,
            evRangeKm: metrics.evRangeKm,
            fuelPct: metrics.fuelPct,
            recordedAt: date.timeIntervalSince1970
        )
        return record.hasTrendMetrics ? record : nil
    }

    /// Also extracts optional historical seed points reported by the car (`history.oldest.*` / `history.latest.*`).
    public static func seedRecordsFromCarHistory(flatState: [String: String]) -> [VehicleTelemetryDailyRecord] {
        let lowerMap = Dictionary(
            flatState.map { ($0.key.lowercased(), $0.value.trimmingCharacters(in: .whitespacesAndNewlines)) },
            uniquingKeysWith: { _, new in new }
        )
        var seeds: [VehicleTelemetryDailyRecord] = []
        for prefix in ["history.oldest", "history.latest"] {
            guard let day = lowerMap["\(prefix).day"], day.count == 10 else { continue }
            let rec = VehicleTelemetryDailyRecord(
                day: day,
                odometerKm: lowerMap["\(prefix).odometer_km"].flatMap(Double.init),
                cellDeltaMv: lowerMap["\(prefix).cell_delta_mv"].flatMap(Double.init),
                lowVoltageSohPct: lowerMap["\(prefix).low_voltage_soh_pct"].flatMap(Double.init),
                recordedAt: (lowerMap["\(prefix).sampled_at"].flatMap(Double.init) ?? 0) / 1000.0
            )
            if rec.hasTrendMetrics {
                seeds.append(rec)
            }
        }
        return seeds
    }

    public static func upsert(
        existing: [VehicleTelemetryDailyRecord],
        adding incoming: VehicleTelemetryDailyRecord,
        maxDays: Int = maxRetentionDays
    ) -> [VehicleTelemetryDailyRecord] {
        var byDay = Dictionary(uniqueKeysWithValues: existing.map { ($0.day, $0) })
        if let prev = byDay[incoming.day] {
            // Merge non-nil fields so partial updates never wipe existing metrics from earlier today
            byDay[incoming.day] = VehicleTelemetryDailyRecord(
                day: incoming.day,
                odometerKm: incoming.odometerKm ?? prev.odometerKm,
                evTotalKm: incoming.evTotalKm ?? prev.evTotalKm,
                engineTotalKm: incoming.engineTotalKm ?? prev.engineTotalKm,
                cellDeltaMv: incoming.cellDeltaMv ?? prev.cellDeltaMv,
                lowVoltageSohPct: incoming.lowVoltageSohPct ?? prev.lowVoltageSohPct,
                lowVoltageResistanceMohm: incoming.lowVoltageResistanceMohm ?? prev.lowVoltageResistanceMohm,
                lowVoltageV: incoming.lowVoltageV ?? prev.lowVoltageV,
                batterySocPct: incoming.batterySocPct ?? prev.batterySocPct,
                evRangeKm: incoming.evRangeKm ?? prev.evRangeKm,
                fuelPct: incoming.fuelPct ?? prev.fuelPct,
                recordedAt: max(incoming.recordedAt, prev.recordedAt)
            )
        } else {
            byDay[incoming.day] = incoming
        }
        let sorted = byDay.values.sorted { $0.day < $1.day }
        if sorted.count > maxDays {
            return Array(sorted.suffix(maxDays))
        }
        return sorted
    }

    public static func load(for bindingId: String, defaults: UserDefaults = .standard) -> [VehicleTelemetryDailyRecord] {
        guard !bindingId.isEmpty,
              let data = defaults.data(forKey: storageKey(for: bindingId)),
              let decoded = try? JSONDecoder().decode([VehicleTelemetryDailyRecord].self, from: data) else {
            return []
        }
        return decoded.sorted { $0.day < $1.day }
    }

    @discardableResult
    public static func recordSnapshot(
        bindingId: String,
        flatState: [String: String],
        date: Date = Date(),
        defaults: UserDefaults = .standard
    ) -> [VehicleTelemetryDailyRecord] {
        guard !bindingId.isEmpty else { return [] }
        var records = load(for: bindingId, defaults: defaults)
        for seed in seedRecordsFromCarHistory(flatState: flatState) {
            // Only fill historical seed if we don't already have a richer live record for that day
            if !records.contains(where: { $0.day == seed.day }) {
                records = upsert(existing: records, adding: seed)
            }
        }
        if let today = makeRecord(from: flatState, date: date) {
            records = upsert(existing: records, adding: today)
        }
        if let encoded = try? JSONEncoder().encode(records) {
            defaults.set(encoded, forKey: storageKey(for: bindingId))
        }
        return records
    }
}

// MARK: - LightStudio Saved Works Library (Multi-Work Favorites)

public struct LightStudioSavedSide: Codable, Equatable, Sendable {
    public let modeRaw: String
    public let text: String
    public let colorPresetId: String
    public let motionRaw: String
    public let rearLayoutRaw: String

    public init(modeRaw: String, text: String, colorPresetId: String, motionRaw: String, rearLayoutRaw: String) {
        self.modeRaw = modeRaw
        self.text = text
        self.colorPresetId = colorPresetId
        self.motionRaw = motionRaw
        self.rearLayoutRaw = rearLayoutRaw
    }
}

public struct LightStudioSavedWork: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let workName: String
    public let workKindRaw: String
    public let duration: Double
    public let front: LightStudioSavedSide
    public let rear: LightStudioSavedSide
    public let updatedAt: TimeInterval

    public init(
        id: String = UUID().uuidString,
        workName: String,
        workKindRaw: String,
        duration: Double,
        front: LightStudioSavedSide,
        rear: LightStudioSavedSide,
        updatedAt: TimeInterval = Date().timeIntervalSince1970
    ) {
        self.id = id
        self.workName = workName
        self.workKindRaw = workKindRaw
        self.duration = duration
        self.front = front
        self.rear = rear
        self.updatedAt = updatedAt
    }
}

public enum LightStudioSavedWorkStore {
    private static let storageKey = "light_studio_saved_works_v1"
    public static let maxSavedWorks = 30

    public static func load(from defaults: UserDefaults = .standard) -> [LightStudioSavedWork] {
        guard let data = defaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([LightStudioSavedWork].self, from: data) else {
            return []
        }
        return decoded.sorted { $0.updatedAt > $1.updatedAt }
    }

    @discardableResult
    public static func save(_ work: LightStudioSavedWork, to defaults: UserDefaults = .standard) -> [LightStudioSavedWork] {
        var list = load(from: defaults)
        // Replace existing work with the same id or exact trimmed name
        let normName = work.workName.trimmingCharacters(in: .whitespacesAndNewlines)
        list.removeAll { $0.id == work.id || $0.workName.trimmingCharacters(in: .whitespacesAndNewlines) == normName }
        list.insert(work, at: 0)
        if list.count > maxSavedWorks {
            list = Array(list.prefix(maxSavedWorks))
        }
        if let encoded = try? JSONEncoder().encode(list) {
            defaults.set(encoded, forKey: storageKey)
        }
        return list
    }

    @discardableResult
    public static func delete(id: String, from defaults: UserDefaults = .standard) -> [LightStudioSavedWork] {
        var list = load(from: defaults)
        list.removeAll { $0.id == id }
        if let encoded = try? JSONEncoder().encode(list) {
            defaults.set(encoded, forKey: storageKey)
        }
        return list
    }
}
