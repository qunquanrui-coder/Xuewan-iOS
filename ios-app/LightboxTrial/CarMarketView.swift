import SwiftUI
import UIKit

final class CarMarketClient {
    static let shared = CarMarketClient()

    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 60
        return URLSession(configuration: config)
    }()

    func fetchCatalog() async throws -> (categories: [String], apps: [CarMarketApp]) {
        let endpoints = [
            "https://app.xuewan.uk/api/market/apps",
            "https://app.xuewan.uk/market-data.js"
        ]
        var lastError: Error?
        for rawURL in endpoints {
            guard let url = URL(string: rawURL) else { continue }
            do {
                var req = URLRequest(url: url)
                req.cachePolicy = .reloadIgnoringLocalCacheData
                let (data, resp) = try await session.data(for: req)
                let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
                guard (200..<300).contains(code) else {
                    throw NSError(domain: "CarMarket", code: code, userInfo: [NSLocalizedDescriptionKey: "应用市场返回 HTTP \(code)"])
                }
                let parsed = CarMarketApp.parseCatalog(from: data)
                if !parsed.apps.isEmpty {
                    return parsed
                }
            } catch {
                lastError = error
            }
        }
        throw lastError ?? NSError(domain: "CarMarket", code: -1, userInfo: [NSLocalizedDescriptionKey: "无法读取学玩车机应用市场目录"])
    }

    func resolvePackageDownload(packageId: Int) async throws -> (url: URL, isDirectAPK: Bool) {
        guard let url = URL(string: "https://app.xuewan.uk/api/market/packages/\(packageId)/download-url") else {
            throw NSError(domain: "CarMarket", code: -2, userInfo: [NSLocalizedDescriptionKey: "下载地址无效"])
        }
        var req = URLRequest(url: url)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, resp) = try await session.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
        guard (200..<300).contains(code),
              let resolved = CarMarketApp.parseDownloadURL(from: data)
        else {
            throw NSError(domain: "CarMarket", code: code, userInfo: [NSLocalizedDescriptionKey: "未获取到有效下载地址（HTTP \(code)）"])
        }
        return resolved
    }

    func downloadDirectAPK(from url: URL, suggestedName: String) async throws -> URL {
        let (tmpURL, resp) = try await session.download(from: url)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
        guard (200..<300).contains(code) else {
            throw NSError(domain: "CarMarket", code: code, userInfo: [NSLocalizedDescriptionKey: "下载 APK 失败（HTTP \(code)）"])
        }
        guard let baseCache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            throw NSError(domain: "CarMarket", code: -3, userInfo: [NSLocalizedDescriptionKey: "无法访问本机缓存目录"])
        }
        let cacheDir = baseCache.appendingPathComponent("CarMarketAPKs", isDirectory: true)
        try FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        let safeName = suggestedName.replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: " ", with: "_")
        let dest = cacheDir.appendingPathComponent(safeName.hasSuffix(".apk") ? safeName : "\(safeName).apk")
        try? FileManager.default.removeItem(at: dest)
        try FileManager.default.moveItem(at: tmpURL, to: dest)
        return dest
    }
}

struct CarMarketView: View {
    @ObservedObject var store: AppSessionStore

    @State private var categories: [String] = []
    @State private var apps: [CarMarketApp] = []
    @State private var selectedCategory = "全部"
    @State private var searchText = ""
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var selectedApp: CarMarketApp?

    private var filteredApps: [CarMarketApp] {
        apps.filter { app in
            let catMatch = (selectedCategory == "全部") || (app.category == selectedCategory)
            let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
            let qMatch = q.isEmpty
                || app.name.localizedCaseInsensitiveContains(q)
                || app.description.localizedCaseInsensitiveContains(q)
                || app.category.localizedCaseInsensitiveContains(q)
            return catMatch && qMatch
        }
    }

    var body: some View {
        List {
            Section {
                if !categories.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(["全部"] + categories, id: \.self) { cat in
                                let selected = (selectedCategory == cat)
                                Button {
                                    selectedCategory = cat
                                } label: {
                                    Text(cat)
                                        .font(.caption.weight(.medium))
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                        .background(selected ? Color.teal : Color.secondary.opacity(0.14), in: Capsule())
                                        .foregroundStyle(selected ? Color.white : Color.primary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }

                Button {
                    loadMarket()
                } label: {
                    HStack {
                        if isLoading {
                            ProgressView()
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                        Text(isLoading ? "正在加载车机应用市场…" : "刷新应用市场目录（\(apps.count)）")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(isLoading)

                if let errorMessage {
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(Color.red)
                }
            } footer: {
                Text("目录来自学玩官方车机应用市场（app.xuewan.uk）。下载 APK 到手机后，可通过「车机安装 → 导入本机 APK」一键 ADB 推给领克 900。")
            }

            Section("车机推荐应用（\(filteredApps.count)）") {
                if filteredApps.isEmpty && !isLoading {
                    Text("暂无匹配的车机应用，请点击上方按钮刷新。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(filteredApps) { app in
                        Button {
                            selectedApp = app
                        } label: {
                            HStack(alignment: .top, spacing: 12) {
                                Image(systemName: iconName(for: app.category))
                                    .font(.title3)
                                    .foregroundStyle(.white)
                                    .frame(width: 42, height: 42)
                                    .background(Color.teal.gradient, in: RoundedRectangle(cornerRadius: 10))

                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 6) {
                                        Text(app.name)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        if !app.version.isEmpty {
                                            Text("v\(app.version)")
                                                .font(.caption2.monospacedDigit())
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(Color.teal.opacity(0.14), in: Capsule())
                                                .foregroundStyle(.teal)
                                        }
                                    }
                                    Text(app.description)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                    HStack(spacing: 8) {
                                        Text(app.category)
                                            .font(.caption2)
                                            .foregroundStyle(.indigo)
                                        Text("\(app.packages.count) 个包名渠道")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.vertical, 4)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .navigationTitle("车机应用市场")
        .searchable(text: $searchText, prompt: "搜索车机音乐、影视或工具")
        .onAppear {
            if apps.isEmpty {
                loadMarket()
            }
        }
        .sheet(item: $selectedApp) { app in
            NavigationStack {
                CarMarketDetailSheet(store: store, app: app)
            }
        }
    }

    private func loadMarket() {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        Task {
            defer { isLoading = false }
            do {
                let result = try await CarMarketClient.shared.fetchCatalog()
                self.categories = result.categories
                self.apps = result.apps
                store.appendLog("车机应用市场加载成功：共 \(result.apps.count) 款应用。")
            } catch {
                self.errorMessage = error.localizedDescription
                store.appendLog("车机应用市场加载失败：\(error.localizedDescription)", isError: true)
            }
        }
    }

    private func iconName(for category: String) -> String {
        switch category {
        case "音乐": return "music.note"
        case "影视": return "tv.fill"
        case "浏览器": return "safari.fill"
        case "工具": return "wrench.and.screwdriver.fill"
        default: return "car.fill"
        }
    }
}

private struct CarMarketDetailSheet: View {
    @ObservedObject var store: AppSessionStore
    let app: CarMarketApp
    @Environment(\.dismiss) private var dismiss

    @State private var busyPackageId: Int?
    @State private var statusText: String?
    @State private var statusIsError = false

    var body: some View {
        List {
            Section("应用简介") {
                Text(app.description.isEmpty ? "暂无简介" : app.description)
                    .font(.subheadline)
                if !app.features.isEmpty {
                    ForEach(app.features, id: \.self) { feat in
                        Text("• \(feat)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section {
                ForEach(app.packages) { pkg in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(pkg.name)
                                .font(.subheadline.weight(.semibold))
                            if pkg.isPrimary {
                                Text("推荐")
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.teal.opacity(0.16), in: Capsule())
                                    .foregroundStyle(.teal)
                            }
                            Spacer()
                            Button {
                                handlePackageTap(pkg)
                            } label: {
                                if busyPackageId == pkg.id {
                                    ProgressView()
                                } else {
                                    Text("获取安装包")
                                        .font(.caption.weight(.semibold))
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.teal)
                            .disabled(busyPackageId != nil)
                        }
                        if !pkg.packageName.isEmpty {
                            Text(pkg.packageName)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                        }
                        if !pkg.note.isEmpty {
                            Text(pkg.note)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }

                if let statusText {
                    Text(statusText)
                        .font(.caption)
                        .foregroundStyle(statusIsError ? Color.red : Color.teal)
                }
            } header: {
                Text("可用包名渠道（\(app.packages.count)）")
            } footer: {
                Text("若该渠道为网盘下载页，将自动在 Safari 打开；下载完 `.apk` 后在“文件”中点「共享 → 车机连接」，或进入「车机安装 → 导入本机 APK」即可推送给车机。")
            }
        }
        .navigationTitle(app.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("关闭") { dismiss() }
            }
        }
    }

    private func handlePackageTap(_ pkg: CarMarketPackage) {
        busyPackageId = pkg.id
        statusIsError = false
        statusText = "正在获取「\(pkg.name)」下载地址…"

        Task {
            defer { busyPackageId = nil }
            do {
                let resolved = try await CarMarketClient.shared.resolvePackageDownload(packageId: pkg.id)
                if resolved.isDirectAPK {
                    statusText = "正在下载并校验 APK…"
                    let fileURL = try await CarMarketClient.shared.downloadDirectAPK(
                        from: resolved.url,
                        suggestedName: "\(app.name)-\(pkg.name).apk"
                    )
                    let fp = try await store.importCustomAPKAsync(from: fileURL)
                    statusIsError = false
                    statusText = "校验通过并已载入「车机安装」：\(fp.name)（SHA \(fp.sha256.prefix(12))…），连接车机 ADB 后即可一键推送。"
                    store.appendLog("应用市场已下载并校验直链 APK：\(fp.name)（\(pkg.name)）")
                } else {
                    await MainActor.run {
                        UIApplication.shared.open(resolved.url)
                    }
                    statusIsError = false
                    statusText = "已在 Safari 打开网盘下载页；下载完成后在「车机安装」导入该 APK 即可推送车机。"
                    store.appendLog("应用市场已打开渠道下载页：\(app.name)（\(pkg.name)）")
                }
            } catch {
                statusIsError = true
                statusText = "获取失败：\(error.localizedDescription)"
                store.appendLog("应用市场获取下载失败：\(error.localizedDescription)", isError: true)
            }
        }
    }
}
