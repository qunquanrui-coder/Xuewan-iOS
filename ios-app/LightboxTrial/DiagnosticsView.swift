import SwiftUI
import UIKit

struct DiagnosticsView: View {
    @ObservedObject var store: AppSessionStore

    private var appVersionLabel: String {
        let ver = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.1.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
        return build.isEmpty ? "v\(ver)" : "v\(ver) (Build \(build))"
    }

    var body: some View {
        List {
            Section("领驭 900（LynkPulse）核心能力清单（\(appVersionLabel)）") {
                statusRow("新能源极光视觉看板：双色油电续航条、矢量四轮胎压图与自定义提醒阈值", done: true)
                statusRow("油电出行占比分析与 Swift Charts 本地 90 天健康趋势图（12V / 压差 / 里程）", done: true)
                statusRow("远程查看 WebRTC 多镜头、全屏沉浸、4x 缩放拖动、帧级高清抓拍与远程喊话", done: true)
                statusRow("远程灯语库、车机内置灯效、凝视场景开关与寻车播报", done: true)
                statusRow("灯语创作工作室：前 364×28 / 后 246×8 画布、GIF 动图导入、视频裁剪与多作品收藏夹", done: true)
                statusRow("行车记录仪热点直连、在线预览、字节完整性校验与保存到相册", done: true)
                statusRow("原生 Swift ADB TCP / RSA-2048 认证、随机热点发现与多屏空间（user 12 / 13 / 100）安装", done: true)
                statusRow("车机应用市场、自定义 APK 推送、清除数据与悬浮窗/无障碍权限体检", done: true)
                statusRow("iOS 16+ 原生 Siri 快捷指令（AppIntents）、深链唤起与 iPhone Duo 折叠屏分栏自适应", done: true)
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
                .foregroundStyle(done ? AuroraPalette.cyan : .orange)
        }
    }
}
