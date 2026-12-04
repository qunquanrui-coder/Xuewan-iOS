import SwiftUI
import UIKit

struct DiagnosticsView: View {
    @ObservedObject var store: AppSessionStore

    private var appVersionLabel: String {
        let ver = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.8.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
        return build.isEmpty ? "v\(ver)" : "v\(ver) (Build \(build))"
    }

    var body: some View {
        List {
                Section("移植进度与实车核验清单（\(appVersionLabel)）") {
                    statusRow("官方 OTA 接口下载、本地缓存与 SHA-256 校验", done: true)
                    statusRow("局域网 / 随机热点网关 ADB 自动发现、RSA-2048 认证与流式安装", done: true)
                    statusRow("领克 900 多屏空间（user 12 / 13 / 100）安装、清除数据、彻底卸载与权限体检", done: true)
                    statusRow("车机应用市场在线浏览、带进度下载并一键推送安装", done: true)
                    statusRow("行车记录仪热点扫码直连、在线预览、字节完整性校验与保存到相册", done: true)
                    statusRow("车辆安全扫码绑定、深链唤起（lightbox://）、云端多车恢复与解绑", done: true)
                    statusRow("车辆实时信息全量中文看板、四轮胎压图示与离线缓存", done: true)
                    statusRow("远程灯语库、车机内置灯效、凝视场景开关与车控状态同步（/rtc-v2 control）", done: true)
                    statusRow("远程查看 WebRTC 实时视频流、多镜头切换（含车内2防镜像）与一键喊话（mobile_mic）", done: true)
                    statusRow("灯语创作工作室（前 364×28 / 后 246×8 双段布局、视频裁剪、本地分享与热点传车机）", done: true)
                    statusRow("社区动态与官方公告、行人停留预警配置与带图意见反馈", done: true)
                    statusRow("标准 iPhone 与 iPhone Duo 自适应分栏布局（折叠状态保持）", done: true)
                }

                Section {
                    if store.logs.isEmpty {
                        Text("暂无日志记录。")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(store.logs.reversed()) { entry in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(entry.timestamp)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                                Text(entry.message)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(entry.isError ? Color.red : Color.primary)
                                    .textSelection(.enabled)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                } header: {
                    Text("运行日志（最新在前）")
                }
            }
            .navigationTitle("状态与日志")
            .toolbar {
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Button {
                        UIPasteboard.general.string = store.formattedLogs
                    } label: {
                        Image(systemName: "doc.on.doc")
                    }
                    .disabled(store.logs.isEmpty)

                    Button(role: .destructive) {
                        store.clearLogs()
                    } label: {
                        Image(systemName: "trash")
                    }
                    .disabled(store.logs.isEmpty)
                }
            }
    }

    private func statusRow(_ title: String, done: Bool) -> some View {
        Label {
            Text(title)
                .font(.subheadline)
        } icon: {
            Image(systemName: done ? "checkmark.circle.fill" : "clock")
                .foregroundStyle(done ? .teal : .orange)
        }
    }
}
