import AppKit
import SwiftUI
import UserNotifications

enum Panel: Identifiable {
    case login, settings, machines(Region, String), events
    var id: String {
        switch self {
        case .login: return "login"
        case .settings: return "settings"
        case .machines: return "machines"
        case .events: return "events"
        }
    }
}

struct Event: Identifiable {
    let id = UUID()
    let time = Date()
    let message: String
    let warning: Bool
}

let consoleURL = URL(string: "https://www.autodl.com/console/instance/list")!
let marketURL = URL(string: "https://www.autodl.com/create")!

@MainActor
final class Workspace: ObservableObject {
    @Published var config = Preferences() {
        didSet {
            if oldValue != config {
                UserDefaults.standard.set(try? JSONEncoder().encode(config), forKey: "preferences")
                if oldValue.regions != config.regions { prices.removeAll() }
                if oldValue.models != config.models || oldValue.regions != config.regions || oldValue.pins != config.pins ||
                    oldValue.count != config.count || oldValue.priceText != config.priceText || oldValue.subUser != config.subUser {
                    clearResults()
                    previewInventory()
                }
            }
        }
    }
    @Published var buy = false
    @Published var gpus: [GPU] = []
    @Published var regions: [Region] = []
    @Published var snapshots: [String: Snapshot] = [:]
    @Published var events: [Event] = []
    @Published var history: [Int] = []
    @Published var rounds = 0
    @Published private(set) var prices: [String: (value: Int?, date: Date)] = [:]
    @Published private(set) var original: PowerRequest?
    @Published var running = false
    @Published var refreshing = false
    @Published private var previewTask: Task<Void, Never>?
    @Published var submitting = false
    @Published var next: Date?
    @Published var note: Notice?
    @Published var panel: Panel?
    @Published var showingServers = false
    @Published private(set) var serverCenter = ServerCenter()
    let sshClipboard = SSHClipboard(.general)
    @Published var confirm = false
    @Published var token = ""
    @Published private(set) var wallet: Wallet?
    @Published private(set) var spending: DailySpending?
    @Published private(set) var walletLoading = false
    @Published private(set) var walletError: String?
    private var walletTask: Task<Void, Never>?
    @Published private var needsLogin = false
    var pushKey = ""
    var statusChanged: (() -> Void)?
    private var job: Task<Void, Never>?
    private var activity: NSObjectProtocol?
    private var alerts = Availability()
    private let session: URLSession

    init(session: URLSession = URLSession(configuration: .ephemeral)) {
        self.session = session
    }

    var connected: Bool { !token.isEmpty && !needsLogin }
    var busy: Bool { running || refreshing }
    var api: AutoDL { AutoDL(token: token, subUser: config.subUser, session: session) }
    var targets: [Region] {
        if config.pins.isEmpty { return config.selected(regions) }
        return regions.filter { location in config.pins.contains { $0.regionID == location.id } }
    }
    var idle: Int {
        if !config.pins.isEmpty { return snapshots.values.flatMap(\.watched).reduce(0) { $0 + $1.stock.idle } }
        return snapshots.values.reduce(0) { total, data in
            total + config.models.reduce(0) { $0 + (data.table[$1]?.idle ?? 0) }
        }
    }
    var status: String {
        if submitting { return "提交中" }
        if refreshing { return "刷新中" }
        if original != nil { return "等原机" }
        if running { return buy ? "抢卡中" : "监控中" }
        if previewTask != nil { return "查询中" }
        return "待机"
    }

    func boot() {
        if let data = UserDefaults.standard.data(forKey: "preferences"),
           let saved = try? JSONDecoder().decode(Preferences.self, from: data) { config = saved }
        do {
            token = try Keychain.get("AutoDL")
            if config.push != .none { pushKey = try Keychain.get(config.push.rawValue) }
        } catch { log(error.localizedDescription, warning: true) }
        refresh()
    }

    func log(_ message: String, warning: Bool = false) {
        events.insert(Event(message: message, warning: warning), at: 0)
        if events.count > 250 { events.removeLast() }
    }

    private func clearResults() {
        cancelPreview()
        snapshots.removeAll()
        history.removeAll()
        rounds = 0
        alerts = Availability()
    }

    private func cancelPreview() {
        previewTask?.cancel()
        previewTask = nil
    }

    private func previewInventory() {
        guard connected, !busy, !config.models.isEmpty else { return }
        previewTask = Task {
            do {
                try await Task.sleep(for: .milliseconds(350))
                try config.validate(gpus: gpus, locations: regions, buy: false)
                _ = try await scan(monitoring: false)
            } catch {
                if !Task.isCancelled { report(error) }
            }
            if !Task.isCancelled { previewTask = nil }
        }
    }

    func loadPrices(_ names: [String]) async throws {
        guard connected else { return }
        let locations = config.selected(regions)
        guard !locations.isEmpty else { return }
        for name in names {
            if let quote = prices[name], Date().timeIntervalSince(quote.date) < 180 { continue }
            try await Task.sleep(for: .milliseconds(350))
            let value = try await api.referencePrice(name, regions: locations)
            try Task.checkCancellation()
            prices[name] = (value, Date())
        }
    }

    private func clearWallet() {
        if original != nil { stop() }
        serverCenter = ServerCenter()
        if !connected { showingServers = false }
        prices.removeAll()
        walletTask?.cancel()
        walletTask = nil
        wallet = nil
        spending = nil
        walletError = nil
        walletLoading = false
        statusChanged?()
    }

    var spendingText: String {
        if let amount = spending?.amount(on: Date()) { return yuan(amount) }
        return walletLoading ? "查询中" : "暂不可用"
    }

    func refreshWallet() {
        guard connected else { return }
        walletTask?.cancel()
        walletTask = Task {
            while !Task.isCancelled {
                walletLoading = true
                let service = api
                let day = DailySpending.day(at: Date())
                if let previous = spending, previous.day != day {
                    spending = nil
                    statusChanged?()
                }
                do {
                    let result = try await service.wallet()
                    guard !Task.isCancelled else { return }
                    wallet = result
                    walletError = nil
                    let daily = try? await service.spending(on: day)
                    guard !Task.isCancelled else { return }
                    spending = daily
                } catch {
                    guard !Task.isCancelled else { return }
                    wallet = nil
                    spending = nil
                    walletError = error.localizedDescription
                }
                walletLoading = false
                statusChanged?()
                let now = Date()
                if day != DailySpending.day(at: now) { continue }
                do { try await Task.sleep(for: .seconds(DailySpending.refreshDelay(from: now))) } catch { return }
            }
        }
    }

    func toggleModel(_ name: String) {
        guard !busy, config.pins.isEmpty else { return }
        var models = config.models
        if let i = models.firstIndex(of: name) { models.remove(at: i) }
        else { models.append(name) }
        config.models = models
    }

    func pin(_ machine: Machine, at region: Region, gpu: String) {
        guard !busy else { return }
        if config.pins.contains(where: { $0.id == machine.id }) {
            config.pins.removeAll { $0.id == machine.id }
        } else {
            guard config.pins.isEmpty || config.models.contains(gpu) else { return }
            buy = false
            var updated = config
            updated.pins.append(Pin(id: machine.id, alias: machine.alias, regionID: region.id, regionName: region.name, gpu: gpu))
            config = updated
        }
    }

    func save(_ updated: Preferences, login: String, key: String, verify: Bool) async throws {
        let login = login.trimmed
        let key = key.trimmed
        let changed = token != login || config.subUser != updated.subUser || needsLogin
        if updated.push != .none && key.isEmpty { throw Problem("请填写推送密钥，或关闭微信推送。") }
        if !login.isEmpty && (changed || verify) {
            let service = AutoDL(token: login, subUser: updated.subUser, session: session)
            if regions.isEmpty { regions = try await service.regions() }
            guard let location = regions.first else { throw Problem("无法加载地区，请重新连接。") }
            _ = try await service.inventory(location)
        }
        if updated.push != .none && (key != pushKey || updated.push != config.push) {
            try Keychain.set(updated.push.rawValue, key)
        }
        if token != login { try Keychain.set("AutoDL", login) }
        config = updated
        pushKey = updated.push == .none ? "" : key
        token = login
        needsLogin = false
        if changed || verify {
            clearWallet()
            clearResults()
            log(connected ? "已连接 AutoDL" : "已断开 AutoDL")
        }
        panel = nil
        if connected && (changed || verify) { refresh() }
    }

    func refresh() {
        guard !busy else { return }
        cancelPreview()
        prices.removeAll()
        refreshWallet()
        refreshing = true
        Task {
            defer { refreshing = false; statusChanged?() }
            do {
                async let models = api.catalog()
                async let locations = api.regions()
                (gpus, regions) = try await (models, locations)
                log("已载入 \(gpus.count) 款 GPU · \(regions.count) 个地区")
                if connected {
                    try config.validate(gpus: gpus, locations: regions, buy: false)
                    _ = try await scan(monitoring: false)
                }
            } catch { report(error) }
        }
    }

    func prepare() {
        guard !busy else { return }
        guard connected else { panel = .login; return }
        do {
            try config.validate(gpus: gpus, locations: regions, buy: buy)
            if buy { confirm = true } else { start() }
        } catch { note = Notice(title: "请检查监控条件", detail: error.localizedDescription) }
    }

    func start(original target: PowerRequest? = nil) {
        guard !busy, connected else { return }
        if let target {
            guard let live = serverCenter.waitRequest, target.waitForGPU,
                  target.matches(live.server), target.price == live.price else {
                serverCenter.notice = "实例余量、配置或报价已变化，请重新确认。"
                return
            }
            original = live
            serverCenter.notice = nil
            cancelPreview()
        } else {
            clearResults()
        }
        running = true
        statusChanged?()
        if let target {
            log("等待原主机 · \(target.server.gpuText) · 每 5 秒检查一次")
        } else {
            log("\(buy ? "开始自动开机" : "开始监控") · \(config.models.joined(separator: "、")) × \(config.count) · \(targets.count) 个地区")
        }
        if config.keepAwake {
            activity = ProcessInfo.processInfo.beginActivity(options: [.idleSystemSleepDisabled, .userInitiated],
                                                              reason: "GPUHawk 正在监控 AutoDL 库存")
        }
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            if !granted {
                Task { @MainActor in self.log("系统通知已关闭，可在系统设置中允许 GPUHawk 通知。", warning: true) }
            }
        }
        job = Task {
            defer {
                if let activity { ProcessInfo.processInfo.endActivity(activity) }
                activity = nil
                original = nil
                running = false
                next = nil
                job = nil
                statusChanged?()
            }
            while !Task.isCancelled {
                do {
                    let seconds: Int
                    if let target {
                        seconds = try await waitForOriginal(target)
                    } else {
                        seconds = try await scan(monitoring: true)
                    }
                    guard seconds > 0 else { return }
                    next = Date().addingTimeInterval(Double(seconds))
                    try await Task.sleep(for: .seconds(seconds))
                    next = nil
                } catch {
                    if !Task.isCancelled { report(error) }
                    return
                }
            }
        }
    }

    private func waitForOriginal(_ target: PowerRequest) async throws -> Int {
        let result: Notice
        do {
            guard try await serverCenter.tryOriginal(target, via: api) else { return 5 }
            result = Notice(title: "AutoDL 已受理原实例开机", detail: "已停止等待，请在「我的服务器」查看启动状态。", console: true)
        } catch ServiceError.throttled {
            return 60
        } catch is URLError {
            return 5
        } catch ServiceError.auth {
            throw ServiceError.auth
        } catch {
            try Task.checkCancellation()
            result = Notice(title: "已停止等待原主机", detail: error.localizedDescription, console: true)
        }
        note = result
        notify(result)
        return 0
    }

    func stop() {
        guard running, !submitting, original == nil || !serverCenter.submitting else { return }
        job?.cancel()
        log("监控已停止")
    }

    private func scan(monitoring: Bool) async throws -> Int {
        let monitor = Monitor(service: api, config: config, regions: targets, buy: monitoring && buy)
        let result = try await monitor.scan(onUpdate: { region, snapshot in
            if !Task.isCancelled { self.snapshots[region] = snapshot }
        }, submitting: {
            self.submitting = $0
            self.statusChanged?()
        })
        try Task.checkCancellation()
        snapshots = result.snapshots
        if monitoring { rounds += 1 }
        if result.snapshots.count == targets.count {
            history.append(idle)
            if history.count > 90 { history.removeFirst() }
        }
        for error in result.failures { log(error, warning: true) }
        if let terminal = result.terminal {
            refreshWallet()
            notify(terminal)
            note = terminal
            return 0
        }
        if monitoring && !buy {
            let fresh = alerts.update(result)
            if !fresh.isEmpty {
                let found = config.models.filter { gpu in fresh.contains { $0.gpu == gpu } }
                notify(Notice(title: "AutoDL 有符合条件的 \(found.joined(separator: "、"))", detail: fresh.map(\.message).joined(separator: "\n")))
            }
        }
        if result.throttled {
            log(monitoring ? "AutoDL 限流，至少 60 秒后再查。" : "AutoDL 限流，请稍后刷新。", warning: true)
            return max(config.interval, 60)
        }
        if result.failures.isEmpty && (result.matches.isEmpty || !monitoring || buy || rounds > 1) {
            let count = config.pins.isEmpty ? "匹配 \(result.matches.count) 组型号与地区" : "匹配 \(result.matches.count) 台机器"
            log("\(monitoring ? "第 \(rounds) 轮" : "库存已更新") · \(config.targetText) 空闲 \(idle) 张 · \(count)")
        }
        return config.interval
    }

    private func report(_ error: Error) {
        if case ServiceError.auth = error {
            needsLogin = true
            clearWallet()
            clearResults()
            let alert = Notice(title: "请重新连接 AutoDL", detail: error.localizedDescription)
            if running { notify(alert) } else { log(alert.detail, warning: true) }
            note = alert
        } else {
            log(error.localizedDescription, warning: true)
        }
    }

    private func notify(_ notification: Notice) {
        log(notification.title + " · " + notification.detail)
        localNotification(notification, sound: config.sound)
        let channel = config.push, key = pushKey
        guard channel != .none else { return }
        Task {
            do { try await sendPush(channel, key: key, title: notification.title, detail: notification.detail) }
            catch { log("\(channel.rawValue) 推送失败，请检查网络和密钥。", warning: true) }
        }
    }
}
