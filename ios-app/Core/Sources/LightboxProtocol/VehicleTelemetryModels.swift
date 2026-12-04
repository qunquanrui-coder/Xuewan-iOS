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
    public let batteryPercent: String?
    public let evRangeKm: String?
    public let totalRangeKm: String?
    public let fuelLevel: String?
    public let odometerKm: String?
    public let gear: String?
    public let speedKmh: String?
    public let cabinTemp: String?
    public let outsideTemp: String?
    public let suspensionHeight: String?
    public let chargingState: String?
    public let tires: [VehicleTireReading]
    public let sections: [VehicleTelemetrySection]

    public var isEmpty: Bool {
        sections.isEmpty && tires.allSatisfy { !$0.hasData }
            && batteryPercent == nil && odometerKm == nil && evRangeKm == nil && totalRangeKm == nil
    }

    public var compactSummary: String? {
        var parts: [String] = []
        if let batteryPercent { parts.append("电量 \(batteryPercent)") }
        if let evRangeKm {
            parts.append("续航 \(evRangeKm)")
        } else if let totalRangeKm {
            parts.append("续航 \(totalRangeKm)")
        }
        if let odometerKm { parts.append("里程 \(odometerKm)") }
        if let cabinTemp { parts.append("车内 \(cabinTemp)") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    public static let empty = VehicleTelemetrySnapshot(
        hasOfficialAvailability: false,
        batteryPercent: nil,
        evRangeKm: nil,
        totalRangeKm: nil,
        fuelLevel: nil,
        odometerKm: nil,
        gear: nil,
        speedKmh: nil,
        cabinTemp: nil,
        outsideTemp: nil,
        suspensionHeight: nil,
        chargingState: nil,
        tires: [],
        sections: []
    )

    public static func hasAnyOfficialSectionAvailable(in flatState: [String: String]) -> Bool {
        officialAvailableKeys.contains { key in
            flatState[key]?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "true"
        }
    }

    public static func parse(from flatState: [String: String]) -> VehicleTelemetrySnapshot {
        guard !flatState.isEmpty else { return .empty }

        let lowerMap = Dictionary(
            flatState.map { ($0.key.lowercased(), $0.value.trimmingCharacters(in: .whitespacesAndNewlines)) },
            uniquingKeysWith: { _, new in new }
        )

        func firstValue(exact keys: [String]) -> String? {
            for key in keys {
                if let val = lowerMap[key.lowercased()], isMeaningfulValue(val) {
                    return val
                }
            }
            return nil
        }

        func firstValue(inPrefix prefix: String, containing fragments: [String], excluding: [String] = ["available", "valid", "supported", "unit", "timestamp", "updated"]) -> String? {
            let pfx = prefix.lowercased() + "."
            let sortedKeys = lowerMap.keys.filter { $0.hasPrefix(pfx) }.sorted()
            for frag in fragments {
                let lf = frag.lowercased()
                for key in sortedKeys {
                    let sub = String(key.dropFirst(pfx.count))
                    guard sub.contains(lf), !excluding.contains(where: { sub.contains($0) }) else { continue }
                    if let val = lowerMap[key], isMeaningfulValue(val) {
                        return val
                    }
                }
            }
            return nil
        }

        let rawBattery = firstValue(exact: [
            "battery.soc", "battery.level", "battery.percent", "battery.socpercent",
            "battery.soc_percent", "battery.batterypercent", "battery.battery_percent"
        ]) ?? firstValue(inPrefix: "battery", containing: ["soc", "percent", "level"])
        let batteryPercent = rawBattery.map { formatUnit($0, unit: "%") }

        let rawEvRange = firstValue(exact: [
            "battery.evrange", "battery.ev_range", "battery.range", "battery.rangekm",
            "battery.range_km", "battery.electricrange", "battery.electric_range", "driving.evrange", "driving.ev_range"
        ]) ?? firstValue(inPrefix: "battery", containing: ["range", "endurance"])
        let evRangeKm = rawEvRange.map { formatUnit($0, unit: "km") }

        let rawTotalRange = firstValue(exact: [
            "driving.totalrange", "driving.total_range", "powertrain.totalrange",
            "powertrain.total_range", "powertrain.combinedrange", "powertrain.combined_range",
            "driving.range", "driving.range_km"
        ]) ?? firstValue(inPrefix: "powertrain", containing: ["total_range", "combined_range", "range"])
        let totalRangeKm = rawTotalRange.map { formatUnit($0, unit: "km") }

        let rawFuel = firstValue(exact: [
            "powertrain.fuellevel", "powertrain.fuel_level", "powertrain.fuelpercent",
            "powertrain.fuel_percent", "battery.fuellevel", "battery.fuel_level"
        ]) ?? firstValue(inPrefix: "powertrain", containing: ["fuel_percent", "fuel_level", "fuel"])
        let fuelLevel = rawFuel.map { formatUnit($0, unit: "%") }

        let rawOdo = firstValue(exact: [
            "driving.odometer", "driving.odometerkm", "driving.odometer_km",
            "driving.totalmileage", "driving.total_mileage", "driving.mileage",
            "trip.odometer", "trip.totalmileage", "trip.total_mileage"
        ]) ?? firstValue(inPrefix: "driving", containing: ["odometer", "total_mileage", "mileage"])
        let odometerKm = rawOdo.map { formatUnit($0, unit: "km") }

        let gear = firstValue(exact: [
            "driving.gear", "driving.gearname", "driving.gear_name", "powertrain.gear"
        ]) ?? firstValue(inPrefix: "driving", containing: ["gear"])

        let rawSpeed = firstValue(exact: [
            "driving.speed", "driving.speedkmh", "driving.speed_kmh", "driving.vehiclespeed"
        ]) ?? firstValue(inPrefix: "driving", containing: ["speed"])
        let speedKmh = rawSpeed.map { formatUnit($0, unit: "km/h") }

        let rawCabinTemp = firstValue(exact: [
            "climate.cabintemp", "climate.cabin_temp", "climate.interiortemp", "climate.interior_temp",
            "climate.insidetemp", "climate.inside_temp", "climate.temp", "environment.cabintemp", "environment.cabin_temp"
        ]) ?? firstValue(inPrefix: "climate", containing: ["cabin", "interior", "inside", "temp"])
        let cabinTemp = rawCabinTemp.map { formatUnit($0, unit: "°C") }

        let rawOutsideTemp = firstValue(exact: [
            "environment.outsidetemp", "environment.outside_temp", "environment.ambienttemp",
            "environment.ambient_temp", "environment.exteriortemp", "environment.exterior_temp",
            "climate.outsidetemp", "climate.outside_temp", "climate.ambienttemp", "climate.ambient_temp"
        ]) ?? firstValue(inPrefix: "environment", containing: ["outside", "ambient", "exterior", "temp"])
        let outsideTemp = rawOutsideTemp.map { formatUnit($0, unit: "°C") }

        let suspensionHeight = firstValue(exact: [
            "suspension.height", "suspension.level", "suspension.mode", "suspension.heightlabel", "suspension.height_label"
        ]) ?? firstValue(inPrefix: "suspension", containing: ["height", "level", "mode"])

        let chargingState = firstValue(exact: [
            "battery.chargingstate", "battery.charging_state", "battery.chargestatus", "battery.charge_status", "battery.charging"
        ]) ?? firstValue(inPrefix: "battery", containing: ["charg"])

        // Four-wheel tire readings
        let tireSpecs: [(id: String, title: String, aliases: [String])] = [
            ("fl", "左前轮", ["fl", "frontleft", "front_left", "leftfront", "left_front"]),
            ("fr", "右前轮", ["fr", "frontright", "front_right", "rightfront", "right_front"]),
            ("rl", "左后轮", ["rl", "rearleft", "rear_left", "leftrear", "left_rear"]),
            ("rr", "右后轮", ["rr", "rearright", "rear_right", "rightrear", "right_rear"])
        ]
        let tires: [VehicleTireReading] = tireSpecs.map { spec in
            let pressure = findTireField(in: lowerMap, wheelAliases: spec.aliases, metricHints: ["pressure", "kpa", "bar", "psi"])
                .map { formatTirePressure($0) }
            let temp = findTireField(in: lowerMap, wheelAliases: spec.aliases, metricHints: ["temp", "celsius"])
                .map { formatUnit($0, unit: "°C") }
            let status = findTireField(in: lowerMap, wheelAliases: spec.aliases, metricHints: ["status", "warning", "alarm", "state"])
            return VehicleTireReading(
                id: spec.id,
                positionTitle: spec.title,
                pressure: pressure,
                temperature: temp,
                status: status
            )
        }

        // Group all telemetry namespaces into readable sections
        let sectionCatalog: [(id: String, title: String, icon: String)] = [
            ("battery", "电池与充电", "battery.100.bolt"),
            ("tires", "四轮胎压与胎温", "car.circle"),
            ("driving", "行驶与里程", "speedometer"),
            ("powertrain", "动力与油量", "fuelpump.fill"),
            ("climate", "空调与座舱", "thermometer.medium"),
            ("suspension", "空气悬架", "arrow.up.and.down.circle"),
            ("trip", "行程数据", "map"),
            ("energy_usage", "能耗统计", "bolt.circle"),
            ("thermal", "热管理", "flame"),
            ("environment", "车外环境", "cloud.sun.fill"),
            ("owner_insights", "用车洞察", "chart.bar.doc.horizontal")
        ]

        var sections: [VehicleTelemetrySection] = []
        var consumedPrefixes: Set<String> = []
        for entry in sectionCatalog {
            let prefix = entry.id + "."
            let matching = flatState
                .filter { $0.key.lowercased().hasPrefix(prefix) }
                .sorted { $0.key < $1.key }
            guard !matching.isEmpty else { continue }
            consumedPrefixes.insert(entry.id)

            var metrics: [VehicleTelemetryMetric] = []
            for (rawKey, rawVal) in matching {
                let trimmed = rawVal.trimmingCharacters(in: .whitespacesAndNewlines)
                let subKey = String(rawKey.dropFirst(prefix.count))
                if subKey.lowercased() == "available" { continue }
                guard isMeaningfulValue(trimmed) else { continue }
                metrics.append(VehicleTelemetryMetric(
                    rawKey: rawKey,
                    label: friendlyMetricLabel(namespace: entry.id, subKey: subKey),
                    value: friendlyMetricValue(subKey: subKey, value: trimmed)
                ))
            }
            if !metrics.isEmpty {
                sections.append(VehicleTelemetrySection(
                    id: entry.id,
                    title: entry.title,
                    systemImage: entry.icon,
                    metrics: metrics
                ))
            }
        }

        // Preserve any non-empty leftover car state fields (e.g., lights/lock/version) in a compact "其他状态" section
        let leftovers = flatState
            .filter { pair in
                let lower = pair.key.lowercased()
                let prefix = lower.split(separator: ".").first.map(String.init) ?? ""
                return !consumedPrefixes.contains(prefix) && !lower.hasPrefix("lightlibrary")
            }
            .sorted { $0.key < $1.key }
            .compactMap { pair -> VehicleTelemetryMetric? in
                let trimmed = pair.value.trimmingCharacters(in: .whitespacesAndNewlines)
                guard isMeaningfulValue(trimmed) else { return nil }
                return VehicleTelemetryMetric(
                    rawKey: pair.key,
                    label: friendlyMetricLabel(namespace: "", subKey: pair.key),
                    value: friendlyMetricValue(subKey: pair.key, value: trimmed)
                )
            }
        if !leftovers.isEmpty {
            sections.append(VehicleTelemetrySection(
                id: "other",
                title: "车机与灯语状态",
                systemImage: "sparkles",
                metrics: Array(leftovers.prefix(20))
            ))
        }

        return VehicleTelemetrySnapshot(
            hasOfficialAvailability: hasAnyOfficialSectionAvailable(in: flatState),
            batteryPercent: batteryPercent,
            evRangeKm: evRangeKm,
            totalRangeKm: totalRangeKm,
            fuelLevel: fuelLevel,
            odometerKm: odometerKm,
            gear: gear,
            speedKmh: speedKmh,
            cabinTemp: cabinTemp,
            outsideTemp: outsideTemp,
            suspensionHeight: suspensionHeight,
            chargingState: chargingState,
            tires: tires,
            sections: sections
        )
    }

    private static func isMeaningfulValue(_ value: String) -> Bool {
        let lower = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return !lower.isEmpty && lower != "null" && lower != "nil" && lower != "nan" && lower != "--"
    }

    private static func findTireField(
        in lowerMap: [String: String],
        wheelAliases: [String],
        metricHints: [String]
    ) -> String? {
        let tireKeys = lowerMap.keys.filter { $0.hasPrefix("tires.") }.sorted()
        for key in tireKeys {
            let sub = String(key.dropFirst("tires.".count))
            let matchesWheel = wheelAliases.contains { alias in
                sub == alias
                    || sub.hasPrefix(alias + ".")
                    || sub.hasPrefix(alias + "_")
                    || sub.contains("." + alias + ".")
                    || sub.contains("_" + alias + "_")
                    || sub.contains(alias)
            }
            guard matchesWheel else { continue }
            if metricHints.contains(where: { sub.contains($0) }),
               let val = lowerMap[key], isMeaningfulValue(val) {
                return val
            }
        }
        return nil
    }

    private static func formatUnit(_ raw: String, unit: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.lowercased().contains(unit.lowercased()) {
            return trimmed
        }
        if Double(trimmed) != nil {
            return unit == "%" || unit == "°C" ? "\(trimmed)\(unit)" : "\(trimmed) \(unit)"
        }
        return trimmed
    }

    private static func formatTirePressure(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        if lower.contains("bar") || lower.contains("kpa") || lower.contains("psi") {
            return trimmed
        }
        if let num = Double(trimmed) {
            if num > 20 {
                return String(format: "%.0f kPa (%.2f bar)", num, num / 100.0)
            } else {
                return String(format: "%.2f bar", num)
            }
        }
        return trimmed
    }

    private static func friendlyMetricValue(subKey: String, value: String) -> String {
        let lowerVal = value.lowercased()
        if lowerVal == "true" { return "开启 / 是" }
        if lowerVal == "false" { return "关闭 / 否" }
        let lowerKey = subKey.lowercased()
        if lowerKey.contains("pressure") {
            return formatTirePressure(value)
        }
        if lowerKey.contains("temp") {
            return formatUnit(value, unit: "°C")
        }
        if lowerKey.contains("percent") || lowerKey.hasSuffix("soc") || lowerKey.contains("soc_") {
            return formatUnit(value, unit: "%")
        }
        if lowerKey.contains("odometer") || lowerKey.contains("mileage") || lowerKey.contains("range") || lowerKey.contains("distance") {
            return formatUnit(value, unit: "km")
        }
        if lowerKey.contains("speed") {
            return formatUnit(value, unit: "km/h")
        }
        return value
    }

    private static func friendlyMetricLabel(namespace: String, subKey: String) -> String {
        let exactLabels: [String: String] = [
            "soc": "电池电量",
            "level": "电量 / 液位",
            "percent": "电量百分比",
            "range": "续航里程",
            "evrange": "纯电续航",
            "ev_range": "纯电续航",
            "totalrange": "综合续航",
            "total_range": "综合续航",
            "fuellevel": "燃油液位",
            "fuel_level": "燃油液位",
            "fuelrange": "燃油续航",
            "fuel_range": "燃油续航",
            "charging": "充电状态",
            "chargingstate": "充电状态",
            "charging_state": "充电状态",
            "voltage": "电池电压",
            "current": "电池电流",
            "power": "实时功率",
            "odometer": "总里程",
            "totalmileage": "总里程",
            "total_mileage": "总里程",
            "mileage": "行驶里程",
            "speed": "当前车速",
            "gear": "当前档位",
            "drivemode": "驾驶模式",
            "drive_mode": "驾驶模式",
            "cabintemp": "车内温度",
            "cabin_temp": "车内温度",
            "interiortemp": "车内温度",
            "interior_temp": "车内温度",
            "outsidetemp": "车外温度",
            "outside_temp": "车外温度",
            "ambienttemp": "环境温度",
            "ambient_temp": "环境温度",
            "targettemp": "设定温度",
            "target_temp": "设定温度",
            "fanspeed": "风速档位",
            "fan_speed": "风速档位",
            "height": "悬架高度",
            "mode": "当前模式",
            "locked": "锁车状态",
            "playing": "灯语播放中",
            "active": "当前激活项"
        ]
        let lower = subKey.lowercased()
        if let mapped = exactLabels[lower] {
            return mapped
        }
        // Replace common tire prefixes nicely
        let pretty = subKey
            .replacingOccurrences(of: "front_left", with: "左前")
            .replacingOccurrences(of: "frontLeft", with: "左前")
            .replacingOccurrences(of: "front_right", with: "右前")
            .replacingOccurrences(of: "frontRight", with: "右前")
            .replacingOccurrences(of: "rear_left", with: "左后")
            .replacingOccurrences(of: "rearLeft", with: "左后")
            .replacingOccurrences(of: "rear_right", with: "右后")
            .replacingOccurrences(of: "rearRight", with: "右后")
            .replacingOccurrences(of: "pressure", with: "胎压")
            .replacingOccurrences(of: "Pressure", with: "胎压")
            .replacingOccurrences(of: "temperature", with: "温度")
            .replacingOccurrences(of: "Temperature", with: "温度")
            .replacingOccurrences(of: "temp", with: "温度")
            .replacingOccurrences(of: "Temp", with: "温度")
            .replacingOccurrences(of: ".", with: " · ")
            .replacingOccurrences(of: "_", with: " ")
        return pretty
    }
}
