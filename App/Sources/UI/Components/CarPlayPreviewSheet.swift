import SwiftUI
import UIKit

/// 手机端模拟 CarPlay 车机屏幕预览窗口：无需连接汽车即可直接验收电视、浏览器和镜像渲染管线
struct CarPlayPreviewSheet: View {
    @Bindable var model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ZStack {
                DashCastTheme.backgroundGradient.ignoresSafeArea()

                VStack(spacing: 16) {
                    Text("此窗口复用与 CarPlay CPWindow 完全一致的 Metal 渲染画布，方便无车机时本机验收。")
                        .font(.system(size: 13))
                        .foregroundStyle(DashCastTheme.textSecondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal)

                    CarPlayCanvasPreviewRepresentable(model: model)
                        .aspectRatio(16.0 / 9.0, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .stroke(DashCastTheme.emeraldBorder, lineWidth: 1.2)
                        )
                        .padding(.horizontal, 16)

                    HStack(spacing: 12) {
                        Button {
                            model.toggleAspectMode()
                        } label: {
                            Label(model.settings.aspectMode == .aspectFill ? "铺满屏幕" : "适应屏幕", systemImage: "aspectratio")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 10)
                                .background(Capsule().fill(DashCastTheme.innerSurface))
                        }

                        Button {
                            model.returnToStandby()
                        } label: {
                            Label("回到待机", systemImage: "stop.circle")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 10)
                                .background(Capsule().fill(DashCastTheme.innerSurface))
                        }
                    }

                    Spacer()
                }
                .padding(.top, 16)
            }
            .navigationTitle("车机画面预览")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .foregroundStyle(DashCastTheme.emerald)
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

private struct CarPlayCanvasPreviewRepresentable: UIViewControllerRepresentable {
    let model: AppModel

    func makeUIViewController(context: Context) -> CarPlayCanvasViewController {
        let controller = CarPlayCanvasViewController()
        model.attachPreviewCanvas(controller)
        return controller
    }

    func updateUIViewController(_ uiViewController: CarPlayCanvasViewController, context: Context) {}

    static func dismantleUIViewController(_ uiViewController: CarPlayCanvasViewController, coordinator: ()) {
        Task { @MainActor in
            AppModel.shared.attachPreviewCanvas(nil)
        }
    }
}
