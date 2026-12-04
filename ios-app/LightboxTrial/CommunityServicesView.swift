import PhotosUI
import SwiftUI
import UIKit

struct CommunityServicesView: View {
    @ObservedObject var store: AppSessionStore
    @State private var selectedSection = 0
    @State private var announcementFilter = 0 // 0=全部动态, 1=仅官方公告

    // Feedback form state
    @State private var feedbackModule: FeedbackModule = .remoteView
    @State private var feedbackText = ""
    @State private var selectedPhotoItems: [PhotosPickerItem] = []
    @State private var feedbackImages: [Data] = []
    @State private var isSubmittingFeedback = false
    @State private var feedbackStatus: String?
    @State private var feedbackIsError = false

    @State private var lastAutoRefreshAt: Date?

    var body: some View {
        VStack(spacing: 0) {
            Picker("社区与服务", selection: $selectedSection) {
                Text("官方公告").tag(0)
                Text("行人预警").tag(1)
                Text("意见反馈").tag(2)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.vertical, 8)
            .background(Color(.systemGroupedBackground))

            if selectedSection == 0 {
                announcementsTab
            } else if selectedSection == 1 {
                pedestrianAlertTab
            } else {
                feedbackTab
            }
        }
        .navigationTitle("公告与车机服务")
        .refreshable {
            store.refreshAnnouncements()
            if store.boundVehicle != nil {
                store.refreshPedestrianAlert()
            }
            try? await Task.sleep(nanoseconds: 600_000_000)
        }
        .onAppear {
            let now = Date()
            let canAutoRefresh = lastAutoRefreshAt.map { now.timeIntervalSince($0) > 30 } ?? true
            guard canAutoRefresh else { return }
            lastAutoRefreshAt = now
            if store.announcements.isEmpty {
                store.refreshAnnouncements()
            }
            if store.boundVehicle != nil && store.pedestrianAlert == nil {
                store.refreshPedestrianAlert()
            }
        }
        .onChange(of: selectedPhotoItems) { newItems in
            loadFeedbackImages(newItems)
        }
    }

    // MARK: - 1. Official Announcements & Community Feed

    private var filteredAnnouncements: [CommunityAnnouncement] {
        if announcementFilter == 1 {
            return store.announcements.filter(\.isOfficial)
        }
        return store.announcements
    }

    private var announcementsTab: some View {
        List {
            Section {
                Picker("筛选", selection: $announcementFilter) {
                    Text("全部动态").tag(0)
                    Text("官方公告").tag(1)
                }
                .pickerStyle(.segmented)

                Button {
                    store.refreshAnnouncements()
                } label: {
                    HStack {
                        if store.isLoadingAnnouncements {
                            ProgressView()
                        } else {
                            Image(systemName: "megaphone.fill")
                        }
                        Text(store.isLoadingAnnouncements ? "正在同步公告与社区动态…" : "刷新公告与社区动态")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.teal)
                .disabled(store.isLoadingAnnouncements)

                if let err = store.announcementsError {
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(Color.red)
                }
            }

            Section(announcementFilter == 1 ? "官方公告（\(filteredAnnouncements.count)）" : "社区动态与公告（\(filteredAnnouncements.count)）") {
                if filteredAnnouncements.isEmpty {
                    Text("暂无动态内容，点击上方按钮刷新。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(filteredAnnouncements) { item in
                        AnnouncementRow(item: item)
                    }
                }
            }
        }
    }

    // MARK: - 2. Pedestrian Dwell Alert

    private var pedestrianAlertTab: some View {
        List {
            if store.boundVehicle == nil {
                Section {
                    Label("请先在「首页」绑定车辆后再管理行人停留预警。", systemImage: "car.badge.gearshape")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            } else {
                Section {
                    Button {
                        store.refreshPedestrianAlert()
                    } label: {
                        HStack {
                            if store.isLoadingPedestrianAlert {
                                ProgressView()
                            } else {
                                Image(systemName: "arrow.clockwise")
                            }
                            Text(store.isLoadingPedestrianAlert ? "正在同步配置…" : "刷新行人停留预警状态")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .disabled(store.isLoadingPedestrianAlert)

                    if let note = store.pedestrianAlertMessage {
                        Text(note)
                            .font(.caption)
                            .foregroundStyle(store.pedestrianAlertIsError ? Color.red : Color.teal)
                    }
                }

                if let alertState = store.pedestrianAlert {
                    if !alertState.allowed {
                        Section("功能状态") {
                            Text(alertState.statusSummary ?? "当前车辆或版本暂未开通「行人停留预警」内测权限。")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        Section("预警开关与策略（修订 #\(alertState.revision)）") {
                            Toggle("开启行人停留预警", isOn: Binding(
                                get: { store.pedestrianAlert?.enabled ?? false },
                                set: { store.pedestrianAlert?.enabled = $0 }
                            ))
                            Toggle("仅限疑似警务人员触发", isOn: Binding(
                                get: { store.pedestrianAlert?.policeOnly ?? true },
                                set: { store.pedestrianAlert?.policeOnly = $0 }
                            ))
                            Toggle("仅锁车状态下监测", isOn: Binding(
                                get: { store.pedestrianAlert?.lockedOnly ?? true },
                                set: { store.pedestrianAlert?.lockedOnly = $0 }
                            ))

                            ForEach(alertState.numericFields) { field in
                                Stepper(
                                    value: Binding(
                                        get: {
                                            store.pedestrianAlert?.numericFields.first(where: { $0.key == field.key })?.value ?? field.value
                                        },
                                        set: { newValue in
                                            guard var alert = store.pedestrianAlert,
                                                  let idx = alert.numericFields.firstIndex(where: { $0.key == field.key })
                                            else { return }
                                            alert.numericFields[idx].value = newValue
                                            store.pedestrianAlert = alert
                                        }
                                    ),
                                    in: 0...3600,
                                    step: field.stepSize
                                ) {
                                    HStack {
                                        Text(field.label)
                                            .font(.subheadline)
                                        Spacer()
                                        Text("\(field.value)")
                                            .font(.subheadline.monospacedDigit())
                                            .foregroundStyle(.teal)
                                    }
                                }
                            }

                            Button {
                                store.savePedestrianAlert()
                            } label: {
                                Label("保存预警设置到车辆", systemImage: "checkmark.circle.fill")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.teal)
                            .disabled(store.isLoadingPedestrianAlert)
                        }

                        Section {
                            HStack(spacing: 8) {
                                Button("暂停 30 分钟") {
                                    store.pausePedestrianAlert(minutes: 30)
                                }
                                .buttonStyle(.bordered)

                                Button("暂停 2 小时") {
                                    store.pausePedestrianAlert(minutes: 120)
                                }
                                .buttonStyle(.bordered)

                                Button("恢复提醒") {
                                    store.pausePedestrianAlert(minutes: 0)
                                }
                                .buttonStyle(.bordered)
                                .tint(.teal)
                            }
                            .font(.caption)
                            .disabled(store.isLoadingPedestrianAlert)

                            if alertState.incidentId != nil {
                                Button {
                                    store.ackPedestrianIncident()
                                } label: {
                                    Label("已知晓 / 忽略当前停留事件", systemImage: "checkmark.shield")
                                }
                                .disabled(store.isLoadingPedestrianAlert)
                            }
                        } header: {
                            Text("快捷暂停与事件处理")
                        } footer: {
                            Text("iOS 自签名版本支持在 App 内查看、配置、暂停与确认行人停留事件；锁屏后台推送提醒需要服务端接入 Apple APNs 并使用带推送证书的正式签名。")
                        }
                    }
                }
            }
        }
    }

    // MARK: - 3. Feedback Submission

    private var feedbackTab: some View {
        Form {
            if store.boundVehicle == nil {
                Section {
                    Label("请先在「首页」绑定车辆后再提交官方意见反馈。", systemImage: "car.badge.gearshape")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            } else {
                Section("问题模块与描述") {
                    Picker("所属模块", selection: $feedbackModule) {
                        ForEach(FeedbackModule.allCases) { mod in
                            Text(mod.title).tag(mod)
                        }
                    }

                    TextEditor(text: $feedbackText)
                        .frame(minHeight: 110)
                        .overlay(alignment: .topLeading) {
                            if feedbackText.isEmpty {
                                Text("请描述遇到的问题、复现步骤或功能建议…")
                                    .font(.subheadline)
                                    .foregroundStyle(.tertiary)
                                    .padding(.top, 8)
                                    .padding(.leading, 4)
                                    .allowsHitTesting(false)
                            }
                        }
                }

                Section("附加截图（最多 3 张，自动压缩为 JPEG）") {
                    PhotosPicker(
                        selection: $selectedPhotoItems,
                        maxSelectionCount: 3,
                        matching: .images
                    ) {
                        Label("从相册选择图片（已选 \(feedbackImages.count) / 3）", systemImage: "photo.on.rectangle.angled")
                    }

                    if !feedbackImages.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(feedbackImages.indices, id: \.self) { idx in
                                    if let uiImg = UIImage(data: feedbackImages[idx]) {
                                        Image(uiImage: uiImg)
                                            .resizable()
                                            .scaledToFill()
                                            .frame(width: 72, height: 72)
                                            .clipShape(RoundedRectangle(cornerRadius: 8))
                                    }
                                }
                            }
                            .padding(.vertical, 4)
                        }
                        Button("清空已选图片", role: .destructive) {
                            selectedPhotoItems = []
                            feedbackImages = []
                        }
                        .font(.caption)
                    }
                }

                Section {
                    Button {
                        submitFeedback()
                    } label: {
                        HStack {
                            if isSubmittingFeedback {
                                ProgressView()
                            } else {
                                Image(systemName: "paperplane.fill")
                            }
                            Text(isSubmittingFeedback ? "正在上传并提交…" : "提交反馈到官方后台")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.teal)
                    .disabled(isSubmittingFeedback || feedbackText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    if let status = feedbackStatus {
                        Text(status)
                            .font(.caption)
                            .foregroundStyle(feedbackIsError ? Color.red : Color.green)
                    }
                }
            }
        }
    }

    private func loadFeedbackImages(_ items: [PhotosPickerItem]) {
        Task {
            var compressed: [Data] = []
            for item in items.prefix(3) {
                if let raw = try? await item.loadTransferable(type: Data.self),
                   let img = UIImage(data: raw),
                   let jpeg = img.jpegData(compressionQuality: 0.78) {
                    compressed.append(jpeg)
                }
            }
            await MainActor.run {
                self.feedbackImages = compressed
            }
        }
    }

    private func submitFeedback() {
        guard let vehicle = store.boundVehicle, !isSubmittingFeedback else { return }
        isSubmittingFeedback = true
        feedbackStatus = nil
        feedbackIsError = false
        let desc = feedbackText
        let imgs = feedbackImages
        let mod = feedbackModule

        Task {
            defer { isSubmittingFeedback = false }
            do {
                let id = try await MobileAPIClient.shared.submitFeedback(
                    bindingId: vehicle.bindingId,
                    module: mod,
                    description: desc,
                    jpegImages: imgs
                )
                feedbackText = ""
                selectedPhotoItems = []
                feedbackImages = []
                feedbackIsError = false
                feedbackStatus = "提交成功！反馈编号 #\(id)。"
                store.appendLog("意见反馈提交成功：#\(id)（\(mod.title)）")
            } catch {
                feedbackIsError = true
                feedbackStatus = "提交失败：\(error.localizedDescription)"
                store.appendLog("意见反馈提交失败：\(error.localizedDescription)", isError: true)
            }
        }
    }
}

private struct AnnouncementRow: View {
    let item: CommunityAnnouncement

    private static let formatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm"
        return df
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(item.isOfficial ? "官方公告 #\(item.id)" : (item.authorName ?? "车友动态 #\(item.id)"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(item.isOfficial ? Color.teal : Color.indigo)
                Spacer()
                if let date = item.createdDate {
                    Text(Self.formatter.string(from: date))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            Text(item.text)
                .font(.subheadline)
                .textSelection(.enabled)
        }
        .padding(.vertical, 4)
    }
}
