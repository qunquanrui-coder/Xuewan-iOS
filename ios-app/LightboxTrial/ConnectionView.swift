import Foundation
import SwiftUI

struct ConnectionView: View {
    @State private var address = ""
    @State private var port = ""
    @State private var result: String?
    @State private var didFail = false
    @State private var probe: Task<Void, Never>?
    @FocusState private var editing: Field?

    private enum Field { case address, port }

    private var endpoint: LocalEndpoint? {
        LocalEndpoint(
            address: address.trimmingCharacters(in: .whitespacesAndNewlines),
            port: port.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("局域网 IPv4 地址", text: $address)
                        .keyboardType(.numbersAndPunctuation)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($editing, equals: .address)
                    TextField("ADB 端口", text: $port)
                        .keyboardType(.numberPad)
                        .focused($editing, equals: .port)
                    if let task = probe {
                        HStack {
                            ProgressView()
                            Text("等待握手响应")
                            Spacer()
                            Button("取消") { task.cancel() }
                        }
                    } else {
                        Button("测试连接", action: start)
                            .disabled(endpoint == nil)
                    }
                } header: {
                    Text("授权测试设备")
                } footer: {
                    Text("填写 Android 模拟器或厂商测试设备的地址和端口。本页只读取标准 ADB 握手首包。")
                }

                if let result {
                    Section("上次测试") {
                        Label(result, systemImage: didFail ? "exclamationmark.circle" : "info.circle")
                            .textSelection(.enabled)
                    }
                }
            }
            .navigationTitle("车机连接测试")
        }
        .onDisappear { probe?.cancel() }
    }

    private func start() {
        guard let endpoint, probe == nil else { return }
        editing = nil
        result = nil
        didFail = false
        probe = Task { @MainActor in
            defer { probe = nil }
            do {
                let reply = try await ProbeClient.run(endpoint)
                try Task.checkCancellation()
                switch reply {
                case .connected(let version):
                    result = String(format: "收到 ADB CNXN，版本 0x%08x。连接已结束。", version)
                case .authorizationRequired:
                    result = "对端要求 ADB 认证。本次测试已在认证前结束。"
                case .tlsRequired:
                    result = "对端要求升级到 TLS。本次测试已在升级前结束。"
                }
            } catch is CancellationError {
                result = "已取消测试。"
            } catch {
                didFail = true
                result = error.localizedDescription
            }
        }
    }
}
