import AppKit
import SwiftUI

@main
struct WeChatDualApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Window("微信双开", id: "main") {
            ContentView()
        }
        .defaultSize(width: 680, height: 460)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {}
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

struct ContentView: View {
    @StateObject private var model = AppModel()

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        sourceSection
                        instanceSection
                        hint
                    }
                    .padding(20)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollContentBackground(.hidden)

                if !model.logText.isEmpty {
                    logPanel
                }
                bottomBar
            }
            .background(Color(nsColor: .windowBackgroundColor))
            .navigationTitle("微信双开")
            .navigationSubtitle("同时登录多个账号")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        Task { await model.refresh() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .help("刷新状态")
                    .keyboardShortcut("r", modifiers: .command)
                    .disabled(model.isBusy)
                }
            }
        }
        .frame(minWidth: 640)
        .task { await model.refresh() }
        .onAppear(perform: presentWindow)
        .alert("提示", isPresented: alertPresented) {
            if model.alertShowsAppManagementButton {
                Button("打开 App 管理设置") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AppBundles") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
            Button("好", role: .cancel) {}
        } message: {
            Text(model.alertMessage ?? "")
        }
        .alert(model.confirm?.title ?? "", isPresented: confirmPresented) {
            confirmButtons
        } message: {
            Text(model.confirm?.message ?? "")
        }
        .sheet(isPresented: $model.showInstall) {
            InstallSheet(model: model)
                .interactiveDismissDisabled(true)
        }
        .sheet(isPresented: $model.showMulti) {
            MultiSheet(model: model)
                .interactiveDismissDisabled(true)
        }
        .sheet(item: $model.editBundleTarget) { target in
            EditBundleSheet(model: model, target: target)
                .interactiveDismissDisabled(true)
        }
        .sheet(item: $model.bundlePrompt) { prompt in
            BundleSheet(prompt: prompt)
                .interactiveDismissDisabled(true)
        }
    }

    private var alertPresented: Binding<Bool> {
        Binding(
            get: { model.alertMessage != nil },
            set: {
                if !$0 {
                    model.alertMessage = nil
                    model.alertShowsAppManagementButton = false
                }
            }
        )
    }

    private var confirmPresented: Binding<Bool> {
        Binding(
            get: { model.confirm != nil },
            set: { if !$0 { model.confirm = nil } }
        )
    }

    @ViewBuilder
    private var confirmButtons: some View {
        if model.confirm?.destructive == true {
            Button(model.confirm?.confirmTitle ?? "确认", role: .destructive) { runConfirm() }
        } else {
            Button(model.confirm?.confirmTitle ?? "确认") { runConfirm() }
        }
        Button("取消", role: .cancel) {}
    }

    private func runConfirm() {
        let action = model.confirm?.action
        model.confirm = nil
        action?()
    }

    private func presentWindow() {
        NSApp.activate()
        DispatchQueue.main.async {
            guard let window = NSApp.mainWindow ?? NSApp.windows.first(where: { $0.isVisible }) else { return }
            let content = window.contentRect(forFrameRect: window.frame)
            if content.height < 440 || content.height > 520 {
                window.setContentSize(NSSize(width: max(content.width, 680), height: 460))
            }
        }
    }

    private var sourceSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel("原版")
            SourceCard(model: model)
        }
    }

    private var instanceSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel("双开实例")
            if !model.hasLoaded {
                LoadingCard()
            } else if model.instances.isEmpty {
                EmptyInstancesCard(model: model)
            } else {
                VStack(spacing: 10) {
                    ForEach(model.instances) { item in
                        InstanceCard(model: model, item: item)
                    }
                }
            }
        }
    }

    private var hint: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("微信更新后，双开图标可能会打开原版。选中对应副本，点「修复」。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                Text("个人主页：")
                Link("https://me.yayalu.top", destination: URL(string: "https://me.yayalu.top")!)
                Text("·")
                Text("微信：hellogeekv")
                    .textSelection(.enabled)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    private var logPanel: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("操作记录")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            ScrollViewReader { proxy in
                ScrollView {
                    Text(model.logText)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding(10)
                    Color.clear.frame(height: 1).id("log-end")
                }
                .frame(maxHeight: 88)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .onChange(of: model.logText) { _, _ in
                    proxy.scrollTo("log-end", anchor: .bottom)
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 8)
    }

    private var bottomBar: some View {
        HStack(spacing: 8) {
            if model.isBusy {
                ProgressView().controlSize(.small)
                Text(model.busyText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            if model.installBlockReason == nil {
                Button("安装双开") { Task { await model.prepareInstall() } }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.isBusy || !model.hasLoaded)
                    .help("复制微信并改成独立的 Bundle ID")
            }

            Button("进阶更多") { Task { await model.prepareMulti() } }
                .disabled(model.isBusy || !model.hasLoaded || !model.sourceInstalled)
                .help("安装更多实例，仅供学习调试")

            Spacer(minLength: 12)

            if model.hasStale {
                Button("清理残留") { model.confirmCleanup() }
                    .disabled(model.isBusy)
            }

            if !model.isBusy {
                Text(model.logText.isEmpty ? "配置在 ~/.wechat-dual.conf" : statusTail)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    private var statusTail: String {
        model.logText.split(separator: "\n").last.map(String.init) ?? ""
    }
}

private struct SectionLabel: View {
    var title: String

    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
    }
}

private struct AppIcon: View {
    var path: String
    var size: CGFloat = 48

    var body: some View {
        Image(nsImage: icon)
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
    }

    private var icon: NSImage {
        let image = NSWorkspace.shared.icon(forFile: path)
        image.size = NSSize(width: 128, height: 128)
        return image
    }
}

private struct CardSurface: ViewModifier {
    var selected: Bool = false

    func body(content: Content) -> some View {
        content
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.08), lineWidth: selected ? 1.5 : 1)
            )
    }
}

private extension View {
    func cardSurface(selected: Bool = false) -> some View {
        modifier(CardSurface(selected: selected))
    }
}

private struct SourceCard: View {
    @ObservedObject var model: AppModel

    var body: some View {
        HStack(spacing: 12) {
            AppIcon(path: Engine.srcApp)
            VStack(alignment: .leading, spacing: 3) {
                Text("WeChat.app")
                    .font(.body.weight(.semibold))
                if model.sourceInstalled {
                    Text("v\(model.sourceVersion)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("Bundle ID: \(model.sourceBundleID.isEmpty ? "未知" : model.sourceBundleID)")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                } else {
                    Text(model.sourceSubtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            if model.sourceInstalled {
                Button("打开") {
                    Task { await model.open(path: Engine.srcApp) }
                }
                .disabled(model.isBusy)
            } else {
                StatusBadge(title: "未安装", level: .bad)
            }
        }
        .cardSurface()
    }
}

private struct InstanceCard: View {
    @ObservedObject var model: AppModel
    let item: InstanceRow

    private var selected: Bool { model.selectedName == item.name }
    private var needsRepair: Bool { item.installed && item.level != .ok }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                if item.installed {
                    AppIcon(path: Engine.appPath(item.name))
                } else {
                    Image(systemName: "app.dashed")
                        .font(.system(size: 28))
                        .foregroundStyle(.secondary)
                        .frame(width: 48, height: 48)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text("\(item.name).app")
                        .font(.body.weight(.semibold))
                    if item.installed {
                        Text("v\(item.version)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text("Bundle ID: \(item.displayID)")
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                        if !item.expectedBundleID.isEmpty, item.currentBundleID != item.expectedBundleID {
                            Text("应为 \(item.expectedBundleID)")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                    } else {
                        Text("应用已不在「应用程序」中")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer(minLength: 8)
                StatusBadge(title: item.badge, level: item.level)
            }

            if selected {
                Divider()
                HStack(spacing: 8) {
                    if item.installed {
                        if needsRepair {
                            Button("修复") { Task { await model.repair(item.name) } }
                                .buttonStyle(.borderedProminent)
                                .disabled(model.isBusy)
                            Button("打开") { Task { await model.open(path: Engine.appPath(item.name)) } }
                                .disabled(model.isBusy)
                        } else {
                            Button("打开") { Task { await model.open(path: Engine.appPath(item.name)) } }
                                .buttonStyle(.borderedProminent)
                                .disabled(model.isBusy)
                            Button("修复") { Task { await model.repair(item.name) } }
                                .disabled(model.isBusy)
                        }
                        Button("修改 Bundle ID") { Task { await model.prepareEditBundle(item) } }
                            .disabled(model.isBusy)
                        Button {
                            Task { await model.reveal(item.name) }
                        } label: {
                            Image(systemName: "folder")
                        }
                        .help("在 Finder 中显示")
                        .disabled(model.isBusy)
                        Spacer(minLength: 8)
                        Button("卸载", role: .destructive) { model.confirmUninstall(item.name) }
                            .disabled(model.isBusy)
                    } else {
                        Button("清除记录") { model.confirmRemove(item.name) }
                            .disabled(model.isBusy)
                        Spacer()
                    }
                }
            }
        }
        .cardSurface(selected: selected)
        .contentShape(Rectangle())
        .onTapGesture { model.selectedName = item.name }
        .contextMenu { rowMenu }
        .animation(.easeOut(duration: 0.15), value: selected)
    }

    @ViewBuilder
    private var rowMenu: some View {
        if item.installed {
            Button("打开") { Task { await model.open(path: Engine.appPath(item.name)) } }
            Button("在 Finder 中显示") { Task { await model.reveal(item.name) } }
            Divider()
            Button("修复") { Task { await model.repair(item.name) } }
            Button("修改 Bundle ID") { Task { await model.prepareEditBundle(item) } }
            Button("卸载", role: .destructive) { model.confirmUninstall(item.name) }
        } else {
            Button("清除记录") { model.confirmRemove(item.name) }
        }
    }
}

private struct EmptyInstancesCard: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("还没有双开微信")
                .font(.body.weight(.semibold))
            Text("复制一份微信并改掉 Bundle ID，就可以和原版同时登录。")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if model.installBlockReason == nil {
                Button("安装双开") { Task { await model.prepareInstall() } }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.isBusy)
            } else if let reason = model.installBlockReason, reason != "正在读取状态…" {
                Text(reason)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .cardSurface()
    }
}

private struct LoadingCard: View {
    var body: some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text("正在读取状态…")
                .foregroundStyle(.secondary)
        }
        .cardSurface()
    }
}

private struct StatusBadge: View {
    var title: String
    var level: InstanceRow.Level

    var body: some View {
        Text(title)
            .font(.caption.weight(.medium))
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.12), in: Capsule())
    }

    private var color: Color {
        switch level {
        case .ok: return .green
        case .warn: return .orange
        case .bad: return .red
        }
    }
}

private struct MultiSheet: View {
    @ObservedObject var model: AppModel
    @FocusState private var nameFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(model.multiConfirmOverwrite ? "覆盖已有实例" : "进阶更多")
                .font(.title3.weight(.semibold))

            if model.multiConfirmOverwrite {
                Text("「\(model.pendingName).app」已经存在。覆盖会删掉现有应用，再重新复制一份微信。")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(model.pendingBundle)
                    .font(.system(.callout, design: .monospaced))
                    .textSelection(.enabled)
                HStack {
                    Button("返回") { model.multiConfirmOverwrite = false }
                        .keyboardShortcut(.cancelAction)
                    Spacer()
                    Button("覆盖并安装") { model.confirmMultiOverwrite() }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                }
            } else {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .padding(.top, 2)
                    Text(Engine.multiDisclaimer)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                VStack(alignment: .leading, spacing: 6) {
                    Text("应用名称")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    TextField("wc1", text: $model.multiName)
                        .textFieldStyle(.roundedBorder)
                        .focused($nameFocused)
                        .onChange(of: model.multiName) { _, _ in
                            model.onMultiNameChanged()
                        }
                        .onSubmit { Task { await model.submitMulti() } }
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Bundle ID")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        Spacer()
                        if model.multiBundleCustomized {
                            Button("恢复默认") { model.resetMultiBundleID() }
                                .buttonStyle(.link)
                                .font(.caption)
                        }
                    }
                    TextField(Engine.bundlePrefix, text: $model.multiBundleID)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.body, design: .monospaced))
                        .onChange(of: model.multiBundleID) { _, _ in
                            model.onMultiBundleChanged()
                        }
                        .onSubmit { Task { await model.submitMulti() } }
                }

                let plan = model.previewPlan()
                if let error = model.multiError ?? plan.error {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                } else {
                    Text("将安装 \(plan.name).app")
                        .font(.callout.weight(.medium))
                    Text("Bundle ID: \(plan.bundleID)")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }

                HStack {
                    Button("取消", role: .cancel) { model.cancelMulti() }
                        .keyboardShortcut(.cancelAction)
                    Spacer()
                    if model.multiBusy {
                        ProgressView().controlSize(.small)
                    }
                    Button("继续安装") { Task { await model.submitMulti() } }
                        .buttonStyle(.borderedProminent)
                        .disabled(plan.error != nil || model.multiBusy)
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(22)
        .frame(width: 440)
        .onAppear { nameFocused = true }
    }
}

private struct BundleSheet: View {
    let prompt: BundlePrompt

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Bundle ID 不一致")
                .font(.title3.weight(.semibold))
            Text("请选择这个副本要使用的标识符。")
                .foregroundStyle(.secondary)
            if prompt.oldID == Engine.originalBundleID || prompt.newID == Engine.originalBundleID {
                Text("若保留 \(Engine.originalBundleID)，这个副本会和原版微信抢同一个标识符，无法同时打开。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            choiceButton(title: prompt.oldDesc, bundleID: prompt.oldID, primary: true) {
                prompt.resume(prompt.oldID)
            }
            choiceButton(title: prompt.newDesc, bundleID: prompt.newID, primary: false) {
                prompt.resume(prompt.newID)
            }
            HStack {
                Spacer()
                Button("取消", role: .cancel) { prompt.resume(nil) }
            }
        }
        .padding(22)
        .frame(width: 460)
    }

    private func choiceButton(title: String, bundleID: String, primary: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.body.weight(.medium))
                    Text(bundleID)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                if primary {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Color.accentColor)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(primary ? Color.accentColor : Color.primary.opacity(0.08), lineWidth: primary ? 1.5 : 1)
            )
        }
        .buttonStyle(.plain)
    }
}

private struct InstallSheet: View {
    @ObservedObject var model: AppModel
    @FocusState private var bundleFocused: Bool

    var body: some View {
        let previewError = model.previewInstallError()
        VStack(alignment: .leading, spacing: 16) {
            Text("安装双开")
                .font(.title3.weight(.semibold))
            Text("复制一份 WeChat.app 为 wechat2.app，并指定独立的 Bundle ID。")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Bundle ID")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if Engine.normalizeBundleID(model.installBundleID) != Engine.bundlePrefix {
                        Button("恢复默认") {
                            model.installBundleID = Engine.bundlePrefix
                            model.installError = nil
                        }
                        .buttonStyle(.link)
                        .font(.caption)
                    }
                }
                TextField(Engine.bundlePrefix, text: $model.installBundleID)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.body, design: .monospaced))
                    .focused($bundleFocused)
                    .onChange(of: model.installBundleID) { _, _ in
                        model.installError = nil
                    }
                    .onSubmit { Task { await model.submitInstall() } }
            }

            if let error = model.installError ?? previewError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack {
                Button("取消", role: .cancel) { model.cancelInstall() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                if model.installBusy {
                    ProgressView().controlSize(.small)
                }
                Button("开始安装") { Task { await model.submitInstall() } }
                    .buttonStyle(.borderedProminent)
                    .disabled(previewError != nil || model.installBusy)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 440)
        .onAppear { bundleFocused = true }
    }
}

private struct EditBundleSheet: View {
    @ObservedObject var model: AppModel
    let target: EditBundleTarget
    @FocusState private var bundleFocused: Bool

    var body: some View {
        let previewError = model.previewEditBundleError()
        VStack(alignment: .leading, spacing: 16) {
            Text("修改 Bundle ID")
                .font(.title3.weight(.semibold))

            VStack(alignment: .leading, spacing: 4) {
                Text("目标应用：\(target.name).app")
                    .font(.callout.weight(.medium))
                Text("当前 Bundle ID：\(target.currentBundleID.isEmpty ? "未知" : target.currentBundleID)")
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("新的 Bundle ID")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                TextField(Engine.bundlePrefix, text: $model.editBundleID)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.body, design: .monospaced))
                    .focused($bundleFocused)
                    .onChange(of: model.editBundleID) { _, _ in
                        model.editBundleError = nil
                    }
                    .onSubmit { Task { await model.submitEditBundle() } }
            }

            if let error = model.editBundleError ?? previewError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
            } else {
                Text("修改后会重新写入 Info.plist、重新签名，并同步更新 ~/.wechat-dual.conf。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Button("取消", role: .cancel) { model.cancelEditBundle() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                if model.editBundleBusy {
                    ProgressView().controlSize(.small)
                }
                Button("保存并重签") { Task { await model.submitEditBundle() } }
                    .buttonStyle(.borderedProminent)
                    .disabled(previewError != nil || model.editBundleBusy)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 440)
        .onAppear { bundleFocused = true }
    }
}
