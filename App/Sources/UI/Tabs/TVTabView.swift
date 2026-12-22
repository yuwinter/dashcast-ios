import DashCastCore
import SwiftUI
import UniformTypeIdentifiers

/// 电视页（还原参考图 3）：央视频 / 直播源（M3U）分段切换 + 频道卡片 + 上一台/在车机播放/下一台
struct TVTabView: View {
    @Bindable var model: AppModel

    @State private var showChannelSheet = false
    @State private var showM3UImportSheet = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            // 顶部两段式液态玻璃切换条
            HStack(spacing: 0) {
                ForEach(TVSourceMode.allCases) { mode in
                    let selected = (model.tvSourceMode == mode)
                    Button {
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                            model.selectTVSourceMode(mode)
                        }
                    } label: {
                        Text(mode.title)
                            .font(.system(size: 14.5, weight: selected ? .semibold : .medium))
                            .foregroundStyle(selected ? .white : DashCastTheme.textSecondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(selected ? Color.white.opacity(0.24) : Color.clear)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .background(
                Capsule(style: .continuous)
                    .fill(Color.white.opacity(0.08))
                    .overlay(
                        Capsule(style: .continuous)
                            .stroke(Color.white.opacity(0.10), lineWidth: 1)
                    )
            )

            // 区块标题 + M3U 快捷导入按钮
            HStack {
                Text(model.tvSourceMode == .yangshipin ? "央视频" : "直播源（M3U）")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(DashCastTheme.textPrimary)

                Spacer()

                if model.tvSourceMode == .m3u {
                    HStack(spacing: 12) {
                        if !model.m3uChannels.isEmpty {
                            Button {
                                if model.isProbingM3U {
                                    model.cancelM3USpeedTest()
                                } else {
                                    model.startM3USpeedTest()
                                }
                            } label: {
                                Label(model.isProbingM3U ? "停止测速" : "一键测速", systemImage: "bolt.horizontal.circle.fill")
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .foregroundStyle(model.isProbingM3U ? .orange : DashCastTheme.browserBlue)
                            }
                            .buttonStyle(.plain)
                        }

                        Button {
                            showM3UImportSheet = true
                        } label: {
                            Label("导入 M3U", systemImage: "plus.circle.fill")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(DashCastTheme.emerald)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if model.tvSourceMode == .m3u && !model.probeProgressText.isEmpty {
                HStack(spacing: 8) {
                    if model.isProbingM3U {
                        ProgressView().scaleEffect(0.75).tint(DashCastTheme.emerald)
                    }
                    Text(model.probeProgressText)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(DashCastTheme.textSecondary)
                    Spacer()
                    Toggle("隐藏失效", isOn: Binding(
                        get: { model.settings.hideDeadM3UChannels },
                        set: { value in model.updateSettings { $0.hideDeadM3UChannels = value } }
                    ))
                    .labelsHidden()
                    .scaleEffect(0.8)
                    .tint(DashCastTheme.emerald)
                    Text("隐藏失效")
                        .font(.system(size: 12))
                        .foregroundStyle(DashCastTheme.textSecondary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(DashCastTheme.innerSurface.opacity(0.75))
                )
            }

            // 频道控制主卡片
            VStack(spacing: 18) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(model.currentTVChannel?.name ?? (model.tvSourceMode == .m3u ? "尚未导入直播源" : "未选择频道"))
                            .font(.system(size: 20, weight: .bold))
                            .foregroundStyle(DashCastTheme.textPrimary)
                            .lineLimit(1)

                        Text(channelSubtitle)
                            .font(.system(size: 13))
                            .foregroundStyle(DashCastTheme.textSecondary)
                            .lineLimit(1)
                    }

                    Spacer()

                    Button {
                        if model.tvSourceMode == .m3u && model.m3uChannels.isEmpty {
                            showM3UImportSheet = true
                        } else {
                            showChannelSheet = true
                        }
                    } label: {
                        Text(model.tvSourceMode == .m3u && model.m3uChannels.isEmpty ? "去导入" : "频道")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(DashCastTheme.emerald)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.plain)
                }

                // 三键操作栏：上一个台 / 在车机播放 / 下一个台
                HStack(spacing: 10) {
                    tvActionButton(
                        systemImage: "chevron.left",
                        title: "上一个台",
                        isPrimary: false,
                        disabled: activeChannelList.isEmpty
                    ) {
                        model.previousTVChannel(autoPlay: true)
                    }

                    tvActionButton(
                        systemImage: isCurrentTVPlaying ? "pause.fill" : "play.fill",
                        title: isCurrentTVPlaying ? "暂停播放" : "在车机播放",
                        isPrimary: isCurrentTVPlaying,
                        disabled: activeChannelList.isEmpty
                    ) {
                        model.toggleTVPlayPause()
                    }

                    tvActionButton(
                        systemImage: "chevron.right",
                        title: "下一个台",
                        isPrimary: false,
                        disabled: activeChannelList.isEmpty
                    ) {
                        model.nextTVChannel(autoPlay: true)
                    }
                }
            }
            .dashCastCard(cornerRadius: 24, padding: 18)
        }
        .sheet(isPresented: $showChannelSheet) {
            TVChannelPickerSheet(
                model: model,
                onOpenM3UImport: {
                    showChannelSheet = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                        showM3UImportSheet = true
                    }
                }
            )
        }
        .sheet(isPresented: $showM3UImportSheet) {
            M3UImportSheet(model: model)
        }
    }

    private var activeChannelList: [TVChannel] {
        model.tvSourceMode == .yangshipin ? model.yangshipinChannels : model.visibleM3UChannels
    }

    private var isCurrentTVPlaying: Bool {
        if case .tv(let playingID, _, let mode) = model.sessionState.projectionMode,
           mode == model.tvSourceMode,
           playingID == model.currentTVChannel?.id {
            return model.sessionState.isTVPlaying
        }
        return false
    }

    private var channelSubtitle: String {
        if model.tvSourceMode == .m3u && model.m3uChannels.isEmpty {
            return "支持远程 .m3u/.m3u8 链接或本地文件导入"
        }
        if case .tv(let playingID, _, let mode) = model.sessionState.projectionMode,
           mode == model.tvSourceMode,
           playingID == model.currentTVChannel?.id {
            return model.sessionState.tvStatusMessage
        }
        return "选一个频道开始"
    }

    private func tvActionButton(
        systemImage: String,
        title: String,
        isPrimary: Bool,
        disabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.system(size: 16, weight: .semibold))
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
            }
            .foregroundStyle(isPrimary ? DashCastTheme.emerald : Color.white.opacity(disabled ? 0.35 : 0.92))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 13)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(isPrimary ? DashCastTheme.emeraldSoft : DashCastTheme.innerSurface)
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(isPrimary ? DashCastTheme.emeraldBorder : Color.white.opacity(0.06), lineWidth: 1)
                    )
            )
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }
}

// MARK: - 频道列表与搜索/编辑抽屉

private struct TVChannelPickerSheet: View {
    @Bindable var model: AppModel
    let onOpenM3UImport: () -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var searchText = ""
    @State private var selectedGroup = "全部"
    @State private var editingChannel: TVChannel?

    private var baseChannels: [TVChannel] {
        model.tvSourceMode == .yangshipin ? model.yangshipinChannels : model.visibleM3UChannels
    }

    private var groupTitles: [String] {
        var groups = ["全部", "收藏"]
        var seen = Set(groups)
        for ch in baseChannels where seen.insert(ch.group).inserted {
            groups.append(ch.group)
        }
        return groups
    }

    private var filteredChannels: [TVChannel] {
        baseChannels.filter { ch in
            let matchesGroup: Bool
            if selectedGroup == "全部" {
                matchesGroup = true
            } else if selectedGroup == "收藏" {
                matchesGroup = model.favoriteChannelIDs.contains(ch.id)
            } else {
                matchesGroup = ch.group == selectedGroup
            }

            let matchesSearch = searchText.trimmingCharacters(in: .whitespaces).isEmpty
                || ch.name.localizedCaseInsensitiveContains(searchText)
                || ch.group.localizedCaseInsensitiveContains(searchText)

            return matchesGroup && matchesSearch
        }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                DashCastTheme.backgroundGradient.ignoresSafeArea()

                VStack(spacing: 12) {
                    // 分组标签横向滚动
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(groupTitles, id: \.self) { group in
                                let active = selectedGroup == group
                                Button {
                                    selectedGroup = group
                                } label: {
                                    Text(group)
                                        .font(.system(size: 13, weight: active ? .semibold : .medium))
                                        .foregroundStyle(active ? DashCastTheme.emerald : DashCastTheme.textSecondary)
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 7)
                                        .background(
                                            Capsule()
                                                .fill(active ? DashCastTheme.emeraldSoft : DashCastTheme.innerSurface)
                                                .overlay(
                                                    Capsule()
                                                        .stroke(active ? DashCastTheme.emeraldBorder : Color.clear, lineWidth: 1)
                                                )
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 16)
                    }

                    List {
                        ForEach(filteredChannels) { channel in
                            let isCurrent = model.currentTVChannel?.id == channel.id
                            HStack(spacing: 12) {
                                Button {
                                    model.selectTVChannel(channel, autoPlay: true)
                                    dismiss()
                                } label: {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(channel.name)
                                                .font(.system(size: 16, weight: isCurrent ? .bold : .medium))
                                                .foregroundStyle(isCurrent ? DashCastTheme.emerald : .white)
                                            HStack(spacing: 6) {
                                                Text(channel.group)
                                                if channel.prefersNativeStream {
                                                    Text("· HLS 直链")
                                                        .foregroundStyle(DashCastTheme.emerald.opacity(0.85))
                                                } else if let pid = channel.yangshipinPID {
                                                    Text("· PID \(pid)")
                                                }
                                                if let probe = model.channelProbeResults[channel.id] {
                                                    Text(probe.badgeText)
                                                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                                        .foregroundStyle(probeColor(probe))
                                                        .padding(.horizontal, 6)
                                                        .padding(.vertical, 1)
                                                        .background(Capsule().fill(probeColor(probe).opacity(0.16)))
                                                }
                                            }
                                            .font(.system(size: 12))
                                            .foregroundStyle(DashCastTheme.textSecondary)
                                        }
                                        Spacer()
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                Button {
                                    editingChannel = channel
                                } label: {
                                    Image(systemName: "slider.horizontal.3")
                                        .font(.system(size: 14))
                                        .foregroundStyle(DashCastTheme.textSecondary)
                                }
                                .buttonStyle(.plain)

                                Button {
                                    model.toggleFavoriteChannel(channel.id)
                                } label: {
                                    Image(systemName: model.favoriteChannelIDs.contains(channel.id) ? "star.fill" : "star")
                                        .font(.system(size: 15))
                                        .foregroundStyle(
                                            model.favoriteChannelIDs.contains(channel.id)
                                                ? .yellow
                                                : DashCastTheme.textSecondary
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                            .listRowBackground(DashCastTheme.cardSurface)
                        }
                    }
                    .scrollContentBackground(.hidden)
                    .searchable(text: $searchText, prompt: "搜索频道名称或分组")
                }
            }
            .navigationTitle(model.tvSourceMode == .yangshipin ? "央视频道（\(baseChannels.count)）" : "M3U 频道（\(baseChannels.count)）")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if model.tvSourceMode == .m3u {
                        Button("导入源", action: onOpenM3UImport)
                            .foregroundStyle(DashCastTheme.emerald)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                        .foregroundStyle(DashCastTheme.emerald)
                }
            }
            .sheet(item: $editingChannel) { channel in
                ChannelEditorSheet(channel: channel) { updated in
                    model.updateChannel(updated)
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func probeColor(_ probe: ChannelProbeResult) -> Color {
        guard probe.isReachable, let ms = probe.latencyMs else { return .red }
        if ms < 300 { return DashCastTheme.emerald }
        if ms < 1000 { return .orange }
        return .yellow
    }
}

// MARK: - 单个频道 PID / 自定义流覆盖编辑器

private struct ChannelEditorSheet: View {
    @State var channel: TVChannel
    let onSave: (TVChannel) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var pidText: String = ""
    @State private var streamURLText: String = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("基础信息") {
                    TextField("频道名称", text: $channel.name)
                    TextField("分组", text: $channel.group)
                }

                if channel.sourceMode == .yangshipin {
                    Section {
                        TextField("央视频 PID（如 600002516）", text: $pidText)
                            .keyboardType(.numberPad)
                    } header: {
                        Text("央视频官方页面")
                    } footer: {
                        Text("自动打开 https://www.yangshipin.cn/tv/home?pid=\(pidText)")
                    }
                }

                Section {
                    TextField("可选：直链 .m3u8 播放地址", text: $streamURLText)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("直链流覆盖（优先原生 Metal 播放）")
                } footer: {
                    Text("留空则默认走央视频网页；填入可用 .m3u8 直链将自动走低延迟原生播放器。")
                }
            }
            .navigationTitle("编辑频道")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                pidText = channel.yangshipinPID ?? ""
                streamURLText = channel.streamURL ?? ""
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") {
                        channel.yangshipinPID = pidText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : pidText.trimmingCharacters(in: .whitespacesAndNewlines)
                        channel.streamURL = streamURLText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : streamURLText.trimmingCharacters(in: .whitespacesAndNewlines)
                        onSave(channel)
                        dismiss()
                    }
                    .foregroundStyle(DashCastTheme.emerald)
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func probeColor(_ probe: ChannelProbeResult) -> Color {
        guard probe.isReachable, let ms = probe.latencyMs else { return .red }
        if ms < 300 { return DashCastTheme.emerald }
        if ms < 1000 { return .orange }
        return .yellow
    }
}

// MARK: - M3U 订阅与本地文件导入弹窗

private struct M3UImportSheet: View {
    @Bindable var model: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var sourceName = ""
    @State private var remoteURL = ""
    @State private var userAgent = ""
    @State private var referer = ""
    @State private var rawM3UText = ""
    @State private var isLoading = false
    @State private var feedbackMessage: String?
    @State private var showFileImporter = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("直播源名称（可选，如 家庭 IPTV）", text: $sourceName)
                    TextField("https://example.com/live.m3u", text: $remoteURL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    Button {
                        Task { await importFromRemoteURL() }
                    } label: {
                        HStack {
                            if isLoading {
                                ProgressView().tint(DashCastTheme.emerald)
                            }
                            Text(isLoading ? "正在拉取并解析..." : "从链接导入并解析")
                                .fontWeight(.semibold)
                                .foregroundStyle(DashCastTheme.emerald)
                        }
                    }
                    .disabled(remoteURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isLoading)
                } header: {
                    Text("远程 M3U / M3U8 订阅链接")
                }

                Section("从手机「文件」导入 .m3u / .m3u8") {
                    Button {
                        showFileImporter = true
                    } label: {
                        Label("选择本地 M3U 文件", systemImage: "folder.badge.plus")
                            .foregroundStyle(DashCastTheme.emerald)
                    }
                }

                Section {
                    TextEditor(text: $rawM3UText)
                        .frame(minHeight: 110)
                        .font(.system(size: 13, design: .monospaced))
                    Button("解析上方粘贴的内容") {
                        let count = model.importM3UText(
                            rawM3UText,
                            sourceName: sourceName.isEmpty ? "粘贴导入" : sourceName,
                            isLocalImport: true,
                            replaceExisting: true,
                            userAgent: userAgent.isEmpty ? nil : userAgent,
                            referer: referer.isEmpty ? nil : referer
                        )
                        feedbackMessage = count > 0 ? "成功导入 \(count) 个频道" : "未识别到有效的直播流链接"
                        if count > 0 { dismiss() }
                    }
                    .foregroundStyle(DashCastTheme.emerald)
                    .disabled(rawM3UText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } header: {
                    Text("直接粘贴 M3U 文本或「频道名,URL」")
                }

                Section("高级请求头（可选）") {
                    TextField("自定义 User-Agent", text: $userAgent)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("自定义 Referer", text: $referer)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }

                if let feedbackMessage {
                    Section {
                        Text(feedbackMessage)
                            .foregroundStyle(DashCastTheme.emerald)
                    }
                }

                if !model.m3uSubscriptions.isEmpty {
                    Section("已保存的订阅源（点击一键刷新）") {
                        ForEach(model.m3uSubscriptions) { sub in
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(sub.name)
                                        .font(.system(size: 15, weight: .semibold))
                                    Text("\(sub.channelCount) 个频道 · \(sub.isLocalImport ? "本地导入" : (sub.sourceURL ?? ""))")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                if let subURL = sub.sourceURL, !sub.isLocalImport {
                                    Button("刷新") {
                                        Task {
                                            sourceName = sub.name
                                            remoteURL = subURL
                                            userAgent = sub.userAgent ?? ""
                                            referer = sub.referer ?? ""
                                            await importFromRemoteURL()
                                        }
                                    }
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(DashCastTheme.emerald)
                                    .disabled(isLoading)
                                }
                            }
                            .swipeActions(edge: .trailing) {
                                Button("删除", role: .destructive) {
                                    model.removeM3USubscription(id: sub.id)
                                }
                            }
                        }
                    }
                }

                if !model.m3uChannels.isEmpty {
                    Section {
                        Button("清空当前已导入的 M3U 频道", role: .destructive) {
                            model.clearM3UChannels()
                            feedbackMessage = "已清空 M3U 列表"
                        }
                    }
                }
            }
            .navigationTitle("导入直播源（M3U）")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .foregroundStyle(DashCastTheme.emerald)
                }
            }
            .fileImporter(
                isPresented: $showFileImporter,
                allowedContentTypes: [.plainText, .data],
                allowsMultipleSelection: false
            ) { result in
                handleFileImport(result)
            }
        }
        .preferredColorScheme(.dark)
    }

    private func importFromRemoteURL() async {
        isLoading = true
        feedbackMessage = nil
        defer { isLoading = false }
        do {
            let count = try await model.fetchAndImportM3U(
                from: remoteURL,
                name: sourceName,
                userAgent: userAgent.isEmpty ? nil : userAgent,
                referer: referer.isEmpty ? nil : referer
            )
            feedbackMessage = count > 0 ? "成功导入 \(count) 个频道" : "解析成功但未找到可用流地址"
            if count > 0 { dismiss() }
        } catch {
            feedbackMessage = "拉取失败：\(error.localizedDescription)"
        }
    }

    private func handleFileImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let fileURL = urls.first else { return }
            let accessed = fileURL.startAccessingSecurityScopedResource()
            defer { if accessed { fileURL.stopAccessingSecurityScopedResource() } }
            if let data = try? Data(contentsOf: fileURL),
               let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .ascii) {
                let count = model.importM3UText(
                    text,
                    sourceName: sourceName.isEmpty ? fileURL.deletingPathExtension().lastPathComponent : sourceName,
                    isLocalImport: true,
                    replaceExisting: true,
                    userAgent: userAgent.isEmpty ? nil : userAgent,
                    referer: referer.isEmpty ? nil : referer
                )
                feedbackMessage = count > 0 ? "成功从文件导入 \(count) 个频道" : "文件中未解析到有效直播流"
                if count > 0 { dismiss() }
            } else {
                feedbackMessage = "无法读取所选文件内容"
            }
        case .failure(let error):
            feedbackMessage = "选择文件失败：\(error.localizedDescription)"
        }
    }
}
