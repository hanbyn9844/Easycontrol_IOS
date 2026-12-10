import SwiftUI
import UniformTypeIdentifiers
import QuickLook

private enum FileSortField: String, CaseIterable {
    case name
    case size
    case date

    var title: String {
        switch self {
        case .name: return L("名称", "Name")
        case .size: return L("大小", "Size")
        case .date: return L("修改时间", "Date")
        }
    }
}

private enum FileClipboardOp {
    case copy
    case move
}

private struct FileClipboard {
    let op: FileClipboardOp
    let items: [(path: String, name: String, isDirectory: Bool)]
}

struct RemoteFilesView: View {
    let device: Device

    @Environment(\.dismiss) private var dismiss
    @State private var currentPath: String = "/sdcard"
    @State private var entries: [RemoteEntry] = []
    @State private var dirCache: [String: [RemoteEntry]] = [:]
    @State private var selectedNames: Set<String> = []
    @State private var isSelecting = false
    @State private var isLoading = false
    @State private var storageText: String?

    @State private var rootMode: RootAccessMode = .unknown
    @State private var useRoot: Bool = false
    @State private var isProbingRoot = false
    @State private var showRootSheet = false

    @State private var sortField: FileSortField = .name
    @State private var sortAscending: Bool = true
    @State private var showHiddenFiles: Bool = false

    @State private var searchText: String = ""
    @State private var deepSearchResults: [RemoteEntry]? = nil
    @State private var isDeepSearching = false

    @State private var clipboard: FileClipboard? = nil

    @State private var uploadingName: String?
    @State private var uploadProgress: Double = 0
    @State private var uploadToken: TransferToken?
    @State private var statusMessage: String?
    @State private var showUploadPicker = false
    @State private var previewURL: URL?
    @State private var shareFileURLs: [URL] = []

    @State private var textEditorItem: RemoteTextEditorItem?
    @State private var detailEntry: (entry: RemoteEntry, fullPath: String)?
    @State private var chmodEntry: (entry: RemoteEntry, fullPath: String)?

    @State private var showCreateFolderPrompt = false
    @State private var showCreateFilePrompt = false
    @State private var showPathInputPrompt = false
    @State private var promptInputText = ""

    @State private var renameTarget: RemoteEntry?
    @State private var renameText = ""

    @State private var deleteConfirmItems: [RemoteEntry] = []

    private var effectiveUseRoot: Bool {
        useRoot && rootMode.isRoot
    }

    private var displayedEntries: [RemoteEntry] {
        let base = deepSearchResults ?? entries
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered = base.filter { entry in
            if !showHiddenFiles && entry.name.hasPrefix(".") && deepSearchResults == nil {
                return false
            }
            if deepSearchResults == nil && !q.isEmpty {
                return entry.name.localizedCaseInsensitiveContains(q)
            }
            return true
        }
        return filtered.sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory {
                return lhs.isDirectory
            }
            let cmp: ComparisonResult
            switch sortField {
            case .name:
                cmp = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
            case .size:
                if lhs.size == rhs.size {
                    cmp = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
                } else {
                    cmp = lhs.size < rhs.size ? .orderedAscending : .orderedDescending
                }
            case .date:
                let ld = lhs.modifiedAt ?? .distantPast
                let rd = rhs.modifiedAt ?? .distantPast
                if ld == rd {
                    cmp = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
                } else {
                    cmp = ld < rd ? .orderedAscending : .orderedDescending
                }
            }
            return sortAscending ? (cmp == .orderedAscending) : (cmp == .orderedDescending)
        }
    }

    private var quickBookmarks: [(title: String, icon: String, path: String)] {
        var list: [(String, String, String)] = [
            (L("内部存储", "Storage"), "internaldrive", "/sdcard"),
            (L("下载", "Download"), "arrow.down.circle", "/sdcard/Download"),
            (L("相册", "DCIM"), "photo.on.rectangle", "/sdcard/DCIM"),
            (L("图片", "Pictures"), "photo", "/sdcard/Pictures"),
            (L("临时", "Tmp"), "tray", "/data/local/tmp"),
            (L("根目录", "Root /"), "folder", "/")
        ]
        if effectiveUseRoot {
            list.append(("/data", "lock.open", "/data"))
            list.append(("/data/data", "app.badge", "/data/data"))
            list.append(("/data/adb", "terminal", "/data/adb"))
        }
        return list
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                quickBookmarksBar
                breadcrumbBar
                metaStatusStrip

                if let clip = clipboard {
                    clipboardBanner(clip)
                }

                if let fileName = uploadingName {
                    uploadBanner(fileName)
                }

                if !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && deepSearchResults == nil {
                    Button {
                        runDeepSearch()
                    } label: {
                        HStack(spacing: 8) {
                            if isDeepSearching {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: "magnifyingglass.circle.fill")
                            }
                            Text(L("在当前目录及子目录中深度搜索「\(searchText)」", "Search subdirectories for \"\(searchText)\""))
                                .font(.caption.weight(.medium))
                                .lineLimit(1)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption2)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Color.accentColor.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
                        .padding(.horizontal, 12)
                        .padding(.bottom, 6)
                    }
                    .buttonStyle(.plain)
                    .disabled(isDeepSearching)
                } else if deepSearchResults != nil {
                    HStack {
                        Text(L("深度搜索结果：\(displayedEntries.count) 项", "Deep search: \(displayedEntries.count) items"))
                            .font(.caption.weight(.medium))
                            .foregroundColor(.secondary)
                        Spacer()
                        Button(L("返回目录", "Exit Search")) {
                            deepSearchResults = nil
                            searchText = ""
                        }
                        .font(.caption.weight(.semibold))
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 6)
                }

                fileListContent
            }
            .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .always), prompt: L("过滤文件名或深度搜索…", "Filter or search files…"))
            .onChange(of: searchText) { _, newValue in
                if newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && deepSearchResults != nil {
                    deepSearchResults = nil
                }
            }
            .safeAreaInset(edge: .bottom) {
                bottomToolbar
            }
            .navigationTitle(L("远程文件", "Remote Files"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("关闭", "Close")) { dismiss() }
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    Button {
                        showRootSheet = true
                    } label: {
                        HStack(spacing: 4) {
                            if isProbingRoot {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: effectiveUseRoot ? "checkmark.shield.fill" : (rootMode.isRoot ? "shield" : "shield.slash"))
                                    .foregroundColor(effectiveUseRoot ? .green : (rootMode.isRoot ? .orange : .secondary))
                            }
                            Text(effectiveUseRoot ? "Root" : (rootMode.isRoot ? "Shell" : L("普通", "Std")))
                                .font(.caption.weight(.semibold))
                                .foregroundColor(effectiveUseRoot ? .green : .primary)
                        }
                    }

                    Menu {
                        Picker(L("排序方式", "Sort By"), selection: $sortField) {
                            ForEach(FileSortField.allCases, id: \.self) { field in
                                Text(field.title).tag(field)
                            }
                        }

                        Button {
                            sortAscending.toggle()
                        } label: {
                            Label(
                                sortAscending ? L("降序排列", "Descending") : L("升序排列", "Ascending"),
                                systemImage: sortAscending ? "arrow.down" : "arrow.up"
                            )
                        }

                        Divider()

                        Toggle(isOn: $showHiddenFiles) {
                            Label(L("显示隐藏文件 (.)", "Show Hidden Files"), systemImage: "eye")
                        }
                    } label: {
                        Image(systemName: "arrow.up.arrow.down.circle")
                    }
                }
            }
            .onAppear {
                probeRootAndLoad()
            }
            .alert(L("提示", "Notice"), isPresented: Binding(
                get: { statusMessage != nil },
                set: { if !$0 { statusMessage = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(statusMessage ?? "")
            }
            .alert(L("新建文件夹", "New Folder"), isPresented: $showCreateFolderPrompt) {
                TextField(L("文件夹名称", "Folder name"), text: $promptInputText)
                Button(L("取消", "Cancel"), role: .cancel) {}
                Button(L("创建", "Create")) {
                    createDirectory(name: promptInputText)
                }
            }
            .alert(L("新建文件", "New File"), isPresented: $showCreateFilePrompt) {
                TextField(L("文件名（如 note.txt）", "File name"), text: $promptInputText)
                Button(L("取消", "Cancel"), role: .cancel) {}
                Button(L("创建", "Create")) {
                    createEmptyFile(name: promptInputText)
                }
            }
            .alert(L("跳转到指定路径", "Go to Path"), isPresented: $showPathInputPrompt) {
                TextField("/sdcard", text: $promptInputText)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                Button(L("取消", "Cancel"), role: .cancel) {}
                Button(L("前往", "Go")) {
                    navigateToPath(promptInputText)
                }
            }
            .alert(L("重命名", "Rename"), isPresented: Binding(
                get: { renameTarget != nil },
                set: { if !$0 { renameTarget = nil } }
            )) {
                TextField(L("新名称", "New name"), text: $renameText)
                Button(L("取消", "Cancel"), role: .cancel) { renameTarget = nil }
                Button(L("确定", "Rename")) {
                    if let target = renameTarget {
                        performRename(entry: target, newName: renameText)
                    }
                    renameTarget = nil
                }
            }
            .alert(
                L("确认删除", "Confirm Delete"),
                isPresented: Binding(
                    get: { !deleteConfirmItems.isEmpty },
                    set: { if !$0 { deleteConfirmItems = [] } }
                )
            ) {
                Button(L("取消", "Cancel"), role: .cancel) { deleteConfirmItems = [] }
                Button(L("删除", "Delete"), role: .destructive) {
                    let targets = deleteConfirmItems
                    deleteConfirmItems = []
                    performDelete(entries: targets)
                }
            } message: {
                if deleteConfirmItems.count == 1, let first = deleteConfirmItems.first {
                    Text(L("确定要永久删除「\(first.name)」吗？", "Delete \"\(first.name)\" permanently?"))
                } else {
                    Text(L("确定要永久删除所选的 \(deleteConfirmItems.count) 个项目吗？", "Delete \(deleteConfirmItems.count) selected items permanently?"))
                }
            }
            .sheet(isPresented: $showUploadPicker) {
                DocumentPicker(allowsMultiple: true) { urls in
                    uploadFiles(urls: urls)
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
            .sheet(item: $textEditorItem) { item in
                RemoteTextEditorSheet(item: item, canWriteWithRoot: effectiveUseRoot) { newContent, completion in
                    saveEditedText(remotePath: item.remotePath, content: newContent, completion: completion)
                }
            }
            .sheet(isPresented: Binding(
                get: { detailEntry != nil },
                set: { if !$0 { detailEntry = nil } }
            )) {
                if let detail = detailEntry {
                    RemoteEntryDetailSheet(entry: detail.entry, fullPath: detail.fullPath)
                }
            }
            .sheet(isPresented: Binding(
                get: { chmodEntry != nil },
                set: { if !$0 { chmodEntry = nil } }
            )) {
                if let target = chmodEntry {
                    RemoteChmodSheet(entry: target.entry, fullPath: target.fullPath) { mode in
                        performChmod(path: target.fullPath, mode: mode)
                    }
                }
            }
            .sheet(isPresented: $showRootSheet) {
                RemoteRootInfoSheet(
                    rootMode: rootMode,
                    useRoot: $useRoot,
                    isProbing: isProbingRoot,
                    onReprobe: { probeRootAndLoad(forceReload: true) }
                )
                .onChange(of: useRoot) { _, _ in
                    dirCache.removeAll()
                    if effectiveUseRoot { showHiddenFiles = true }
                    loadFiles()
                }
            }
        }
    }

    // MARK: - Top Bars

    private var quickBookmarksBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(quickBookmarks, id: \.path) { item in
                    let isActive = currentPath == item.path
                    Button {
                        navigateToPath(item.path)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: item.icon)
                                .font(.caption2)
                            Text(item.title)
                                .font(.caption.weight(isActive ? .semibold : .medium))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(
                            isActive ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.1),
                            in: Capsule()
                        )
                        .foregroundColor(isActive ? .accentColor : .primary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 6)
            .padding(.bottom, 2)
        }
    }

    private var breadcrumbBar: some View {
        HStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    Button {
                        navigateToPath("/")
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
                            navigateToPath("/" + segments.prefix(idx + 1).joined(separator: "/"))
                        }
                        .font(.caption.monospaced())
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }

            Button {
                promptInputText = currentPath
                showPathInputPrompt = true
            } label: {
                Image(systemName: "square.and.pencil")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.secondary)
                    .padding(.trailing, 12)
                    .padding(.vertical, 8)
            }
            .buttonStyle(.plain)
        }
        .glassEffect(.regular, in: .capsule)
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
    }

    private var metaStatusStrip: some View {
        HStack(spacing: 8) {
            Text(L("\(displayedEntries.count) 项", "\(displayedEntries.count) items"))
                .font(.caption2.monospacedDigit())
                .foregroundColor(.secondary)
            if let storageText {
                Text("·")
                    .font(.caption2)
                    .foregroundColor(.secondary)
                Text(storageText)
                    .font(.caption2.monospacedDigit())
                    .foregroundColor(.secondary)
            }
            Spacer()
            if effectiveUseRoot {
                Text(rootMode.badgeLabel)
                    .font(.caption2.weight(.semibold))
                    .foregroundColor(.green)
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 4)
    }

    private func clipboardBanner(_ clip: FileClipboard) -> some View {
        HStack(spacing: 8) {
            Image(systemName: clip.op == .copy ? "doc.on.doc.fill" : "scissors")
                .font(.caption)
                .foregroundColor(.accentColor)
            Text(
                clip.op == .copy
                    ? L("已复制 \(clip.items.count) 项，切换到目标目录后点击「粘贴」", "\(clip.items.count) copied — tap Paste in destination")
                    : L("准备移动 \(clip.items.count) 项，切换到目标目录后点击「粘贴」", "\(clip.items.count) to move — tap Paste in destination")
            )
            .font(.caption)
            .lineLimit(1)
            Spacer()
            Button(L("粘贴", "Paste")) {
                pasteClipboard()
            }
            .font(.caption.weight(.semibold))
            Button {
                clipboard = nil
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundColor(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal, 12)
        .padding(.bottom, 4)
    }

    private func uploadBanner(_ fileName: String) -> some View {
        VStack(spacing: 6) {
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
        .padding(.vertical, 9)
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
        .padding(.horizontal, 12)
        .padding(.bottom, 4)
    }

    // MARK: - File List

    @ViewBuilder
    private var fileListContent: some View {
        if (isLoading || isDeepSearching) && displayedEntries.isEmpty {
            Spacer()
            ProgressView()
            Spacer()
        } else if displayedEntries.isEmpty {
            Spacer()
            VStack(spacing: 8) {
                Image(systemName: "folder")
                    .font(.largeTitle)
                    .foregroundColor(.secondary.opacity(0.6))
                Text(deepSearchResults != nil ? L("未找到匹配文件", "No matches found") : L("此文件夹为空", "Folder is empty"))
                    .foregroundColor(.secondary)
            }
            Spacer()
        } else {
            List(displayedEntries) { entry in
                let fullPath = entry.fullPath ?? joinPath(currentPath, entry.name)
                entryRow(entry: entry, fullPath: fullPath)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        handleRowTap(entry: entry, fullPath: fullPath)
                    }
                    .contextMenu {
                        entryActionMenuItems(entry: entry, fullPath: fullPath)
                    }
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) {
                            deleteConfirmItems = [entry]
                        } label: {
                            Label(L("删除", "Delete"), systemImage: "trash")
                        }
                        if !entry.isDirectory {
                            Button {
                                downloadFile(entry, remotePath: fullPath)
                            } label: {
                                Label(L("保存", "Save"), systemImage: "square.and.arrow.down")
                            }
                            .tint(.blue)
                        }
                    }
            }
            .listStyle(.plain)
            .refreshable {
                await refreshAsync()
            }
        }
    }

    private func entryRow(entry: RemoteEntry, fullPath: String) -> some View {
        let iconSpec = iconInfo(for: entry)
        return HStack(spacing: 12) {
            if isSelecting {
                Image(systemName: selectedNames.contains(entry.name) ? "checkmark.circle.fill" : "circle")
                    .foregroundColor(selectedNames.contains(entry.name) ? .accentColor : .secondary)
                    .font(.title3)
            }

            ZStack(alignment: .bottomTrailing) {
                Image(systemName: iconSpec.name)
                    .font(.system(size: 22))
                    .foregroundColor(iconSpec.color)
                    .frame(width: 28, height: 28)
                if entry.linkTarget != nil {
                    Image(systemName: "arrowshape.turn.up.right.fill")
                        .font(.system(size: 9))
                        .padding(2)
                        .background(.ultraThinMaterial, in: Circle())
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(entry.name)
                    .font(.body)
                    .lineLimit(1)

                HStack(spacing: 6) {
                    if let searchPath = entry.fullPath {
                        Text(searchPath)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    } else {
                        if let linkTarget = entry.linkTarget {
                            Text("→ \(linkTarget)")
                                .lineLimit(1)
                                .truncationMode(.middle)
                        } else if entry.isDirectory {
                            Text(L("文件夹", "Folder"))
                        } else {
                            Text(ByteCountFormatter.string(fromByteCount: entry.size, countStyle: .file))
                        }

                        if let date = entry.modifiedAt {
                            Text("·")
                            Text(date.formatted(.dateTime.month(.twoDigits).day(.twoDigits).hour(.twoDigits(defaultDigits: .twoDigits)).minute(.twoDigits)))
                        }

                        if let perms = entry.permissions {
                            Text("·")
                            Text(perms)
                                .font(.caption2.monospaced())
                        }
                    }
                }
                .font(.caption)
                .foregroundColor(.secondary)
                .lineLimit(1)
            }

            Spacer(minLength: 4)

            if !isSelecting {
                Menu {
                    entryActionMenuItems(entry: entry, fullPath: fullPath)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.secondary)
                        .frame(width: 30, height: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private func entryActionMenuItems(entry: RemoteEntry, fullPath: String) -> some View {
        if entry.isDirectory {
            Button {
                navigateToPath(fullPath)
            } label: {
                Label(L("打开文件夹", "Open Folder"), systemImage: "folder")
            }
        } else {
            Button {
                openPreviewOrDownload(entry, remotePath: fullPath)
            } label: {
                Label(L("预览 / 打开", "Preview / Open"), systemImage: "eye")
            }
            if isLikelyTextFile(entry.name) && entry.size <= 512 * 1024 {
                Button {
                    openTextEditor(entry, remotePath: fullPath)
                } label: {
                    Label(L("编辑文本", "Edit as Text"), systemImage: "doc.text")
                }
            }
            Button {
                downloadFile(entry, remotePath: fullPath)
            } label: {
                Label(L("保存 / 分享", "Save / Share"), systemImage: "square.and.arrow.down")
            }
        }

        Divider()

        Button {
            clipboard = FileClipboard(op: .copy, items: [(fullPath, entry.name, entry.isDirectory)])
        } label: {
            Label(L("复制", "Copy"), systemImage: "doc.on.doc")
        }

        Button {
            clipboard = FileClipboard(op: .move, items: [(fullPath, entry.name, entry.isDirectory)])
        } label: {
            Label(L("移动 / 剪切", "Move / Cut"), systemImage: "scissors")
        }

        Button {
            renameTarget = entry
            renameText = entry.name
        } label: {
            Label(L("重命名", "Rename"), systemImage: "pencil")
        }

        Button {
            chmodEntry = (entry, fullPath)
        } label: {
            Label(L("修改权限 (chmod)", "Permissions"), systemImage: "lock.shield")
        }

        Divider()

        Button {
            UIPasteboard.general.string = fullPath
            statusMessage = L("已复制路径：\(fullPath)", "Copied path: \(fullPath)")
        } label: {
            Label(L("复制路径", "Copy Path"), systemImage: "link")
        }

        Button {
            detailEntry = (entry, fullPath)
        } label: {
            Label(L("属性详情", "Details"), systemImage: "info.circle")
        }

        Divider()

        Button(role: .destructive) {
            deleteConfirmItems = [entry]
        } label: {
            Label(L("删除", "Delete"), systemImage: "trash")
        }
    }

    // MARK: - Bottom Common Toolbar

    private var bottomToolbar: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 4) {
                if isSelecting {
                    let allSelected = !displayedEntries.isEmpty && displayedEntries.allSatisfy { selectedNames.contains($0.name) }
                    toolbarItemButton(
                        icon: allSelected ? "checklist.unchecked" : "checklist.checked",
                        title: allSelected ? L("全不选", "None") : L("全选", "All")
                    ) {
                        if allSelected {
                            selectedNames.removeAll()
                        } else {
                            selectedNames = Set(displayedEntries.map(\.name))
                        }
                    }

                    toolbarItemButton(icon: "doc.on.doc", title: L("复制", "Copy"), disabled: selectedNames.isEmpty) {
                        stageSelectionToClipboard(.copy)
                    }

                    toolbarItemButton(icon: "scissors", title: L("移动", "Move"), disabled: selectedNames.isEmpty) {
                        stageSelectionToClipboard(.move)
                    }

                    toolbarItemButton(icon: "square.and.arrow.down", title: L("保存", "Save"), disabled: selectedNames.isEmpty) {
                        batchDownload()
                    }

                    toolbarItemButton(icon: "trash", title: L("删除", "Delete"), tint: .red, disabled: selectedNames.isEmpty) {
                        deleteConfirmItems = displayedEntries.filter { selectedNames.contains($0.name) }
                    }

                    toolbarItemButton(icon: "checkmark", title: L("完成", "Done"), tint: .accentColor) {
                        isSelecting = false
                        selectedNames.removeAll()
                    }
                } else {
                    toolbarItemButton(icon: "arrow.turn.up.left", title: L("上一级", "Up"), disabled: currentPath == "/") {
                        navigateUp()
                    }

                    Menu {
                        Button {
                            promptInputText = ""
                            showCreateFolderPrompt = true
                        } label: {
                            Label(L("新建文件夹", "New Folder"), systemImage: "folder.badge.plus")
                        }
                        Button {
                            promptInputText = ""
                            showCreateFilePrompt = true
                        } label: {
                            Label(L("新建文件", "New File"), systemImage: "doc.badge.plus")
                        }
                    } label: {
                        toolbarItemLabel(icon: "folder.badge.plus", title: L("新建", "New"))
                    }
                    .buttonStyle(.plain)

                    toolbarItemButton(icon: "square.and.arrow.up", title: L("上传", "Upload")) {
                        showUploadPicker = true
                    }

                    toolbarItemButton(
                        icon: clipboard != nil ? "doc.on.clipboard.fill" : "doc.on.clipboard",
                        title: clipboard.map { L("粘贴(\($0.items.count))", "Paste(\($0.items.count))") } ?? L("粘贴", "Paste"),
                        tint: clipboard != nil ? .accentColor : .primary,
                        disabled: clipboard == nil
                    ) {
                        pasteClipboard()
                    }

                    toolbarItemButton(icon: "checkmark.circle", title: L("多选", "Select"), disabled: displayedEntries.isEmpty) {
                        isSelecting = true
                        selectedNames.removeAll()
                    }

                    toolbarItemButton(icon: "arrow.clockwise", title: L("刷新", "Refresh")) {
                        dirCache.removeValue(forKey: currentPath)
                        loadFiles()
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .glassEffect(.regular, in: .capsule)
            .shadow(color: .black.opacity(0.16), radius: 14, y: 4)
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
    }

    private func toolbarItemButton(
        icon: String,
        title: String,
        tint: Color = .primary,
        disabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            toolbarItemLabel(icon: icon, title: title, tint: disabled ? .secondary.opacity(0.45) : tint)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }

    private func toolbarItemLabel(icon: String, title: String, tint: Color = .primary) -> some View {
        VStack(spacing: 3) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .medium))
            Text(title)
                .font(.system(size: 10, weight: .medium))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .foregroundColor(tint)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    // MARK: - Actions & Networking

    private func probeRootAndLoad(forceReload: Bool = false) {
        isProbingRoot = true
        DispatchQueue.global(qos: .userInitiated).async {
            let detected = DeviceOperations(device: device).probeRootAccess()
            Task { @MainActor in
                isProbingRoot = false
                rootMode = detected
                if detected.isRoot {
                    useRoot = true
                    showHiddenFiles = true
                }
                if forceReload {
                    dirCache.removeAll()
                }
                loadFiles()
            }
        }
    }

    private func handleRowTap(entry: RemoteEntry, fullPath: String) {
        if isSelecting {
            toggleSelection(entry.name)
        } else if entry.isDirectory {
            navigateToPath(fullPath)
        } else if isLikelyTextFile(entry.name) && entry.size <= 512 * 1024 {
            openTextEditor(entry, remotePath: fullPath)
        } else {
            openPreviewOrDownload(entry, remotePath: fullPath)
        }
    }

    private func navigateToPath(_ rawPath: String) {
        var clean = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.isEmpty { clean = "/" }
        if clean.count > 1 && clean.hasSuffix("/") {
            clean.removeLast()
        }
        deepSearchResults = nil
        searchText = ""
        currentPath = clean
        loadFiles()
    }

    private func navigateUp() {
        guard currentPath != "/" else { return }
        let parent = (currentPath as NSString).deletingLastPathComponent
        navigateToPath(parent.isEmpty ? "/" : parent)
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
        let rootOn = effectiveUseRoot
        let modeSnapshot = rootMode
        if let cached = dirCache[path] {
            entries = cached
            isLoading = false
        } else {
            entries = []
            isLoading = true
        }
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let ops = DeviceOperations(device: device)
                let list = try ops.listFiles(path: path, useRoot: rootOn, rootMode: modeSnapshot)
                let df = ops.storageSummary(path: path, useRoot: rootOn, rootMode: modeSnapshot)
                Task { @MainActor in
                    dirCache[path] = list
                    if currentPath == path {
                        entries = list
                        storageText = df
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

    private func refreshAsync() async {
        dirCache.removeValue(forKey: currentPath)
        await withCheckedContinuation { continuation in
            let path = currentPath
            let rootOn = effectiveUseRoot
            let modeSnapshot = rootMode
            DispatchQueue.global(qos: .userInitiated).async {
                let ops = DeviceOperations(device: device)
                let result = Result { try ops.listFiles(path: path, useRoot: rootOn, rootMode: modeSnapshot) }
                let df = ops.storageSummary(path: path, useRoot: rootOn, rootMode: modeSnapshot)
                Task { @MainActor in
                    if case .success(let list) = result {
                        dirCache[path] = list
                        if currentPath == path {
                            entries = list
                            storageText = df
                        }
                    }
                    continuation.resume()
                }
            }
        }
    }

    private func runDeepSearch() {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        let base = currentPath
        let rootOn = effectiveUseRoot
        let modeSnapshot = rootMode
        isDeepSearching = true
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let results = try DeviceOperations(device: device).searchFiles(in: base, query: q, useRoot: rootOn, rootMode: modeSnapshot)
                Task { @MainActor in
                    isDeepSearching = false
                    deepSearchResults = results
                }
            } catch {
                Task { @MainActor in
                    isDeepSearching = false
                    statusMessage = "\(L("搜索失败", "Search failed")): \(error.localizedDescription)"
                }
            }
        }
    }

    private func openTextEditor(_ entry: RemoteEntry, remotePath: String) {
        isLoading = true
        let rootOn = effectiveUseRoot
        let modeSnapshot = rootMode
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let data = try DeviceOperations(device: device).pullFile(path: remotePath, limit: 512 * 1024, useRoot: rootOn, rootMode: modeSnapshot)
                guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .ascii) else {
                    Task { @MainActor in
                        isLoading = false
                        openPreviewOrDownload(entry, remotePath: remotePath)
                    }
                    return
                }
                Task { @MainActor in
                    isLoading = false
                    textEditorItem = RemoteTextEditorItem(remotePath: remotePath, fileName: entry.name, initialText: text)
                }
            } catch {
                Task { @MainActor in
                    isLoading = false
                    statusMessage = "\(L("读取失败", "Read failed")): \(error.localizedDescription)"
                }
            }
        }
    }

    private func saveEditedText(remotePath: String, content: String, completion: @escaping (Result<Void, Error>) -> Void) {
        let data = Data(content.utf8)
        let rootOn = effectiveUseRoot
        let modeSnapshot = rootMode
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try DeviceOperations(device: device).pushFile(data: data, remotePath: remotePath, useRoot: rootOn, rootMode: modeSnapshot)
                Task { @MainActor in
                    dirCache.removeValue(forKey: currentPath)
                    loadFiles()
                    completion(.success(()))
                }
            } catch {
                Task { @MainActor in
                    completion(.failure(error))
                }
            }
        }
    }

    private func openPreviewOrDownload(_ entry: RemoteEntry, remotePath: String) {
        let previewLimit: Int64 = 128 * 1024 * 1024
        if entry.size > previewLimit {
            statusMessage = L("预览限 128 MB，请保存后打开。", "Preview limit is 128 MB; save to open.")
            return
        }
        isLoading = true
        let rootOn = effectiveUseRoot
        let modeSnapshot = rootMode
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let data = try DeviceOperations(device: device).pullFile(path: remotePath, limit: previewLimit, useRoot: rootOn, rootMode: modeSnapshot)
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
                    statusMessage = "\(L("读取失败", "Download failed")): \(error.localizedDescription)"
                }
            }
        }
    }

    private func downloadFile(_ entry: RemoteEntry, remotePath: String) {
        isLoading = true
        let rootOn = effectiveUseRoot
        let modeSnapshot = rootMode
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let data = try DeviceOperations(device: device).pullFile(path: remotePath, useRoot: rootOn, rootMode: modeSnapshot)
                let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(entry.name)
                try data.write(to: tmp, options: .atomic)
                Task { @MainActor in
                    isLoading = false
                    shareFileURLs = [tmp]
                }
            } catch {
                Task { @MainActor in
                    isLoading = false
                    statusMessage = "\(L("下载失败", "Download failed")): \(error.localizedDescription)"
                }
            }
        }
    }

    private func batchDownload() {
        let targets = displayedEntries.filter { selectedNames.contains($0.name) && !$0.isDirectory }
        guard !targets.isEmpty else {
            statusMessage = L("请至少选择一个文件（暂不支持直接导出文件夹）", "Select at least one file")
            return
        }
        isLoading = true
        let base = currentPath
        let rootOn = effectiveUseRoot
        let modeSnapshot = rootMode
        DispatchQueue.global(qos: .userInitiated).async {
            var urls: [URL] = []
            for entry in targets {
                let remotePath = entry.fullPath ?? joinPath(base, entry.name)
                if let data = try? DeviceOperations(device: device).pullFile(path: remotePath, useRoot: rootOn, rootMode: modeSnapshot) {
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

    private func stageSelectionToClipboard(_ op: FileClipboardOp) {
        let base = currentPath
        let items = displayedEntries
            .filter { selectedNames.contains($0.name) }
            .map { (path: $0.fullPath ?? joinPath(base, $0.name), name: $0.name, isDirectory: $0.isDirectory) }
        guard !items.isEmpty else { return }
        clipboard = FileClipboard(op: op, items: items)
        isSelecting = false
        selectedNames.removeAll()
    }

    private func pasteClipboard() {
        guard let clip = clipboard, !clip.items.isEmpty else { return }
        let destDir = currentPath
        let rootOn = effectiveUseRoot
        let modeSnapshot = rootMode
        isLoading = true
        DispatchQueue.global(qos: .userInitiated).async {
            let ops = DeviceOperations(device: device)
            var okCount = 0
            var lastError: Error?
            for item in clip.items {
                let dst = joinPath(destDir, item.name)
                if dst == item.path {
                    okCount += 1
                    continue
                }
                do {
                    if clip.op == .copy {
                        try ops.copyItem(from: item.path, to: dst, isDirectory: item.isDirectory, useRoot: rootOn, rootMode: modeSnapshot)
                    } else {
                        try ops.moveItem(from: item.path, to: dst, isDirectory: item.isDirectory, useRoot: rootOn, rootMode: modeSnapshot)
                    }
                    okCount += 1
                } catch {
                    lastError = error
                }
            }
            Task { @MainActor in
                isLoading = false
                if clip.op == .move && okCount == clip.items.count {
                    clipboard = nil
                } else if clip.op == .copy && okCount > 0 {
                    clipboard = nil
                }
                dirCache.removeAll()
                loadFiles()
                if let lastError, okCount < clip.items.count {
                    statusMessage = L("部分完成（\(okCount)/\(clip.items.count)）：\(lastError.localizedDescription)", "Partial (\(okCount)/\(clip.items.count)): \(lastError.localizedDescription)")
                }
            }
        }
    }

    private func createDirectory(name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, !clean.contains("/") else { return }
        let targetPath = joinPath(currentPath, clean)
        let rootOn = effectiveUseRoot
        let modeSnapshot = rootMode
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try DeviceOperations(device: device).createDirectory(path: targetPath, useRoot: rootOn, rootMode: modeSnapshot)
                Task { @MainActor in
                    dirCache.removeValue(forKey: currentPath)
                    loadFiles()
                }
            } catch {
                Task { @MainActor in
                    statusMessage = "\(L("创建失败", "Create failed")): \(error.localizedDescription)"
                }
            }
        }
    }

    private func createEmptyFile(name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, !clean.contains("/") else { return }
        let targetPath = joinPath(currentPath, clean)
        let rootOn = effectiveUseRoot
        let modeSnapshot = rootMode
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try DeviceOperations(device: device).createEmptyFile(path: targetPath, useRoot: rootOn, rootMode: modeSnapshot)
                Task { @MainActor in
                    dirCache.removeValue(forKey: currentPath)
                    loadFiles()
                }
            } catch {
                Task { @MainActor in
                    statusMessage = "\(L("创建失败", "Create failed")): \(error.localizedDescription)"
                }
            }
        }
    }

    private func performRename(entry: RemoteEntry, newName: String) {
        let clean = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, !clean.contains("/"), clean != entry.name else { return }
        let src = entry.fullPath ?? joinPath(currentPath, entry.name)
        let parent = (src as NSString).deletingLastPathComponent
        let dst = joinPath(parent.isEmpty ? "/" : parent, clean)
        let rootOn = effectiveUseRoot
        let modeSnapshot = rootMode
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try DeviceOperations(device: device).moveItem(from: src, to: dst, isDirectory: entry.isDirectory, useRoot: rootOn, rootMode: modeSnapshot)
                Task { @MainActor in
                    dirCache.removeAll()
                    loadFiles()
                }
            } catch {
                Task { @MainActor in
                    statusMessage = "\(L("重命名失败", "Rename failed")): \(error.localizedDescription)"
                }
            }
        }
    }

    private func performChmod(path: String, mode: String) {
        let rootOn = effectiveUseRoot
        let modeSnapshot = rootMode
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try DeviceOperations(device: device).chmodItem(path: path, octalMode: mode, useRoot: rootOn, rootMode: modeSnapshot)
                Task { @MainActor in
                    dirCache.removeValue(forKey: currentPath)
                    loadFiles()
                }
            } catch {
                Task { @MainActor in
                    statusMessage = "\(L("修改权限失败", "chmod failed")): \(error.localizedDescription)"
                }
            }
        }
    }

    private func performDelete(entries targets: [RemoteEntry]) {
        guard !targets.isEmpty else { return }
        isLoading = true
        let base = currentPath
        let rootOn = effectiveUseRoot
        let modeSnapshot = rootMode
        DispatchQueue.global(qos: .userInitiated).async {
            var deleted = 0
            var lastErr: Error?
            for entry in targets {
                let path = entry.fullPath ?? joinPath(base, entry.name)
                do {
                    try DeviceOperations(device: device).deleteFile(path: path, useRoot: rootOn, rootMode: modeSnapshot)
                    deleted += 1
                } catch {
                    lastErr = error
                }
            }
            Task { @MainActor in
                isSelecting = false
                selectedNames.removeAll()
                dirCache.removeValue(forKey: base)
                loadFiles()
                if let lastErr, deleted < targets.count {
                    statusMessage = L("已删除 \(deleted)/\(targets.count) 项：\(lastErr.localizedDescription)", "Deleted \(deleted)/\(targets.count): \(lastErr.localizedDescription)")
                } else if targets.count > 1 {
                    statusMessage = L("已删除 \(deleted) 项", "Deleted \(deleted) items")
                }
            }
        }
    }

    private func uploadFiles(urls: [URL]) {
        guard !urls.isEmpty else { return }
        let destDir = currentPath
        let rootOn = effectiveUseRoot
        let modeSnapshot = rootMode
        let token = TransferToken()
        uploadToken = token
        uploadProgress = 0

        DispatchQueue.global(qos: .userInitiated).async {
            var uploaded = 0
            var lastError: Error?
            for (index, url) in urls.enumerated() {
                if token.isCancelled { break }
                let scoped = url.startAccessingSecurityScopedResource()
                let data = try? Data(contentsOf: url)
                if scoped { url.stopAccessingSecurityScopedResource() }
                guard let data else {
                    lastError = SocketError.readFailed(L("无法读取 \(url.lastPathComponent)", "Cannot read \(url.lastPathComponent)"))
                    continue
                }
                let fileName = url.lastPathComponent
                let remotePath = joinPath(destDir, fileName)
                let label = urls.count > 1 ? "(\(index + 1)/\(urls.count)) \(fileName)" : fileName
                Task { @MainActor in
                    uploadingName = label
                    uploadProgress = 0
                }
                do {
                    try DeviceOperations(device: device).pushFile(
                        data: data,
                        remotePath: remotePath,
                        token: token,
                        useRoot: rootOn,
                        rootMode: modeSnapshot
                    ) { pct in
                        Task { @MainActor in uploadProgress = pct }
                    }
                    uploaded += 1
                } catch {
                    lastError = error
                    if token.isCancelled { break }
                }
            }
            Task { @MainActor in
                uploadingName = nil
                uploadToken = nil
                dirCache.removeValue(forKey: destDir)
                loadFiles()
                if token.isCancelled {
                    statusMessage = L("已取消上传", "Upload cancelled")
                } else if let lastError, uploaded < urls.count {
                    statusMessage = L("上传完成 \(uploaded)/\(urls.count)：\(lastError.localizedDescription)", "Uploaded \(uploaded)/\(urls.count): \(lastError.localizedDescription)")
                } else {
                    statusMessage = L("已上传 \(uploaded) 个文件到 \(destDir)", "Uploaded \(uploaded) file(s) to \(destDir)")
                }
            }
        }
    }

    // MARK: - Helpers

    private func isLikelyTextFile(_ name: String) -> Bool {
        let ext = (name as NSString).pathExtension.lowercased()
        let textExts: Set<String> = [
            "txt", "log", "json", "xml", "conf", "cfg", "ini", "prop",
            "sh", "yaml", "yml", "md", "csv", "rc", "properties", "env", "js", "py"
        ]
        return textExts.contains(ext)
    }

    private func iconInfo(for entry: RemoteEntry) -> (name: String, color: Color) {
        if entry.isDirectory {
            return ("folder.fill", .blue)
        }
        let ext = (entry.name as NSString).pathExtension.lowercased()
        switch ext {
        case "jpg", "jpeg", "png", "gif", "webp", "heic", "bmp":
            return ("photo.fill", .purple)
        case "mp4", "mov", "mkv", "avi", "webm", "ts":
            return ("film.fill", .indigo)
        case "mp3", "aac", "wav", "flac", "ogg", "m4a":
            return ("music.note", .orange)
        case "apk", "xapk":
            return ("app.badge.fill", .green)
        case "zip", "rar", "7z", "tar", "gz", "xz":
            return ("archivebox.fill", .brown)
        case "txt", "log", "json", "xml", "conf", "prop", "sh", "ini", "cfg", "yaml", "yml", "md":
            return ("doc.text.fill", .teal)
        case "pdf":
            return ("doc.richtext.fill", .red)
        default:
            return ("doc.fill", .secondary)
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
    let allowsMultiple: Bool
    let onPickMultiple: ([URL]) -> Void

    init(onPick: @escaping (URL) -> Void) {
        self.allowsMultiple = false
        self.onPickMultiple = { urls in
            if let first = urls.first { onPick(first) }
        }
    }

    init(allowsMultiple: Bool, onPickMultiple: @escaping ([URL]) -> Void) {
        self.allowsMultiple = allowsMultiple
        self.onPickMultiple = onPickMultiple
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
        picker.allowsMultipleSelection = allowsMultiple
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onPickMultiple: onPickMultiple) }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPickMultiple: ([URL]) -> Void
        init(onPickMultiple: @escaping ([URL]) -> Void) { self.onPickMultiple = onPickMultiple }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            if !urls.isEmpty { onPickMultiple(urls) }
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
