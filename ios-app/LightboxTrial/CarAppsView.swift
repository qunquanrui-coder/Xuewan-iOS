import SwiftUI

struct CarAppsView: View {
    @ObservedObject var store: AppSessionStore
    @State private var searchText = ""
    @State private var pendingUninstallApp: CarInstalledApp?
    @State private var showHudEnableConfirm = false

    private var filteredApps: [CarInstalledApp] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if query.isEmpty { return store.carThirdPartyApps }
        return store.carThirdPartyApps.filter {
            $0.displayName.localizedCaseInsensitiveContains(query)
                || $0.packageName.localizedCaseInsensitiveContains(query)
        }
    }

    private var activeUserId: Int {
        store.selectedUserId == AppSessionStore.defaultUserSentinel ? 12 : store.selectedUserId
    }

    var body: some View {
        List {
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
                                Text(user.displayTitle).tag(user.id)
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

            if let status = store.carMaintenanceStatus {
                Section("LIGHTBOX 套件体检（user \(status.userId)）") {
                    SuiteStatusRow(
                        title: "LIGHTBOX MAX",
                        installed: status.lightboxInstalled,
                        version: status.lightboxVersionName.map { "v\($0)" + (status.lightboxVersionCode.map { " (\($0))" } ?? "") }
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

            if !store.carThirdPartyApps.isEmpty {
                Section("第三方应用列表（\(filteredApps.count)）") {
                    ForEach(filteredApps) { app in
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
                            Button(role: .destructive) {
                                pendingUninstallApp = app
                            } label: {
                                Text(app.isInstalled ? "卸载" : "清理")
                                    .font(.caption)
                            }
                            .buttonStyle(.bordered)
                            .disabled(store.isRefreshingCarApps)
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
        }
        .navigationTitle("车机应用管理")
        .searchable(text: $searchText, prompt: "搜索应用名或包名")
        .onAppear {
            if store.selectedUserId == AppSessionStore.defaultUserSentinel {
                store.selectedUserId = store.connectedDeviceInfo?.users.first?.id ?? 12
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
                    .foregroundStyle(ok ? .green : .orange)
            }
        }
    }
}
