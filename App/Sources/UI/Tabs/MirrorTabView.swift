import DashCastCore
import ReplayKit
import SwiftUI
import UIKit

/// 手机镜像页（还原参考图 1）：翡翠绿描边「开始」按钮，直连系统 ReplayKit Broadcast Picker
struct MirrorTabView: View {
    @Bindable var model: AppModel

    private var telemetry: MirrorTelemetry {
        model.sessionState.mirrorTelemetry
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("手机镜像")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(DashCastTheme.textPrimary)
                Text("把整块手机屏幕送到车机屏上")
                    .font(.system(size: 13.5))
                    .foregroundStyle(DashCastTheme.textSecondary)
            }

            VStack(alignment: .leading, spacing: 16) {
                // 翡翠绿描边主操作按钮，内部无缝覆盖 RPSystemBroadcastPickerView，点击直接唤起系统广播弹窗
                ZStack {
                    HStack(spacing: 12) {
                        Image(systemName: "iphone.radiowaves.left.and.right")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(DashCastTheme.emerald)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(telemetry.isBroadcasting ? "正在镜像 · 点击停止" : "开始")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(DashCastTheme.emerald)

                            if telemetry.isBroadcasting {
                                Text("\(telemetry.resolutionText) · \(String(format: "%.0f", telemetry.fps)) fps")
                                    .font(.system(size: 12, design: .monospaced))
                                    .foregroundStyle(DashCastTheme.emerald.opacity(0.8))
                            }
                        }

                        Spacer()

                        Image(systemName: "chevron.right")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(DashCastTheme.emerald.opacity(0.85))
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 16)
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(telemetry.isBroadcasting ? DashCastTheme.emerald.opacity(0.22) : DashCastTheme.emeraldSoft)
                            .overlay(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .stroke(DashCastTheme.emerald.opacity(telemetry.isBroadcasting ? 0.95 : 0.65), lineWidth: 1.3)
                            )
                    )

                    // 透明点击穿透到系统 ReplayKit Picker，确保 iOS 系统级权限弹窗可靠拉起
                    BroadcastPickerOverlayView(extensionBundleID: model.broadcastExtensionBundleID)
                        .frame(maxWidth: .infinity, minHeight: 56)
                }

                Divider()
                    .background(Color.white.opacity(0.08))

                Text("开始之后可以切到任意 App —— 手机上显示什么，车机屏就显示什么。")
                    .font(.system(size: 13))
                    .foregroundStyle(DashCastTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                // 快捷镜像参数栏
                HStack(spacing: 10) {
                    Menu {
                        ForEach(MirrorQualityPreset.allCases) { preset in
                            Button {
                                model.updateSettings { $0.mirrorQuality = preset }
                            } label: {
                                if model.settings.mirrorQuality == preset {
                                    Label(preset.title, systemImage: "checkmark")
                                } else {
                                    Text(preset.title)
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "sparkles.tv")
                            Text(shortQualityLabel(model.settings.mirrorQuality))
                        }
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.85))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(DashCastTheme.innerSurface))
                    }

                    Button {
                        model.toggleAspectMode()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "aspectratio")
                            Text(model.settings.aspectMode == .aspectFill ? "铺满车机" : "完整适应")
                        }
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.85))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(DashCastTheme.innerSurface))
                    }
                    .buttonStyle(.plain)

                    Spacer()
                }
            }
            .dashCastCard(cornerRadius: 24, padding: 18)
        }
    }

    private func shortQualityLabel(_ preset: MirrorQualityPreset) -> String {
        switch preset {
        case .smooth720p30: return "720p · 30fps"
        case .crisp1080p30: return "1080p · 30fps"
        case .fluid720p60: return "720p · 60fps"
        }
    }
}

/// 包装系统 RPSystemBroadcastPickerView，预设 preferredExtension 为 DashCastBroadcastExtension
private struct BroadcastPickerOverlayView: UIViewRepresentable {
    let extensionBundleID: String

    func makeUIView(context: Context) -> UIView {
        let container = BroadcastPickerContainerView(extensionBundleID: extensionBundleID)
        return container
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        if let container = uiView as? BroadcastPickerContainerView {
            container.updateExtensionBundleID(extensionBundleID)
        }
    }
}

private final class BroadcastPickerContainerView: UIView {
    private let pickerView: RPSystemBroadcastPickerView

    init(extensionBundleID: String) {
        self.pickerView = RPSystemBroadcastPickerView(frame: .zero)
        super.init(frame: .zero)
        backgroundColor = .clear

        pickerView.preferredExtension = extensionBundleID
        pickerView.showsMicrophoneButton = false
        pickerView.backgroundColor = .clear
        pickerView.alpha = 0.02
        pickerView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(pickerView)

        NSLayoutConstraint.activate([
            pickerView.leadingAnchor.constraint(equalTo: leadingAnchor),
            pickerView.trailingAnchor.constraint(equalTo: trailingAnchor),
            pickerView.topAnchor.constraint(equalTo: topAnchor),
            pickerView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])

        let tap = UITapGestureRecognizer(target: self, action: #selector(triggerBroadcastPicker))
        addGestureRecognizer(tap)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func updateExtensionBundleID(_ bundleID: String) {
        pickerView.preferredExtension = bundleID
    }

    @objc private func triggerBroadcastPicker() {
        Task { @MainActor in
            AppModel.shared.prepareForMirroringLaunch()
        }
        for subview in pickerView.subviews {
            if let button = subview as? UIButton {
                let events = button.allControlEvents
                button.sendActions(for: events.isEmpty ? .allTouchEvents : events)
                return
            }
        }
    }
}
