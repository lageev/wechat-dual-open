import Combine
import Foundation

// 图形界面与 wechat-dual.sh 共用 ~/.wechat-dual.conf，操作步骤一致：
// 复制 WeChat.app、修改 CFBundleIdentifier、ad-hoc 重签名。

struct Entry: Sendable {
    var name: String
    var bundleID: String
}

struct InstanceRow: Identifiable, Sendable {
    enum Level: Sendable {
        case ok, warn, bad
    }

    var name: String
    var expectedBundleID: String
    var managed: Bool
    var installed: Bool
    var version: String
    var currentBundleID: String
    var signatureOK: Bool

    var id: String { name }

    var displayID: String {
        currentBundleID.isEmpty ? "未知" : currentBundleID
    }

    var issues: [String] {
        guard installed else { return ["已删除"] }
        var list: [String] = []
        if managed, !expectedBundleID.isEmpty, currentBundleID != expectedBundleID {
            list.append("Bundle ID 待修复")
        }
        if !signatureOK {
            list.append("签名失效")
        }
        return list
    }

    var level: Level {
        if !installed { return .bad }
        if !managed || !issues.isEmpty { return .warn }
        return .ok
    }

    var badge: String {
        if !installed { return "已删除" }
        if !managed { return "未纳入管理" }
        if issues.contains(where: { $0.contains("Bundle") }) { return "待修复" }
        if !signatureOK { return "签名失效" }
        return "正常"
    }

    var subtitle: String {
        if !installed {
            return "应用已不在「应用程序」中，可以清理这条记录"
        }
        let versionText = "v\(version)"
        if !managed {
            return "\(versionText)  ·  \(displayID)  ·  未纳入管理"
        }
        if !expectedBundleID.isEmpty, currentBundleID != expectedBundleID {
            return "\(versionText)  ·  当前 \(displayID)，应为 \(expectedBundleID)"
        }
        return "\(versionText)  ·  \(displayID)"
    }
}

struct Snapshot: Sendable {
    var sourceInstalled: Bool
    var sourceVersion: String
    var sourceBundleID: String
    var instances: [InstanceRow]
    var registered: [String]
    var warning: String?
}

struct EditBundleTarget: Identifiable, Sendable {
    var id: String { name }
    var name: String
    var currentBundleID: String
    var expectedBundleID: String
}

struct BundleUsage: Sendable {
    var entries: [Entry]
    var diskIDs: [String: String]
}

struct MultiPlan: Sendable {
    var name: String
    var bundleID: String
    var exists: Bool
    var error: String?
}

struct RunError: LocalizedError {
    var message: String
    var needsAppManagementPermission: Bool = false
    var errorDescription: String? { message }
}

struct BundlePrompt: Identifiable {
    let id = UUID()
    let oldDesc: String
    let oldID: String
    let newDesc: String
    let newID: String
    let resume: (String?) -> Void
}

struct ConfirmRequest: Identifiable {
    let id = UUID()
    let title: String
    let message: String
    let confirmTitle: String
    let destructive: Bool
    let action: () -> Void
}

enum Engine {
    static let srcApp = "/Applications/WeChat.app"
    static let bundlePrefix = "com.fring.wechat"
    static let originalBundleID = "com.tencent.xinWeChat"
    static let multiDisclaimer = """
    多开功能仅供学习调试使用。
    双开（2个实例）的稳定性已经过验证，
    更多数量可能存在无法预知的风险，
    包括客户端数据异常、账号风险等，
    请自行验证并承担后果。

    继续即表示您已了解并接受上述风险。
    """

    static var confURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".wechat-dual.conf")
    }

    static func appPath(_ name: String) -> String {
        "/Applications/\(name).app"
    }

    static func plistPath(_ name: String) -> String {
        appPath(name) + "/Contents/Info.plist"
    }

    static func isManagedBundleID(_ bid: String) -> Bool {
        guard bid.hasPrefix(bundlePrefix) else { return false }
        let rest = bid.dropFirst(bundlePrefix.count)
        guard let first = rest.first else { return true }
        return first == "." || first.isNumber
    }

    static func isSafeName(_ name: String) -> Bool {
        guard !name.isEmpty, name != ".", name != "..", name.count <= 80 else { return false }
        if name.caseInsensitiveCompare("WeChat") == .orderedSame { return false }
        if name == "wechat2" { return false }
        if name.unicodeScalars.contains(where: { $0 == "/" || $0 == ":" || $0 == "\\" || $0.value < 32 }) {
            return false
        }
        if name.hasPrefix(".") { return false }
        return true
    }

    static func isDeletableName(_ name: String) -> Bool {
        guard !name.isEmpty, name != ".", name != "..", name.count <= 80 else { return false }
        if name.caseInsensitiveCompare("WeChat") == .orderedSame { return false }
        if name.unicodeScalars.contains(where: { $0 == "/" || $0 == "\\" || $0.value < 32 }) {
            return false
        }
        return appPath(name) == "/Applications/\(name).app"
    }

    static func normalizeName(_ raw: String) -> String {
        var name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.hasSuffix(".app") {
            name.removeLast(4)
        }
        return name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func wcNumber(_ name: String) -> Int? {
        guard name.hasPrefix("wc"), name.count > 2 else { return nil }
        let digits = name.dropFirst(2)
        guard digits.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return Int(digits)
    }

    static func findNextNumber(_ entries: [Entry]) -> Int {
        var maxNum = 1
        for entry in entries {
            if let number = wcNumber(entry.name), number >= maxNum {
                maxNum = number + 1
            }
        }
        return maxNum
    }

    static func genBundleID(_ num: Int) -> String {
        num == 1 ? bundlePrefix : "\(bundlePrefix)\(num)"
    }

    static func preferredBundle(name: String, defaultName: String, nextNum: Int) -> String {
        if let number = wcNumber(name) {
            return genBundleID(name == defaultName ? nextNum : number)
        }
        return "\(bundlePrefix).\(name)"
    }

    static func allocate(preferred: String, name: String, usage: BundleUsage) -> String {
        var used: Set<String> = [bundlePrefix]
        for entry in usage.entries where entry.name.caseInsensitiveCompare(name) != .orderedSame {
            if !entry.bundleID.isEmpty {
                used.insert(entry.bundleID)
            }
        }
        for (appName, bundleID) in usage.diskIDs where appName.caseInsensitiveCompare(name) != .orderedSame {
            used.insert(bundleID)
        }
        if !preferred.isEmpty, !used.contains(preferred), isManagedBundleID(preferred) {
            return preferred
        }
        var number = 2
        while used.contains("\(bundlePrefix)\(number)") {
            number += 1
            if number > 200 { break }
        }
        return "\(bundlePrefix)\(number)"
    }

    static func normalizeBundleID(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func isValidBundleID(_ bid: String) -> Bool {
        bid.range(of: #"^[A-Za-z0-9][A-Za-z0-9._-]*$"#, options: .regularExpression) != nil
    }

    static func validateBundleID(_ raw: String, excludingName: String?, usage: BundleUsage) -> String? {
        let bid = normalizeBundleID(raw)
        if bid.isEmpty {
            return "请填写 Bundle ID"
        }
        if !isValidBundleID(bid) {
            return "Bundle ID 仅支持字母、数字、点、横线和下划线，且以字母或数字开头"
        }
        if bid == originalBundleID {
            return "不能使用原版微信的 Bundle ID（\(originalBundleID)）"
        }
        for entry in usage.entries {
            if let excludingName, entry.name.caseInsensitiveCompare(excludingName) == .orderedSame {
                continue
            }
            if !entry.bundleID.isEmpty, entry.bundleID == bid {
                return "该 Bundle ID 已被 \(entry.name).app 使用"
            }
        }
        for (appName, diskID) in usage.diskIDs {
            if let excludingName, appName.caseInsensitiveCompare(excludingName) == .orderedSame {
                continue
            }
            if diskID == bid {
                return "该 Bundle ID 已被 \(appName).app 使用"
            }
        }
        return nil
    }

    static func autoBundleID(rawName: String, usage: BundleUsage, nextNum: Int, defaultName: String) -> String {
        let name = normalizeName(rawName)
        guard !name.isEmpty, isSafeName(name) else { return "" }
        let preferred = preferredBundle(name: name, defaultName: defaultName, nextNum: nextNum)
        return allocate(preferred: preferred, name: name, usage: usage)
    }

    static func plan(rawName: String, rawBundleID: String? = nil, usage: BundleUsage, nextNum: Int, defaultName: String) -> MultiPlan {
        let name = normalizeName(rawName)
        if name.isEmpty {
            return MultiPlan(name: "", bundleID: "", exists: false, error: "请填写应用名称")
        }
        if name == "wechat2" {
            return MultiPlan(name: name, bundleID: "", exists: false, error: "标准双开请使用「安装双开」")
        }
        if !isSafeName(name) {
            return MultiPlan(name: name, bundleID: "", exists: false, error: "名称不能包含 / 或 :，也不能使用 WeChat")
        }
        let preferred = preferredBundle(name: name, defaultName: defaultName, nextNum: nextNum)
        let autoID = allocate(preferred: preferred, name: name, usage: usage)
        let bundleID: String
        if let rawBundleID {
            let trimmed = normalizeBundleID(rawBundleID)
            if let bidError = validateBundleID(trimmed, excludingName: name, usage: usage) {
                return MultiPlan(name: name, bundleID: trimmed, exists: false, error: bidError)
            }
            bundleID = trimmed
        } else {
            bundleID = autoID
        }
        let exists = usage.entries.contains { $0.name.caseInsensitiveCompare(name) == .orderedSame }
            || FileManager.default.fileExists(atPath: appPath(name))
        return MultiPlan(name: name, bundleID: bundleID, exists: exists, error: nil)
    }

    static func loadEntries() -> [Entry] {
        guard let text = try? String(contentsOf: confURL, encoding: .utf8) else { return [] }
        var entries: [Entry] = []
        for raw in text.split(separator: "\n", omittingEmptySubsequences: true) {
            let line = String(raw).trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            if let index = line.firstIndex(of: ":") {
                let name = String(line[..<index])
                let bundleID = String(line[line.index(after: index)...])
                if !name.isEmpty {
                    entries.append(Entry(name: name, bundleID: bundleID))
                }
            } else {
                entries.append(Entry(name: line, bundleID: ""))
            }
        }
        return entries
    }

    static func write(_ entries: [Entry]) throws {
        let body = entries.map { entry in
            entry.bundleID.isEmpty ? entry.name : "\(entry.name):\(entry.bundleID)"
        }.joined(separator: "\n")
        let text = entries.isEmpty ? "" : body + "\n"
        try text.write(to: confURL, atomically: true, encoding: .utf8)
    }

    static func upsert(name: String, bundleID: String) throws {
        var entries = loadEntries().filter { $0.name != name }
        entries.append(Entry(name: name, bundleID: bundleID))
        try write(entries)
    }

    static func remove(name: String) throws {
        try write(loadEntries().filter { $0.name != name })
    }

    static func plistString(_ key: String, _ path: String) -> String? {
        guard let data = FileManager.default.contents(atPath: path),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let value = plist[key] as? String,
              !value.isEmpty
        else { return nil }
        return value
    }

    static func signatureOK(_ app: String) -> Bool {
        run("/usr/bin/codesign", ["-v", app]).0 == 0
    }

    static func canTakeOver(current: String, bundleName: String, executable: String) -> Bool {
        current == originalBundleID
            || current == bundlePrefix
            || bundleName == "WeChat"
            || bundleName == "微信"
            || executable == "WeChat"
    }

    static func scan() -> Snapshot {
        let sourceInstalled = FileManager.default.fileExists(atPath: srcApp)
        let sourceVersion = sourceInstalled
            ? (plistString("CFBundleShortVersionString", srcApp + "/Contents/Info.plist") ?? "未知")
            : ""
        let sourceBundleID = sourceInstalled
            ? (plistString("CFBundleIdentifier", srcApp + "/Contents/Info.plist") ?? "未知")
            : ""

        var entries = loadEntries()
        let found = prefixedApps()
        var warning = found.warning
        let knownIDs = Set(entries.map(\.bundleID).filter { !$0.isEmpty })
        let knownNames = Set(entries.map(\.name))
        var orphans: [Entry] = []
        if warning == nil {
            for app in found.apps {
                if knownIDs.contains(app.bundleID) || knownNames.contains(app.name) { continue }
                if orphans.contains(where: { $0.bundleID == app.bundleID || $0.name == app.name }) { continue }
                orphans.append(Entry(name: app.name, bundleID: app.bundleID))
            }
        }
        if !orphans.isEmpty {
            entries.append(contentsOf: orphans)
            do {
                try write(entries)
            } catch {
                warning = "无法写入配置文件：\(error.localizedDescription)"
                entries.removeLast(orphans.count)
                orphans = []
            }
        }

        var rows: [InstanceRow] = []
        var seen = Set<String>()
        for entry in entries where seen.insert(entry.name).inserted {
            rows.append(makeRow(name: entry.name, expected: entry.bundleID, managed: !entry.bundleID.isEmpty))
        }
        if !seen.contains("wechat2"), FileManager.default.fileExists(atPath: appPath("wechat2")) {
            rows.insert(makeRow(name: "wechat2", expected: "", managed: false), at: 0)
        }
        return Snapshot(
            sourceInstalled: sourceInstalled,
            sourceVersion: sourceVersion,
            sourceBundleID: sourceBundleID,
            instances: rows,
            registered: orphans.map(\.name),
            warning: warning
        )
    }

    static func collectUsage() -> BundleUsage {
        let found = prefixedApps()
        var disk: [String: String] = [:]
        for app in found.apps {
            disk[app.name] = app.bundleID
        }
        return BundleUsage(entries: loadEntries(), diskIDs: disk)
    }

    static func makeRow(name: String, expected: String, managed: Bool) -> InstanceRow {
        let path = appPath(name)
        guard FileManager.default.fileExists(atPath: path) else {
            return InstanceRow(
                name: name,
                expectedBundleID: expected,
                managed: managed,
                installed: false,
                version: "",
                currentBundleID: "",
                signatureOK: false
            )
        }
        let plist = plistPath(name)
        return InstanceRow(
            name: name,
            expectedBundleID: expected,
            managed: managed,
            installed: true,
            version: plistString("CFBundleShortVersionString", plist) ?? "未知",
            currentBundleID: plistString("CFBundleIdentifier", plist) ?? "",
            signatureOK: signatureOK(path)
        )
    }

    static func prefixedApps() -> (apps: [(name: String, bundleID: String)], warning: String?) {
        let urls: [URL]
        do {
            urls = try FileManager.default.contentsOfDirectory(
                at: URL(fileURLWithPath: "/Applications"),
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            )
        } catch {
            return ([], "无法读取 /Applications")
        }
        var apps: [(name: String, bundleID: String)] = []
        for url in urls {
            guard url.pathExtension == "app", url.lastPathComponent != "WeChat.app" else { continue }
            let plist = url.appendingPathComponent("Contents/Info.plist").path
            guard let bundleID = plistString("CFBundleIdentifier", plist), isManagedBundleID(bundleID) else { continue }
            apps.append((url.deletingPathExtension().lastPathComponent, bundleID))
        }
        return (apps, nil)
    }

    static func shQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    static func appleScriptString(_ value: String) -> String {
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }

    static func plistSet(_ plist: String, _ bundleID: String) -> String {
        let command = "Set :CFBundleIdentifier \(bundleID)"
        return "/usr/libexec/PlistBuddy -c \(shQuote(command)) \(shQuote(plist))"
    }

    static func tail(_ text: String, maxLines: Int = 12) -> String {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        return lines.suffix(maxLines).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func admin(_ lines: [String]) async throws {
        let script = (["#!/bin/bash", "set -euo pipefail"] + lines).joined(separator: "\n") + "\n"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("wechat-dual-\(UUID().uuidString).sh")
        try script.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        defer { try? FileManager.default.removeItem(at: url) }

        let command = "/bin/bash \(shQuote(url.path))"
        let source = "do shell script \(appleScriptString(command)) with administrator privileges"
        let (code, output) = await runAsync("/usr/bin/osascript", ["-e", source])
        guard code == 0 else {
            let text = tail(output)
            if output.contains("User canceled") || output.contains("-128") {
                throw RunError(message: "已取消授权")
            }
            if output.contains("Operation not permitted") || output.contains("Write permissions error") {
                throw RunError(
                    message: "macOS 拦截了对「应用程序」的修改。请前往「系统设置 → 隐私与安全性 → App 管理」添加并开启 WeChatDual.app（若列表里已有旧记录，请先移除再重新添加），然后重开本应用再试。",
                    needsAppManagementPermission: true
                )
            }
            throw RunError(message: text.isEmpty ? "操作失败（\(code)）" : text)
        }
    }

    static func runAsync(_ executable: String, _ arguments: [String]) async -> (Int32, String) {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: run(executable, arguments))
            }
        }
    }

    static func run(_ executable: String, _ arguments: [String]) -> (Int32, String) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("wechat-dual-out-\(UUID().uuidString)")
        FileManager.default.createFile(atPath: url.path, contents: nil)
        guard let handle = try? FileHandle(forWritingTo: url) else {
            return (1, "无法写入临时输出")
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardOutput = handle
        process.standardError = handle
        process.standardInput = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            try? handle.close()
            try? FileManager.default.removeItem(at: url)
            return (1, error.localizedDescription)
        }
        process.waitUntilExit()
        try? handle.close()
        let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        try? FileManager.default.removeItem(at: url)
        return (process.terminationStatus, text)
    }
}

@MainActor
final class AppModel: ObservableObject {
    @Published var sourceInstalled = false
    @Published var sourceVersion = ""
    @Published var sourceBundleID = ""
    @Published var instances: [InstanceRow] = []
    @Published var selectedName: String?
    @Published var hasLoaded = false
    @Published var isBusy = false
    @Published var busyText = ""
    @Published var logText = ""
    @Published var alertMessage: String?
    @Published var alertShowsAppManagementButton = false
    @Published var confirm: ConfirmRequest?
    @Published var bundlePrompt: BundlePrompt?
    @Published var showInstall = false
    @Published var installBundleID = Engine.bundlePrefix
    @Published var installError: String?
    @Published var installBusy = false
    @Published var showMulti = false
    @Published var multiName = ""
    @Published var multiBundleID = ""
    @Published var multiBundleCustomized = false
    @Published var multiError: String?
    @Published var multiConfirmOverwrite = false
    @Published var multiBusy = false
    @Published var editBundleTarget: EditBundleTarget?
    @Published var editBundleID = ""
    @Published var editBundleError: String?
    @Published var editBundleBusy = false

    private var bundleUsage = BundleUsage(entries: [], diskIDs: [:])
    private var multiNext = 1
    private var multiDefault = "wc1"
    private(set) var pendingName = ""
    private(set) var pendingBundle = ""

    var hasStale: Bool {
        instances.contains { !$0.installed }
    }

    var installBlockReason: String? {
        guard hasLoaded else { return "正在读取状态…" }
        guard sourceInstalled else { return "请先安装微信" }
        if instances.contains(where: { $0.name == "wechat2" && $0.installed }) {
            return "wechat2.app 已经存在"
        }
        if instances.contains(where: { $0.name == "wechat2" }) {
            return "配置里还有 wechat2，请先清理残留"
        }
        if FileManager.default.fileExists(atPath: Engine.appPath("wechat2")) {
            return "wechat2.app 已存在，请使用「修复双开」接管"
        }
        return nil
    }

    var selectedInstalled: InstanceRow? {
        guard let selectedName else { return nil }
        return instances.first { $0.name == selectedName && $0.installed }
    }

    var repairTargetName: String? {
        if let selectedName {
            return instances.first { $0.name == selectedName && $0.installed }?.name
        }
        if let row = instances.first(where: { $0.installed && $0.expectedBundleID == Engine.bundlePrefix }) {
            return row.name
        }
        if instances.contains(where: { $0.name == "wechat2" && $0.installed }) {
            return "wechat2"
        }
        if FileManager.default.fileExists(atPath: Engine.appPath("wechat2")) {
            return "wechat2"
        }
        return nil
    }

    var sourceSubtitle: String {
        guard hasLoaded else { return "正在读取…" }
        guard sourceInstalled else { return "未安装。请先把微信放进「应用程序」。" }
        return "v\(sourceVersion)  ·  原版微信"
    }

    func refresh() async {
        guard begin("正在读取状态…") else { return }
        defer { endBusy() }
        await reload()
    }

    func prepareInstall() async {
        guard sourceInstalled else {
            notice("未找到微信: /Applications/WeChat.app，请先安装微信。")
            return
        }
        guard begin("正在准备…") else { return }
        let usage = await Task.detached(priority: .userInitiated) {
            Engine.collectUsage()
        }.value
        endBusy()
        bundleUsage = usage
        installBundleID = Engine.bundlePrefix
        installError = nil
        showInstall = true
    }

    func previewInstallError() -> String? {
        Engine.validateBundleID(installBundleID, excludingName: "wechat2", usage: bundleUsage)
    }

    func submitInstall() async {
        guard !installBusy else { return }
        installBusy = true
        let usage = await Task.detached(priority: .userInitiated) {
            Engine.collectUsage()
        }.value
        installBusy = false
        bundleUsage = usage
        let normalized = Engine.normalizeBundleID(installBundleID)
        if let error = Engine.validateBundleID(normalized, excludingName: "wechat2", usage: usage) {
            installError = error
            return
        }
        showInstall = false
        await install(bundleID: normalized)
    }

    func cancelInstall() {
        showInstall = false
        installError = nil
    }

    func install(bundleID: String = Engine.bundlePrefix) async {
        guard begin("正在安装…") else { return }
        defer { endBusy() }
        guard sourceInstalled else {
            notice("未找到微信: /Applications/WeChat.app，请先安装微信。")
            return
        }
        let name = "wechat2"
        if Engine.loadEntries().contains(where: { $0.name == name }) {
            notice("wechat2 已存在于安装记录中，无需重复安装。")
            return
        }
        if FileManager.default.fileExists(atPath: Engine.appPath(name)) {
            notice("wechat2.app 已存在但未被本工具管理。请使用「修复双开」接管现有应用，避免覆盖丢失数据。")
            return
        }
        log("进行", "复制 WeChat.app → \(name).app，并修改 Bundle ID 为 \(bundleID)")
        log("进行", "请在系统对话框中输入管理员密码")
        do {
            try await installCopy(name: name, bundleID: bundleID, overwrite: false)
            try Engine.upsert(name: name, bundleID: bundleID)
        } catch {
            report(error)
            return
        }
        log("完成", "安装完成。可以从启动台或 /Applications/\(name).app 打开。")
        await reload()
    }

    func repair(_ name: String) async {
        guard begin("正在修复…") else { return }
        defer { endBusy() }
        guard Engine.isDeletableName(name) else {
            notice("不能修改这个应用。")
            return
        }
        let app = Engine.appPath(name)
        guard FileManager.default.fileExists(atPath: app) else {
            notice("\(name).app 不存在，请先执行安装。")
            return
        }

        let plist = Engine.plistPath(name)
        let current = Engine.plistString("CFBundleIdentifier", plist) ?? ""
        let bundleName = Engine.plistString("CFBundleName", plist) ?? ""
        let executable = Engine.plistString("CFBundleExecutable", plist) ?? ""
        let expected = Engine.loadEntries().first { $0.name == name }?.bundleID
        let hasExpected = expected?.isEmpty == false

        var finalID = hasExpected ? expected! : current
        var shouldRegister = false
        var shouldUpdate = false

        if !hasExpected {
            if name != "wechat2" {
                log("注意", "配置中未找到 \(name) 的记录，仅重新签名。")
                finalID = current
            } else if !Engine.canTakeOver(current: current, bundleName: bundleName, executable: executable) {
                notice("\(name).app 不是可接管的微信双开实例（当前 Bundle ID: \(current.isEmpty ? "未知" : current)）。为避免误修改其他应用，请先确认它是 WeChat.app 的副本。")
                return
            } else {
                log("注意", "检测到未管理的 \(name).app（当前 Bundle ID: \(current.isEmpty ? "未知" : current)）")
                shouldRegister = true
                if current.isEmpty || current == Engine.bundlePrefix {
                    finalID = Engine.bundlePrefix
                } else {
                    let chosen = await askBundle(
                        oldDesc: "使用标准双开 ID",
                        oldID: Engine.bundlePrefix,
                        newDesc: "保留当前应用 ID",
                        newID: current
                    )
                    guard let chosen else {
                        log("取消", "已取消修复")
                        return
                    }
                    finalID = chosen
                }
            }
        } else if current != expected {
            if current.isEmpty {
                finalID = expected!
            } else {
                let chosen = await askBundle(
                    oldDesc: "使用配置中的旧 ID",
                    oldID: expected!,
                    newDesc: "使用当前应用的新 ID",
                    newID: current
                )
                guard let chosen else {
                    log("取消", "已取消修复")
                    return
                }
                if chosen == current {
                    finalID = current
                    shouldUpdate = true
                } else {
                    finalID = chosen
                }
            }
        }

        var lines: [String] = []
        if !finalID.isEmpty, current != finalID {
            guard finalID.range(of: #"^[A-Za-z0-9._-]+$"#, options: .regularExpression) != nil else {
                notice("Bundle ID 包含无法写入的字符：\(finalID)")
                return
            }
            log("进行", shouldRegister ? "接管 \(name).app → \(finalID)" : "恢复 Bundle Identifier → \(finalID)")
            lines.append(Engine.plistSet(plist, finalID))
        } else {
            log("完成", "Bundle ID 正常: \(current.isEmpty ? "未知" : current)")
        }
        log("进行", "正在重新签名，请在系统对话框中输入管理员密码")
        lines.append("/bin/chmod -R a+rX \(Engine.shQuote(app))")
        lines.append("/usr/bin/codesign --force --deep --sign - \(Engine.shQuote(app))")
        do {
            try await Engine.admin(lines)
            if shouldRegister || shouldUpdate {
                try Engine.upsert(name: name, bundleID: finalID)
                log("完成", shouldRegister ? "已写入配置记录" : "已更新配置记录")
            }
        } catch {
            report(error)
            return
        }
        log("完成", "修复完成，\(name).app 可以正常使用了。")
        await reload()
    }

    func confirmUninstall(_ name: String) {
        guard Engine.isDeletableName(name) else {
            notice("不能卸载这个应用。")
            return
        }
        confirm = ConfirmRequest(
            title: "卸载双开",
            message: "确认卸载 \(name).app？",
            confirmTitle: "卸载",
            destructive: true
        ) { [weak self] in
            Task { await self?.uninstall(name) }
        }
    }

    func confirmRemove(_ name: String) {
        guard instances.contains(where: { $0.name == name && !$0.installed }) else { return }
        confirm = ConfirmRequest(
            title: "清理残留",
            message: "清除 \(name).app 的配置记录？这个应用已经不在「应用程序」里。",
            confirmTitle: "清除",
            destructive: false
        ) { [weak self] in
            Task { await self?.cleanup([name]) }
        }
    }

    func confirmCleanup() {
        let names = instances.filter { !$0.installed }.map(\.name)
        guard !names.isEmpty else {
            notice("未发现配置残留，无需清理。")
            return
        }
        let lines = names.map { "• \($0).app" }.joined(separator: "\n")
        confirm = ConfirmRequest(
            title: "清理残留",
            message: "以下应用已不存在，将清除配置记录：\n\(lines)",
            confirmTitle: "清理",
            destructive: false
        ) { [weak self] in
            Task { await self?.cleanup(names) }
        }
    }

    func open(path: String) async {
        let (code, output) = await Engine.runAsync("/usr/bin/open", [path])
        if code != 0 {
            fail(Engine.tail(output).isEmpty ? "无法打开" : Engine.tail(output))
        }
    }

    func reveal(_ name: String) async {
        guard Engine.isDeletableName(name) else { return }
        let path = Engine.appPath(name)
        guard FileManager.default.fileExists(atPath: path) else { return }
        let (code, output) = await Engine.runAsync("/usr/bin/open", ["-R", path])
        if code != 0 {
            fail(Engine.tail(output).isEmpty ? "无法在 Finder 中显示" : Engine.tail(output))
        }
    }

    func prepareEditBundle(_ item: InstanceRow) async {
        guard item.installed, Engine.isDeletableName(item.name) else { return }
        guard begin("正在准备…") else { return }
        let usage = await Task.detached(priority: .userInitiated) {
            Engine.collectUsage()
        }.value
        endBusy()
        bundleUsage = usage
        let initial = !item.currentBundleID.isEmpty
            ? item.currentBundleID
            : (!item.expectedBundleID.isEmpty ? item.expectedBundleID : Engine.bundlePrefix)
        editBundleID = initial
        editBundleError = nil
        editBundleTarget = EditBundleTarget(
            name: item.name,
            currentBundleID: item.currentBundleID,
            expectedBundleID: item.expectedBundleID
        )
    }

    func previewEditBundleError() -> String? {
        guard let target = editBundleTarget else { return nil }
        return Engine.validateBundleID(editBundleID, excludingName: target.name, usage: bundleUsage)
    }

    func submitEditBundle() async {
        guard !editBundleBusy, let target = editBundleTarget else { return }
        editBundleBusy = true
        let usage = await Task.detached(priority: .userInitiated) {
            Engine.collectUsage()
        }.value
        editBundleBusy = false
        bundleUsage = usage
        let normalized = Engine.normalizeBundleID(editBundleID)
        if let error = Engine.validateBundleID(normalized, excludingName: target.name, usage: usage) {
            editBundleError = error
            return
        }
        editBundleTarget = nil
        await applyBundleID(
            name: target.name,
            newBundleID: normalized,
            currentBundleID: target.currentBundleID,
            expectedBundleID: target.expectedBundleID
        )
    }

    func cancelEditBundle() {
        editBundleTarget = nil
        editBundleError = nil
    }

    private func applyBundleID(name: String, newBundleID: String, currentBundleID: String, expectedBundleID: String) async {
        guard begin("正在修改 Bundle ID…") else { return }
        defer { endBusy() }
        guard Engine.isDeletableName(name) else {
            notice("不能修改这个应用。")
            return
        }
        let app = Engine.appPath(name)
        guard FileManager.default.fileExists(atPath: app) else {
            notice("\(name).app 不存在。")
            return
        }
        if newBundleID == currentBundleID && newBundleID == expectedBundleID {
            log("完成", "\(name).app 的 Bundle ID 未变化：\(newBundleID)")
            return
        }
        do {
            if newBundleID != currentBundleID {
                log("进行", "修改 \(name).app 的 Bundle ID → \(newBundleID)")
                log("进行", "请在系统对话框中输入管理员密码")
                let lines = [
                    Engine.plistSet(Engine.plistPath(name), newBundleID),
                    "/bin/chmod -R a+rX \(Engine.shQuote(app))",
                    "/usr/bin/codesign --force --deep --sign - \(Engine.shQuote(app))"
                ]
                try await Engine.admin(lines)
            }
            try Engine.upsert(name: name, bundleID: newBundleID)
        } catch {
            report(error)
            return
        }
        log("完成", "已将 \(name).app 的 Bundle ID 设为 \(newBundleID)。")
        await reload()
    }

    func prepareMulti() async {
        guard sourceInstalled else {
            notice("未找到微信: /Applications/WeChat.app，请先安装微信。")
            return
        }
        guard begin("正在准备…") else { return }
        let usage = await Task.detached(priority: .userInitiated) {
            Engine.collectUsage()
        }.value
        endBusy()
        bundleUsage = usage
        multiNext = Engine.findNextNumber(usage.entries)
        multiDefault = "wc\(multiNext)"
        multiName = multiDefault
        multiBundleCustomized = false
        multiBundleID = Engine.autoBundleID(rawName: multiDefault, usage: usage, nextNum: multiNext, defaultName: multiDefault)
        multiError = nil
        multiConfirmOverwrite = false
        showMulti = true
    }

    func onMultiNameChanged() {
        multiError = nil
        if !multiBundleCustomized {
            let autoID = Engine.autoBundleID(rawName: multiName, usage: bundleUsage, nextNum: multiNext, defaultName: multiDefault)
            if !autoID.isEmpty {
                multiBundleID = autoID
            }
        }
    }

    func onMultiBundleChanged() {
        multiError = nil
        let autoID = Engine.autoBundleID(rawName: multiName, usage: bundleUsage, nextNum: multiNext, defaultName: multiDefault)
        multiBundleCustomized = Engine.normalizeBundleID(multiBundleID) != autoID
    }

    func resetMultiBundleID() {
        multiBundleCustomized = false
        multiError = nil
        multiBundleID = Engine.autoBundleID(rawName: multiName, usage: bundleUsage, nextNum: multiNext, defaultName: multiDefault)
    }

    func previewPlan() -> MultiPlan {
        Engine.plan(
            rawName: multiName,
            rawBundleID: multiBundleID,
            usage: bundleUsage,
            nextNum: multiNext,
            defaultName: multiDefault
        )
    }

    func submitMulti() async {
        guard !multiBusy else { return }
        multiBusy = true
        let usage = await Task.detached(priority: .userInitiated) {
            Engine.collectUsage()
        }.value
        multiBusy = false
        bundleUsage = usage
        let plan = Engine.plan(
            rawName: multiName,
            rawBundleID: multiBundleID,
            usage: usage,
            nextNum: multiNext,
            defaultName: multiDefault
        )
        if let error = plan.error {
            multiError = error
            multiConfirmOverwrite = false
            return
        }
        pendingName = plan.name
        pendingBundle = plan.bundleID
        if plan.exists {
            multiConfirmOverwrite = true
            return
        }
        showMulti = false
        await performMulti(overwrite: false)
    }

    func confirmMultiOverwrite() {
        showMulti = false
        multiConfirmOverwrite = false
        Task { await performMulti(overwrite: true) }
    }

    func cancelMulti() {
        showMulti = false
        multiConfirmOverwrite = false
    }

    private func performMulti(overwrite: Bool) async {
        guard begin("正在安装…") else { return }
        defer { endBusy() }
        let name = pendingName
        let bundleID = pendingBundle
        guard Engine.isSafeName(name) else {
            notice("这个名称不能使用。")
            return
        }
        log("进行", "复制 WeChat.app → \(name).app，Bundle ID：\(bundleID)")
        log("进行", "请在系统对话框中输入管理员密码")
        do {
            try await installCopy(name: name, bundleID: bundleID, overwrite: overwrite)
            try Engine.upsert(name: name, bundleID: bundleID)
        } catch {
            report(error)
            await reload()
            return
        }
        log("完成", "安装完成。可以从启动台或 /Applications/\(name).app 打开。")
        await reload()
    }

    private func uninstall(_ name: String) async {
        guard begin("正在卸载…") else { return }
        defer { endBusy() }
        guard Engine.isDeletableName(name) else {
            notice("不能卸载这个应用。")
            return
        }
        let path = Engine.appPath(name)
        guard FileManager.default.fileExists(atPath: path) else {
            notice("\(name).app 不存在，无需卸载。")
            return
        }
        log("进行", "正在删除 \(name).app，请在系统对话框中输入管理员密码")
        do {
            try await Engine.admin(["/bin/rm -rf \(Engine.shQuote(path))"])
            try Engine.remove(name: name)
        } catch {
            report(error)
            return
        }
        log("完成", "\(name).app 已卸载，配置记录已清除。")
        await reload()
    }

    private func cleanup(_ names: [String]) async {
        guard begin("正在清理…") else { return }
        defer { endBusy() }
        let drop = Set(names)
        do {
            try Engine.write(Engine.loadEntries().filter { !drop.contains($0.name) })
        } catch {
            fail("无法写入配置：\(error.localizedDescription)")
            return
        }
        log("完成", "清理完成。")
        await reload()
    }

    private func installCopy(name: String, bundleID: String, overwrite: Bool) async throws {
        let destination = Engine.appPath(name)
        var lines: [String] = []
        if overwrite {
            lines.append("/bin/rm -rf \(Engine.shQuote(destination))")
        }
        lines.append("/bin/cp -R \(Engine.shQuote(Engine.srcApp)) \(Engine.shQuote(destination))")
        lines.append(Engine.plistSet(Engine.plistPath(name), bundleID))
        lines.append("/bin/chmod -R a+rX \(Engine.shQuote(destination))")
        lines.append("/usr/bin/codesign --force --deep --sign - \(Engine.shQuote(destination))")
        try await Engine.admin(lines)
    }

    private func askBundle(oldDesc: String, oldID: String, newDesc: String, newID: String) async -> String? {
        if newID.isEmpty {
            return oldID
        }
        return await withCheckedContinuation { continuation in
            var resumed = false
            bundlePrompt = BundlePrompt(
                oldDesc: oldDesc,
                oldID: oldID,
                newDesc: newDesc,
                newID: newID
            ) { [weak self] value in
                guard !resumed else { return }
                resumed = true
                self?.bundlePrompt = nil
                continuation.resume(returning: value)
            }
        }
    }

    private func reload() async {
        let snapshot = await Task.detached(priority: .userInitiated) {
            Engine.scan()
        }.value
        sourceInstalled = snapshot.sourceInstalled
        sourceVersion = snapshot.sourceVersion
        sourceBundleID = snapshot.sourceBundleID
        instances = snapshot.instances
        hasLoaded = true
        if let selectedName, snapshot.instances.contains(where: { $0.name == selectedName }) {
            self.selectedName = selectedName
        } else {
            selectedName = preferredSelection(in: snapshot.instances)
        }
        if !snapshot.registered.isEmpty {
            log("完成", "已收编 \(snapshot.registered.joined(separator: "、"))")
        }
        if let warning = snapshot.warning, !warning.isEmpty {
            log("注意", warning)
        }
    }

    private func preferredSelection(in rows: [InstanceRow]) -> String? {
        if let row = rows.first(where: { $0.installed && $0.expectedBundleID == Engine.bundlePrefix }) {
            return row.name
        }
        if let row = rows.first(where: { $0.installed && $0.name == "wechat2" }) {
            return row.name
        }
        return rows.first { $0.installed }?.name
    }

    private func begin(_ text: String) -> Bool {
        guard !isBusy else { return false }
        isBusy = true
        busyText = text
        return true
    }

    private func endBusy() {
        isBusy = false
        busyText = ""
    }

    private func report(_ error: Error) {
        let message = error.localizedDescription
        if message == "已取消授权" {
            log("取消", message)
            return
        }
        let needsPermission = (error as? RunError)?.needsAppManagementPermission ?? false
        log("失败", message)
        alertShowsAppManagementButton = needsPermission
        alertMessage = message
    }

    private func notice(_ message: String) {
        log("注意", message)
        alertShowsAppManagementButton = false
        alertMessage = message
    }

    private func fail(_ message: String) {
        log("失败", message)
        alertShowsAppManagementButton = false
        alertMessage = message
    }

    private func log(_ tag: String, _ message: String) {
        var lines = logText.isEmpty ? [] : logText.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        lines.append("[\(tag)] \(message)")
        if lines.count > 200 {
            lines.removeFirst(lines.count - 200)
        }
        logText = lines.joined(separator: "\n")
    }
}
