import DashCastCore
import SwiftUI

/// 顶部 CarPlay 车机连接状态大卡片，还原参考图中的翠绿光晕车标与设备号胶囊
struct CarPlayStatusCard: View {
    let isConnected: Bool
    let screenSizeDescription: String
    let deviceName: String
    let projectionMode: CarPlayProjectionMode
    let onPreviewTap: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(DashCastTheme.emerald.opacity(isConnected ? 0.22 : 0.12))
                    .frame(width: 96, height: 96)
                    .blur(radius: isConnected ? 18 : 12)

                Circle()
                    .fill(Color(red: 0.05, green: 0.14, blue: 0.12))
                    .frame(width: 82, height: 82)
                    .overlay(
                        Circle()
                            .stroke(DashCastTheme.emerald.opacity(isConnected ? 0.95 : 0.6), lineWidth: 1.8)
                    )

                Image(systemName: "car.fill")
                    .font(.system(size: 32, weight: .semibold))
                    .foregroundStyle(DashCastTheme.emerald)
            }
            .padding(.top, 8)

            VStack(spacing: 6) {
                Text(isConnected ? "已连接车机 CarPlay" : "连接车机 CarPlay")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(DashCastTheme.textPrimary)

                Text(statusSubtitle)
                    .font(.system(size: 13.5))
                    .foregroundStyle(DashCastTheme.textSecondary)
                    .multilineTextAlignment(.center)
            }

            HStack(spacing: 10) {
                HStack(spacing: 7) {
                    Image(systemName: "tv.and.mediabox")
                        .font(.system(size: 13, weight: .medium))
                    Text(deviceName)
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                }
                .foregroundStyle(DashCastTheme.emerald)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(
                    Capsule(style: .continuous)
                        .fill(DashCastTheme.emeraldSoft)
                        .overlay(
                            Capsule(style: .continuous)
                                .stroke(DashCastTheme.emeraldBorder, lineWidth: 1)
                        )
                )

                Button(action: onPreviewTap) {
                    HStack(spacing: 5) {
                        Image(systemName: "rectangle.inset.filled.and.person.filled")
                            .font(.system(size: 12, weight: .medium))
                        Text("车机预览")
                            .font(.system(size: 13, weight: .medium))
                    }
                    .foregroundStyle(Color.white.opacity(0.85))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(
                        Capsule(style: .continuous)
                            .fill(Color.white.opacity(0.08))
                            .overlay(
                                Capsule(style: .continuous)
                                    .stroke(Color.white.opacity(0.14), lineWidth: 1)
                            )
                    )
                }
                .buttonStyle(.plain)
            }
            .padding(.bottom, 6)
        }
        .frame(maxWidth: .infinity)
        .dashCastCard(cornerRadius: 28, padding: 20)
    }

    private var statusSubtitle: String {
        if isConnected {
            let suffix = screenSizeDescription.isEmpty ? "" : "（\(screenSizeDescription)）"
            switch projectionMode {
            case .standby:
                return "车机已就绪\(suffix)，随时可以开始投屏"
            case .tv(_, let name, _):
                return "正在车机播放电视 · \(name)\(suffix)"
            case .media(let title, let sourceLabel):
                return "正在车机播放（\(sourceLabel)）· \(title)\(suffix)"
            case .browser(_, let title):
                return "正在车机浏览网页 · \(title)\(suffix)"
            case .mirror:
                return "正在实时镜像手机屏幕到车机\(suffix)"
            }
        }
        return "连上车机之后，投过来的内容才能显示在车机屏上"
    }
}
