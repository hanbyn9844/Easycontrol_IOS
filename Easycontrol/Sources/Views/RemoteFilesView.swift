import SwiftUI
import UniformTypeIdentifiers

struct RemoteFilesView: View {
    let device: Device

    @Environment(\.dismiss) private var dismiss
    @State private var currentPath: String = "/sdcard"
    @State private var entries: [RemoteEntry] = []
    @State private var isLoading = false
    @State private var statusMessage: String?
    @State private var showUploadPicker = false
    @State private var shareFileURL: URL?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack {
                    Button {
                        goParent()
                    } label: {
                        Image(systemName: "arrow.up.circle")
                        Text(L("返回上级", "Up"))
                    }
                    .disabled(currentPath == "/" || currentPath.isEmpty)

                    Spacer()
                    Text(currentPath)
                        .font(.caption.monospaced())
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
                .padding(.horizontal)
                .padding(.vertical, 8)
                .background(Color(.secondarySystemBackground))

                if isLoading {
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
                            if entry.isDirectory {
                                currentPath = joinPath(currentPath, entry.name)
                                loadFiles()
                            } else {
                                downloadFile(entry)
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
                ToolbarItem(placement: .primaryAction) {
                    HStack {
                        Button { showUploadPicker = true } label: {
                            Image(systemName: "square.and.arrow.up")
                        }
                        Button { loadFiles() } label: {
                            Image(systemName: "arrow.clockwise")
                        }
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
                get: { shareFileURL != nil },
                set: { if !$0 { shareFileURL = nil } }
            )) {
                if let url = shareFileURL {
                    ShareSheet(items: [url])
                }
            }
        }
    }

    private func joinPath(_ base: String, _ name: String) -> String {
        base.hasSuffix("/") ? "\(base)\(name)" : "\(base)/\(name)"
    }

    private func goParent() {
        let url = URL(fileURLWithPath: currentPath).deletingLastPathComponent()
        currentPath = url.path.isEmpty ? "/" : url.path
        loadFiles()
    }

    private func loadFiles() {
        isLoading = true
        let path = currentPath
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let list = try DeviceOperations(device: device).listFiles(path: path)
                    .sorted { lhs, rhs in
                        if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
                        return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
                    }
                Task { @MainActor in
                    entries = list
                    isLoading = false
                }
            } catch {
                Task { @MainActor in
                    isLoading = false
                    statusMessage = "\(L("无法读取文件夹", "Failed to list")): \(error.localizedDescription)"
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
                    shareFileURL = tmp
                }
            } catch {
                Task { @MainActor in
                    isLoading = false
                    statusMessage = "\(L("复制失败", "Download failed")): \(error.localizedDescription)"
                }
            }
        }
    }

    private func uploadFile(url: URL) {
        guard url.startAccessingSecurityScopedResource() else { return }
        defer { url.stopAccessingSecurityScopedResource() }
        guard let data = try? Data(contentsOf: url) else { return }
        let fileName = url.lastPathComponent
        isLoading = true
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try DeviceOperations(device: device).pushFile(data: data, fileName: fileName)
                Task { @MainActor in
                    isLoading = false
                    statusMessage = L("文件已发送到 /sdcard/Download/Easycontrol/", "Sent to /sdcard/Download/Easycontrol/")
                    loadFiles()
                }
            } catch {
                Task { @MainActor in
                    isLoading = false
                    statusMessage = error.localizedDescription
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

struct DocumentPicker: UIViewControllerRepresentable {
    let onPick: (URL) -> Void

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.item])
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
