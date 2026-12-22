import CoreTransferable
import DashCastCore
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// 视频页：三段式切换「本地视频 | WebDAV | DLNA 投屏」+ 实时点播控制条（倍速/进度/±15秒）
struct VideoTabView: View {
    @Bindable var model: AppModel

    @State private var showFileImporter = false
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var isImportingVideo = false
    @State private var importFeedback: String?

    @State private var showAddWebDAVSheet = false
    @State private var activeWebDAVServer: WebDAVServerConfig?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            // 三段式切换胶囊
            HStack(spacing: 0) {
                ForEach(VideoLibraryMode.allCases) { mode in
                    let selected = (model.videoLibraryMode == mode)
                    Button {
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                            model.videoLibraryMode = mode
                        }
                    } label: {
                        Text(mode.title)
                            .font(.system(size: 13.5, weight: selected ? .semibold : .medium))
                            .foregroundStyle(selected ? .white : DashCastTheme.textSecondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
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

            // 正在播放的点播控制卡（本地视频 / WebDAV / DLNA 共用）
            if case .media = model.sessionState.projectionMode {
                MediaNowPlayingCard(model: model)
            }

            switch model.videoLibraryMode {
            case .local:
                localVideoSection
            case .webdav:
                webdavSection
            case .dlna:
                dlnaSection
            }
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.movie, .mpeg4Movie, .quickTimeMovie, .video],
            allowsMultipleSelection: true
        ) { result in
            handleFileImport(result)
        }
        .onChange(of: selectedPhotoItem) { _, newItem in
            guard let newItem else { return }
            Task { await handlePhotoImport(newItem) }
        }
        .sheet(isPresented: $showAddWebDAVSheet) {
            WebDAVServerEditorSheet { config in
                model.upsertWebDAVServer(config)
            }
        }
        .sheet(item: $activeWebDAVServer) { server in
            WebDAVBrowserSheet(model: model, server: server)
        }
    }

    // MARK: - 1. 本地视频（离线 + 断点续播）

    private var localVideoSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("本地视频")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(DashCastTheme.textPrimary)
                    Text("离线播放、自动记住断点续播与倍速")
                        .font(.system(size: 13))
                        .foregroundStyle(DashCastTheme.textSecondary)
                }
                Spacer()
            }

            VStack(spacing: 14) {
                HStack(spacing: 10) {
                    PhotosPicker(selection: $selectedPhotoItem, matching: .videos) {
                        HStack(spacing: 7) {
                            Image(systemName: "photo.on.rectangle.angled")
                            Text("从相册导入")
                        }
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(DashCastTheme.emerald)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(DashCastTheme.emeraldSoft)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .stroke(DashCastTheme.emeraldBorder, lineWidth: 1)
                                )
                        )
                    }
                    .buttonStyle(.plain)

                    Button {
                        showFileImporter = true
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: "folder.badge.plus")
                            Text("从文件导入")
                        }
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.92))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(DashCastTheme.innerSurface)
                        )
                    }
                    .buttonStyle(.plain)
                }

                if isImportingVideo {
                    HStack(spacing: 8) {
                        ProgressView().tint(DashCastTheme.emerald)
                        Text("正在导入视频到本地库...")
                            .font(.system(size: 13))
                            .foregroundStyle(DashCastTheme.textSecondary)
                    }
                } else if let importFeedback {
                    Text(importFeedback)
                        .font(.system(size: 12.5))
                        .foregroundStyle(DashCastTheme.emerald)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                if model.localVideos.isEmpty {
                    VStack(spacing: 6) {
                        Image(systemName: "film.stack")
                            .font(.system(size: 28))
                            .foregroundStyle(DashCastTheme.textTertiary)
                        Text("还没有导入本地视频")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(DashCastTheme.textSecondary)
                        Text("导入后在地库或无网环境也能直接投到车机")
                            .font(.system(size: 12))
                            .foregroundStyle(DashCastTheme.textTertiary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 18)
                } else {
                    VStack(spacing: 10) {
                        ForEach(model.localVideos) { item in
                            localVideoRow(item)
                        }
                    }
                }
            }
            .dashCastCard(cornerRadius: 24, padding: 18)
        }
    }

    private func localVideoRow(_ item: LocalVideoItem) -> some View {
        let progress = model.localMediaStore.progressRecord(for: item.id)
        let isCurrent = model.mediaEngine.currentMediaKey == item.id

        return HStack(spacing: 12) {
            Button {
                model.playLocalVideo(item)
            } label: {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(isCurrent ? DashCastTheme.emeraldSoft : DashCastTheme.innerSurface)
                            .frame(width: 44, height: 44)
                        Image(systemName: isCurrent ? "waveform" : "play.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(DashCastTheme.emerald)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.title)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(isCurrent ? DashCastTheme.emerald : .white)
                            .lineLimit(1)

                        HStack(spacing: 8) {
                            if item.durationSeconds > 0 {
                                Text(DLNADMRServer.formatHHMMSS(item.durationSeconds))
                            }
                            if !item.formattedFileSize.isEmpty {
                                Text(item.formattedFileSize)
                            }
                            if let progress, progress.positionSeconds >= 3 {
                                Text("续播 \(DLNADMRServer.formatHHMMSS(progress.positionSeconds))")
                                    .foregroundStyle(DashCastTheme.emerald)
                            }
                        }
                        .font(.system(size: 12))
                        .foregroundStyle(DashCastTheme.textSecondary)

                        if let progress, progress.progressFraction > 0.01 {
                            ProgressView(value: progress.progressFraction)
                                .tint(DashCastTheme.emerald)
                                .scaleEffect(y: 0.65)
                        }
                    }
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                model.removeLocalVideo(id: item.id)
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 14))
                    .foregroundStyle(DashCastTheme.textTertiary)
                    .padding(8)
            }
            .buttonStyle(.plain)
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(DashCastTheme.innerSurface.opacity(0.65))
        )
    }

    // MARK: - 2. WebDAV / NAS 影音库

    private var webdavSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("WebDAV / NAS")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(DashCastTheme.textPrimary)
                    Text("挂载 Alist、群晖、飞牛 NAS 或网盘直接投屏")
                        .font(.system(size: 13))
                        .foregroundStyle(DashCastTheme.textSecondary)
                }
                Spacer()
                Button {
                    showAddWebDAVSheet = true
                } label: {
                    Label("添加", systemImage: "plus.circle.fill")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(DashCastTheme.emerald)
                }
                .buttonStyle(.plain)
            }

            VStack(spacing: 12) {
                if model.webdavServers.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "externaldrive.connected.to.line.below")
                            .font(.system(size: 28))
                            .foregroundStyle(DashCastTheme.textTertiary)
                        Text("尚未配置 WebDAV 服务器")
                            .font(.system(size: 14.5, weight: .medium))
                            .foregroundStyle(DashCastTheme.textSecondary)
                        Button {
                            showAddWebDAVSheet = true
                        } label: {
                            Text("添加 WebDAV / Alist / NAS")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(DashCastTheme.emerald)
                                .padding(.horizontal, 18)
                                .padding(.vertical, 10)
                                .background(
                                    Capsule()
                                        .fill(DashCastTheme.emeraldSoft)
                                        .overlay(Capsule().stroke(DashCastTheme.emeraldBorder, lineWidth: 1))
                                )
                        }
                        .buttonStyle(.plain)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                } else {
                    ForEach(model.webdavServers) { server in
                        HStack(spacing: 12) {
                            Button {
                                activeWebDAVServer = server
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "server.rack")
                                        .font(.system(size: 18, weight: .semibold))
                                        .foregroundStyle(DashCastTheme.emerald)
                                        .frame(width: 40, height: 40)
                                        .background(RoundedRectangle(cornerRadius: 10).fill(DashCastTheme.emeraldSoft))

                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(server.name)
                                            .font(.system(size: 15.5, weight: .semibold))
                                            .foregroundStyle(.white)
                                        Text(server.baseURLString)
                                            .font(.system(size: 12))
                                            .foregroundStyle(DashCastTheme.textSecondary)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(DashCastTheme.textSecondary)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            Button {
                                model.removeWebDAVServer(id: server.id)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 14))
                                    .foregroundStyle(DashCastTheme.textTertiary)
                                    .padding(6)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(12)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(DashCastTheme.innerSurface)
                        )
                    }
                }
            }
            .dashCastCard(cornerRadius: 24, padding: 18)
        }
    }

    // MARK: - 3. DLNA / UPnP 1.0 投屏接收端

    private var dlnaSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("DLNA 局域网投屏")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(DashCastTheme.textPrimary)
                Text("接收 B站 / 爱奇艺 / 腾讯 / 网盘或同 Wi-Fi 设备推送")
                    .font(.system(size: 13))
                    .foregroundStyle(DashCastTheme.textSecondary)
            }

            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Circle()
                                .fill(model.dlnaIsRunning ? DashCastTheme.emerald : Color.gray)
                                .frame(width: 9, height: 9)
                            Text(model.dlnaIsRunning ? "接收服务运行中" : "接收服务已关闭")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(.white)
                        }
                        Text("设备名：\(model.settings.deviceName) · \(model.dlnaServerAddress)")
                            .font(.system(size: 12.5, design: .monospaced))
                            .foregroundStyle(DashCastTheme.emerald.opacity(0.9))
                    }
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { model.settings.dlnaEnabled },
                        set: { enabled in model.updateSettings { $0.dlnaEnabled = enabled } }
                    ))
                    .labelsHidden()
                    .tint(DashCastTheme.emerald)
                }

                Divider().background(Color.white.opacity(0.08))

                VStack(alignment: .leading, spacing: 6) {
                    Text("使用方式：")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.9))
                    Text("1. 保持手机与推流设备在同一 Wi-Fi 或开启个人热点；")
                    Text("2. 在 B 站、爱奇艺、腾讯视频、阿里云盘/夸克网盘中点「TV 投屏」；")
                    Text("3. 选择「\(model.settings.deviceName)」，视频将自动经 Metal 画布投到车机；投屏后可切去其他 App 或锁屏。")
                }
                .font(.system(size: 12.5))
                .foregroundStyle(DashCastTheme.textSecondary)
            }
            .dashCastCard(cornerRadius: 24, padding: 18)
        }
    }

    // MARK: - Import Handlers

    private func handleFileImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard !urls.isEmpty else { return }
            isImportingVideo = true
            importFeedback = nil
            Task {
                var imported = 0
                for url in urls {
                    if (try? await model.importLocalVideo(from: url)) != nil {
                        imported += 1
                    }
                }
                isImportingVideo = false
                importFeedback = imported > 0 ? "成功导入 \(imported) 个视频" : "导入失败，请确认文件格式受支持"
            }
        case .failure(let error):
            importFeedback = "选择文件失败：\(error.localizedDescription)"
        }
    }

    private func handlePhotoImport(_ item: PhotosPickerItem) async {
        isImportingVideo = true
        importFeedback = nil
        defer {
            isImportingVideo = false
            selectedPhotoItem = nil
        }
        do {
            if let movie = try await item.loadTransferable(type: ImportedMovieTransferable.self) {
                defer { try? FileManager.default.removeItem(at: movie.url) }
                let saved = try await model.importLocalVideo(from: movie.url, suggestedTitle: "相册视频 \(Self.shortTimeTag())")
                importFeedback = "已导入「\(saved.title)」"
            } else {
                importFeedback = "未能读取所选相册视频"
            }
        } catch {
            importFeedback = "相册导入失败：\(error.localizedDescription)"
        }
    }

    private static func shortTimeTag() -> String {
        let f = DateFormatter()
        f.dateFormat = "MMdd-HHmm"
        return f.string(from: Date())
    }
}

private struct ImportedMovieTransferable: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let copy = FileManager.default.temporaryDirectory
                .appendingPathComponent("\(UUID().uuidString).\(received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension)")
            try FileManager.default.copyItem(at: received.file, to: copy)
            return Self(url: copy)
        }
    }
}

// MARK: - 点播实时控制卡片（进度条、±15秒、倍速、暂停/停止）

private struct MediaNowPlayingCard: View {
    @Bindable var model: AppModel
    @State private var isDraggingSlider = false
    @State private var sliderDraft: Double = 0

    private let rates: [Float] = [0.75, 1.0, 1.25, 1.5, 2.0]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(model.mediaTitle.isEmpty ? "正在播放" : model.mediaTitle)
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text("\(model.mediaSourceLabel) · \(model.mediaStatusMessage)")
                        .font(.system(size: 12))
                        .foregroundStyle(DashCastTheme.emerald)
                        .lineLimit(1)
                }
                Spacer()
                Button {
                    model.returnToStandby()
                } label: {
                    Text("停止")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.red.opacity(0.9))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(Color.red.opacity(0.14)))
                }
                .buttonStyle(.plain)
            }

            if model.mediaDurationSeconds > 1 {
                VStack(spacing: 4) {
                    Slider(
                        value: Binding(
                            get: { isDraggingSlider ? sliderDraft : model.mediaPositionSeconds },
                            set: { sliderDraft = $0 }
                        ),
                        in: 0...max(model.mediaDurationSeconds, 1)
                    ) { editing in
                        isDraggingSlider = editing
                        if !editing {
                            model.mediaEngine.seek(to: sliderDraft)
                        }
                    }
                    .tint(DashCastTheme.emerald)

                    HStack {
                        Text(DLNADMRServer.formatHHMMSS(isDraggingSlider ? sliderDraft : model.mediaPositionSeconds))
                        Spacer()
                        Text(DLNADMRServer.formatHHMMSS(model.mediaDurationSeconds))
                    }
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(DashCastTheme.textSecondary)
                }
            }

            HStack(spacing: 10) {
                controlButton("gobackward.15", label: "-15s") {
                    model.mediaEngine.skip(by: -15)
                }
                controlButton(model.mediaIsPlaying ? "pause.fill" : "play.fill", label: model.mediaIsPlaying ? "暂停" : "播放", primary: true) {
                    model.toggleMediaPlayPause()
                }
                controlButton("goforward.15", label: "+15s") {
                    model.mediaEngine.skip(by: 15)
                }
                Menu {
                    ForEach(rates, id: \.self) { rate in
                        Button {
                            model.setMediaPlaybackRate(rate)
                        } label: {
                            let title = String(format: "%.2gx", rate)
                            if abs(model.mediaPlaybackRate - rate) < 0.01 {
                                Label(title, systemImage: "checkmark")
                            } else {
                                Text(title)
                            }
                        }
                    }
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: "speedometer")
                            .font(.system(size: 15, weight: .semibold))
                        Text(String(format: "%.2gx", model.mediaPlaybackRate))
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(.white.opacity(0.9))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 12).fill(DashCastTheme.innerSurface))
                }
            }
        }
        .dashCastCard(cornerRadius: 22, padding: 16)
    }

    private func controlButton(_ symbol: String, label: String, primary: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .semibold))
                Text(label)
                    .font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(primary ? DashCastTheme.emerald : .white.opacity(0.9))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(primary ? DashCastTheme.emeraldSoft : DashCastTheme.innerSurface)
            )
        }
        .buttonStyle(.plain)
    }
}

// MARK: - WebDAV 添加服务器 & 目录浏览弹窗

private struct WebDAVServerEditorSheet: View {
    let onSave: (WebDAVServerConfig) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var url = ""
    @State private var username = ""
    @State private var password = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("服务器信息") {
                    TextField("名称（如 群晖 NAS / Alist 网盘）", text: $name)
                    TextField("地址（如 http://192.168.1.10:5244/dav）", text: $url)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                Section("账号认证（可选）") {
                    TextField("用户名", text: $username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("密码", text: $password)
                }
            }
            .navigationTitle("添加 WebDAV")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") {
                        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        let cleanURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
                        onSave(WebDAVServerConfig(
                            name: cleanName.isEmpty ? "WebDAV" : cleanName,
                            baseURLString: cleanURL,
                            username: username,
                            password: password
                        ))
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

private struct WebDAVBrowserSheet: View {
    @Bindable var model: AppModel
    let server: WebDAVServerConfig
    @Environment(\.dismiss) private var dismiss

    @State private var pathStack: [URL] = []
    @State private var entries: [WebDAVEntry] = []
    @State private var isLoading = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            ZStack {
                DashCastTheme.backgroundGradient.ignoresSafeArea()

                if isLoading {
                    ProgressView("正在加载目录...")
                        .tint(DashCastTheme.emerald)
                } else if let errorMessage {
                    VStack(spacing: 12) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.system(size: 32))
                            .foregroundStyle(.orange)
                        Text(errorMessage)
                            .font(.system(size: 14))
                            .foregroundStyle(DashCastTheme.textSecondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal)
                        Button("重试") {
                            Task { await loadCurrentDirectory() }
                        }
                        .foregroundStyle(DashCastTheme.emerald)
                    }
                } else if entries.isEmpty {
                    Text("此目录下没有文件夹或可播放视频")
                        .foregroundStyle(DashCastTheme.textSecondary)
                } else {
                    List(entries) { entry in
                        Button {
                            if entry.isDirectory {
                                pathStack.append(entry.url)
                                Task { await loadCurrentDirectory() }
                            } else {
                                model.playWebDAVEntry(entry, server: server)
                                dismiss()
                            }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: entry.isDirectory ? "folder.fill" : "play.rectangle.fill")
                                    .font(.system(size: 18))
                                    .foregroundStyle(entry.isDirectory ? .yellow : DashCastTheme.emerald)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(entry.name)
                                        .font(.system(size: 15, weight: .medium))
                                        .foregroundStyle(.white)
                                        .lineLimit(2)
                                    if !entry.isDirectory {
                                        let key = "webdav|\(entry.url.absoluteString)"
                                        let resume = model.localMediaStore.resumePosition(for: key)
                                        HStack(spacing: 8) {
                                            if !entry.formattedSize.isEmpty { Text(entry.formattedSize) }
                                            if resume > 3 {
                                                Text("续播 \(DLNADMRServer.formatHHMMSS(resume))")
                                                    .foregroundStyle(DashCastTheme.emerald)
                                            }
                                        }
                                        .font(.caption)
                                        .foregroundStyle(DashCastTheme.textSecondary)
                                    }
                                }
                                Spacer()
                                if entry.isDirectory {
                                    Image(systemName: "chevron.right")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .listRowBackground(DashCastTheme.cardSurface)
                    }
                    .scrollContentBackground(.hidden)
                }
            }
            .navigationTitle(currentTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if pathStack.count > 1 {
                        Button {
                            pathStack.removeLast()
                            Task { await loadCurrentDirectory() }
                        } label: {
                            Label("上一级", systemImage: "chevron.left")
                        }
                        .foregroundStyle(DashCastTheme.emerald)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                        .foregroundStyle(DashCastTheme.emerald)
                }
            }
            .task {
                if pathStack.isEmpty, let root = server.normalizedBaseURL {
                    pathStack = [root]
                }
                await loadCurrentDirectory()
            }
        }
        .preferredColorScheme(.dark)
    }

    private var currentTitle: String {
        guard pathStack.count > 1, let last = pathStack.last else { return server.name }
        return last.lastPathComponent.removingPercentEncoding ?? server.name
    }

    private func loadCurrentDirectory() async {
        guard let target = pathStack.last else {
            errorMessage = "WebDAV 地址无效"
            return
        }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            entries = try await WebDAVClient.listDirectory(url: target, server: server)
        } catch {
            errorMessage = error.localizedDescription
            entries = []
        }
    }
}
