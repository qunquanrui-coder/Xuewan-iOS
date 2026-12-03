import SwiftUI
import UIKit

struct DiagnosticsView: View {
    @ObservedObject var store: AppSessionStore

    var body: some View {
        List {
                Section("移植进度与实车核验清单（v0.5.0）") {
                    statusRow("官方 OTA 接口下载、本地缓存与 SHA-256 校验", done: true)
                    statusRow("局域网 / 热点 ADB 发现、RSA-2048 认证与流式安装（实车通过）", done: true)
                    statusRow("领克 900 多屏空间（user 12 / 13 / 100）安装、彻底卸载与权限体检", done: true)
                    statusRow("行车记录仪热点扫码直连、在线预览与保存到系统相册", done: true)
                    statusRow("车辆安全扫码绑定、车机版本状态同步与多端解绑", done: true)
                    statusRow("远程灯语库浏览、播放/停止与车机状态同步（/rtc-v2 control）", done: true)
                    statusRow("远程查看 WebRTC 实时视频流、多镜头切换与按住喊话（mobile_mic）", done: true)
                    statusRow("灯语创作工作室（246×8 / 364×28 静态/动态 ZIP 导出与热点传车机）", done: true)
                    statusRow("官方公告、行人停留预警配置与带图意见反馈", done: true)
                    statusRow("标准 iPhone 与 iPhone Duo 自适应分栏布局", done: true)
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
