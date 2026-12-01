import SwiftUI
import UniformTypeIdentifiers
import QuickLook

struct RemoteFilesView: View {
    let device: Device

    @Environment(\.dismiss) private var dismiss
    @State private var currentPath: String = "/sdcard"
    @State private var entries: [RemoteEntry] = []
    @State private var dirCache: [String: [RemoteEntry]] = [:]
    @State private var selectedNames: Set<String> = []
    @State private var isSelecting = false
    @State private var isLoading = false
    @State private var uploadingName: String?
    @State private var uploadProgress: Double = 0
    @State private var uploadToken: TransferToken?
    @State private var statusMessage: String?
    @State private var showUploadPicker = false
    @State private var previewURL: URL?
    @State private var shareFileURLs: [URL] = []

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                breadcrumbBar

                if isSelecting && !selectedNames.isEmpty {
                    batchActionBar
                }

                if let fileName = uploadingName {
                    VStack(spacing: 8) {
                        HStack {
                            Text("\(L("正在发送", "Sending")) \(fileName)")
                                .font(.caption.weight(.medium))
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            Text("\(Int(uploadProgress * 100))%")
                                .font(.caption.monospacedDigit())
                                .foregroundColor(.secondary)
                            Button(L("取消", "Cancel")) {
                                uploadToken?.cancel()
                                uploadingName = nil
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundColor(.red)
                        }
                        ProgressView(value: uploadProgress)
                            .progressViewStyle(.linear)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .glassEffect(.regular, in: .rect(cornerRadius: 16))
                    .padding(.horizontal, 12)
                    .padding(.bottom, 6)
                }

                if isLoading && entries.isEmpty {
                    Spacer()
                    ProgressView()
                    Spacer()
                } else if entries.isEmpty {
                    Spacer()
                    Text(L("此文件夹为空", "Folder is empty"))
                        .foregroundColor(.secondary)
                    Spacer()
                } else {
                    List(entries) { entry in
                        HStack(spacing: 12) {
                            if isSelecting {
                                Image(systemName: selectedNames.contains(entry.name) ? "checkmark.circle.fill" : "circle")
                                    .foregroundColor(selectedNames.contains(entry.name) ? .accentColor : .secondary)
                            }
                            Image(systemName: entry.isDirectory ? "folder.fill" : "doc.fill")
                                .foregroundColor(entry.isDirectory ? .blue : .secondary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.name)
                                    .font(.body)
                                    .lineLimit(1)
                                if !entry.isDirectory {
                                    Text(ByteCountFormatter.string(fromByteCount: entry.size, countStyle: .file))
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }
                            }
                            Spacer()
                        }
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if isSelecting {
                                toggleSelection(entry.name)
                            } else if entry.isDirectory {
                                currentPath = joinPath(currentPath, entry.name)
                                loadFiles()
                            } else {
                                openPreviewOrDownload(entry)
                            }
                        }
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                deleteEntry(entry)
                            } label: {
                                Label(L("删除", "Delete"), systemImage: "trash")
                            }
                            if !entry.isDirectory {
                                Button {
                                    downloadFile(entry)
                                } label: {
                                    Label(L("保存", "Save"), systemImage: "square.and.arrow.down")
                                }
                                .tint(.blue)
                            }
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle(L("远程文件", "Remote Files"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("关闭", "Close")) { dismiss() }
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    Button(isSelecting ? L("完成", "Done") : L("选择", "Select")) {
                        isSelecting.toggle()
                        if !isSelecting { selectedNames.removeAll() }
                    }
                    Button { showUploadPicker = true } label: {
                        Image(systemName: "square.and.arrow.up")
                    }
                    Button { loadFiles() } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
            .onAppear { loadFiles() }
            .alert(L("提示", "Notice"), isPresented: Binding(
                get: { statusMessage != nil },
                set: { if !$0 { statusMessage = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(statusMessage ?? "")
            }
            .sheet(isPresented: $showUploadPicker) {
                DocumentPicker { url in
                    uploadFile(url: url)
                }
            }
            .sheet(isPresented: Binding(
                get: { previewURL != nil },
                set: { if !$0 { previewURL = nil } }
            )) {
                if let url = previewURL {
                    QuickLookPreview(url: url)
                }
            }
            .sheet(isPresented: Binding(
                get: { !shareFileURLs.isEmpty },
                set: { if !$0 { shareFileURLs = [] } }
            )) {
                ShareSheet(items: shareFileURLs)
            }
        }
    }

    private var breadcrumbBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                Button {
                    currentPath = "/"
                    loadFiles()
                } label: {
                    Image(systemName: "internaldrive")
                        .font(.caption)
                }
                let segments = currentPath.split(separator: "/").map(String.init)
                ForEach(Array(segments.enumerated()), id: \.offset) { idx, seg in
                    Image(systemName: "chevron.right")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                    Button(seg) {
                        currentPath = "/" + segments.prefix(idx + 1).joined(separator: "/")
                        loadFiles()
                    }
                    .font(.caption.monospaced())
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
        .glassEffect(.regular.interactive(), in: .capsule)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    private var batchActionBar: some View {
        HStack {
            Text(L("已选 \(selectedNames.count) 项", "\(selectedNames.count) selected"))
                .font(.caption.weight(.medium))
            Spacer()
            Button(L("保存", "Save")) {
                batchDownload()
            }
            .buttonStyle(.glass)
            Button(L("删除", "Delete"), role: .destructive) {
                batchDelete()
            }
            .buttonStyle(.glass)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
    }

    private func toggleSelection(_ name: String) {
        if selectedNames.contains(name) {
            selectedNames.remove(name)
        } else {
            selectedNames.insert(name)
        }
    }

    private func joinPath(_ base: String, _ name: String) -> String {
        base.hasSuffix("/") ? "\(base)\(name)" : "\(base)/\(name)"
    }

    private func loadFiles() {
        selectedNames.removeAll()
        let path = currentPath
        if let cached = dirCache[path] {
            entries = cached
            isLoading = false
        } else {
            entries = []
            isLoading = true
        }
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let list = try DeviceOperations(device: device).listFiles(path: path)
                    .sorted { lhs, rhs in
                        if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
                        return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
                    }
                Task { @MainActor in
                    dirCache[path] = list
                    if currentPath == path {
                        entries = list
                    }
                    isLoading = false
                }
            } catch {
                Task { @MainActor in
                    isLoading = false
                    if entries.isEmpty {
                        statusMessage = "\(L("无法读取文件夹", "Failed to list")): \(error.localizedDescription)"
                    }
                }
            }
        }
    }

    private func openPreviewOrDownload(_ entry: RemoteEntry) {
        let previewLimit: Int64 = 128 * 1024 * 1024
        if entry.size > previewLimit {
            statusMessage = L("预览限 128 MB，请左滑保存后打开。", "Preview limit is 128 MB; swipe left to save.")
            return
        }
        isLoading = true
        let remotePath = joinPath(currentPath, entry.name)
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let data = try DeviceOperations(device: device).pullFile(path: remotePath, limit: previewLimit)
                let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(entry.name)
                try data.write(to: tmp, options: .atomic)
                Task { @MainActor in
                    isLoading = false
                    if QLPreviewController.canPreview(tmp as QLPreviewItem) {
                        previewURL = tmp
                    } else {
                        shareFileURLs = [tmp]
                    }
                }
            } catch {
                Task { @MainActor in
                    isLoading = false
                    statusMessage = "\(L("复制失败", "Download failed")): \(error.localizedDescription)"
                }
            }
        }
    }

    private func downloadFile(_ entry: RemoteEntry) {
        isLoading = true
        let remotePath = joinPath(currentPath, entry.name)
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let data = try DeviceOperations(device: device).pullFile(path: remotePath)
                let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(entry.name)
                try data.write(to: tmp, options: .atomic)
                Task { @MainActor in
                    isLoading = false
                    shareFileURLs = [tmp]
                }
            } catch {
                Task { @MainActor in
                    isLoading = false
                    statusMessage = "\(L("复制失败", "Download failed")): \(error.localizedDescription)"
                }
            }
        }
    }

    private func batchDownload() {
        let targets = entries.filter { selectedNames.contains($0.name) && !$0.isDirectory }
        guard !targets.isEmpty else { return }
        isLoading = true
        let base = currentPath
        DispatchQueue.global(qos: .userInitiated).async {
            var urls: [URL] = []
            for entry in targets {
                if let data = try? DeviceOperations(device: device).pullFile(path: joinPath(base, entry.name)) {
                    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(entry.name)
                    if (try? data.write(to: tmp, options: .atomic)) != nil {
                        urls.append(tmp)
                    }
                }
            }
            Task { @MainActor in
                isLoading = false
                isSelecting = false
                selectedNames.removeAll()
                shareFileURLs = urls
            }
        }
    }

    private func batchDelete() {
        let targets = Array(selectedNames)
        guard !targets.isEmpty else { return }
        isLoading = true
        let base = currentPath
        DispatchQueue.global(qos: .userInitiated).async {
            var deleted = 0
            for name in targets {
                if (try? DeviceOperations(device: device).deleteFile(path: joinPath(base, name))) != nil {
                    deleted += 1
                }
            }
            Task { @MainActor in
                isSelecting = false
                selectedNames.removeAll()
                statusMessage = L("已删除 \(deleted)/\(targets.count) 个项目", "Deleted \(deleted)/\(targets.count) items")
                loadFiles()
            }
        }
    }

    private func uploadFile(url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else {
            statusMessage = L("无法读取所选文件", "Cannot read selected file")
            return
        }
        let fileName = url.lastPathComponent
        let token = TransferToken()
        uploadToken = token
        uploadingName = fileName
        uploadProgress = 0
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try DeviceOperations(device: device).pushFile(data: data, fileName: fileName, token: token) { pct in
                    Task { @MainActor in uploadProgress = pct }
                }
                Task { @MainActor in
                    uploadingName = nil
                    uploadToken = nil
                    statusMessage = L("文件已发送到 /sdcard/Download/Easycontrol/", "Sent to /sdcard/Download/Easycontrol/")
                    loadFiles()
                }
            } catch {
                Task { @MainActor in
                    uploadingName = nil
                    uploadToken = nil
                    if token.isCancelled {
                        statusMessage = L("已取消发送", "Upload cancelled")
                    } else {
                        statusMessage = error.localizedDescription
                    }
                }
            }
        }
    }

    private func deleteEntry(_ entry: RemoteEntry) {
        let remotePath = joinPath(currentPath, entry.name)
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try DeviceOperations(device: device).deleteFile(path: remotePath)
                Task { @MainActor in loadFiles() }
            } catch {
                Task { @MainActor in statusMessage = error.localizedDescription }
            }
        }
    }
}

struct QuickLookPreview: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UINavigationController {
        let ctrl = QLPreviewController()
        ctrl.dataSource = context.coordinator
        return UINavigationController(rootViewController: ctrl)
    }
    func updateUIViewController(_ uiViewController: UINavigationController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(url: url) }

    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        let url: URL
        init(url: URL) { self.url = url }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
            url as NSURL
        }
    }
}

struct DocumentPicker: UIViewControllerRepresentable {
    let onPick: (URL) -> Void

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPick: (URL) -> Void
        init(onPick: @escaping (URL) -> Void) { self.onPick = onPick }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            if let first = urls.first { onPick(first) }
        }
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
