import DashCastCore
import SwiftUI

/// 设置与车机兼容性诊断弹窗
struct SettingsView: View {
    @Bindable var model: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var deviceNameDraft = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("设备与驻车屏保") {
                    HStack {
                        Text("投屏名称")
                        Spacer()
                        TextField("DashCast-1240", text: $deviceNameDraft)
                            .multilineTextAlignment(.trailing)
                            .foregroundStyle(DashCastTheme.emerald)
                            .onSubmit {
                                model.updateSettings { $0.deviceName = deviceNameDraft }
                            }
                    }

                    Picker("CarPlay 待机屏保", selection: Binding(
                        get: { model.settings.standbyTheme },
                        set: { value in model.updateSettings { $0.standbyTheme = value } }
                    )) {
                        ForEach(StandbyTheme.allCases) { theme in
                            Text(theme.title).tag(theme)
                        }
                    }

                    Toggle("开启 DLNA 局域网投屏接收", isOn: Binding(
                        get: { model.settings.dlnaEnabled },
                        set: { value in model.updateSettings { $0.dlnaEnabled = value } }
                    ))
                    .tint(DashCastTheme.emerald)
                }

                Section {
                    Picker("视频渲染引擎", selection: Binding(
                        get: { model.settings.videoRenderMode },
                        set: { value in model.updateSettings { $0.videoRenderMode = value } }
                    )) {
                        ForEach(VideoRenderEngineMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }

                    Picker("网页投屏模式", selection: Binding(
                        get: { model.settings.webProjectionMode },
                        set: { value in model.updateSettings { $0.webProjectionMode = value } }
                    )) {
                        ForEach(WebProjectionMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }

                    if model.settings.webProjectionMode == .frameCapture {
                        Stepper(
                            "网页帧捕频率：\(model.settings.frameCaptureFPS) fps",
                            value: Binding(
                                get: { model.settings.frameCaptureFPS },
                                set: { value in model.updateSettings { $0.frameCaptureFPS = value } }
                            ),
                            in: 5...30,
                            step: 5
                        )
                    }

                    Picker("车机画面比例", selection: Binding(
                        get: { model.settings.aspectMode },
                        set: { value in model.updateSettings { $0.aspectMode = value } }
                    )) {
                        ForEach(VideoAspectMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                } header: {
                    Text("丰田 / CarLife 转 CarPlay 盒子防黑屏渲染")
                } footer: {
                    Text("默认使用「兼容性 Metal 帧绘 + 网页兼容帧捕」，可避免 CarLife 转 CarPlay 盒子对视频图层涂黑。")
                }

                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("画面延迟补偿")
                            Spacer()
                            Text(String(format: "%+.1f 秒", model.settings.audioVideoSyncOffsetSeconds))
                                .font(.system(.body, design: .monospaced))
                                .foregroundStyle(DashCastTheme.emerald)
                        }
                        Slider(
                            value: Binding(
                                get: { model.settings.audioVideoSyncOffsetSeconds },
                                set: { value in model.updateSettings { $0.audioVideoSyncOffsetSeconds = value } }
                            ),
                            in: DashCastSettings.minAudioVideoDelay...DashCastSettings.maxAudioVideoDelay,
                            step: 0.1
                        )
                        .tint(DashCastTheme.emerald)

                        HStack {
                            Text("-1.0s").font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Button("归零") {
                                model.updateSettings { $0.audioVideoSyncOffsetSeconds = 0.0 }
                            }
                            .font(.caption)
                            .foregroundStyle(DashCastTheme.emerald)
                            Spacer()
                            Text("+5.0s").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("音画同步微调（解决车载蓝牙声音延迟）")
                }

                Section("手机镜像") {
                    Picker("镜像画质", selection: Binding(
                        get: { model.settings.mirrorQuality },
                        set: { value in model.updateSettings { $0.mirrorQuality = value } }
                    )) {
                        ForEach(MirrorQualityPreset.allCases) { preset in
                            Text(preset.title).tag(preset)
                        }
                    }

                    Toggle("切后台静音保活（镜像切其他 App 不断流）", isOn: Binding(
                        get: { model.settings.keepAliveInBackgroundDuringMirror },
                        set: { value in model.updateSettings { $0.keepAliveInBackgroundDuringMirror = value } }
                    ))
                    .tint(DashCastTheme.emerald)
                }

                Section("浏览器与数据") {
                    Toggle("启动时记住上次打开的网页", isOn: Binding(
                        get: { model.settings.restoreLastBrowserPage },
                        set: { value in model.updateSettings { $0.restoreLastBrowserPage = value } }
                    ))
                    .tint(DashCastTheme.emerald)

                    Button("恢复央视频默认频道清单") {
                        model.resetYangshipinDefaults()
                    }
                    .foregroundStyle(DashCastTheme.emerald)

                    Button("清除浏览器缓存与访问记录", role: .destructive) {
                        model.clearBrowserCache()
                    }
                }

                Section("运行环境诊断（Xcode 27 签名核对）") {
                    LabeledContent("主应用 Bundle ID", value: Bundle.main.bundleIdentifier ?? "--")
                    LabeledContent("App Group", value: model.appGroupIdentifier)
                    LabeledContent("广播扩展 ID", value: model.broadcastExtensionBundleID)
                    LabeledContent("镜像本地通道", value: model.mirrorListenerStatus)
                    LabeledContent("DLNA 接收服务", value: model.dlnaServerAddress)
                    LabeledContent("CarPlay 状态", value: model.sessionState.isCarPlayConnected ? "已连接" : "未连接")
                }
            }
            .navigationTitle("DashCast 设置")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                deviceNameDraft = model.settings.deviceName
            }
            .onDisappear {
                if deviceNameDraft != model.settings.deviceName {
                    model.updateSettings { $0.deviceName = deviceNameDraft }
                }
            }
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
