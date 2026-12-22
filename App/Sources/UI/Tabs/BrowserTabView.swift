import DashCastCore
import SwiftUI
import UIKit

/// 浏览器投屏页（还原参考图 2）：蓝色网址输入胶囊 + 3 列常用站点网格 + 手机遥控弹窗
struct BrowserTabView: View {
    @Bindable var model: AppModel
    @State private var showAddSiteSheet = false

    private let columns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("浏览器投屏")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(DashCastTheme.textPrimary)
                Text("输入网址，在车机屏上打开网页")
                    .font(.system(size: 13.5))
                    .foregroundStyle(DashCastTheme.textSecondary)
            }

            VStack(alignment: .leading, spacing: 16) {
                // 顶部蓝色描边网址输入入口按钮（如 v.qq.com >）
                Button {
                    model.openBrowserURL(model.lastBrowserURLString, presentRemote: true)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "safari")
                            .font(.system(size: 18, weight: .medium))
                            .foregroundStyle(DashCastTheme.browserBlue)

                        Text(URLNormalizer.displayAddress(for: model.lastBrowserURLString))
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(DashCastTheme.browserBlue)
                            .lineLimit(1)

                        Spacer()

                        Image(systemName: "chevron.right")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(DashCastTheme.browserBlue.opacity(0.8))
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 15)
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(DashCastTheme.browserBlueFill)
                            .overlay(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .stroke(DashCastTheme.browserBlue.opacity(0.65), lineWidth: 1.2)
                            )
                    )
                }
                .buttonStyle(.plain)

                // 常用站点标题栏
                HStack {
                    Text("常用站点")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(DashCastTheme.textSecondary)
                    Spacer()
                    Button {
                        showAddSiteSheet = true
                    } label: {
                        Label("添加", systemImage: "plus")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(DashCastTheme.emerald)
                    }
                    .buttonStyle(.plain)
                }

                // 3 列暗色圆角常用站点网格
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(model.browserSites) { site in
                        Button {
                            model.openBrowserSite(site, presentRemote: true)
                        } label: {
                            Text(site.title)
                                .font(.system(size: 14.5, weight: .medium))
                                .foregroundStyle(Color.white.opacity(0.92))
                                .lineLimit(1)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(DashCastTheme.innerSurface)
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                .stroke(Color.white.opacity(0.05), lineWidth: 1)
                                        )
                                )
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            if !site.isBuiltIn {
                                Button("删除站点", role: .destructive) {
                                    model.removeCustomBrowserSite(id: site.id)
                                }
                            }
                        }
                    }
                }

                Divider()
                    .background(Color.white.opacity(0.08))

                Text("部分平台有版权保护，网页里可能放不出画面。")
                    .font(.system(size: 12.5))
                    .foregroundStyle(DashCastTheme.textTertiary)
            }
            .dashCastCard(cornerRadius: 24, padding: 18)
        }
        .sheet(isPresented: $showAddSiteSheet) {
            AddBrowserSiteSheet { title, url in
                model.addCustomBrowserSite(title: title, rawURL: url)
            }
        }
    }
}

// MARK: - 手机端网页浏览 + 车机遥控弹窗

struct BrowserRemoteSheet: View {
    @Bindable var model: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var urlInputText: String = ""

    var body: some View {
        NavigationStack {
            ZStack {
                DashCastTheme.backgroundGradient.ignoresSafeArea()

                VStack(spacing: 14) {
                    // 网址输入栏
                    HStack(spacing: 10) {
                        Image(systemName: "safari")
                            .foregroundStyle(DashCastTheme.browserBlue)

                        TextField("输入网址或搜索词", text: $urlInputText)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                            .submitLabel(.go)
                            .onSubmit {
                                model.openBrowserURL(urlInputText, presentRemote: false)
                            }

                        if model.browserIsLoading {
                            ProgressView().tint(DashCastTheme.emerald)
                        } else {
                            Button("前往") {
                                model.openBrowserURL(urlInputText, presentRemote: false)
                            }
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(DashCastTheme.emerald)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(DashCastTheme.innerSurface)
                    )
                    .padding(.horizontal, 16)

                    // 导航工具条
                    HStack(spacing: 12) {
                        remoteIconButton("chevron.left", title: "后退", disabled: !model.browserCanGoBack) {
                            model.browserEngine.goBack()
                        }
                        remoteIconButton("chevron.right", title: "前进", disabled: !model.browserCanGoForward) {
                            model.browserEngine.goForward()
                        }
                        remoteIconButton("arrow.clockwise", title: "刷新") {
                            model.browserEngine.reload()
                        }
                        remoteIconButton("arrow.up.left.and.arrow.down.right", title: "视频全屏") {
                            model.focusBrowserVideoFullscreen()
                        }
                        remoteIconButton(
                            model.settings.defaultUserAgentMode == .desktop ? "desktopcomputer" : "iphone",
                            title: model.settings.defaultUserAgentMode == .desktop ? "桌面端" : "移动端"
                        ) {
                            model.updateSettings {
                                $0.defaultUserAgentMode = ($0.defaultUserAgentMode == .mobile) ? .desktop : .mobile
                            }
                            model.browserEngine.reload()
                        }
                    }
                    .padding(.horizontal, 16)

                    // 实时交互网页区（帧捕模式下可手指直接点选视频/滑动，同时实时同步投射给车机；直挂模式下显示车机预览）
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(model.settings.webProjectionMode == .frameCapture ? "手机直接触控操作（实时同步到车机）" : "车机直挂画面")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(DashCastTheme.textSecondary)
                            Spacer()
                            Button {
                                model.updateSettings {
                                    $0.webProjectionMode = ($0.webProjectionMode == .frameCapture) ? .directWebView : .frameCapture
                                }
                            } label: {
                                Text(model.settings.webProjectionMode == .frameCapture ? "模式：兼容帧捕" : "模式：直挂车机")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(DashCastTheme.emerald)
                            }
                        }

                        Group {
                            if model.settings.webProjectionMode == .frameCapture {
                                InteractiveBrowserHost(model: model)
                            } else {
                                BrowserPreviewHost(model: model)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 280, maxHeight: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(DashCastTheme.borderStroke, lineWidth: 1)
                        )
                    }
                    .padding(.horizontal, 16)

                    // 方向与滚屏遥控区（支持常规网页滚动与 2048 方向键）
                    VStack(spacing: 10) {
                        Text(is2048Active ? "2048 方向遥控" : "车机网页遥控（滚屏 / 点击）")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(DashCastTheme.textSecondary)

                        HStack(spacing: 12) {
                            remotePadButton("arrow.up", label: is2048Active ? "上" : "上滚") {
                                if is2048Active {
                                    model.browserEngine.send2048Move("up")
                                } else {
                                    model.browserEngine.scroll(dx: 0, dy: -360)
                                }
                            }
                            remotePadButton("arrow.down", label: is2048Active ? "下" : "下滚") {
                                if is2048Active {
                                    model.browserEngine.send2048Move("down")
                                } else {
                                    model.browserEngine.scroll(dx: 0, dy: 360)
                                }
                            }
                            remotePadButton("arrow.left", label: "左") {
                                if is2048Active {
                                    model.browserEngine.send2048Move("left")
                                } else {
                                    model.browserEngine.scroll(dx: -240, dy: 0)
                                }
                            }
                            remotePadButton("arrow.right", label: "右") {
                                if is2048Active {
                                    model.browserEngine.send2048Move("right")
                                } else {
                                    model.browserEngine.scroll(dx: 240, dy: 0)
                                }
                            }
                            remotePadButton("hand.tap", label: "点击") {
                                model.browserEngine.clickCenter()
                            }
                        }
                    }
                    .padding(14)
                    .dashCastCard(cornerRadius: 20, padding: 14)
                    .padding(.horizontal, 16)

                    Spacer()
                }
                .padding(.top, 12)
            }
            .navigationTitle(model.browserPageTitle.isEmpty ? "浏览器投屏" : model.browserPageTitle)
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                urlInputText = model.lastBrowserURLString
            }
            .onChange(of: model.lastBrowserURLString) { _, newValue in
                urlInputText = newValue
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("停止投屏") {
                        model.returnToStandby()
                        dismiss()
                    }
                    .foregroundStyle(.red.opacity(0.9))
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("收起") { dismiss() }
                        .foregroundStyle(DashCastTheme.emerald)
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private var is2048Active: Bool {
        model.lastBrowserURLString == URLNormalizer.offline2048Scheme
    }

    private func remoteIconButton(
        _ symbol: String,
        title: String,
        disabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.system(size: 16, weight: .semibold))
                Text(title)
                    .font(.system(size: 11))
            }
            .foregroundStyle(disabled ? Color.white.opacity(0.28) : .white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(DashCastTheme.innerSurface)
            )
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }

    private func remotePadButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.system(size: 16, weight: .bold))
                Text(label)
                    .font(.system(size: 11))
            }
            .foregroundStyle(DashCastTheme.emerald)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(DashCastTheme.emeraldSoft)
            )
        }
        .buttonStyle(.plain)
    }
}

/// 交互式网页宿主：打开浏览器控制弹窗时直接把 WKWebView 交给用户手指触控（选集/登录/点播放），
/// 退出弹窗后自动平滑还回离屏容器，车机画面持续刷新不中断。
private struct InteractiveBrowserHost: UIViewRepresentable {
    let model: AppModel

    func makeUIView(context: Context) -> UIView {
        let host = UIView(frame: .zero)
        host.backgroundColor = UIColor(red: 0.03, green: 0.05, blue: 0.08, alpha: 1.0)
        model.attachInteractiveBrowserHost(host)
        return host
    }

    func updateUIView(_ uiView: UIView, context: Context) {}

    static func dismantleUIView(_ uiView: UIView, coordinator: ()) {
        Task { @MainActor in
            AppModel.shared.attachInteractiveBrowserHost(nil)
        }
    }
}

private struct BrowserPreviewHost: UIViewControllerRepresentable {
    let model: AppModel
    func makeUIViewController(context: Context) -> CarPlayCanvasViewController {
        let controller = CarPlayCanvasViewController()
        model.attachPreviewCanvas(controller)
        return controller
    }
    func updateUIViewController(_ uiViewController: CarPlayCanvasViewController, context: Context) {}
    static func dismantleUIViewController(_ uiViewController: CarPlayCanvasViewController, coordinator: ()) {
        Task { @MainActor in AppModel.shared.attachPreviewCanvas(nil) }
    }
}

private struct AddBrowserSiteSheet: View {
    let onAdd: (String, String) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var title = ""
    @State private var url = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("添加常用站点") {
                    TextField("站点名称（如 B站 / NAS）", text: $title)
                    TextField("网址（如 m.bilibili.com）", text: $url)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
            }
            .navigationTitle("新增常用站点")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") {
                        onAdd(title, url)
                        dismiss()
                    }
                    .foregroundStyle(DashCastTheme.emerald)
                    .disabled(url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}
