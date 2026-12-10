import SwiftUI

struct RemoteTextEditorItem: Identifiable {
    let id = UUID()
    let remotePath: String
    let fileName: String
    let initialText: String
}

struct RemoteTextEditorSheet: View {
    let item: RemoteTextEditorItem
    let canWriteWithRoot: Bool
    let onSave: (String, @escaping (Result<Void, Error>) -> Void) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var isSaving = false
    @State private var errorText: String?
    @State private var copiedTip = false

    init(
        item: RemoteTextEditorItem,
        canWriteWithRoot: Bool,
        onSave: @escaping (String, @escaping (Result<Void, Error>) -> Void) -> Void
    ) {
        self.item = item
        self.canWriteWithRoot = canWriteWithRoot
        self.onSave = onSave
        _text = State(initialValue: item.initialText)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Text(item.remotePath)
                        .font(.caption.monospaced())
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    if canWriteWithRoot {
                        Text("Root")
                            .font(.caption2.weight(.semibold))
                            .foregroundColor(.green)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.green.opacity(0.14), in: Capsule())
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(Color.secondary.opacity(0.08))

                TextEditor(text: $text)
                    .font(.system(.callout, design: .monospaced))
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .padding(.horizontal, 8)
            }
            .navigationTitle(item.fileName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("关闭", "Close")) { dismiss() }
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    Button {
                        UIPasteboard.general.string = text
                        copiedTip = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                            copiedTip = false
                        }
                    } label: {
                        Image(systemName: copiedTip ? "checkmark" : "doc.on.doc")
                    }

                    Button {
                        isSaving = true
                        onSave(text) { result in
                            isSaving = false
                            switch result {
                            case .success:
                                dismiss()
                            case .failure(let err):
                                errorText = err.localizedDescription
                            }
                        }
                    } label: {
                        if isSaving {
                            ProgressView()
                        } else {
                            Text(L("保存", "Save"))
                                .fontWeight(.semibold)
                        }
                    }
                    .disabled(isSaving || text == item.initialText)
                }
            }
            .alert(L("保存失败", "Save Failed"), isPresented: Binding(
                get: { errorText != nil },
                set: { if !$0 { errorText = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorText ?? "")
            }
        }
    }
}

struct RemoteEntryDetailSheet: View {
    let entry: RemoteEntry
    let fullPath: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section(L("基本信息", "General")) {
                    detailRow(L("名称", "Name"), entry.name)
                    detailRow(L("类型", "Type"), entry.linkTarget != nil
                              ? (entry.isDirectory ? L("符号链接 (目录)", "Symlink (Folder)") : L("符号链接 (文件)", "Symlink (File)"))
                              : (entry.isDirectory ? L("文件夹", "Folder") : L("文件", "File")))
                    detailRow(L("完整路径", "Full Path"), fullPath)
                    if let target = entry.linkTarget {
                        detailRow(L("链接目标", "Link Target"), target)
                    }
                    if !entry.isDirectory {
                        detailRow(L("大小", "Size"), "\(ByteCountFormatter.string(fromByteCount: entry.size, countStyle: .file)) (\(entry.size) B)")
                    }
                }

                Section(L("权限与属性", "Permissions & Metadata")) {
                    if let perms = entry.permissions {
                        detailRow(L("权限模式", "Permissions"), perms)
                    }
                    if let owner = entry.owner {
                        detailRow(L("所有者", "Owner"), owner)
                    }
                    if let date = entry.modifiedAt {
                        detailRow(L("修改时间", "Modified"), date.formatted(date: .abbreviated, time: .shortened))
                    }
                }

                Section {
                    Button {
                        UIPasteboard.general.string = fullPath
                        dismiss()
                    } label: {
                        Label(L("复制完整路径", "Copy Full Path"), systemImage: "doc.on.doc")
                    }
                }
            }
            .navigationTitle(L("属性详情", "Details"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("完成", "Done")) { dismiss() }
                }
            }
        }
    }

    private func detailRow(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption)
                .foregroundColor(.secondary)
            Text(value)
                .font(.subheadline.monospaced())
                .textSelection(.enabled)
        }
        .padding(.vertical, 2)
    }
}

struct RemoteChmodSheet: View {
    let entry: RemoteEntry
    let fullPath: String
    let onApply: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var modeText: String = "644"

    private let presets: [(String, String)] = [
        ("644", "rw-r--r-- (常规文件)"),
        ("755", "rwxr-xr-x (可执行/目录)"),
        ("600", "rw------- (私有配置)"),
        ("777", "rwxrwxrwx (完全读写)")
    ]

    var body: some View {
        NavigationStack {
            Form {
                Section(L("目标路径", "Target")) {
                    Text(fullPath)
                        .font(.caption.monospaced())
                        .foregroundColor(.secondary)
                    if let perms = entry.permissions {
                        Text("\(L("当前权限", "Current")): \(perms)")
                            .font(.caption.monospaced())
                    }
                }

                Section(L("八进制权限值", "Octal Mode")) {
                    TextField("644 / 755", text: $modeText)
                        .keyboardType(.numberPad)
                        .font(.headline.monospaced())
                }

                Section(L("常用预设", "Presets")) {
                    ForEach(presets, id: \.0) { code, desc in
                        Button {
                            modeText = code
                        } label: {
                            HStack {
                                Text(code)
                                    .font(.headline.monospaced())
                                    .foregroundColor(.primary)
                                Text(desc)
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                Spacer()
                                if modeText == code {
                                    Image(systemName: "checkmark")
                                        .foregroundColor(.accentColor)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle(L("修改权限 (chmod)", "Permissions (chmod)"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("取消", "Cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("应用", "Apply")) {
                        onApply(modeText)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }
}

struct RemoteRootInfoSheet: View {
    let rootMode: RootAccessMode
    @Binding var useRoot: Bool
    let isProbing: Bool
    let onReprobe: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 12) {
                        Image(systemName: rootMode.isRoot ? "checkmark.shield.fill" : "shield.slash")
                            .font(.title2)
                            .foregroundColor(rootMode.isRoot ? .green : .secondary)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(rootStatusTitle)
                                .font(.headline)
                            Text(rootStatusSubtitle)
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                    .padding(.vertical, 4)

                    if rootMode.isRoot {
                        Toggle(isOn: $useRoot) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(L("启用 Root 文件管理", "Use Root File Access"))
                                Text(L("开启后可读写 /data、/system 等受保护目录，并展示完整权限与日期", "Read/write /data, /system and show full metadata"))
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                }

                Section {
                    Button {
                        onReprobe()
                    } label: {
                        HStack {
                            Label(L("重新探测 Root 权限", "Re-probe Root Access"), systemImage: "arrow.clockwise")
                            Spacer()
                            if isProbing {
                                ProgressView()
                            }
                        }
                    }
                    .disabled(isProbing)
                } footer: {
                    Text(L(
                        "探测逻辑：优先通过 ADB 检测 uid=0（adb root）或 su -c / su 0（Magisk / KernelSU）；若仅连接了 OpCore 通道，则会测试特权服务对 /data 目录的访问能力。",
                        "Probes uid=0 or su -c / su 0 over ADB; if OpCore-only, tests privileged /data access."
                    ))
                }
            }
            .navigationTitle(L("权限与 Root 探测", "Privilege & Root"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("完成", "Done")) { dismiss() }
                }
            }
        }
    }

    private var rootStatusTitle: String {
        switch rootMode {
        case .directUid0: return L("已获取 Root（ADB uid=0）", "Rooted (ADB uid=0)")
        case .suDashC: return L("已获取 Root（su -c）", "Rooted (su -c)")
        case .suZero: return L("已获取 Root（su 0）", "Rooted (su 0)")
        case .opCorePrivileged: return L("已获取特权访问（OpCore）", "Privileged (OpCore)")
        case .none: return L("未检测到 Root 权限", "Root Not Detected")
        case .unknown: return L("正在探测 Root 权限…", "Probing Root…")
        }
    }

    private var rootStatusSubtitle: String {
        switch rootMode {
        case .directUid0, .suDashC, .suZero:
            return L("支持完整系统目录浏览、提权传输、重命名、移动、复制及 chmod 改权限", "Full system access, root push/pull, move, copy, chmod")
        case .opCorePrivileged:
            return L("当前可通过 OpCore 服务访问系统目录；若需新建/改权限/递归搜索请同时开放 ADB 端口", "Privileged OpCore listing enabled; ADB needed for mkdir/chmod/find")
        case .none:
            return L("当前以普通用户权限浏览；若设备已 Root，请确认在 Magisk/KSU 中授权 Shell 且 ADB 端口可达", "Standard user mode; grant Shell root in Magisk/KSU if rooted")
        case .unknown:
            return L("正在检查设备权限环境…", "Checking privilege capabilities…")
        }
    }
}
