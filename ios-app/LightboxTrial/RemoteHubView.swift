import SwiftUI

struct RemoteHubView: View {
    @ObservedObject var store: AppSessionStore

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("远程功能", selection: $store.remoteHubTab) {
                    Text("远程灯语").tag(0)
                    Text("远程查看").tag(1)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.vertical, 8)
                .background(Color(.systemGroupedBackground))

                if store.remoteHubTab == 0 {
                    LightShowView(store: store, control: store.vehicleControl)
                } else {
                    RemoteViewScreen(store: store, remote: store.remoteView)
                }
            }
            .navigationTitle("灯语与远程")
        }
    }
}
