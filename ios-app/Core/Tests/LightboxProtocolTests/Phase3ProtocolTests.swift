import XCTest
@testable import LightboxProtocol

final class Phase3ProtocolTests: XCTestCase {
    func testCommunityAnnouncementsParsingAndFiltering() {
        let data: [String: Any] = [
            "messages": [
                ["id": 10, "text": "官方公告一", "created_at": 1796300000, "official": true],
                ["id": 11, "text": "非官方消息", "created_at": 1796300500, "official": false],
                ["id": 12, "text": "官方公告二", "created_at": 1796301000, "official": true],
                ["id": 12, "text": "重复 ID", "created_at": 1796301000, "official": true]
            ]
        ]
        let list = CommunityAnnouncement.parseList(from: data)
        XCTAssertEqual(list.count, 2)
        XCTAssertEqual(list[0].id, 12)
        XCTAssertEqual(list[1].id, 10)
    }

    func testPedestrianAlertStateParseAndPayloads() {
        let raw: [String: Any] = [
            "allowed": true,
            "incident_id": "inc_789",
            "config": [
                "revision": 7,
                "enabled": true,
                "police_only": false,
                "locked_only": true,
                "dwell_sec": 12,
                "cooldown_sec": 120
            ]
        ]
        var state = PedestrianAlertState.parse(from: raw)
        XCTAssertTrue(state.allowed)
        XCTAssertEqual(state.revision, 7)
        XCTAssertTrue(state.enabled)
        XCTAssertFalse(state.policeOnly)
        XCTAssertTrue(state.lockedOnly)
        XCTAssertEqual(state.numericFields.count, 2)

        state.enabled = false
        let save = state.buildSavePayload()
        XCTAssertEqual(save["operation"] as? String, "save")
        XCTAssertEqual(save["revision"] as? Int, 7)
        XCTAssertEqual(save["enabled"] as? Bool, false)
        XCTAssertEqual(save["dwell_sec"] as? Int, 12)

        let ack = state.buildAckPayload()
        XCTAssertEqual(ack?["operation"] as? String, "ack")
        XCTAssertEqual(ack?["incident"] as? String, "inc_789")
    }

    func testLightStudioReceiveQRParser() {
        let token = "0123456789abcdef0123456789abcdef"
        let qr = "http://192.168.43.1:18888/?kind=video-light-pair&v=1&token=\(token)&static=1&single_side=1"
        let ep = LightStudioReceiveEndpoint.parse(qrString: qr)
        XCTAssertNotNil(ep)
        XCTAssertEqual(ep?.host, "192.168.43.1")
        XCTAssertEqual(ep?.port, 18888)
        XCTAssertEqual(ep?.token, token)
        XCTAssertEqual(ep?.supportsStatic, true)
        XCTAssertEqual(ep?.supportsSingleSide, true)
        XCTAssertEqual(ep?.uploadURL?.absoluteString, "http://192.168.43.1:18888/upload?token=\(token)&name=edited-light.zip")

        // Reject invalid cases
        XCTAssertNil(LightStudioReceiveEndpoint.parse(qrString: "http://8.8.8.8:18888/?kind=video-light-pair&v=1&token=\(token)"))
        XCTAssertNil(LightStudioReceiveEndpoint.parse(qrString: "http://192.168.43.1:80/?kind=video-light-pair&v=1&token=\(token)"))
        XCTAssertNil(LightStudioReceiveEndpoint.parse(qrString: "http://192.168.43.1:18888/?kind=wrong&v=1&token=\(token)"))
        XCTAssertNil(LightStudioReceiveEndpoint.parse(qrString: "http://192.168.43.1:18888/?kind=video-light-pair&v=1&token=short"))
    }

    func testLightStudioManifestAndMinimalZipArchive() throws {
        // Verify Lynk & Co 900 pixel canvas & MP4 container dimensions (Android U3/B4.java, J.java, O2.java)
        XCTAssertEqual(LightStudioCanvasSpec.frontWidth, 364)
        XCTAssertEqual(LightStudioCanvasSpec.frontHeight, 28)
        XCTAssertEqual(LightStudioCanvasSpec.rearWidth, 246)
        XCTAssertEqual(LightStudioCanvasSpec.rearHeight, 8)
        XCTAssertEqual(LightStudioCanvasSpec.frontVideoWidth, 1040)
        XCTAssertEqual(LightStudioCanvasSpec.frontVideoHeight, 256)
        XCTAssertEqual(LightStudioCanvasSpec.frontVideoActiveHeight, 80)
        XCTAssertEqual(LightStudioCanvasSpec.rearVideoWidth, 984)
        XCTAssertEqual(LightStudioCanvasSpec.rearVideoHeight, 256)
        XCTAssertEqual(LightStudioCanvasSpec.rearVideoActiveHeight, 32)

        let manifest = LightStudioManifest(
            kind: .staticImage,
            name: "星河领克900",
            seconds: 2.5,
            frontSha256: String(repeating: "a", count: 64),
            rearSha256: String(repeating: "b", count: 64),
            singleSide: false
        )
        let manifestData = try manifest.encodeJSON()
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: manifestData) as? [String: Any])
        XCTAssertEqual(json["schema"] as? Int, 2)
        XCTAssertEqual(json["kind"] as? String, "static")
        XCTAssertEqual(json["name"] as? String, "星河领克900")

        // Verify IEEE CRC-32 standard check vector ("123456789" -> 0xCBF43926)
        XCTAssertEqual(MinimalZipArchive.crc32(Data("123456789".utf8)), 0xCBF4_3926)

        let zipData = MinimalZipArchive.build(entries: [
            .init(filename: "manifest.json", data: manifestData),
            .init(filename: "front.png", data: Data([0x89, 0x50, 0x4E, 0x47])),
            .init(filename: "rear.png", data: Data([0x89, 0x50, 0x4E, 0x47]))
        ])
        // Must begin with PK\x03\x04 and contain PK\x05\x06 EOCD
        XCTAssertEqual(Array(zipData.prefix(4)), [0x50, 0x4B, 0x03, 0x04])
        XCTAssertTrue(zipData.range(of: Data([0x50, 0x4B, 0x05, 0x06])) != nil)
    }

    func testQRPayloadRedactedLogSummaryDoesNotLeakSecrets() {
        let wifi = QRPayload.parse("WIFI:T:WPA;S:Lynk900-Car;P:SuperSecretPass999;;")
        XCTAssertTrue(wifi.redactedLogSummary.contains("Lynk900-Car"))
        XCTAssertFalse(wifi.redactedLogSummary.contains("SuperSecretPass999"))

        let adb = QRPayload.parse("WIFI:T:ADB;S:studio-1234;P:654321;;")
        XCTAssertTrue(adb.redactedLogSummary.contains("studio-1234"))
        XCTAssertFalse(adb.redactedLogSummary.contains("654321"))

        let url = QRPayload.parse("http://192.168.43.1:18888/?token=abcdef0123456789")
        XCTAssertTrue(url.redactedLogSummary.contains("192.168.43.1"))
        XCTAssertFalse(url.redactedLogSummary.contains("abcdef0123456789"))
    }

    func testVehicleTelemetrySnapshotParsesOfficialSections() {
        let flat: [String: String] = [
            "battery.available": "true",
            "battery.soc": "86",
            "battery.ev_range": "182",
            "powertrain.available": "true",
            "powertrain.fuel_level": "64",
            "powertrain.total_range": "720",
            "driving.available": "true",
            "driving.odometer": "3542",
            "driving.gear": "P",
            "climate.available": "true",
            "climate.cabin_temp": "23.5",
            "environment.available": "true",
            "environment.outside_temp": "18.0",
            "tires.available": "true",
            "tires.front_left.pressure": "250",
            "tires.front_left.temp": "24",
            "tires.front_right.pressure": "252",
            "tires.rear_left.pressure": "260",
            "tires.rear_right.pressure": "258"
        ]
        let snap = VehicleTelemetrySnapshot.parse(from: flat)
        XCTAssertTrue(snap.hasOfficialAvailability)
        XCTAssertEqual(snap.batteryPercent, "86%")
        XCTAssertEqual(snap.evRangeKm, "182 km")
        XCTAssertEqual(snap.totalRangeKm, "720 km")
        XCTAssertEqual(snap.fuelLevel, "64%")
        XCTAssertEqual(snap.odometerKm, "3542 km")
        XCTAssertEqual(snap.gear, "P 挡（驻车）")
        XCTAssertEqual(snap.cabinTemp, "23.5°C")
        XCTAssertEqual(snap.outsideTemp, "18°C")
        XCTAssertEqual(snap.tires.count, 4)
        XCTAssertEqual(snap.tires[0].pressure, "250 kPa (2.50 bar)")
        XCTAssertEqual(snap.tires[0].temperature, "24°C")
        XCTAssertTrue(snap.sections.count >= 5)
        XCTAssertNotNil(snap.compactSummary)
    }

    func testCommunityAllMessagesAndCarMarketCatalogParsing() {
        let communityData: [String: Any] = [
            "messages": [
                ["id": 20, "text": "官方维护公告", "created_at": 1796302000, "official": true],
                ["id": 21, "text": "车友分享新灯语", "created_at": 1796303000, "official": false, "nickname": "领克900车主"]
            ]
        ]
        let all = CommunityAnnouncement.parseAllMessages(from: communityData)
        XCTAssertEqual(all.count, 2)
        XCTAssertEqual(all[0].id, 21)
        XCTAssertFalse(all[0].isOfficial)
        XCTAssertEqual(all[0].authorName, "领克900车主")
        XCTAssertTrue(all[1].isOfficial)

        let marketJSON = """
        [{"id":9,"name":"汽水音乐","category":"音乐","version":"1.0.11","description":"方控版","features":[["🎵","方向盘切歌"]],"packages":[{"id":42,"name":"腾讯会议包名版","package_name":"com.tencent.wemeet.app","note":"推荐","apk_size":0,"download_count":2082,"is_primary":true}]}]
        """.data(using: .utf8)!
        let catalog = CarMarketApp.parseCatalog(from: marketJSON)
        XCTAssertEqual(catalog.categories, ["音乐"])
        XCTAssertEqual(catalog.apps.count, 1)
        XCTAssertEqual(catalog.apps[0].packages.first?.id, 42)

        let webLink = "{\"url\":\"http://4275.com/hgj0kt\",\"source\":\"url\"}".data(using: .utf8)!
        let parsedWeb = CarMarketApp.parseDownloadURL(from: webLink)
        XCTAssertNotNil(parsedWeb)
        XCTAssertEqual(parsedWeb?.isDirectAPK, false)

        let directLink = "{\"url\":\"https://cdn.example.com/app.apk\"}".data(using: .utf8)!
        let parsedDirect = CarMarketApp.parseDownloadURL(from: directLink)
        XCTAssertNotNil(parsedDirect)
        XCTAssertEqual(parsedDirect?.isDirectAPK, true)
    }

    func testLightStudioVideoTimelineEndBehaviors() {
        // 10s source starting at 8s, elapsed 3s -> past end (11s >= 10s)
        let clamped = LightStudioVideoTimeline.sampleTime(start: 8.0, elapsed: 3.0, sourceDuration: 10.0, endBehavior: .clampLastFrame)
        XCTAssertEqual(clamped ?? -1, 9.95, accuracy: 0.001)

        let looped = LightStudioVideoTimeline.sampleTime(start: 8.0, elapsed: 3.0, sourceDuration: 10.0, endBehavior: .loopFromStart)
        XCTAssertEqual(looped ?? -1, 1.0, accuracy: 0.001)

        let blacked = LightStudioVideoTimeline.sampleTime(start: 8.0, elapsed: 3.0, sourceDuration: 10.0, endBehavior: .blackOut)
        XCTAssertNil(blacked)

        // Within range: all behaviors return exact start + elapsed
        let inside = LightStudioVideoTimeline.sampleTime(start: 2.0, elapsed: 1.5, sourceDuration: 10.0, endBehavior: .blackOut)
        XCTAssertEqual(inside ?? -1, 3.5, accuracy: 0.001)
    }

    func testVehicleTelemetryChineseLocalizationAndFloatRounding() {
        let realCarFlat: [String: String] = [
            "battery.available": "true",
            "battery.high_voltage.cell_max_v": "3.949",
            "battery.high_voltage.cell_min_v": "3.924",
            "battery.high_voltage.charge_limit_kw": "108",
            "battery.high_voltage.current_a": "1.2000000000000045",
            "battery.high_voltage.discharge_limit_kw": "331.75",
            "battery.high_voltage.display_soc_pct": "69",
            "battery.high_voltage.energy_condition_pct": "97.5",
            "battery.high_voltage.insulation_kohm": "59998",
            "battery.high_voltage.power_kw": "0.4827000000000183",
            "battery.high_voltage.soc_pct": "66.85000000000001%",
            "battery.high_voltage.soce_pct": "100",
            "battery.charging.state": "dc_charging",
            "driving.gear": "P",
            "suspension.mode": "comfort"
        ]
        let snap = VehicleTelemetrySnapshot.parse(from: realCarFlat)
        XCTAssertEqual(snap.batteryPercent, "69%")
        XCTAssertEqual(snap.gear, "P 挡（驻车）")
        XCTAssertEqual(snap.suspensionHeight, "舒适")
        XCTAssertEqual(snap.chargingState, "直流快充中")

        let batterySection = snap.sections.first(where: { $0.id == "battery" })
        XCTAssertNotNil(batterySection)
        let byKey = Dictionary(uniqueKeysWithValues: (batterySection?.metrics ?? []).map { ($0.rawKey, $0) })

        XCTAssertEqual(byKey["battery.high_voltage.cell_max_v"]?.label, "高压电芯最高电压")
        XCTAssertEqual(byKey["battery.high_voltage.cell_max_v"]?.value, "3.949 V")
        XCTAssertEqual(byKey["battery.high_voltage.current_a"]?.label, "高压电池实时电流")
        XCTAssertEqual(byKey["battery.high_voltage.current_a"]?.value, "1.2 A")
        XCTAssertEqual(byKey["battery.high_voltage.power_kw"]?.value, "0.48 kW")
        XCTAssertEqual(byKey["battery.high_voltage.soc_pct"]?.value, "66.85%")
        XCTAssertEqual(byKey["battery.high_voltage.insulation_kohm"]?.label, "高压系统绝缘阻值")
        XCTAssertEqual(byKey["battery.high_voltage.insulation_kohm"]?.value, "59998 kΩ")
        XCTAssertEqual(byKey["battery.high_voltage.energy_condition_pct"]?.label, "高压电池健康度")
        XCTAssertEqual(byKey["battery.high_voltage.energy_condition_pct"]?.value, "97.5%")
    }

    func testAuditV080ProtocolParityAndEdgeCases() throws {
        // 1. configRevision lookup (top-level & nested)
        XCTAssertEqual(ControlProtocolCodec.configRevision(in: ["configRevision": "rev-42"]), "rev-42")
        XCTAssertEqual(ControlProtocolCodec.configRevision(in: ["lights.configRevision": "rev-99"]), "rev-99")
        XCTAssertNil(ControlProtocolCodec.configRevision(in: ["lights.active": "true"]))

        // 2. BuiltinLightPreset catalog parser (objects, map, string array, enabled filter)
        let catalogObj: [String: Any] = [
            "items": [
                ["key": "welcome_wave", "label": "迎宾波浪"],
                ["key": "disabled_fx", "label": "已禁用", "enabled": false],
                ["key": "welcome_wave", "label": "重复键应忽略"]
            ]
        ]
        let presets = BuiltinLightPreset.parseCatalog(from: catalogObj)
        XCTAssertEqual(presets.count, 1)
        XCTAssertEqual(presets.first?.key, "welcome_wave")
        XCTAssertEqual(presets.first?.label, "迎宾波浪")

        let mapPresets = BuiltinLightPreset.parseCatalog(from: ["aurora": "极光", "pulse": "呼吸"])
        XCTAssertEqual(mapPresets.count, 2)

        // 3. MobileAPIEnvelope resilient /vehicles list & flexible receipt id
        let wrappedList = MobileAPIEnvelope.extractObjectList(["vehicles": [["binding_id": "b1"]]])
        XCTAssertEqual(wrappedList?.count, 1)
        let bareList = MobileAPIEnvelope.extractObjectList([["binding_id": "b1"], ["binding_id": "b2"]])
        XCTAssertEqual(bareList?.count, 2)
        XCTAssertEqual(MobileAPIEnvelope.extractIdentifier(NSNumber(value: 1024)), "1024")
        XCTAssertEqual(MobileAPIEnvelope.extractIdentifier("fb-abc-9"), "fb-abc-9")

        // 4. RemoteCameraInfo horizontal un-mirror for second cabin camera
        XCTAssertTrue(RemoteCameraInfo.requiresHorizontalUnmirror(cameraId: "oms_inner_front"))
        XCTAssertFalse(RemoteCameraInfo.requiresHorizontalUnmirror(cameraId: "4"))
        XCTAssertFalse(RemoteCameraInfo.requiresHorizontalUnmirror(cameraId: nil))

        // 5. LightLibraryItem blast -> 爆闪
        let blastItem = LightLibraryItem(id: "item-blast", key: "k", label: "闪烁", type: "blast", source: "builtin", isFactory: false)
        XCTAssertEqual(blastItem.typeLabel, "爆闪")

        // 6. QRPayload Wi-Fi password starting with escaped colon
        let wifiColon = QRPayload.parse("WIFI:T:WPA;S:Lynk900-AP;P:\\:secret:123;;")
        XCTAssertEqual(wifiColon, .wifiHotspot(ssid: "Lynk900-AP", password: ":secret:123", security: "WPA"))

        // 7. DashcamVideoItem uppercase hex ID, localizedSource & cameraChannel
        let dashJSON = """
        {"files":[{"id":"ABCDEF0123456789","name":"20261204_front_001.mp4","size":1048576,"modifiedAt":1796300000,"source":"event"}]}
        """.data(using: .utf8)!
        let videos = try DashcamVideoItem.parseFilesResponse(dashJSON)
        XCTAssertEqual(videos.count, 1)
        XCTAssertEqual(videos[0].localizedSource, "紧急事件")
        XCTAssertEqual(videos[0].cameraChannel, "前视")

        // 8. LightStudio uppercase hex token normalization, work name rules & dynamic manifest
        let upperToken = "ABCDEF0123456789ABCDEF0123456789"
        let ep = LightStudioReceiveEndpoint.parse(qrString: "http://192.168.43.1:18888/?kind=video-light-pair&v=1&token=\(upperToken)")
        XCTAssertEqual(ep?.token, upperToken.lowercased())
        XCTAssertFalse(LightStudioReceiveEndpoint.isValidWorkName("我的灯语"))
        XCTAssertTrue(LightStudioReceiveEndpoint.isValidWorkName("领克900星河"))

        let dynManifest = LightStudioManifest(
            kind: .dynamicVideo,
            name: "星河动态",
            seconds: 5.0,
            frontSha256: String(repeating: "A", count: 64),
            rearSha256: String(repeating: "B", count: 64),
            singleSide: false
        )
        let dynJSON = try XCTUnwrap(try JSONSerialization.jsonObject(with: try dynManifest.encodeJSON()) as? [String: Any])
        XCTAssertEqual(dynJSON["schema"] as? Int, 1)
        XCTAssertNil(dynJSON["kind"])

        // 9. PedestrianAlertField expanded labels & step sizes
        XCTAssertEqual(PedestrianAlertField.friendlyLabel(for: "distance_m"), "监测距离上限（米）")
        XCTAssertEqual(PedestrianAlertField(key: "cooldown_sec", label: "", value: 60).stepSize, 10)
        XCTAssertEqual(PedestrianAlertField(key: "min_hits", label: "", value: 3).stepSize, 1)

        // 10. Negative telemetry formatting
        XCTAssertEqual(VehicleTelemetrySnapshot.formatCleanNumber("-12.400000000000002", maxDecimals: 1, unit: "°C"), "-12.4°C")
        XCTAssertEqual(VehicleTelemetrySnapshot.formatCleanNumber("-0.000000000000001", maxDecimals: 2, unit: "A"), "0 A")
    }

    func testVehicleTelemetryOwnerTieringAndJunkFiltering() {
        let flat: [String: String] = [
            "battery.available": "true",
            "battery.high_voltage.display_soc_pct": "69",
            "battery.high_voltage.cell_max_v": "3.949",
            "battery.high_voltage.insulation_kohm": "59998",
            "battery.high_voltage.charge_limit_kw": "108",
            "battery.low_voltage.voltage_v": "14.2",
            "powertrain.available": "true",
            "powertrain.range.ev_km": "145.6",
            "powertrain.range.fuel_km": "520",
            "powertrain.fuel.remaining_l": "38.5",
            "trip.available": "true",
            "trip.total_distance_km": "12680",
            "driving.available": "true",
            "driving.drive_mode": "hybrid",
            // Invalid / sentinel / junk values that MUST be filtered out
            "climate.cabin_temp_c": "-999",
            "climate.sensor_fault": "false",
            "climate.updated_at": "1796300000",
            "climate.raw_code": "unknown",
            "tires.available": "true",
            "tires.fl.pressure_kpa": "250",
            "tires.fr.pressure_kpa": "0",
            "thermal.coolant_temp_c": "42.5"
        ]
        let snap = VehicleTelemetrySnapshot.parse(from: flat)
        XCTAssertEqual(snap.availableSectionCount, 5)
        XCTAssertEqual(snap.batteryPercent, "69%")
        XCTAssertEqual(snap.evRangeKm, "145.6 km")
        XCTAssertEqual(snap.fuelRangeKm, "520 km")
        // Auto-computed combined range = 145.6 + 520 = 665.6 km
        XCTAssertEqual(snap.totalRangeKm, "665.6 km")
        XCTAssertEqual(snap.fuelLevel, "38.5 L")
        XCTAssertEqual(snap.odometerKm, "12680 km")
        XCTAssertEqual(snap.driveMode, "智能混动")
        XCTAssertEqual(snap.lowVoltageV, "14.2 V")
        XCTAssertNil(snap.cabinTemp) // -999 sentinel rejected

        // Verify engineering params (cell_max_v, insulation_kohm, charge_limit_kw, thermal) moved OUT of primarySections
        let primaryKeys = Set(snap.primarySections.flatMap { $0.metrics.map(\.rawKey) })
        let engKeys = Set(snap.engineeringSections.flatMap { $0.metrics.map(\.rawKey) })
        XCTAssertFalse(primaryKeys.contains("battery.high_voltage.cell_max_v"))
        XCTAssertFalse(primaryKeys.contains("battery.high_voltage.insulation_kohm"))
        XCTAssertFalse(primaryKeys.contains("thermal.coolant_temp_c"))
        XCTAssertFalse(primaryKeys.contains("climate.sensor_fault"))
        XCTAssertFalse(primaryKeys.contains("climate.updated_at"))
        XCTAssertFalse(primaryKeys.contains("climate.raw_code"))
        XCTAssertFalse(primaryKeys.contains("tires.fl.pressure_kpa")) // Not duplicated when tire diagram is present

        XCTAssertTrue(engKeys.contains("battery.high_voltage.cell_max_v"))
        XCTAssertTrue(engKeys.contains("battery.high_voltage.insulation_kohm"))
        XCTAssertTrue(engKeys.contains("thermal.coolant_temp_c"))
    }

    func testVehicleTelemetrySchema7OverviewAndEngineeringDisclosure() {
        let flat = [
            "battery.available": "1",
            "battery.high_voltage.display_soc_pct": "68",
            "battery.high_voltage.available_discharge_kwh": "28",
            "battery.high_voltage.capacity_ah": "130",
            "battery.low_voltage.voltage_v": "14.2",
            "climate.front_c": "24",
            "climate.rear_c": "22",
            "suspension.height_label": "高 2",
            "suspension.target_height_label": "高 2",
            "suspension.front_left_offset_mm": "3",
            "trip.available": " 1 ",
            "trip.range.electric_km": "120",
            "trip.range.fuel_km": "600",
            "trip.range.combined_km": "720",
            "trip.fuel.range_km": "600",
            "trip.fuel.level_pct": "80",
            "trip.fuel.level_l": "44",
            "trip.trip.total_odometer_km": "12345.6",
            "owner_insights.charging.active": "0",
            "owner_insights.charging.actual_power_kw": "0",
            "owner_insights.charging.charger_voltage_v": "0",
            "owner_insights.vehicle_health.washer_fluid_low": "1",
            "owner_insights.vehicle_health.coolant_low": "0",
            "energy_usage.cooling.battery_pump_power_w": "15",
            "fuel.sensor_resistance_ohm": "130",
            "history.latest.odometer_km": "11000"
        ]
        let snapshot = VehicleTelemetrySnapshot.parse(from: flat)
        XCTAssertEqual(snapshot.availableSectionCount, 2)
        XCTAssertEqual(snapshot.batteryPercent, "68%")
        XCTAssertEqual(snapshot.evRangeKm, "120 km")
        XCTAssertEqual(snapshot.fuelRangeKm, "600 km")
        XCTAssertEqual(snapshot.totalRangeKm, "720 km")
        XCTAssertEqual(snapshot.fuelLevel, "80% (44 L)")
        XCTAssertEqual(snapshot.odometerKm, "12345.6 km")
        XCTAssertEqual(snapshot.cabinTemp, "24°C")

        let primary = Set(snapshot.primarySections.flatMap { $0.metrics.map(\.rawKey) })
        XCTAssertEqual(primary, [
            "battery.high_voltage.available_discharge_kwh",
            "battery.low_voltage.voltage_v",
            "climate.rear_c",
            "owner_insights.vehicle_health.washer_fluid_low"
        ])

        let engineering = Set(snapshot.engineeringSections.flatMap { $0.metrics.map(\.rawKey) })
        XCTAssertTrue(engineering.isSuperset(of: [
            "battery.high_voltage.capacity_ah",
            "suspension.front_left_offset_mm",
            "energy_usage.cooling.battery_pump_power_w",
            "fuel.sensor_resistance_ohm"
        ]))
        // Hero KPIs, inactive charging zeros, inactive health flags, and history snapshots must not bloat engineering
        XCTAssertFalse(engineering.contains("battery.high_voltage.display_soc_pct"))
        XCTAssertFalse(engineering.contains("trip.range.electric_km"))
        XCTAssertFalse(engineering.contains("climate.front_c"))
        XCTAssertFalse(engineering.contains("suspension.height_label"))
        XCTAssertFalse(engineering.contains("owner_insights.charging.charger_voltage_v"))
        XCTAssertFalse(engineering.contains("owner_insights.charging.actual_power_kw"))
        XCTAssertFalse(engineering.contains("owner_insights.vehicle_health.coolant_low"))
        XCTAssertFalse(engineering.contains("history.latest.odometer_km"))

        let historical = VehicleTelemetrySnapshot.parse(from: [
            "history.latest.odometer_km": "11000",
            "history.latest.fuel_level_l": "33"
        ])
        XCTAssertNil(historical.odometerKm)
        XCTAssertNil(historical.fuelLevel)
    }

    func testVehicleTelemetryV083AuditFixes() {
        let flat: [String: String] = [
            "Battery.Available": "1",
            "trip.available": "1",
            "trip.range.electric_km": "135",
            "trip.range.fuel_km": "675",
            "trip.range.combined_km": "810",
            "trip.trip.total_odometer_km": "20173.1",
            "trip.trip.electric_total_km": "13999",
            "trip.trip.engine_total_km": "6174",
            "trip.trip.distance_km": "0",
            "trip.trip.driving_minutes": "0",
            "climate.ac_on": "1",
            "climate.hvac_on": "0",
            "suspension.height_label": "高 2",
            "suspension.height_level": "1",
            "suspension.cdc_mode": "2",
            "powertrain.drive_motor.label": "WhlMotSys（位置待核）",
            "powertrain.drive_motor.motor_temp_c": "23",
            "thermal.engine.oil_level_pct": "100",
            "thermal.engine.coolant_display_pct": "0",
            "thermal.engine.oil_level_status": "0",
            "driving.stability.abs_active": "0",
            "driving.stability.label": "正常待命",
            "owner_insights.charging.active": "0",
            "owner_insights.charging.session_energy_kwh": "3.9",
            "tires.front_left.pressure_kpa": "270.481",
            "tires.front_left.temperature_c": "17",
            "tires.front_left.warning": "0"
        ]
        let snap = VehicleTelemetrySnapshot.parse(from: flat)
        XCTAssertEqual(snap.availableSectionCount, 2)
        XCTAssertEqual(VehicleTelemetrySnapshot.officialAvailableSectionCount(in: flat), 2)

        let primaryMap = Dictionary(
            uniqueKeysWithValues: snap.primarySections.flatMap { $0.metrics.map { ($0.rawKey, $0.value) } }
        )
        XCTAssertEqual(primaryMap["climate.ac_on"], "开启")
        XCTAssertEqual(primaryMap["climate.hvac_on"], "关闭")
        XCTAssertEqual(primaryMap["trip.trip.electric_total_km"], "13999 km")
        XCTAssertEqual(primaryMap["trip.trip.engine_total_km"], "6174 km")
        XCTAssertEqual(primaryMap["thermal.engine.oil_level_pct"], "100%")
        XCTAssertEqual(primaryMap["owner_insights.charging.session_energy_kwh"], "3.9 kWh")
        // Zero parked-trip rows suppressed
        XCTAssertNil(primaryMap["trip.trip.distance_km"])
        XCTAssertNil(primaryMap["trip.trip.driving_minutes"])

        let engMap = Dictionary(
            uniqueKeysWithValues: snap.engineeringSections.flatMap { $0.metrics.map { ($0.rawKey, $0.value) } }
        )
        XCTAssertEqual(engMap["suspension.cdc_mode"], "标准")
        XCTAssertEqual(engMap["powertrain.drive_motor.motor_temp_c"], "23°C")
        // Dev notes, fake coolant 0%, raw status codes, inactive stability zeros, and diagram tires excluded
        XCTAssertNil(engMap["powertrain.drive_motor.label"])
        XCTAssertNil(engMap["thermal.engine.coolant_display_pct"])
        XCTAssertNil(engMap["thermal.engine.oil_level_status"])
        XCTAssertNil(engMap["driving.stability.abs_active"])
        XCTAssertNil(engMap["suspension.height_level"])
        XCTAssertNil(engMap["tires.front_left.pressure_kpa"])

        // Namespaced control state labels
        XCTAssertEqual(VehicleTelemetrySnapshot.friendlyMetricLabel(namespace: "lights", subKey: "active"), "灯语播放状态")
        XCTAssertEqual(VehicleTelemetrySnapshot.friendlyMetricLabel(namespace: "wallpaper", subKey: "active"), "车机动态壁纸状态")
        XCTAssertEqual(VehicleTelemetrySnapshot.friendlyMetricValue(subKey: "paused", value: "0"), "未暂停")
        XCTAssertEqual(VehicleTelemetrySnapshot.friendlyMetricValue(subKey: "authorized", value: "1"), "已授权")
    }

    func testVehicleTelemetryTireWarningsStayWithTheCorrectWheel() {
        let snapshot = VehicleTelemetrySnapshot.parse(from: [
            "tires.front_left.pressure_kpa": "240",
            "tires.front_left.pressure_warning": "0",
            "tires.front_right.pressure_kpa": "0",
            "tires.front_right.fast_loss_warning": "1",
            "tires.front_right.temperature_warning": "true",
            "tires.rl_warning": "false",
            "tires.rr.status": "low",
            "tires.rr.pressure_kpa": "1e25"
        ])
        let tires = Dictionary(uniqueKeysWithValues: snapshot.tires.map { ($0.id, $0) })
        XCTAssertEqual(tires["fl"]?.pressure, "240 kPa (2.40 bar)")
        XCTAssertEqual(tires["fl"]?.status, "正常")
        XCTAssertNil(tires["fr"]?.pressure)
        XCTAssertEqual(tires["fr"]?.status, "快速漏气 / 胎温异常")
        XCTAssertEqual(tires["rl"]?.status, "正常")
        XCTAssertNil(tires["rr"]?.pressure)
        XCTAssertEqual(tires["rr"]?.status, "偏低 / 低")
    }

    func testVehicleTelemetryNumericMetricsAndPowertrainShare() {
        let flat: [String: String] = [
            "battery.high_voltage.display_soc_pct": "68",
            "battery.high_voltage.cell_delta_mv": "26.9999",
            "battery.low_voltage.voltage_v": "13.625",
            "battery.low_voltage.soh_pct": "93.9",
            "owner_insights.low_voltage_lifetime.internal_resistance_mohm": "6.9",
            "trip.range.electric_km": "135",
            "trip.range.fuel_km": "675",
            "trip.range.combined_km": "810",
            "trip.fuel.level_pct": "88",
            "trip.fuel.level_l": "49",
            "trip.trip.total_odometer_km": "20173.1",
            "trip.trip.electric_total_km": "13999",
            "trip.trip.engine_total_km": "6174",
            "tires.front_left.pressure_kpa": "270.481",
            "tires.front_right.pressure_kpa": "220.0"
        ]
        let metrics = VehicleTelemetryNumericMetrics.parse(from: flat)
        XCTAssertEqual(metrics.batterySocPct, 68)
        XCTAssertEqual(metrics.evRangeKm, 135)
        XCTAssertEqual(metrics.fuelRangeKm, 675)
        XCTAssertEqual(metrics.totalRangeKm, 810)
        XCTAssertEqual(metrics.fuelPct, 88)
        XCTAssertEqual(metrics.fuelLiters, 49)
        XCTAssertEqual(metrics.odometerKm, 20173.1)
        XCTAssertEqual(metrics.lowVoltageV, 13.625)
        XCTAssertEqual(metrics.lowVoltageSohPct, 93.9)
        XCTAssertEqual(metrics.lowVoltageResistanceMohm, 6.9)
        XCTAssertEqual(metrics.tirePressuresBar["fl"], 2.70)
        XCTAssertEqual(metrics.tirePressuresBar["fr"], 2.20)

        let share = metrics.powertrainShare
        XCTAssertNotNil(share)
        XCTAssertEqual(share?.evPercentText, "69.4%")
        XCTAssertEqual(share?.enginePercentText, "30.6%")
    }

    func testVehicleAlertThresholdsEvaluation() {
        let thresholds = VehicleAlertThresholds(
            enabled: true,
            minTirePressureBar: 2.30,
            maxTirePressureBar: 3.10,
            minLowVoltageV: 12.2,
            minEvRangeKm: 30,
            minFuelPct: 15
        )
        XCTAssertEqual(thresholds.tireSeverity(pressureBar: 2.70, rawStatus: "正常"), .normal)
        XCTAssertEqual(thresholds.tireSeverity(pressureBar: 2.15, rawStatus: "正常"), .warning)
        XCTAssertEqual(thresholds.tireSeverity(pressureBar: 1.90, rawStatus: "正常"), .critical)
        XCTAssertEqual(thresholds.tireSeverity(pressureBar: 2.70, rawStatus: "快速漏气"), .critical)

        let flat: [String: String] = [
            "battery.low_voltage.voltage_v": "11.8",
            "trip.range.electric_km": "20",
            "trip.fuel.level_pct": "10",
            "tires.front_left.pressure_kpa": "215"
        ]
        let snap = VehicleTelemetrySnapshot.parse(from: flat)
        let metrics = VehicleTelemetryNumericMetrics.parse(from: flat)
        let alerts = thresholds.evaluateAlerts(metrics: metrics, tires: snap.tires)
        XCTAssertEqual(Set(alerts.map(\.id)), ["tire_fl", "lv_voltage", "ev_range", "fuel_pct"])

        var disabled = thresholds
        disabled.enabled = false
        XCTAssertTrue(disabled.evaluateAlerts(metrics: metrics, tires: snap.tires).isEmpty)
    }

    func testVehicleTelemetryHistoryStoreUpsertMergeAndPrune() {
        let day1 = VehicleTelemetryDailyRecord(day: "2026-12-01", odometerKm: 20000, cellDeltaMv: 24, lowVoltageSohPct: 94.5)
        let day1Partial = VehicleTelemetryDailyRecord(day: "2026-12-01", odometerKm: 20050, lowVoltageV: 13.7)
        let merged = VehicleTelemetryHistoryStore.upsert(existing: [day1], adding: day1Partial)
        XCTAssertEqual(merged.count, 1)
        XCTAssertEqual(merged[0].odometerKm, 20050)
        XCTAssertEqual(merged[0].cellDeltaMv, 24) // preserved from earlier today
        XCTAssertEqual(merged[0].lowVoltageV, 13.7)

        // Car history seed extraction
        let seeds = VehicleTelemetryHistoryStore.seedRecordsFromCarHistory(flatState: [
            "history.oldest.day": "2026-11-28",
            "history.oldest.odometer_km": "19800",
            "history.oldest.low_voltage_soh_pct": "95.0"
        ])
        XCTAssertEqual(seeds.count, 1)
        XCTAssertEqual(seeds[0].day, "2026-11-28")

        // Retention pruning
        var many: [VehicleTelemetryDailyRecord] = []
        for idx in 1...10 {
            let rec = VehicleTelemetryDailyRecord(day: String(format: "2026-11-%02d", idx), odometerKm: Double(10000 + idx))
            many = VehicleTelemetryHistoryStore.upsert(existing: many, adding: rec, maxDays: 5)
        }
        XCTAssertEqual(many.count, 5)
        XCTAssertEqual(many.first?.day, "2026-11-06")
        XCTAssertEqual(many.last?.day, "2026-11-10")
    }

    func testLightStudioSavedWorkStoreCRUD() {
        let suiteName = "test.lightstudio.savedworks.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            XCTFail("Failed to create UserDefaults suite")
            return
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let side = LightStudioSavedSide(modeRaw: "text", text: "LYNK 900", colorPresetId: "cyan", motionRaw: "pulse", rearLayoutRaw: "same_both")
        let work1 = LightStudioSavedWork(workName: "临时停靠", workKindRaw: "video", duration: 5.0, front: side, rear: side)
        let work2 = LightStudioSavedWork(workName: "节日祝福", workKindRaw: "image", duration: 2.5, front: side, rear: side)
        _ = LightStudioSavedWorkStore.save(work1, to: defaults)
        var list = LightStudioSavedWorkStore.save(work2, to: defaults)
        XCTAssertEqual(list.count, 2)

        // Replacing same name updates without duplicating
        let work1Updated = LightStudioSavedWork(workName: "临时停靠", workKindRaw: "video", duration: 10.0, front: side, rear: side)
        list = LightStudioSavedWorkStore.save(work1Updated, to: defaults)
        XCTAssertEqual(list.count, 2)
        XCTAssertEqual(list.first(where: { $0.workName == "临时停靠" })?.duration, 10.0)

        list = LightStudioSavedWorkStore.delete(id: work2.id, from: defaults)
        XCTAssertEqual(list.count, 1)
        XCTAssertEqual(list[0].workName, "临时停靠")
    }

    func testDashcamRangeResumeHelpers() {
        // Offset calculation
        XCTAssertEqual(DashcamResumeHelper.resumeOffset(existingBytes: 0, expectedSize: 1000), 0)
        XCTAssertEqual(DashcamResumeHelper.resumeOffset(existingBytes: 420, expectedSize: 1000), 420)
        XCTAssertEqual(DashcamResumeHelper.resumeOffset(existingBytes: 1000, expectedSize: 1000), 0)
        XCTAssertEqual(DashcamResumeHelper.resumeOffset(existingBytes: 1200, expectedSize: 1000), 0)
        XCTAssertEqual(DashcamResumeHelper.resumeOffset(existingBytes: 512, expectedSize: 0), 512)

        // Range header formatting
        XCTAssertNil(DashcamResumeHelper.rangeHeaderValue(fromOffset: 0))
        XCTAssertEqual(DashcamResumeHelper.rangeHeaderValue(fromOffset: 4096), "bytes=4096-")

        // HTTP status resolution (206 append, 200 restart, 416 complete/error, 404 error)
        XCTAssertEqual(
            DashcamResumeHelper.resolveResponseAction(statusCode: 206, requestedOffset: 4096, existingBytes: 4096, expectedSize: 8192),
            .append(startOffset: 4096)
        )
        XCTAssertEqual(
            DashcamResumeHelper.resolveResponseAction(statusCode: 200, requestedOffset: 4096, existingBytes: 4096, expectedSize: 8192),
            .overwriteFromZero
        )
        XCTAssertEqual(
            DashcamResumeHelper.resolveResponseAction(statusCode: 416, requestedOffset: 8192, existingBytes: 8192, expectedSize: 8192),
            .alreadyComplete
        )
        XCTAssertEqual(
            DashcamResumeHelper.resolveResponseAction(statusCode: 416, requestedOffset: 9000, existingBytes: 9000, expectedSize: 8192),
            .httpError(416)
        )
        XCTAssertEqual(
            DashcamResumeHelper.resolveResponseAction(statusCode: 404, requestedOffset: 0, existingBytes: 0, expectedSize: 8192),
            .httpError(404)
        )

        // Safe deterministic filename
        let fname = DashcamResumeHelper.safePartialFilename(host: "192.168.43.1", port: 18080, videoId: "abcd1234", size: 5242880, modifiedAt: 1796400000)
        XCTAssertEqual(fname, "192_168_43_1_18080_abcd1234_5242880_1796400000.part")
    }

    func testLightStudioCustomFontValidationAndSpeedScaling() {
        XCTAssertNil(LightStudioCustomFontValidation.validate(filename: "SmileySans.ttf", byteCount: 2_048_000))
        XCTAssertNil(LightStudioCustomFontValidation.validate(filename: "SourceHan.OTF", byteCount: LightStudioCanvasSpec.maxCustomFontBytes))
        XCTAssertNotNil(LightStudioCustomFontValidation.validate(filename: "font.woff2", byteCount: 1024))
        XCTAssertNotNil(LightStudioCustomFontValidation.validate(filename: "empty.ttf", byteCount: 0))
        XCTAssertNotNil(LightStudioCustomFontValidation.validate(filename: "huge.ttf", byteCount: LightStudioCanvasSpec.maxCustomFontBytes + 1))

        // Speed clamping & progress wrapping
        XCTAssertEqual(LightStudioCustomFontValidation.scaledProgress(0.25, motionSpeed: 2.0), 0.5, accuracy: 0.0001)
        XCTAssertEqual(LightStudioCustomFontValidation.scaledProgress(0.6, motionSpeed: 2.0), 0.2, accuracy: 0.0001)
        XCTAssertEqual(LightStudioCustomFontValidation.scaledProgress(0.4, motionSpeed: 0.1), 0.2, accuracy: 0.0001) // clamped to 0.5
        XCTAssertEqual(LightStudioCustomFontValidation.scaledProgress(0.5, motionSpeed: 9.0), 0.25, accuracy: 0.0001) // clamped to 2.5 -> 1.25 -> 0.25
    }

    func testDailyMileageDeltaComputation() {
        let records = [
            VehicleTelemetryDailyRecord(day: "2026-12-01", odometerKm: 10000.0),
            VehicleTelemetryDailyRecord(day: "2026-12-02", odometerKm: 10042.5),
            VehicleTelemetryDailyRecord(day: "2026-12-03", odometerKm: nil), // missing odometer skipped cleanly
            VehicleTelemetryDailyRecord(day: "2026-12-04", odometerKm: 10110.0),
            VehicleTelemetryDailyRecord(day: "2026-12-05", odometerKm: 10110.0)
        ]
        let deltas = VehicleTelemetryHistoryStore.dailyMileageDeltas(from: records)
        XCTAssertEqual(deltas.count, 3)
        XCTAssertEqual(deltas[0], VehicleDailyMileageDelta(day: "2026-12-02", deltaKm: 42.5))
        XCTAssertEqual(deltas[1], VehicleDailyMileageDelta(day: "2026-12-04", deltaKm: 67.5))
        XCTAssertEqual(deltas[2], VehicleDailyMileageDelta(day: "2026-12-05", deltaKm: 0.0))
    }

    func testRemoteCameraResilientParsingAndSorting() {
        // Numeric IDs + mixed key names + unsorted order + numeric avail flag
        let payload: [String: Any] = [
            "t": "camlist",
            "current": 6,
            "cameras": [
                ["id": 7, "name": "摄像头右", "avail": 1],
                ["id": "oms_inner_front", "name": "", "avail": 0],
                ["id": 5, "label": "后视", "available": true],
                ["id": 4, "name": "摄像头前", "avail": true],
                ["id": 6, "name": "左侧", "avail": true],
                ["id": 15, "name": "", "avail": true]
            ]
        ]
        let parsed = RemoteCameraInfo.parseCamList(from: payload)
        XCTAssertEqual(parsed.map(\.id), ["4", "5", "6", "7", "15", "oms_inner_front"])
        XCTAssertEqual(parsed.map(\.role), [.front, .rear, .left, .right, .cabin1, .cabin2])
        XCTAssertEqual(parsed[0].name, "前视")
        XCTAssertTrue(parsed[3].isAvailable)
        XCTAssertFalse(parsed[5].isAvailable)
        XCTAssertEqual(RemoteCameraInfo.parseCurrentCameraId(from: payload), "6")
    }
}
