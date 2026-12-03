import SwiftUI
import UIKit

struct DiagnosticsView: View {
    @ObservedObject var store: AppSessionStore

    var body: some View {
        NavigationStack {
            List {
                Section("移植进度与实车核验清单") {
                    statusRow("官方 OTA 接口下载、本地缓存与 SHA-256 校验", done: true)
                    statusRow("局域网 / 热点 ADB 发现与连接", done: true)
                    statusRow("ADB RSA-2048 认证握手（触发车机授权）", done: true)
                    statusRow("领克 900 多屏空间安装（user 12 / 13 / 100）与悬浮窗配权", done: true)
                    statusRow("相机实时扫码与热点/配对二维码解析", done: true)
                    statusRow("领克 900 2.5.0.0 实车安装与授权实测", done: false)
                    statusRow("绑定后远程查看（WebRTC）/ 记录仪 / 灯语接口", done: false)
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
                                    .foregroundStyle(entry.isError ? .red : .primary)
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
