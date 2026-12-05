import SwiftUI
import UIKit

struct DiagnosticsView: View {
    @ObservedObject var store: AppSessionStore

    private var appVersionLabel: String {
        let ver = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.2.1"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
        return build.isEmpty ? "v\(ver)" : "v\(ver) (Build \(build))"
    }

    var body: some View {
        List {
            Section("领驭 900（LynkPulse）核心能力清单（\(appVersionLabel)）") {
                statusRow("极光座舱全局视觉与外观主题切换（跟随系统 / 深邃极光 / 纯净浅色）", done: true)
                statusRow("车辆信息自定义座舱看板：油电续航条、矢量四轮胎压、触控趋势图（含每日里程）与一键分享海报", done: true)
                statusRow("远程查看 WebRTC 多镜头、全屏 4x 缩放、帧级高清抓拍、远程喊话与内嵌行人停留预警", done: true)
                statusRow("远程灯语视觉网格、悬浮快捷控灯坞、车机内置灯效、凝视开关与寻车播报", done: true)
                statusRow("灯语创作工作室：自定义 TTF/OTF 字体（≤10MB）、字号/速度滑块、实车 LED 点阵预览与 GIF/视频导入", done: true)
                statusRow("行车记录仪热点直连：HTTP Range 断点续传、按日期分组双列画廊与多选批量保存到相册", done: true)
                statusRow("原生 Swift ADB TCP / RSA-2048 认证、三步极光安装引导与多屏空间（user 12 / 13 / 100）维护", done: true)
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
