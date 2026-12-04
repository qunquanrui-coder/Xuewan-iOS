import SwiftUI

struct CarAppsView: View {
    enum AppFilter: String, CaseIterable, Identifiable {
        case all = "全部"
        case installed = "已安装"
        case residue = "卸载残留"
        var id: String { rawValue }
    }

    @ObservedObject var store: AppSessionStore
    @State private var searchText = ""
    @State private var appFilter: AppFilter = .all
    @State private var pendingUninstallApp: CarInstalledApp?
    @State private var pendingClearDataApp: CarInstalledApp?
    @State private var showHudEnableConfirm = false

    private var filteredApps: [CarInstalledApp] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return store.carThirdPartyApps.filter { app in
            switch appFilter {
            case .all: break
            case .installed: guard app.isInstalled else { return false }
            case .residue: guard !app.isInstalled else { return false }
            }
            guard !query.isEmpty else { return true }
            return app.displayName.localizedCaseInsensitiveContains(query)
                || app.packageName.localizedCaseInsensitiveContains(query)
        }
    }

    private var activeUserId: Int {
        store.selectedUserId == AppSessionStore.defaultUserSentinel ? 12 : store.selectedUserId
    }

    var body: some View {
        List {
            spaceSection
            if let status = store.carMaintenanceStatus {
                healthSection(status)
            } else if let note = store.carMaintenanceNote {
                Section("状态提示") {
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(note.contains("失败") ? Color.red : Color.secondary)
                }
            }
            if !store.carThirdPartyApps.isEmpty {
                appsSection
            }
        }
        .navigationTitle("车机应用管理")
        .searchable(text: $searchText, prompt: "搜索应用名或包名")
        .onAppear {
            if store.selectedUserId == AppSessionStore.defaultUserSentinel {
                store.selectedUserId = store.connectedDeviceInfo?.users.first?.id ?? 12
            }
            if store.connectedDeviceInfo != nil && store.carThirdPartyApps.isEmpty && !store.isRefreshingCarApps {
                store.refreshCarAppsAndHealth()
            }
        }
        .confirmationDialog(
            "确认清除该第三方应用的数据？",
            isPresented: Binding(
                get: { pendingClearDataApp != nil },
                set: { if !$0 { pendingClearDataApp = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let app = pendingClearDataApp {
                Button("清除数据（\(app.displayName)）", role: .destructive) {
                    store.clearCarAppData(app)
                    pendingClearDataApp = nil
                }
            }
            Button("取消", role: .cancel) {
                pendingClearDataApp = nil
            }
        } message: {
            if let app = pendingClearDataApp {
                Text("将对 user \(activeUserId) 执行 `pm clear --user \(activeUserId) \(app.packageName)`，会清空登录态与缓存设置。")
            }
        }
        .confirmationDialog(
            "确认从 user \(activeUserId) 卸载该第三方应用？",
            isPresented: Binding(
                get: { pendingUninstallApp != nil },
                set: { if !$0 { pendingUninstallApp = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let app = pendingUninstallApp {
                Button("卸载 \(app.displayName)", role: .destructive) {
                    store.uninstallThirdPartyApp(app)
                    pendingUninstallApp = nil
                }
            }
            Button("取消", role: .cancel) {
                pendingUninstallApp = nil
            }
        } message: {
            if let app = pendingUninstallApp {
                Text("将仅执行标准 `pm uninstall --user \(activeUserId) \(app.packageName)`，绝不触碰系统应用。")
            }
        }
        .confirmationDialog(
            "确认安全开启 LIGHTBOX HUD 通知无障碍？",
            isPresented: $showHudEnableConfirm,
            titleVisibility: .visible
        ) {
            Button("确认增量开启（保留现有服务）") {
                store.enableCarHudAccessibility()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("该操作会先读取车机当前已启用的无障碍服务列表，仅增量追加 LIGHTBOX HUD 服务并回读校验，不会覆盖原有无障碍设置。")
        }
    }

    @ViewBuilder
    private var spaceSection: some View {
        Section("当前车机空间") {
            if let info = store.connectedDeviceInfo {
                HStack {
                    Label("\(info.manufacturer) \(info.model)", systemImage: "car.fill")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Text("Android \(info.androidVersion)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Picker("管理目标空间", selection: $store.selectedUserId) {
                    if info.users.isEmpty {
                        Text("中控屏（user 12）").tag(12)
                        Text("副驾屏（user 13）").tag(13)
                        Text("后排吸顶屏（user 100）").tag(100)
                        Text("系统主空间（user 0）").tag(0)
                    } else {
                        ForEach(info.users) { user in
                            Text(user.displayLabel).tag(user.id)
                        }
                    }
                }

                Button {
                    store.refreshCarAppsAndHealth()
                } label: {
                    HStack {
                        if store.isRefreshingCarApps {
                            ProgressView()
                        } else {
                            Image(systemName: "arrow.clockwise.circle.fill")
                        }
                        Text(store.isRefreshingCarApps ? "正在读取 user \(activeUserId) 应用与权限状态…" : "扫描 user \(activeUserId) 应用与权限体检")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.teal)
                .disabled(store.isRefreshingCarApps)
            } else {
                Text("请先在「车机安装」页连接车机 ADB，即可管理各屏第三方应用与权限状态。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func healthSection(_ status: CarMaintenanceStatus) -> some View {
        let maxVersionText: String? = status.lightboxVersionName.map { name in
            if let code = status.lightboxVersionCode {
                return "v\(name) (\(code))"
            }
            return "v\(name)"
        }
        Section("LIGHTBOX 套件体检（user \(status.userId)）") {
            SuiteStatusRow(
                title: "LIGHTBOX MAX",
                installed: status.lightboxInstalled,
                version: maxVersionText
            )
            SuiteStatusRow(
                title: "LIGHTBOX 吸顶屏",
                installed: status.rearInstalled,
                version: status.rearVersionName.map { "v\($0)" }
            )
            SuiteStatusRow(
                title: "LIGHTBOX 壁纸",
                installed: status.wallpaperInstalled,
                version: status.wallpaperVersionName.map { "v\($0)" }
            )

            if status.lightboxInstalled {
                PermissionBadgeRow(
                    title: "中控悬浮窗权限（SYSTEM_ALERT_WINDOW）",
                    ok: status.lightboxOverlayAllowed
                )
            }
            if status.rearInstalled {
                PermissionBadgeRow(
                    title: "后排全屏小按钮权限",
                    ok: status.rearOverlayAllowed
                )
            }
            if status.lightboxInstalled {
                PermissionBadgeRow(
                    title: "HUD 通知无障碍服务",
                    ok: status.hudAccessibilityEnabled,
                    detail: status.hudAccessibilityDeclared ? nil : "当前版本未声明"
                )
            }

            HStack(spacing: 10) {
                Button {
                    store.repairCarLightboxPermissions()
                } label: {
                    Label("修复悬浮窗与服务", systemImage: "wrench.and.screwdriver")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.teal)
                .disabled(store.isRefreshingCarApps || (!status.lightboxInstalled && !status.rearInstalled))

                if status.lightboxInstalled && status.hudAccessibilityDeclared && !status.hudAccessibilityEnabled && status.userId <= 99 {
                    Button {
                        showHudEnableConfirm = true
                    } label: {
                        Label("开启 HUD 无障碍", systemImage: "accessibility")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .disabled(store.isRefreshingCarApps)
                }
            }

            if let note = store.carMaintenanceNote {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var appsSection: some View {
        Section("第三方应用列表（\(filteredApps.count)）") {
            Picker("筛选", selection: $appFilter) {
                ForEach(AppFilter.allCases) { item in
                    Text(item.rawValue).tag(item)
                }
            }
            .pickerStyle(.segmented)

            ForEach(filteredApps) { app in
                CarAppRow(
                    app: app,
                    disabled: store.isRefreshingCarApps,
                    onClearData: { pendingClearDataApp = app },
                    onUninstall: { pendingUninstallApp = app }
                )
            }
        }
    }
}

private struct CarAppRow: View {
    let app: CarInstalledApp
    let disabled: Bool
    let onClearData: () -> Void
    let onUninstall: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(app.displayName)
                        .font(.subheadline.weight(.semibold))
                    if app.isLightboxFamily {
                        Text("官方套件")
                            .font(.caption2)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.teal.opacity(0.15), in: Capsule())
                            .foregroundStyle(.teal)
                    }
                    if !app.isInstalled {
                        Text("卸载残留")
                            .font(.caption2)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.orange.opacity(0.16), in: Capsule())
                            .foregroundStyle(.orange)
                    }
                }
                Text(app.packageName)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if app.isInstalled {
                Button(action: onClearData) {
                    Text("清数据")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .disabled(disabled)
            }
            Button(role: .destructive, action: onUninstall) {
                Text(app.isInstalled ? "卸载" : "清理")
                    .font(.caption)
            }
            .buttonStyle(.bordered)
            .disabled(disabled)
        }
        .padding(.vertical, 2)
    }
}

private struct SuiteStatusRow: View {
    let title: String
    let installed: Bool
    let version: String?

    var body: some View {
        HStack {
            Text(title)
                .font(.subheadline)
            Spacer()
            if installed {
                Text(version ?? "已安装")
                    .font(.caption.monospaced())
                    .foregroundStyle(.teal)
            } else {
                Text("未安装")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct PermissionBadgeRow: View {
    let title: String
    let ok: Bool
    var detail: String? = nil

    var body: some View {
        HStack {
            Text(title)
                .font(.subheadline)
            Spacer()
            if let detail {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Label(ok ? "已开启" : "未开启", systemImage: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(ok ? Color.green : Color.orange)
            }
        }
    }
}
