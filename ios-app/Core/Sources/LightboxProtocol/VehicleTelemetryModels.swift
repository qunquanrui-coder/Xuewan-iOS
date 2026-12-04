import Foundation

// MARK: - Vehicle Telemetry Snapshot (from `vehicle_info` / `status`)

public struct VehicleTelemetryMetric: Equatable, Identifiable, Sendable {
    public var id: String { rawKey }
    public let rawKey: String
    public let label: String
    public let value: String

    public init(rawKey: String, label: String, value: String) {
        self.rawKey = rawKey
        self.label = label
        self.value = value
    }
}

public struct VehicleTelemetrySection: Equatable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let systemImage: String
    public let metrics: [VehicleTelemetryMetric]

    public init(id: String, title: String, systemImage: String, metrics: [VehicleTelemetryMetric]) {
        self.id = id
        self.title = title
        self.systemImage = systemImage
        self.metrics = metrics
    }
}

public struct VehicleTireReading: Equatable, Identifiable, Sendable {
    public let id: String
    public let positionTitle: String
    public let pressure: String?
    public let temperature: String?
    public let status: String?

    public init(id: String, positionTitle: String, pressure: String?, temperature: String?, status: String?) {
        self.id = id
        self.positionTitle = positionTitle
        self.pressure = pressure
        self.temperature = temperature
        self.status = status
    }

    public var hasData: Bool {
        pressure != nil || temperature != nil || status != nil
    }
}

public struct VehicleTelemetrySnapshot: Equatable, Sendable {
    /// Official 11 telemetry namespaces checked by Android `Q3/p.java:376`
    public static let officialAvailableKeys: [String] = [
        "battery.available",
        "climate.available",
        "suspension.available",
        "tires.available",
        "driving.available",
        "thermal.available",
        "powertrain.available",
        "energy_usage.available",
        "trip.available",
        "environment.available",
        "owner_insights.available"
    ]

    public let hasOfficialAvailability: Bool
    public let availableSectionCount: Int
    public let batteryPercent: String?
    public let evRangeKm: String?
    public let fuelRangeKm: String?
    public let totalRangeKm: String?
    public let fuelLevel: String?
    public let odometerKm: String?
    public let gear: String?
    public let speedKmh: String?
    public let cabinTemp: String?
    public let outsideTemp: String?
    public let suspensionHeight: String?
    public let chargingState: String?
    public let driveMode: String?
    public let lowVoltageV: String?
    public let tires: [VehicleTireReading]
    /// All cleaned telemetry sections (kept for full search & compatibility).
    public let sections: [VehicleTelemetrySection]
    /// Curated everyday owner metrics (no duplicates, no plumbing/junk, no deep BMS repair params).
    public let primarySections: [VehicleTelemetrySection]
    /// Advanced BMS / thermal / engineering diagnostics (collapsed by default in UI).
    public let engineeringSections: [VehicleTelemetrySection]

    public var isEmpty: Bool {
        primarySections.isEmpty && engineeringSections.isEmpty && sections.isEmpty
            && tires.allSatisfy { !$0.hasData }
            && [batteryPercent, evRangeKm, fuelRangeKm, totalRangeKm, fuelLevel, odometerKm,
                gear, speedKmh, cabinTemp, outsideTemp, suspensionHeight, chargingState, driveMode, lowVoltageV]
                .allSatisfy { $0 == nil }
    }

    public var compactSummary: String? {
        var parts: [String] = []
        if let batteryPercent { parts.append("电量 \(batteryPercent)") }
        if let evRangeKm {
            parts.append("纯电 \(evRangeKm)")
        } else if let totalRangeKm {
            parts.append("续航 \(totalRangeKm)")
        }
        if let fuelLevel { parts.append("油量 \(fuelLevel)") }
        if let odometerKm { parts.append("里程 \(odometerKm)") }
        if parts.count < 3, let cabinTemp { parts.append("车内 \(cabinTemp)") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    public static let empty = VehicleTelemetrySnapshot(
        hasOfficialAvailability: false,
        availableSectionCount: 0,
        batteryPercent: nil,
        evRangeKm: nil,
        fuelRangeKm: nil,
        totalRangeKm: nil,
        fuelLevel: nil,
        odometerKm: nil,
        gear: nil,
        speedKmh: nil,
        cabinTemp: nil,
        outsideTemp: nil,
        suspensionHeight: nil,
        chargingState: nil,
        driveMode: nil,
        lowVoltageV: nil,
        tires: [],
        sections: [],
        primarySections: [],
        engineeringSections: []
    )

    private static func isTruthyFlag(_ raw: String?) -> Bool {
        guard let raw else { return false }
        let norm = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return norm == "true" || norm == "1" || norm == "yes"
    }

    private static func isFalsyFlag(_ raw: String?) -> Bool {
        guard let raw else { return false }
        let norm = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return norm == "false" || norm == "0" || norm == "no"
    }

    public static func officialAvailableSectionCount(in flatState: [String: String]) -> Int {
        let lowerMap = Dictionary(
            flatState.map { ($0.key.lowercased(), $0.value) },
            uniquingKeysWith: { _, new in new }
        )
        return officialAvailableKeys.reduce(0) { count, key in
            count + (isTruthyFlag(lowerMap[key]) ? 1 : 0)
        }
    }

    public static func hasAnyOfficialSectionAvailable(in flatState: [String: String]) -> Bool {
        officialAvailableSectionCount(in: flatState) > 0
    }

    public static func parse(from flatState: [String: String]) -> VehicleTelemetrySnapshot {
        guard !flatState.isEmpty else { return .empty }

        let lowerMap = Dictionary(
            flatState.map { ($0.key.lowercased(), $0.value.trimmingCharacters(in: .whitespacesAndNewlines)) },
            uniquingKeysWith: { _, new in new }
        )
        let sortedAllKeys = lowerMap.keys.sorted()

        func firstEntry(exact keys: [String]) -> (key: String, value: String)? {
            for key in keys {
                let lk = key.lowercased()
                if let val = lowerMap[lk], isMeaningfulValue(subKey: lk, value: val) {
                    return (lk, val)
                }
            }
            return nil
        }

        func firstValue(exact keys: [String]) -> String? {
            firstEntry(exact: keys)?.value
        }

        func firstEntryAcross(
            prefixes: [String],
            containing fragments: [String],
            excluding: [String] = ["available", "valid", "supported", "unit", "timestamp", "updated", "limit", "soce", "condition", "soh", "low_voltage", "12v", "target", "max", "min", "cell", "avg", "average", "since", "last", "prev", "history", "count", "status", "state", "warning", "alarm", "fault", "error", "raw", "code"]
        ) -> (key: String, value: String)? {
            let scopedKeys: [String]
            if prefixes.isEmpty {
                scopedKeys = sortedAllKeys
            } else {
                let pfxs = prefixes.map { $0.lowercased() + "." }
                scopedKeys = sortedAllKeys.filter { k in pfxs.contains(where: { k.hasPrefix($0) }) }
            }
            for frag in fragments {
                let lf = frag.lowercased()
                for key in scopedKeys {
                    let leaf = key.split(separator: ".").last.map(String.init) ?? key
                    guard key.contains(lf),
                          !excluding.contains(where: { key.contains($0) || leaf.contains($0) })
                    else { continue }
                    if let val = lowerMap[key], isMeaningfulValue(subKey: key, value: val) {
                        return (key, val)
                    }
                }
            }
            return nil
        }

        // 1. Battery SOC (prefer cluster display SOC first, then real SOC)
        let rawBatteryEntry = firstEntry(exact: [
            "battery.high_voltage.display_soc_pct",
            "battery.display_soc_pct",
            "battery.display_soc",
            "battery.high_voltage.soc_pct",
            "battery.soc_pct",
            "battery.soc",
            "battery.level",
            "battery.percent",
            "battery.socpercent",
            "battery.soc_percent",
            "battery.batterypercent",
            "battery.battery_percent"
        ]) ?? firstEntryAcross(prefixes: ["battery", "powertrain", "driving", "energy_usage"], containing: ["display_soc", "soc_pct", "soc_percent", "battery_pct", "soc"])
        let batteryPercent = rawBatteryEntry.map { formatCleanNumber($0.value, maxDecimals: 1, unit: "%") }

        // 2. EV Range (supports Lynk & Co 900 schemaVersion 7 `trip.range.electric_km` plus legacy schemas)
        let rawEvRangeEntry = firstEntry(exact: [
            "trip.range.electric_km",
            "trip.range.ev_km",
            "trip.electric_range_km",
            "trip.ev_range_km",
            "battery.high_voltage.ev_range_km",
            "battery.high_voltage.range_km",
            "battery.high_voltage.remaining_range_km",
            "battery.ev_range_km",
            "battery.electric_range_km",
            "battery.pure_ev_range_km",
            "battery.range_km",
            "battery.remaining_range_km",
            "battery.evrange",
            "battery.ev_range",
            "battery.range",
            "battery.rangekm",
            "battery.electricrange",
            "battery.electric_range",
            "powertrain.ev_range_km",
            "powertrain.electric_range_km",
            "powertrain.range.ev_km",
            "powertrain.range.electric_km",
            "powertrain.ev_range",
            "driving.ev_range_km",
            "driving.electric_range_km",
            "driving.range.ev_km",
            "driving.evrange",
            "driving.ev_range",
            "energy_usage.ev_range_km",
            "range.ev_km",
            "range.electric_km"
        ]) ?? firstEntryAcross(
            prefixes: ["trip", "battery", "powertrain", "driving", "energy_usage", "range"],
            containing: ["range.electric", "range.ev", "ev_range", "electric_range", "pure_ev_range", "battery_range", "ev_endurance", "endurance_km"]
        ) ?? firstEntryAcross(
            prefixes: ["battery"],
            containing: ["range_km", "remaining_range", "range", "endurance"]
        )
        let rawEvRange = rawEvRangeEntry?.value
        let evRangeKm = rawEvRange.map { formatCleanNumber($0, maxDecimals: 1, unit: "km") }

        // 3. Fuel Range (for PHEV / Lynk & Co 900 EM-P: `trip.range.fuel_km`, `trip.fuel.range_km`)
        let rawFuelRangeEntry = firstEntry(exact: [
            "trip.range.fuel_km",
            "trip.fuel.range_km",
            "trip.fuel_range_km",
            "powertrain.fuel_range_km",
            "powertrain.fuel.range_km",
            "powertrain.range.fuel_km",
            "powertrain.oil_range_km",
            "powertrain.gas_range_km",
            "powertrain.ice_range_km",
            "driving.fuel_range_km",
            "driving.range.fuel_km",
            "fuel.range_km",
            "range.fuel_km",
            "energy_usage.fuel_range_km"
        ]) ?? firstEntryAcross(
            prefixes: ["trip", "powertrain", "driving", "fuel", "range", "energy_usage"],
            containing: ["range.fuel", "fuel.range", "fuel_range", "oil_range", "gas_range", "ice_range", "range_fuel"]
        )
        let rawFuelRange = rawFuelRangeEntry?.value
        let fuelRangeKm = rawFuelRange.map { formatCleanNumber($0, maxDecimals: 1, unit: "km") }

        // 4. Total / Combined Range (`trip.range.combined_km`, or auto-sum EV + Fuel)
        let rawTotalRangeEntry = firstEntry(exact: [
            "trip.range.combined_km",
            "trip.range.total_km",
            "trip.combined_range_km",
            "trip.total_range_km",
            "driving.total_range_km",
            "driving.combined_range_km",
            "driving.remaining_range_km",
            "driving.range.total_km",
            "driving.range.combined_km",
            "powertrain.total_range_km",
            "powertrain.combined_range_km",
            "powertrain.remaining_range_km",
            "powertrain.range.total_km",
            "powertrain.range.combined_km",
            "powertrain.hybrid_range_km",
            "driving.totalrange",
            "driving.total_range",
            "powertrain.totalrange",
            "powertrain.total_range",
            "powertrain.combinedrange",
            "powertrain.combined_range",
            "energy_usage.total_range_km",
            "range.total_km",
            "range.combined_km",
            "driving.range_km",
            "driving.range",
            "powertrain.range_km"
        ]) ?? firstEntryAcross(
            prefixes: ["trip", "powertrain", "driving", "energy_usage", "range", "owner_insights"],
            containing: ["range.combined", "range.total", "total_range", "combined_range", "hybrid_range", "cruising_range", "remaining_range"]
        )
        let rawTotalRange = rawTotalRangeEntry?.value
        let totalRangeKm: String?
        if let rawTotalRange {
            totalRangeKm = formatCleanNumber(rawTotalRange, maxDecimals: 1, unit: "km")
        } else if let evStr = rawEvRange, let fuelStr = rawFuelRange,
                  let evVal = Double(evStr), let fuelVal = Double(fuelStr),
                  evVal >= 0, fuelVal >= 0, (evVal + fuelVal) > 0 {
            totalRangeKm = formatCleanNumber(String(evVal + fuelVal), maxDecimals: 1, unit: "km")
        } else {
            totalRangeKm = nil
        }

        // 5. Remaining Fuel (supports BOTH % and Liters; shows `88% (49 L)` when both are reported!)
        let rawFuelPctEntry = firstEntry(exact: [
            "trip.fuel.level_pct",
            "trip.fuel.remaining_pct",
            "trip.fuel_level_pct",
            "powertrain.fuel_level_pct",
            "powertrain.fuel.level_pct",
            "powertrain.fuel.remaining_pct",
            "powertrain.fuel_pct",
            "powertrain.fuellevel",
            "powertrain.fuel_level",
            "powertrain.fuelpercent",
            "powertrain.fuel_percent",
            "powertrain.remaining_fuel_pct",
            "driving.fuel_level_pct",
            "driving.fuel_pct",
            "driving.fuel_level",
            "fuel.level_pct",
            "fuel.remaining_pct",
            "fuel.level",
            "battery.fuel_level_pct",
            "battery.fuellevel",
            "battery.fuel_level",
            "energy_usage.fuel_level_pct"
        ]) ?? firstEntryAcross(
            prefixes: ["trip", "powertrain", "driving", "fuel", "energy_usage", "battery"],
            containing: ["fuel.level_pct", "fuel_level_pct", "fuel_pct", "fuel_percent", "remaining_fuel_pct", "tank_level"],
            excluding: ["available", "valid", "supported", "unit", "timestamp", "updated", "range", "consumption", "economy", "avg", "average", "rate", "cost", "price", "used", "status", "warning", "low", "level_l", "liters", "volume"]
        )
        let rawFuelLitersEntry = firstEntry(exact: [
            "trip.fuel.level_l",
            "trip.fuel.remaining_l",
            "trip.fuel_level_l",
            "powertrain.fuel_remaining_l",
            "powertrain.fuel.remaining_l",
            "powertrain.fuel_volume_l",
            "powertrain.fuel_l",
            "driving.fuel_remaining_l",
            "fuel.remaining_l",
            "fuel.level_l"
        ]) ?? firstEntryAcross(
            prefixes: ["trip", "powertrain", "driving", "fuel"],
            containing: ["fuel.level_l", "fuel_level_l", "fuel_remaining_l", "remaining_fuel_l", "fuel_volume", "fuel_liters"],
            excluding: ["available", "valid", "supported", "unit", "timestamp", "updated", "range", "consumption", "oldest", "per_100km", "pct", "percent"]
        )
        let rawFuelPct = rawFuelPctEntry?.value
        let rawFuelLiters = rawFuelLitersEntry?.value
        let fuelLevel: String?
        if let pct = rawFuelPct, let liters = rawFuelLiters {
            fuelLevel = "\(formatCleanNumber(pct, maxDecimals: 1, unit: "%")) (\(formatCleanNumber(liters, maxDecimals: 1, unit: "L")))"
        } else if let pct = rawFuelPct {
            fuelLevel = formatCleanNumber(pct, maxDecimals: 1, unit: "%")
        } else if let liters = rawFuelLiters {
            fuelLevel = formatCleanNumber(liters, maxDecimals: 1, unit: "L")
        } else {
            fuelLevel = nil
        }

        // 6. Cumulative Odometer (`trip.trip.total_odometer_km` in schemaVersion 7)
        let rawOdoEntry = firstEntry(exact: [
            "trip.trip.total_odometer_km",
            "trip.total_odometer_km",
            "trip.odometer_km",
            "trip.odometer",
            "trip.total_mileage_km",
            "trip.total_distance_km",
            "trip.totalmileage",
            "trip.total_mileage",
            "driving.odometer_km",
            "driving.total_mileage_km",
            "driving.total_distance_km",
            "driving.odo_km",
            "driving.odometer",
            "driving.odometerkm",
            "driving.totalmileage",
            "driving.total_mileage",
            "driving.mileage_km",
            "driving.mileage",
            "owner_insights.odometer_km",
            "owner_insights.total_mileage_km",
            "owner_insights.total_distance_km",
            "powertrain.odometer_km",
            "odometer.total_km",
            "odometer.km",
            "odometer_km",
            "total_mileage_km",
            "total_distance_km"
        ]) ?? firstEntryAcross(
            prefixes: ["trip", "driving", "owner_insights", "powertrain", "odometer", "vehicle", "energy_usage"],
            containing: ["total_odometer", "odometer", "total_mileage", "total_distance", "cumulative_mileage", "odo_km", "mileage_km", "mileage"],
            excluding: ["available", "valid", "supported", "unit", "timestamp", "updated", "trip_a", "trip_b", "since", "charge", "last", "today", "month", "week", "service", "maintenance", "next", "remaining", "range", "oldest"]
        )
        let odometerKm = rawOdoEntry.map { formatCleanNumber($0.value, maxDecimals: 1, unit: "km") }

        let rawGearEntry = firstEntry(exact: [
            "vehicle.gear", "vehicle_live.gear",
            "driving.gear", "driving.gear_name", "driving.gear_position", "driving.gearname", "powertrain.gear"
        ]) ?? firstEntryAcross(prefixes: ["vehicle", "vehicle_live", "driving", "powertrain"], containing: ["gear"], excluding: ["age", "agems", "age_ms", "available", "valid", "quality", "qf", "code", "raw"])
        let gear = rawGearEntry.map { localizeEnumValue($0.value, subKey: "gear") }

        let rawSpeed = firstValue(exact: [
            "vehicle.speedkmh", "vehicle_live.speed_kmh",
            "driving.speed_kmh", "driving.vehicle_speed_kmh", "driving.speed", "driving.speedkmh", "driving.vehiclespeed"
        ]) ?? firstEntryAcross(prefixes: ["vehicle", "vehicle_live", "driving"], containing: ["speed_kmh", "speedkmh", "vehicle_speed"], excluding: ["wheel_speed", "age", "agems", "age_ms", "quality", "qf"])?.value
        let speedKmh = rawSpeed.map { formatCleanNumber($0, maxDecimals: 1, unit: "km/h") }

        let rawCabinTempEntry = firstEntry(exact: [
            "climate.front_c",
            "climate.cabin_temp_c", "climate.interior_temp_c", "climate.cabintemp", "climate.cabin_temp",
            "climate.interiortemp", "climate.interior_temp", "climate.insidetemp", "climate.inside_temp",
            "climate.temp_c", "climate.temp",
            "environment.cabin_temp_c", "environment.cabin_temp"
        ]) ?? firstEntryAcross(prefixes: ["climate", "environment"], containing: ["cabin_temp", "interior_temp", "inside_temp", "front_c"])
        let cabinTemp = rawCabinTempEntry.map { formatCleanNumber($0.value, maxDecimals: 1, unit: "°C") }

        let rawOutsideTempEntry = firstEntry(exact: [
            "environment.outside_temp_c", "environment.ambient_temp_c", "environment.exterior_temp_c",
            "environment.outsidetemp", "environment.outside_temp", "environment.ambienttemp",
            "environment.ambient_temp", "environment.exteriortemp", "environment.exterior_temp",
            "climate.outside_temp_c", "climate.ambient_temp_c", "climate.outsidetemp", "climate.outside_temp"
        ]) ?? firstEntryAcross(prefixes: ["environment", "climate"], containing: ["outside_temp", "ambient_temp", "exterior_temp"])
        let outsideTemp = rawOutsideTempEntry.map { formatCleanNumber($0.value, maxDecimals: 1, unit: "°C") }

        let rawSuspensionEntry = firstEntry(exact: [
            "suspension.height_label", "suspension.height_level", "suspension.height_mm",
            "suspension.height", "suspension.level", "suspension.mode", "suspension.heightlabel"
        ]) ?? firstEntryAcross(prefixes: ["suspension"], containing: ["height_label", "height_level", "height", "mode"])
        let rawSuspension = rawSuspensionEntry?.value
        let suspensionHeight = rawSuspension.map { localizeEnumValue($0, subKey: "suspension") }

        let rawChargingEntry = firstEntry(exact: [
            "owner_insights.charging.state", "owner_insights.charging.status",
            "battery.charging.state", "battery.charging.status", "battery.charging_state",
            "battery.chargingstate", "battery.chargestatus", "battery.charge_status", "battery.charging"
        ]) ?? firstEntryAcross(prefixes: ["owner_insights", "battery", "powertrain"], containing: ["charging.state", "charging_state", "charge_status"])
        let chargingState = rawChargingEntry.map { localizeEnumValue($0.value, subKey: "charging_state") }

        let rawDriveModeEntry = firstEntry(exact: [
            "driving.drive_mode", "driving.mode", "powertrain.drive_mode", "powertrain.mode"
        ]) ?? firstEntryAcross(prefixes: ["driving", "powertrain"], containing: ["drive_mode"])
        let driveMode = rawDriveModeEntry.map { localizeEnumValue($0.value, subKey: "drive_mode") }

        let rawLowVoltage = firstValue(exact: [
            "battery.low_voltage.voltage_v", "battery.low_voltage_v", "battery.12v_voltage_v",
            "battery.aux_voltage_v", "battery.lv_voltage_v"
        ])
        let lowVoltageV = rawLowVoltage.map { formatCleanNumber($0, maxDecimals: 2, unit: "V") }

        // Keys already featured in the top Hero KPI cards (kept in `sections` for search, not duplicated inside engineering)
        let heroDisplayedKeys = Set([
            rawBatteryEntry?.key,
            rawEvRangeEntry?.key,
            rawFuelRangeEntry?.key,
            rawTotalRangeEntry?.key,
            rawFuelPctEntry?.key,
            rawFuelLitersEntry?.key,
            rawOdoEntry?.key,
            rawGearEntry?.key,
            rawCabinTempEntry?.key,
            rawOutsideTempEntry?.key,
            rawSuspensionEntry?.key,
            rawChargingEntry?.key,
            rawDriveModeEntry?.key
        ].compactMap { $0 })

        // Four-wheel tire readings
        let tireSpecs: [(id: String, title: String, aliases: [String])] = [
            ("fl", "左前轮", ["fl", "frontleft", "front_left", "leftfront", "left_front"]),
            ("fr", "右前轮", ["fr", "frontright", "front_right", "rightfront", "right_front"]),
            ("rl", "左后轮", ["rl", "rearleft", "rear_left", "leftrear", "left_rear"]),
            ("rr", "右后轮", ["rr", "rearright", "rear_right", "rightrear", "right_rear"])
        ]
        let tires: [VehicleTireReading] = tireSpecs.map { spec in
            let pressure = findTireField(in: lowerMap, wheelAliases: spec.aliases, metricHints: ["pressure", "kpa", "bar", "psi"], excluding: ["warning", "alarm", "status", "stale", "low"])
                .map { formatTirePressure($0) }
            let temp = findTireField(in: lowerMap, wheelAliases: spec.aliases, metricHints: ["temp", "celsius", "_c"], excluding: ["warning", "alarm", "status", "stale", "low"])
                .map { formatCleanNumber($0, maxDecimals: 1, unit: "°C") }
            let status = resolveTireStatus(in: lowerMap, wheelAliases: spec.aliases)
            return VehicleTireReading(
                id: spec.id,
                positionTitle: spec.title,
                pressure: pressure,
                temperature: temp,
                status: status
            )
        }
        let hasTireDiagramData = tires.contains(where: \.hasData)

        // Group telemetry namespaces into clean Chinese sections, ordered by everyday owner priority
        let sectionCatalog: [(id: String, title: String, icon: String)] = [
            ("trip", "行程与续航", "map"),
            ("battery", "电池与电瓶", "battery.100.bolt"),
            ("climate", "空调与座舱", "thermometer.medium"),
            ("suspension", "空气悬架", "arrow.up.and.down.circle"),
            ("owner_insights", "用车洞察", "chart.bar.doc.horizontal"),
            ("thermal", "机油与热管理", "flame"),
            ("energy_usage", "能耗统计", "bolt.circle"),
            ("driving", "行驶状态", "speedometer"),
            ("environment", "车外环境", "cloud.sun.fill"),
            ("tires", "四轮胎压与胎温", "car.circle"),
            ("powertrain", "动力系统", "fuelpump.fill"),
            ("range", "续航详情", "road.lanes"),
            ("fuel", "燃油详情", "fuelpump"),
            ("odometer", "里程详情", "gauge")
        ]

        let isChargingActive = isTruthyFlag(lowerMap["owner_insights.charging.active"])
            || isTruthyFlag(lowerMap["battery.charging.active"])
        let isExternalDischargeActive = isTruthyFlag(lowerMap["owner_insights.external_discharge.active"])
        let hasSuspensionHeightLabel = lowerMap["suspension.height_label"].map { !$0.isEmpty } ?? false
        let hasTripFuelRange = lowerMap["trip.range.fuel_km"].map { !$0.isEmpty } ?? false
        let hasWiperPositionLabel = lowerMap["environment.wiper.position_label"].map { !$0.isEmpty } ?? false

        var allSections: [VehicleTelemetrySection] = []
        var primarySections: [VehicleTelemetrySection] = []
        var engineeringSections: [VehicleTelemetrySection] = []

        for entry in sectionCatalog {
            let prefix = entry.id + "."
            let matching = flatState
                .filter { $0.key.lowercased().hasPrefix(prefix) }
                .sorted { $0.key < $1.key }
            guard !matching.isEmpty else { continue }

            var allMetrics: [VehicleTelemetryMetric] = []
            var ownerMetrics: [VehicleTelemetryMetric] = []
            var engMetrics: [VehicleTelemetryMetric] = []

            for (rawKey, rawVal) in matching {
                let trimmed = rawVal.trimmingCharacters(in: .whitespacesAndNewlines)
                let subKey = String(rawKey.dropFirst(prefix.count))
                let lowerSub = subKey.lowercased()
                let lowerFullKey = rawKey.lowercased()
                if shouldHideTechnicalSubKey(namespace: entry.id, subKey: subKey) { continue }
                guard isMeaningfulValue(subKey: subKey, value: trimmed) else { continue }
                if isInactiveDiagnosticFlag(subKey: subKey, value: trimmed) { continue }

                // Context-aware deduplication & zero-noise suppression for real Lynk & Co 900 schema v7
                if entry.id == "suspension", hasSuspensionHeightLabel,
                   (lowerSub == "height_level" || lowerSub == "target_height_level") {
                    continue
                }
                if entry.id == "trip", hasTripFuelRange, lowerSub == "fuel.range_km" {
                    continue
                }
                if entry.id == "trip", lowerSub == "fuel.instant_consumption_l_per_100km", isFalsyFlag(trimmed) {
                    continue
                }
                if entry.id == "environment", hasWiperPositionLabel, lowerSub == "wiper.parked" {
                    continue
                }
                if entry.id == "environment",
                   (lowerSub == "weather.typhoon_level" || lowerSub == "weather.wind_level"),
                   isFalsyFlag(trimmed) {
                    continue
                }
                if entry.id == "energy_usage",
                   (lowerSub == "seats.heating_power_index" || lowerSub == "seats.ventilation_power_index"),
                   isFalsyFlag(trimmed) {
                    continue
                }
                if entry.id == "driving",
                   lowerSub.hasPrefix("stability."),
                   lowerSub.hasSuffix("active"),
                   isFalsyFlag(trimmed) {
                    continue
                }
                if entry.id == "owner_insights", !isChargingActive,
                   lowerSub.hasPrefix("charging."),
                   lowerSub != "charging.state" && lowerSub != "charging.status" && lowerSub != "charging.session_energy_kwh" {
                    continue
                }
                if entry.id == "owner_insights", !isExternalDischargeActive,
                   lowerSub.hasPrefix("external_discharge.") {
                    continue
                }

                let metric = VehicleTelemetryMetric(
                    rawKey: rawKey,
                    label: friendlyMetricLabel(namespace: entry.id, subKey: subKey),
                    value: friendlyMetricValue(subKey: subKey, value: trimmed)
                )
                allMetrics.append(metric)

                // Never duplicate Hero KPI cards or 4-wheel Tire Diagram rows inside primary or engineering lists
                if heroDisplayedKeys.contains(lowerFullKey) { continue }
                if entry.id == "tires" && hasTireDiagramData { continue }

                let showInPrimary: Bool
                if !isEngineeringMetric(namespace: entry.id, subKey: subKey) {
                    switch (entry.id, lowerSub) {
                    case ("trip", "trip.distance_km"), ("trip", "trip.driving_minutes"):
                        showInPrimary = (Double(trimmed) ?? 0) > 0
                    case ("owner_insights", "charging.session_energy_kwh"):
                        showInPrimary = (Double(trimmed) ?? 0) > 0
                    case ("owner_insights", "charging.actual_power_kw"):
                        showInPrimary = isChargingActive
                    case ("owner_insights", _) where lowerSub.hasPrefix("external_discharge."):
                        showInPrimary = isExternalDischargeActive
                    case ("owner_insights", _) where lowerSub.hasPrefix("vehicle_health."):
                        showInPrimary = isTruthyFlag(trimmed)
                    case ("suspension", "target_height_label"):
                        showInPrimary = trimmed != rawSuspension
                    default:
                        showInPrimary = true
                    }
                    if showInPrimary {
                        ownerMetrics.append(metric)
                    }
                } else {
                    engMetrics.append(metric)
                }
            }

            if !allMetrics.isEmpty {
                allSections.append(VehicleTelemetrySection(
                    id: entry.id,
                    title: entry.title,
                    systemImage: entry.icon,
                    metrics: allMetrics
                ))
            }
            if !ownerMetrics.isEmpty {
                primarySections.append(VehicleTelemetrySection(
                    id: entry.id,
                    title: entry.title,
                    systemImage: entry.icon,
                    metrics: ownerMetrics
                ))
            }
            if !engMetrics.isEmpty {
                engineeringSections.append(VehicleTelemetrySection(
                    id: "\(entry.id)_eng",
                    title: "\(entry.title)（专业参数）",
                    systemImage: entry.icon,
                    metrics: engMetrics
                ))
            }
        }

        let availCount = officialAvailableSectionCount(in: lowerMap)
        return VehicleTelemetrySnapshot(
            hasOfficialAvailability: availCount > 0,
            availableSectionCount: availCount,
            batteryPercent: batteryPercent,
            evRangeKm: evRangeKm,
            fuelRangeKm: fuelRangeKm,
            totalRangeKm: totalRangeKm,
            fuelLevel: fuelLevel,
            odometerKm: odometerKm,
            gear: gear,
            speedKmh: speedKmh,
            cabinTemp: cabinTemp,
            outsideTemp: outsideTemp,
            suspensionHeight: suspensionHeight,
            chargingState: chargingState,
            driveMode: driveMode,
            lowVoltageV: lowVoltageV,
            tires: tires,
            sections: allSections,
            primarySections: primarySections,
            engineeringSections: engineeringSections
        )
    }

    // MARK: - Filtering Invalid / Technical / Engineering Keys

    private static let invalidValueTokens: Set<String> = [
        "", "null", "nil", "nan", "--", "-", "n/a", "na", "none",
        "unknown", "unavailable", "unsupported", "not_supported", "not_available",
        "invalid", "error", "uninitialized", "unset", "not_ready", "not_applicable"
    ]

    private static let invalidNumericSentinels: Set<Int> = [
        -999, -9999, -32768, 32767, 65534, 65535, 999999, 2147483647, -2147483648
    ]

    private static func isMeaningfulValue(subKey: String, value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        if invalidValueTokens.contains(lower) { return false }

        if let num = Double(trimmed) {
            guard let roundedInt = Int(exactly: num.rounded()) else { return false }
            if abs(num - Double(roundedInt)) < 1e-6, invalidNumericSentinels.contains(roundedInt) {
                return false
            }
            let lowerKey = subKey.lowercased()
            let leaf = lowerKey.split(separator: ".").last.map(String.init) ?? lowerKey
            // Common VHAL / CAN sentinel values for missing sensors
            if (leaf.contains("temp") || lowerKey.hasSuffix("_c")) && (num <= -80 || num >= 200) {
                return false
            }
            if (lowerKey.hasSuffix("_pct") || lowerKey.hasSuffix("_percent")) && (num < 0 || num > 105) {
                return false
            }
            if (leaf == "pressure" || lowerKey.hasSuffix("_kpa") || lowerKey.hasSuffix("_bar")
                || lowerKey.hasSuffix("_psi")) && num <= 0 {
                return false
            }
            if (leaf.contains("cell_max") || leaf.contains("cell_min")) && num <= 0 {
                return false
            }
            if (leaf.contains("odometer") || leaf.contains("mileage") || leaf.contains("range")) && num < 0 {
                return false
            }
        }
        return true
    }

    private static func isInactiveDiagnosticFlag(subKey: String, value: String) -> Bool {
        let lowerVal = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard lowerVal == "false" || lowerVal == "0" || lowerVal == "none" || lowerVal == "no_fault" else {
            return false
        }
        let lowerKey = subKey.lowercased()
        let diagnosticTokens = [
            "fault", "error", "warning", "alarm", "leak", "overheat", "abnormal",
            "alert", "dtc", "malfunction", "_low"
        ]
        return diagnosticTokens.contains(where: { lowerKey.contains($0) })
    }

    private static func shouldHideTechnicalSubKey(namespace: String, subKey: String) -> Bool {
        let ns = namespace.lowercased()
        let lower = subKey.lowercased()
        let leaf = lower.split(separator: ".").last.map(String.init) ?? lower

        // Permanently hide raw CAN-bus reverse-engineering debug trees (~250 noisy fields in schema v7)
        if lower.hasPrefix("decoded_signal_meta.") || lower.hasPrefix("decoded_signals.") {
            return true
        }
        // `powertrain.elec_motor_2.*` duplicates `isg_motor.*`; `powertrain.*.label` & `dc_power.kind` are dev notes
        if ns == "powertrain", lower.hasPrefix("elec_motor_2.") || lower == "dc_power.kind" || leaf == "label" {
            return true
        }
        // `thermal.engine.coolant_display_pct` reports 0% when engine is off (false-alarm noise); `oil_level_status` is raw enum code
        if ns == "thermal", lower == "engine.coolant_display_pct" || lower == "engine.oil_level_status" {
            return true
        }

        let hiddenExact: Set<String> = [
            "available", "supported", "valid", "ok", "read_only", "readonly",
            "revision", "configrevision", "config_revision",
            "updated_at", "updatedat", "sampled_at", "timestamp", "ts", "age_ms", "age_sec", "agems",
            "source", "provider", "source_label", "electric_source",
            "raw", "raw_value", "raw_code", "code", "error", "reason", "schema", "version",
            "stale", "cached", "fresh", "frame", "kind", "unit",
            "available_count", "field_count", "sample_count", "id", "index",
            "power_pair_ready", "sensor_status", "unit_confirmed",
            "physical_mapping_confirmed", "ecu_validity_confirmed",
            "front_sensor_fan_running", "rear_sensor_fan_running"
        ]
        if hiddenExact.contains(lower) || hiddenExact.contains(leaf) {
            return true
        }
        let hiddenSuffixes = [
            ".available", ".supported", ".valid", "_available", "_supported", "_valid",
            "_raw", "_code", "_ts", "_timestamp", "_updated_at", "_age_ms", "_age_sec", "agems",
            "_quality", "_qf", "_confirmed", "_sensor_fan_running", "_source_label"
        ]
        return hiddenSuffixes.contains(where: { lower.hasSuffix($0) })
    }

    // Everyday owner metrics that complement the top Hero cards and four-wheel tire diagram.
    // Anything not in this whitelist automatically stays collapsed inside "更多专业 / 工程参数".
    private static let ownerDetailKeys: [String: Set<String>] = [
        "trip": [
            "fuel.average_consumption_l_per_100km",
            "trip.electric_total_km",
            "trip.engine_total_km",
            "trip.distance_km",
            "trip.driving_minutes"
        ],
        "battery": [
            "high_voltage.available_discharge_kwh",
            "high_voltage.temp_avg_c",
            "low_voltage.voltage_v",
            "low_voltage.soh_pct",
            "charging.remaining_min",
            "charging.remaining_minutes",
            "charging.target_soc_pct"
        ],
        "climate": ["rear_c", "rear_temp_c", "ac_on", "hvac_on"],
        "suspension": ["target_height_label"],
        "thermal": ["engine.oil_level_pct"],
        "owner_insights": [
            "charging.session_energy_kwh",
            "charging.actual_power_kw",
            "external_discharge.active", "external_discharge.actual_power_kw",
            "external_discharge.session_energy_kwh",
            "vehicle_health.coolant_low", "vehicle_health.washer_fluid_low",
            "vehicle_health.fuel_leak_warning", "vehicle_health.hydraulic_leak_warning",
            "vehicle_health.warning"
        ]
    ]

    public static func isEngineeringMetric(namespace: String, subKey: String) -> Bool {
        ownerDetailKeys[namespace.lowercased()]?.contains(subKey.lowercased()) != true
    }

    private static func tireMetricKey(_ subKey: String, wheelAliases: [String]) -> String? {
        let wrappedKey = "_\(subKey.replacingOccurrences(of: ".", with: "_"))_"
        for alias in wheelAliases {
            if let wheel = wrappedKey.range(of: "_\(alias)_") {
                let metric = wrappedKey[wheel.upperBound...].dropLast()
                if !metric.isEmpty { return String(metric) }
                return String(wrappedKey[..<wheel.lowerBound].dropFirst())
            }
            if subKey.hasPrefix(alias) {
                let metric = subKey.dropFirst(alias.count)
                if ["pressure", "temp", "status", "warning", "alarm"].contains(where: { metric.hasPrefix($0) }) {
                    return String(metric)
                }
            }
        }
        return nil
    }

    private static func findTireField(
        in lowerMap: [String: String],
        wheelAliases: [String],
        metricHints: [String],
        excluding: [String]
    ) -> String? {
        let tireKeys = lowerMap.keys.filter { $0.hasPrefix("tires.") }.sorted()
        for key in tireKeys {
            let sub = String(key.dropFirst("tires.".count))
            guard let metric = tireMetricKey(sub, wheelAliases: wheelAliases),
                  !shouldHideTechnicalSubKey(namespace: "tires", subKey: metric),
                  !excluding.contains(where: { metric.contains($0) }) else { continue }
            if metricHints.contains(where: { metric.contains($0) }),
               let val = lowerMap[key], isMeaningfulValue(subKey: metric, value: val) {
                return val
            }
        }
        return nil
    }

    private static func resolveTireStatus(
        in lowerMap: [String: String],
        wheelAliases: [String]
    ) -> String? {
        let tireKeys = lowerMap.keys.filter { $0.hasPrefix("tires.") }.sorted()
        var sawAnyWarningFlag = false
        var activeWarnings: [String] = []
        var explicitStatus: String?
        let warningLabels = [
            "fast_loss_warning": "快速漏气",
            "pressure_warning": "胎压异常",
            "temperature_warning": "胎温异常",
            "sensor_battery_low": "传感器低电",
            "system_warning": "系统预警",
            "warning": "胎压预警",
            "alarm": "胎压预警"
        ]

        for key in tireKeys {
            let sub = String(key.dropFirst("tires.".count))
            guard let metric = tireMetricKey(sub, wheelAliases: wheelAliases),
                  let val = lowerMap[key], isMeaningfulValue(subKey: metric, value: val) else { continue }

            if let warning = warningLabels[metric], isTruthyFlag(val) {
                if !activeWarnings.contains(warning) { activeWarnings.append(warning) }
            } else if warningLabels[metric] != nil, isFalsyFlag(val) {
                sawAnyWarningFlag = true
            } else if ["status", "state", "warning", "alarm"].contains(metric),
                      !isFalsyFlag(val), !isTruthyFlag(val) {
                explicitStatus = localizeEnumValue(val, subKey: "tire_status")
            }
        }

        if !activeWarnings.isEmpty {
            return activeWarnings.joined(separator: " / ")
        }
        if let explicitStatus {
            return explicitStatus
        }
        return sawAnyWarningFlag ? "正常" : nil
    }

    // MARK: - Clean Numeric & Unit Formatting (Removes IEEE-754 Float Artifacts)

    public static func formatCleanNumber(_ raw: String, maxDecimals: Int, unit: String?) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let num = Double(trimmed), num.isFinite else {
            if let unit, !unit.isEmpty, !trimmed.lowercased().contains(unit.lowercased()) {
                return unit == "%" || unit == "°C" || unit == "°" ? "\(trimmed)\(unit)" : "\(trimmed) \(unit)"
            }
            return trimmed
        }
        let formatted = cleanDecimalString(num, maxDecimals: maxDecimals)
        guard let unit, !unit.isEmpty else { return formatted }
        if unit == "%" || unit == "°C" || unit == "°" {
            return "\(formatted)\(unit)"
        }
        return "\(formatted) \(unit)"
    }

    private static func cleanDecimalString(_ value: Double, maxDecimals: Int) -> String {
        let decimals = max(0, min(4, maxDecimals))
        let factor = pow(10.0, Double(decimals))
        let rounded = (value * factor).rounded() / factor
        let normalized = abs(rounded) < 1e-9 ? 0.0 : rounded
        let raw = String(format: "%.\(decimals)f", normalized)
        if !raw.contains(".") { return raw }
        var out = raw
        while out.last == "0" { out.removeLast() }
        if out.last == "." { out.removeLast() }
        return out
    }

    private static func formatTirePressure(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        if lower.contains("bar") || lower.contains("kpa") || lower.contains("psi") {
            return trimmed
        }
        if let num = Double(trimmed), num.isFinite {
            if num > 20 {
                return String(format: "%.0f kPa (%.2f bar)", num, num / 100.0)
            } else {
                return String(format: "%.2f bar", num)
            }
        }
        return trimmed
    }

    private static func formatTimestampIfEpoch(_ raw: String) -> String? {
        guard let val = Double(raw.trimmingCharacters(in: .whitespacesAndNewlines)), val > 1_500_000_000 else {
            return nil
        }
        let seconds = val > 10_000_000_000 ? val / 1000.0 : val
        let date = Date(timeIntervalSince1970: seconds)
        let df = DateFormatter()
        df.dateFormat = "MM-dd HH:mm:ss"
        return df.string(from: date)
    }

    // MARK: - Value Localization (Units + English Enums -> Chinese)

    public static func friendlyMetricValue(subKey: String, value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowerVal = trimmed.lowercased()
        let lowerKey = subKey.lowercased()

        if isTruthyFlag(lowerVal) || isFalsyFlag(lowerVal) {
            let isOn = isTruthyFlag(lowerVal)
            if lowerKey.hasSuffix("rain_detected") { return isOn ? "有雨" : "无雨" }
            if lowerKey == "external_discharge.active" { return isOn ? "对外放电中" : "未开启" }
            if lowerKey == "charging.active" { return isOn ? "充电中" : "未在充电" }
            if lowerKey == "charging.complete" { return isOn ? "已完成" : "未完成" }
            if lowerKey.hasSuffix(".parked") || lowerKey == "parked" { return isOn ? "已停驻" : "未停驻" }
            if lowerKey.contains("warning") || lowerKey.contains("fault") || lowerKey.hasSuffix("_low") {
                return isOn ? "告警 / 异常" : "正常"
            }
            if lowerKey.hasSuffix("_on") || lowerKey.hasSuffix("_enabled") || lowerKey.hasSuffix("_open")
                || lowerKey.hasSuffix(".enabled") || lowerKey.hasSuffix(".active") || lowerKey == "active" || lowerKey == "enabled" {
                return isOn ? "开启" : "关闭"
            }
            if lowerKey == "paused" || lowerKey.hasSuffix(".paused") {
                return isOn ? "已暂停" : "未暂停"
            }
            if lowerKey == "configured" || lowerKey.hasSuffix(".configured") {
                return isOn ? "已配置" : "未配置"
            }
            if lowerKey == "authorized" || lowerKey.hasSuffix(".authorized") {
                return isOn ? "已授权" : "未授权"
            }
            if lowerKey.hasSuffix("_connected") || lowerKey.hasSuffix(".connected") {
                return isOn ? "已连接" : "未连接"
            }
            if lowerKey.hasSuffix("locked") {
                return isOn ? "已锁车" : "未锁车"
            }
        }
        if lowerVal == "true" { return "开启 / 是" }
        if lowerVal == "false" { return "关闭 / 否" }

        if lowerKey.hasSuffix("_at") || lowerKey.hasSuffix("timestamp") || lowerKey.hasSuffix("_ts") || lowerKey.hasSuffix("updatedat") {
            if let formattedDate = formatTimestampIfEpoch(trimmed) {
                return formattedDate
            }
        }

        // Unit-based numeric formatting: check explicit unit suffixes FIRST so parent prefixes like `high_voltage.` never hijack child metrics
        if let num = Double(trimmed), num.isFinite {
            let leaf = lowerKey.split(separator: ".").last.map(String.init) ?? lowerKey

            // 1. Explicit unit suffixes (highest priority)
            if lowerKey.hasSuffix("_kwh_per_100km") {
                return formatCleanNumber(trimmed, maxDecimals: 1, unit: "kWh/100km")
            }
            if lowerKey.hasSuffix("_l_per_100km") {
                return formatCleanNumber(trimmed, maxDecimals: 1, unit: "L/100km")
            }
            if lowerKey.hasSuffix("_kpa") {
                return formatTirePressure(trimmed)
            }
            if lowerKey.hasSuffix("_bar") {
                return formatCleanNumber(trimmed, maxDecimals: 2, unit: "bar")
            }
            if lowerKey.hasSuffix("_kohm") {
                return formatCleanNumber(trimmed, maxDecimals: 0, unit: "kΩ")
            }
            if lowerKey.hasSuffix("_mohm") {
                return formatCleanNumber(trimmed, maxDecimals: 1, unit: "mΩ")
            }
            if lowerKey.hasSuffix("_ohm") {
                return formatCleanNumber(trimmed, maxDecimals: 1, unit: "Ω")
            }
            if lowerKey.hasSuffix("_kwh") {
                return formatCleanNumber(trimmed, maxDecimals: 2, unit: "kWh")
            }
            if lowerKey.hasSuffix("_kw") {
                return formatCleanNumber(trimmed, maxDecimals: 2, unit: "kW")
            }
            if lowerKey.hasSuffix("_wh") {
                return formatCleanNumber(trimmed, maxDecimals: 1, unit: "Wh")
            }
            if lowerKey.hasSuffix("_w") {
                return formatCleanNumber(trimmed, maxDecimals: 1, unit: "W")
            }
            if lowerKey.hasSuffix("_ah") {
                return formatCleanNumber(trimmed, maxDecimals: 1, unit: "Ah")
            }
            if lowerKey.hasSuffix("_mv") {
                return formatCleanNumber(trimmed, maxDecimals: 0, unit: "mV")
            }
            if lowerKey.hasSuffix("_v") {
                let decimals = (leaf.contains("cell") || abs(num) < 10) ? 3 : 1
                return formatCleanNumber(trimmed, maxDecimals: decimals, unit: "V")
            }
            if lowerKey.hasSuffix("_a") {
                return formatCleanNumber(trimmed, maxDecimals: 2, unit: "A")
            }
            if lowerKey.hasSuffix("_pct") || lowerKey.hasSuffix("_percent") {
                let decimals = leaf.contains("display") ? 1 : 2
                return formatCleanNumber(trimmed, maxDecimals: decimals, unit: "%")
            }
            if lowerKey.hasSuffix("_c") || lowerKey.hasSuffix("_celsius") {
                return formatCleanNumber(trimmed, maxDecimals: 1, unit: "°C")
            }
            if lowerKey.hasSuffix("_kmh") || lowerKey.hasSuffix("_kph") {
                return formatCleanNumber(trimmed, maxDecimals: 1, unit: "km/h")
            }
            if lowerKey.hasSuffix("_km") {
                return formatCleanNumber(trimmed, maxDecimals: 1, unit: "km")
            }
            if lowerKey.hasSuffix("_mm") {
                return formatCleanNumber(trimmed, maxDecimals: 0, unit: "mm")
            }
            if lowerKey.hasSuffix("_m") {
                return formatCleanNumber(trimmed, maxDecimals: 1, unit: "m")
            }
            if lowerKey.hasSuffix("_l") {
                return formatCleanNumber(trimmed, maxDecimals: 1, unit: "L")
            }
            if lowerKey.hasSuffix("_rpm") {
                return formatCleanNumber(trimmed, maxDecimals: 0, unit: "RPM")
            }
            if lowerKey.hasSuffix("_nm") {
                return formatCleanNumber(trimmed, maxDecimals: 1, unit: "N·m")
            }
            if lowerKey.hasSuffix("_mps2") {
                return formatCleanNumber(trimmed, maxDecimals: 2, unit: "m/s²")
            }
            if lowerKey.hasSuffix("_dps") {
                return formatCleanNumber(trimmed, maxDecimals: 1, unit: "°/s")
            }
            if lowerKey.hasSuffix("_deg") {
                return formatCleanNumber(trimmed, maxDecimals: 1, unit: "°")
            }
            if lowerKey.hasSuffix("_days") {
                return formatCleanNumber(trimmed, maxDecimals: 0, unit: "天")
            }
            if lowerKey.hasSuffix("_sec") || lowerKey.hasSuffix("_s") || lowerKey.hasSuffix("_seconds") {
                return formatCleanNumber(trimmed, maxDecimals: 0, unit: "秒")
            }
            if lowerKey.hasSuffix("_min") || lowerKey.hasSuffix("_minutes") {
                return formatCleanNumber(trimmed, maxDecimals: 0, unit: "分钟")
            }
            if lowerKey.hasSuffix("_h") || lowerKey.hasSuffix("_hr") || lowerKey.hasSuffix("_hours") {
                return formatCleanNumber(trimmed, maxDecimals: 1, unit: "小时")
            }
            if lowerKey == "cdc_mode" {
                switch Int(num.rounded()) {
                case 0: return "自动 / 默认"
                case 1: return "舒适"
                case 2: return "标准"
                case 3: return "运动"
                default: return "档位 \(Int(num.rounded()))"
                }
            }
            // 2. Leaf-name fallback hints (never match parent namespace like `high_voltage.`)
            if leaf.contains("pressure") {
                return formatTirePressure(trimmed)
            }
            if leaf.contains("voltage") {
                let decimals = (leaf.contains("cell") || abs(num) < 10) ? 3 : 1
                return formatCleanNumber(trimmed, maxDecimals: decimals, unit: "V")
            }
            if leaf.contains("current") {
                return formatCleanNumber(trimmed, maxDecimals: 2, unit: "A")
            }
            if leaf.contains("percent") || leaf == "soc" || leaf.contains("soc_") || leaf.contains("soh") || leaf.contains("soce") {
                return formatCleanNumber(trimmed, maxDecimals: 2, unit: "%")
            }
            if leaf.contains("temp") {
                return formatCleanNumber(trimmed, maxDecimals: 1, unit: "°C")
            }
            if leaf.contains("speed") {
                return formatCleanNumber(trimmed, maxDecimals: 1, unit: "km/h")
            }
            if leaf.contains("odometer") || leaf.contains("mileage") || leaf.contains("range") || leaf.contains("distance") {
                return formatCleanNumber(trimmed, maxDecimals: 1, unit: "km")
            }
            if leaf.contains("altitude") {
                return formatCleanNumber(trimmed, maxDecimals: 1, unit: "m")
            }
            return cleanDecimalString(num, maxDecimals: 2)
        }

        // If value is already a numeric string with `%` and ugly float noise like `66.85000000000001%`
        if trimmed.hasSuffix("%") {
            let numPart = String(trimmed.dropLast()).trimmingCharacters(in: .whitespaces)
            if Double(numPart) != nil {
                return formatCleanNumber(numPart, maxDecimals: 2, unit: "%")
            }
        }

        return localizeEnumValue(trimmed, subKey: lowerKey)
    }

    public static func localizeEnumValue(_ value: String, subKey: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let norm = trimmed.lowercased().replacingOccurrences(of: "-", with: "_").replacingOccurrences(of: " ", with: "_")

        if subKey.contains("gear") {
            switch norm {
            case "p", "park", "parking": return "P 挡（驻车）"
            case "r", "reverse": return "R 挡（倒车）"
            case "n", "neutral": return "N 挡（空挡）"
            case "d", "drive": return "D 挡（前进）"
            case "m", "manual": return "M 挡（手动）"
            case "s", "sport": return "S 挡（运动）"
            default: break
            }
        }

        let enumMap: [String: String] = [
            "idle": "空闲",
            "standby": "待机",
            "ready": "就绪",
            "not_charging": "未充电",
            "unplugged": "未插枪",
            "disconnected": "未连接",
            "connected": "已连接",
            "plugged": "已插枪",
            "charging": "充电中",
            "ac_charging": "交流慢充中",
            "slow_charging": "慢充中",
            "dc_charging": "直流快充中",
            "fast_charging": "快充中",
            "discharging": "对外放电中",
            "v2l": "对外放电 (V2L)",
            "full": "已充满",
            "charge_complete": "充电完成",
            "complete": "已完成",
            "completed": "已完成",
            "scheduled": "预约充电中",
            "waiting": "等待中",
            "normal": "正常 / 标准",
            "standard": "标准",
            "comfort": "舒适",
            "sport": "运动",
            "dynamic": "动态",
            "eco": "经济",
            "economy": "经济",
            "snow": "雪地",
            "offroad": "越野",
            "off_road": "越野",
            "sand": "沙地",
            "mud": "泥地",
            "hybrid": "智能混动",
            "smart": "智能模式",
            "ev": "纯电优先",
            "pure_ev": "纯电模式",
            "electric": "纯电",
            "fuel": "燃油优先",
            "performance": "性能模式",
            "custom": "自定义",
            "individual": "个性化",
            "auto": "自动",
            "manual": "手动",
            "on": "开启",
            "off": "关闭",
            "active": "运行中",
            "inactive": "未启用",
            "running": "运行中",
            "stopped": "已停止",
            "paused": "已暂停",
            "open": "开启",
            "closed": "关闭",
            "locked": "已锁车",
            "unlocked": "未锁车",
            "ok": "正常",
            "good": "良好",
            "healthy": "健康",
            "warning": "预警",
            "warn": "预警",
            "alarm": "告警",
            "alert": "告警",
            "fault": "故障",
            "error": "异常",
            "critical": "严重告警",
            "low": "偏低 / 低",
            "medium": "中等",
            "mid": "中等",
            "high": "偏高 / 高",
            "very_low": "极低 / 迎宾",
            "very_high": "极高",
            "entry": "迎宾高度",
            "heating": "加热中",
            "cooling": "制冷中",
            "ventilation": "通风中",
            "recirculate": "内循环",
            "fresh": "外循环",
            "fresh_air": "外循环",
            "park": "驻车",
            "driving": "行驶中",
            "unknown": "未知",
            "unavailable": "暂不可用",
            "none": "无"
        ]
        return enumMap[norm] ?? trimmed
    }

    // MARK: - Comprehensive Chinese Key Label Translator

    public static func friendlyMetricLabel(namespace: String, subKey: String) -> String {
        let lower = subKey.lowercased()

        // 1. Exact full sub-key matches (highest precision, matches real Lynk & Co 900 vehicle_info schema)
        let exactFullLabels: [String: String] = [
            // High-voltage battery (verified from real Lynk & Co 900 schema v7)
            "high_voltage.cell_max_v": "高压电芯最高电压",
            "high_voltage.cell_min_v": "高压电芯最低电压",
            "high_voltage.cell_diff_mv": "高压电芯压差",
            "high_voltage.cell_delta_mv": "高压电芯压差",
            "high_voltage.cell_delta_v": "高压电芯压差",
            "high_voltage.charge_limit_kw": "高压最大允许充电功率",
            "high_voltage.discharge_limit_kw": "高压最大允许放电功率",
            "high_voltage.current_a": "高压电池实时电流",
            "high_voltage.voltage_v": "高压电池总电压",
            "high_voltage.pack_voltage_v": "高压电池总电压",
            "high_voltage.power_kw": "高压电池实时功率",
            "high_voltage.display_soc_pct": "高压电池表显电量",
            "high_voltage.soc_pct": "高压电池真实电量 (SOC)",
            "high_voltage.soce_pct": "高压电池可用能量比 (SOCE)",
            "high_voltage.soh_pct": "高压电池健康度 (SOH)",
            "high_voltage.energy_condition_pct": "高压电池健康度",
            "high_voltage.insulation_kohm": "高压系统绝缘阻值",
            "high_voltage.available_discharge_kwh": "可用放电电量",
            "high_voltage.capacity_ah": "高压电池容量",
            "high_voltage.remaining_kwh": "高压电池剩余电量",
            "high_voltage.usable_kwh": "高压电池可用容量",
            "high_voltage.capacity_kwh": "高压电池标称容量",
            "high_voltage.temp_max_c": "高压电芯最高温度",
            "high_voltage.temp_min_c": "高压电芯最低温度",
            "high_voltage.temp_avg_c": "高压电池平均温度",
            "high_voltage.max_temp_c": "高压电芯最高温度",
            "high_voltage.min_temp_c": "高压电芯最低温度",
            "high_voltage.ev_range_km": "纯电剩余续航",
            "high_voltage.range_km": "纯电剩余续航",
            // Trip / Range / Fuel (verified from real Lynk & Co 900 schema v7)
            "range.electric_km": "纯电续航",
            "range.ev_km": "纯电续航",
            "range.fuel_km": "燃油续航",
            "range.combined_km": "综合续航",
            "range.total_km": "综合续航",
            "fuel.level_pct": "剩余油量（百分比）",
            "fuel.level_l": "剩余油量（升）",
            "fuel.remaining_pct": "剩余油量（百分比）",
            "fuel.remaining_l": "剩余油量（升）",
            "fuel.range_km": "燃油续航",
            "fuel.average_consumption_l_per_100km": "平均油耗",
            "fuel.instant_consumption_l_per_100km": "瞬时油耗",
            "trip.total_odometer_km": "累计总里程",
            "trip.electric_total_km": "纯电累计里程",
            "trip.engine_total_km": "燃油累计里程",
            "trip.distance_km": "本次行程里程",
            "trip.driving_minutes": "本次驾驶时长",
            // Climate (verified from real Lynk & Co 900 schema v7)
            "front_c": "前排座舱温度",
            "rear_c": "后排座舱温度",
            // Suspension (verified from real Lynk & Co 900 schema v7)
            "height_label": "当前悬架高度",
            "target_height_label": "目标悬架高度",
            "cdc_mode": "CDC 减振模式",
            "front_left_offset_mm": "左前悬架高度偏移",
            "front_right_offset_mm": "右前悬架高度偏移",
            "rear_left_offset_mm": "左后悬架高度偏移",
            "rear_right_offset_mm": "右后悬架高度偏移",
            "front_level_mm": "前轴高度",
            "rear_level_mm": "后轴高度",
            "pitch_deg": "车身俯仰角",
            // Driving / Motion / Steering (verified from real Lynk & Co 900 schema v7)
            "stability.label": "车身稳定系统",
            "motion.longitudinal_accel_mps2": "纵向加速度",
            "motion.road_slope_pct": "道路坡度",
            "motion.yaw_rate_dps": "横摆角速度",
            "steering.wheel_angle_deg": "方向盘转角",
            "steering.rear_angle_deg": "后轮转向角",
            "wheel_speed.front_left_kmh": "左前轮速",
            "wheel_speed.front_right_kmh": "右前轮速",
            "wheel_speed.rear_left_kmh": "左后轮速",
            "wheel_speed.rear_right_kmh": "右后轮速",
            // Energy Usage / Cooling / HVAC (verified from real Lynk & Co 900 schema v7)
            "hvac.total_power_w": "空调总功率",
            "hvac.ptc_actual_power_w": "PTC 加热实际功率",
            "hvac.compressor_request_limit_w": "空调压缩机限功",
            "cooling.battery_pump_power_w": "电池冷却水泵功率",
            "cooling.electric_drive_pump_power_w": "电驱冷却水泵功率",
            "cooling.electric_fan_power_w": "散热电子扇功率",
            "cooling.engine_coolant_pump_power_w": "发动机水泵功率",
            "cooling.heater_loop_pump_power_w": "暖风回路水泵功率",
            // Environment (verified from real Lynk & Co 900 schema v7)
            "precipitation.rain_detected": "降雨检测",
            "wiper.position_label": "雨刮位置",
            // Owner Insights (verified from real Lynk & Co 900 schema v7)
            "charging.session_energy_kwh": "最近充电量",
            "charging.actual_power_kw": "实时充电功率",
            "charging.station_power_kw": "充电桩功率",
            "charging.charger_voltage_v": "充电机电压",
            "charging.charger_current_a": "充电机电流",
            "external_discharge.active": "对外放电状态",
            "external_discharge.actual_power_kw": "对外放电实时功率",
            "external_discharge.session_energy_kwh": "本次对外放电量",
            "external_discharge.voltage_v": "对外放电电压",
            "external_discharge.current_a": "对外放电电流",
            "low_voltage_lifetime.service_days": "12V 电瓶服役天数",
            "low_voltage_lifetime.internal_resistance_mohm": "12V 电瓶内阻",
            "low_voltage_lifetime.charge_cycles": "12V 电瓶充电循环",
            "low_voltage_lifetime.drive_discharge_cycles": "12V 行车放电循环",
            "low_voltage_lifetime.convenience_discharge_cycles": "12V 驻车用电循环",
            "low_voltage_lifetime.quiescent_discharge_cycles": "12V 静置放电循环",
            "vehicle_health.coolant_low": "冷却液液位偏低",
            "vehicle_health.washer_fluid_low": "玻璃水液位偏低",
            "vehicle_health.fuel_leak_warning": "燃油泄漏预警",
            "vehicle_health.hydraulic_leak_warning": "液压泄漏预警",
            "vehicle_health.warning": "整车健康预警",
            // Thermal (verified from real Lynk & Co 900 schema v7)
            "engine.oil_level_pct": "发动机机油液位",
            "engine.rpm": "发动机转速",
            "coolant.high_voltage_battery_c": "高压电池冷却液温度",
            "coolant.motor_system_c": "电驱系统冷却液温度",
            "coolant.onboard_charger_c": "车载充电机冷却液温度",
            "transmission.oil_temp_c": "变速箱油温",
            // Powertrain (verified from real Lynk & Co 900 schema v7)
            "dc_power.battery_kw": "高压电池直流功率",
            "dc_power.wheel_kw": "轮驱通道直流功率",
            "dc_power.channel_one_kw": "动力通道一直流功率",
            "dc_power.channel_two_kw": "动力通道二直流功率",
            "drive_motor.motor_temp_c": "主驱电机温度",
            "drive_motor.inverter_temp_c": "主驱逆变器温度",
            "drive_motor.actual_torque_nm": "主驱电机实际扭矩",
            "drive_motor.rpm": "主驱电机转速",
            "drive_motor.estimated_mechanical_kw": "主驱估算机械功率",
            "drive_motor.max_drive_power_kw": "主驱最大驱动功率",
            "drive_motor.max_regen_power_kw": "主驱最大回收功率",
            "isg_motor.motor_temp_c": "ISG / 辅驱电机温度",
            "isg_motor.inverter_temp_c": "ISG / 辅驱逆变器温度",
            "isg_motor.actual_torque_nm": "ISG / 辅驱实际扭矩",
            "isg_motor.rpm": "ISG / 辅驱转速",
            "isg_motor.estimated_mechanical_kw": "ISG / 辅驱估算功率",
            "isg_motor.max_drive_power_kw": "ISG / 辅驱最大驱动功率",
            "isg_motor.max_regen_power_kw": "ISG / 辅驱最大回收功率",
            // Low-voltage 12V battery
            "low_voltage.voltage_v": "低压 12V 蓄电池电压",
            "low_voltage.soc_pct": "低压 12V 蓄电池电量",
            "low_voltage.soh_pct": "低压 12V 蓄电池健康度",
            "low_voltage.current_a": "低压 12V 蓄电池电流",
            "low_voltage.temp_c": "低压 12V 蓄电池温度",
            "low_voltage.state": "低压 12V 蓄电池状态",
            "low_voltage.status": "低压 12V 蓄电池状态",
            // Charging
            "charging.state": "充电状态",
            "charging.status": "充电状态",
            "charging.power_kw": "实时充电功率",
            "charging.current_a": "实时充电电流",
            "charging.voltage_v": "实时充电电压",
            "charging.remaining_min": "预计剩余充电时间",
            "charging.remaining_minutes": "预计剩余充电时间",
            "charging.target_soc_pct": "目标充电电量上限",
            "charging.gun_connected": "充电枪连接状态",
            "charging.plug_status": "充电枪状态",
            "charging.ac_connected": "交流慢充枪连接",
            "charging.dc_connected": "直流快充枪连接",
            "charging.port_open": "充电口盖状态",
            // Flat common keys
            "soc": "电池电量",
            "soc_pct": "电池电量 (SOC)",
            "display_soc_pct": "表显电量",
            "soh_pct": "电池健康度",
            "soce_pct": "可用能量比",
            "level": "电量 / 液位",
            "percent": "百分比",
            "range": "续航里程",
            "range_km": "续航里程",
            "evrange": "纯电续航",
            "ev_range": "纯电续航",
            "ev_range_km": "纯电续航",
            "totalrange": "综合续航",
            "total_range": "综合续航",
            "total_range_km": "综合续航",
            "fuellevel": "燃油液位",
            "fuel_level": "燃油液位",
            "fuel_level_pct": "剩余油量",
            "fuel_pct": "剩余油量",
            "fuel_volume_l": "剩余油箱容积",
            "fuelrange": "燃油续航",
            "fuel_range": "燃油续航",
            "fuel_range_km": "燃油续航",
            "charging": "充电状态",
            "chargingstate": "充电状态",
            "charging_state": "充电状态",
            "voltage": "电压",
            "voltage_v": "电压",
            "current": "电流",
            "current_a": "电流",
            "power": "实时功率",
            "power_kw": "实时功率",
            "odometer": "总里程",
            "odometer_km": "总里程",
            "totalmileage": "总里程",
            "total_mileage": "总里程",
            "total_mileage_km": "总里程",
            "mileage": "行驶里程",
            "mileage_km": "行驶里程",
            "speed": "当前车速",
            "speed_kmh": "当前车速",
            "gear": "当前档位",
            "gear_name": "当前档位",
            "drivemode": "驾驶模式",
            "drive_mode": "驾驶模式",
            "regen_level": "能量回收等级",
            "cabintemp": "车内温度",
            "cabin_temp": "车内温度",
            "cabin_temp_c": "车内温度",
            "interiortemp": "车内温度",
            "interior_temp": "车内温度",
            "interior_temp_c": "车内温度",
            "outsidetemp": "车外温度",
            "outside_temp": "车外温度",
            "outside_temp_c": "车外温度",
            "ambienttemp": "环境温度",
            "ambient_temp": "环境温度",
            "ambient_temp_c": "环境温度",
            "targettemp": "设定温度",
            "target_temp": "设定温度",
            "target_temp_c": "设定温度",
            "driver_temp_c": "主驾设定温度",
            "passenger_temp_c": "副驾设定温度",
            "rear_temp_c": "后排设定温度",
            "fanspeed": "风量档位",
            "fan_speed": "风量档位",
            "ac_on": "空调压缩机开关",
            "hvac_on": "空调总开关",
            "height": "悬架高度",
            "height_mm": "悬架高度",
            "height_level": "悬架高度档位",
            "damper_mode": "减振阻尼模式",
            "mode": "当前模式",
            "locked": "锁车状态",
            "playing": "灯语播放中",
            "active": "当前激活项",
            "lights.playing": "灯语播放状态",
            "lights.active": "灯语播放状态",
            "lights.configured": "灯语配置状态",
            "lights.paused": "灯语暂停状态",
            "lights.origin": "灯语控制来源",
            "lights.mode": "当前灯语模式",
            "lights.scene": "当前灯语场景",
            "lights.scenes.gaze.label": "凝视灯语状态",
            "lights.scenes.gaze.style": "凝视灯语样式",
            "wallpaper.active": "车机动态壁纸状态",
            "wallpaper.authorized": "动态壁纸授权状态",
            "wallpaper.enabled": "车机壁纸开关",
            "wallpaper.type": "动态壁纸类型",
            "wallpaper.selected": "当前选中壁纸",
            "find_car.enabled": "寻车播报开关",
            "find_car.repeat_count": "寻车播报次数",
            "find_car.volume": "寻车播报音量",
            "dashcam.active": "行车记录仪状态",
            "dashcam.recording": "行车记录仪录制状态",
            "dashcam.filecount": "记录仪文件数",
            "dashcam.lanip": "记录仪局域网地址",
            "dashcam.mode": "记录仪模式",
            "dashcam.port": "记录仪端口"
        ]
        let namespacedKey = namespace.isEmpty ? lower : "\(namespace.lowercased()).\(lower)"
        if let mapped = exactFullLabels[namespacedKey] ?? exactFullLabels[lower] {
            return mapped
        }

        // 2. Token-by-token automotive Chinese translator (handles ANY nested snake_case / camelCase key cleanly!)
        let unitSuffixTokens: Set<String> = [
            "v", "mv", "a", "ah", "kw", "w", "kwh", "wh", "pct", "percent",
            "kohm", "mohm", "ohm", "kpa", "bar", "psi", "c", "celsius",
            "km", "m", "mm", "kmh", "kph", "l", "ml", "rpm", "nm",
            "mps2", "dps", "deg", "s", "sec", "seconds", "min", "minutes", "h", "hr", "hours", "days"
        ]

        let tokenMap: [String: String] = [
            "high": "高",
            "low": "低",
            "voltage": "电压",
            "high_voltage": "高压电池",
            "low_voltage": "低压电池",
            "hv": "高压",
            "lv": "低压",
            "battery": "电池",
            "pack": "电池包",
            "cell": "电芯",
            "cells": "电芯",
            "max": "最高",
            "min": "最低",
            "avg": "平均",
            "average": "平均",
            "diff": "差值",
            "delta": "差值",
            "charge": "充电",
            "charging": "充电",
            "discharge": "放电",
            "discharging": "放电",
            "limit": "上限",
            "max_limit": "上限",
            "current": "电流",
            "power": "功率",
            "display": "表显",
            "real": "真实",
            "actual": "实际",
            "soc": "电量",
            "soce": "可用能量比",
            "soh": "健康度",
            "energy": "能量",
            "condition": "健康度",
            "health": "健康度",
            "insulation": "绝缘阻值",
            "resistance": "阻值",
            "capacity": "容量",
            "usable": "可用",
            "remaining": "剩余",
            "remain": "剩余",
            "range": "续航",
            "ev": "纯电",
            "electric": "纯电",
            "fuel": "燃油",
            "oil": "机油",
            "hybrid": "混动",
            "combined": "综合",
            "total": "总计",
            "odometer": "总里程",
            "mileage": "里程",
            "distance": "距离",
            "trip": "行程",
            "since": "自",
            "start": "启动",
            "last": "上次",
            "recent": "近期",
            "daily": "日均",
            "speed": "车速",
            "gear": "档位",
            "drive": "驾驶",
            "driving": "行驶",
            "mode": "模式",
            "state": "状态",
            "status": "状态",
            "level": "等级",
            "height": "高度",
            "suspension": "悬架",
            "damper": "阻尼",
            "stiffness": "软硬",
            "front": "前",
            "rear": "后",
            "left": "左",
            "right": "右",
            "fl": "左前",
            "fr": "右前",
            "rl": "左后",
            "rr": "右后",
            "front_left": "左前轮",
            "front_right": "右前轮",
            "rear_left": "左后轮",
            "rear_right": "右后轮",
            "tire": "轮胎",
            "tires": "轮胎",
            "pressure": "胎压",
            "temp": "温度",
            "temperature": "温度",
            "thermal": "热管理",
            "coolant": "冷却液",
            "inlet": "进水口",
            "outlet": "出水口",
            "cabin": "车内",
            "interior": "车内",
            "inside": "车内",
            "outside": "车外",
            "exterior": "车外",
            "ambient": "环境",
            "climate": "空调",
            "hvac": "空调",
            "ac": "空调",
            "fan": "风量",
            "blower": "鼓风机",
            "defrost": "除霜",
            "circulation": "循环",
            "recirculation": "内循环",
            "driver": "主驾",
            "passenger": "副驾",
            "seat": "座椅",
            "heat": "加热",
            "heating": "加热",
            "heater": "加热器",
            "vent": "通风",
            "ventilation": "通风",
            "cooling": "制冷",
            "steering": "方向盘",
            "angle": "转角",
            "brake": "制动",
            "accel": "加速",
            "pedal": "踏板",
            "regen": "能量回收",
            "engine": "发动机",
            "motor": "电机",
            "inverter": "逆变器",
            "compressor": "压缩机",
            "pump": "水泵",
            "heat_pump": "热泵",
            "ptc": "PTC加热",
            "precondition": "预温控",
            "preconditioning": "电池预热",
            "consumption": "能耗",
            "usage": "消耗",
            "efficiency": "效率",
            "score": "评分",
            "rating": "评级",
            "cycle": "循环",
            "cycles": "循环次数",
            "count": "次数",
            "duration": "时长",
            "time": "时间",
            "updated": "更新",
            "synced": "同步",
            "target": "目标",
            "warning": "预警",
            "alarm": "告警",
            "fault": "故障",
            "leak": "漏气",
            "lock": "车锁",
            "locked": "锁车",
            "door": "车门",
            "window": "车窗",
            "trunk": "后备箱",
            "hood": "前机盖",
            "gun": "充电枪",
            "plug": "充电枪",
            "port": "充电口",
            "connected": "连接",
            "altitude": "海拔",
            "barometric": "大气压",
            "light": "光照",
            "lights": "灯语",
            "scene": "场景",
            "wallpaper": "壁纸",
            "dashcam": "记录仪",
            "air": "空气",
            "quality": "质量",
            "pm25": "PM2.5",
            "aqi": "空气指数",
            "auto": "自动",
            "hold": "驻车",
            "epb": "电子手刹",
            "park": "驻车",
            "parking": "驻车",
            "ready": "就绪",
            "on": "开关",
            "enabled": "启用",
            "active": "激活",
            "per": "每",
            "100km": "百公里",
            "accessory": "附件",
            "care": "温控",
            "insight": "洞察",
            "insights": "洞察",
            "summary": "摘要",
            "tip": "建议",
            "tips": "建议",
            "stability": "车身稳定",
            "abs": "ABS防抱死",
            "esc": "ESC稳定控制",
            "traction": "牵引力",
            "control": "控制",
            "yaw": "横摆",
            "motion": "车身动态",
            "longitudinal": "纵向",
            "road": "道路",
            "slope": "坡度",
            "pitch": "俯仰",
            "offset": "偏移",
            "wiper": "雨刮",
            "rain": "降雨",
            "detected": "检测",
            "precipitation": "降水",
            "weather": "天气",
            "wind": "风力",
            "typhoon": "台风",
            "service": "服役",
            "days": "天数",
            "internal": "内部",
            "quiescent": "静置",
            "convenience": "驻车用电",
            "session": "本次",
            "external": "对外",
            "transmission": "变速箱",
            "onboard": "车载",
            "charger": "充电机",
            "isg": "ISG辅驱",
            "wheel": "车轮",
            "channel": "通道",
            "mechanical": "机械",
            "estimated": "估算",
            "seats": "座椅",
            "position": "位置",
            "label": "状态",
            "selected": "已选",
            "type": "类型",
            "volume": "音量",
            "repeat": "重复",
            "find_car": "寻车播报",
            "file": "文件",
            "lan": "局域网",
            "ip": "地址",
            "port": "端口",
            "url": "链接",
            "origin": "来源",
            "configured": "已配置",
            "style": "样式",
            "gaze": "凝视"
        ]

        // Convert camelCase to snake_case first, then split by `.`
        let snake = camelToSnake(subKey).lowercased()
        let segments = snake.split(separator: ".").map(String.init)
        var translatedSegments: [String] = []

        for seg in segments {
            if let directSeg = tokenMap[seg] {
                translatedSegments.append(directSeg)
                continue
            }
            let rawTokens = seg.split(separator: "_").map(String.init)
            // Strip pure trailing unit tokens (units are already shown cleanly on the value!)
            var tokens = rawTokens
            while tokens.count > 1, let last = tokens.last, unitSuffixTokens.contains(last) {
                tokens.removeLast()
            }
            var pieces: [String] = []
            var idx = 0
            while idx < tokens.count {
                if idx + 1 < tokens.count {
                    let bigram = "\(tokens[idx])_\(tokens[idx + 1])"
                    if let hit = tokenMap[bigram] {
                        pieces.append(hit)
                        idx += 2
                        continue
                    }
                }
                let tok = tokens[idx]
                if let hit = tokenMap[tok] {
                    pieces.append(hit)
                } else if !unitSuffixTokens.contains(tok) {
                    pieces.append(tok)
                }
                idx += 1
            }
            if !pieces.isEmpty {
                translatedSegments.append(pieces.joined())
            }
        }

        let joined = translatedSegments.joined(separator: " · ")
        return joined.isEmpty ? subKey : joined
    }

    private static func camelToSnake(_ input: String) -> String {
        var result = ""
        var prevWasLowerOrDigit = false
        for ch in input {
            if ch.isUppercase && prevWasLowerOrDigit {
                result.append("_")
            }
            result.append(ch)
            prevWasLowerOrDigit = ch.isLowercase || ch.isNumber
        }
        return result
    }
}
