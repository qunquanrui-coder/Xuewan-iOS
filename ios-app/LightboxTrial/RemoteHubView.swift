import SwiftUI

struct RemoteHubView: View {
    @ObservedObject var store: AppSessionStore

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("远程功能", selection: $store.remoteHubTab) {
                    Text("车辆信息").tag(3)
                    Text("远程灯语").tag(0)
                    Text("远程查看").tag(1)
                    Text("灯语创作").tag(2)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.vertical, 8)
                .background(Color(.systemGroupedBackground))

                if store.remoteHubTab == 3 {
                    VehicleInfoView(store: store, control: store.vehicleControl)
                } else if store.remoteHubTab == 0 {
                    LightShowView(store: store, control: store.vehicleControl)
                } else if store.remoteHubTab == 1 {
                    RemoteViewScreen(store: store, remote: store.remoteView)
                } else {
                    LightStudioView(store: store)
                }
            }
            .navigationTitle("灯语与远程")
        }
    }
}
