import SwiftUI
import UIKit

struct RemoteHubView: View {
    @ObservedObject var store: AppSessionStore

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    segmentButton(title: "远程灯语", icon: "sparkles", tag: 0)
                    segmentButton(title: "远程查看", icon: "video.fill", tag: 1)
                }
                .padding(5)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(AuroraPalette.cyan.opacity(0.18), lineWidth: 1)
                )
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(Color(.systemGroupedBackground))

                if store.remoteHubTab == 1 {
                    RemoteViewScreen(store: store, remote: store.remoteView)
                } else {
                    LightShowView(store: store, control: store.vehicleControl)
                }
            }
            .navigationTitle("灯语与远程")
            .onAppear {
                if store.remoteHubTab != 0 && store.remoteHubTab != 1 {
                    store.remoteHubTab = 0
                }
            }
        }
    }

    private func segmentButton(title: String, icon: String, tag: Int) -> some View {
        let selected = (store.remoteHubTab == tag) || (tag == 0 && store.remoteHubTab != 1)
        return Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            withAnimation(.spring(response: 0.25, dampingFraction: 0.82)) {
                store.remoteHubTab = tag
            }
        } label: {
            Label(title, systemImage: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(selected ? .white : .secondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
                .background(
                    Group {
                        if selected {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(AuroraPalette.buttonGradient)
                                .shadow(color: AuroraPalette.cyan.opacity(0.28), radius: 5, x: 0, y: 2)
                        } else {
                            Color.clear
                        }
                    }
                )
        }
        .buttonStyle(.plain)
    }
}
