import Foundation
import Combine

enum ServerPower: String {
    case start = "开机"
    case stop = "关机"

    var path: String { self == .start ? "/instance/power_on" : "/instance/power_off" }
}

struct SSHLogin {
    enum Field { case command, link, password }

    private let command: String?
    private let link: String?
    private let password: String?

    init(_ row: JSON) {
        let raw = string(row["ssh_command"]).trimmed
        let target: String
        let port: Int?
        if let match = raw.wholeMatch(of: #/ssh +\-p *([0-9]+) +([a-zA-Z0-9_-]+@[a-zA-Z0-9.-]+)/#) {
            port = Int(match.1)
            target = String(match.2)
        } else {
            let host = string(row["proxy_host"]).trimmed
            port = integer(row["ssh_port"])
            target = host.wholeMatch(of: #/[a-zA-Z0-9.-]+/#) == nil ? "" : "root@" + host
        }
        if !target.isEmpty, let port, (1...65535).contains(port) {
            command = "ssh -p \(port) \(target)"
            link = "ssh://\(target):\(port)"
        } else {
            command = nil
            link = nil
        }
        let secret = row["root_password"] as? String
        password = secret?.isEmpty == false ? secret : nil
    }

    func value(_ field: Field) -> String? {
        switch field {
        case .command: return command
        case .link: return link
        case .password: return password
        }
    }
}

struct Server: Identifiable {
    let id: String
    let name: String
    let location: String
    let machineID: String
    let status: String
    let startedAt: Date?
    let ssh: SSHLogin?
    let gpu: String
    let cards: Int?
    let idleCards: Int?
    let reservedUntil: Date?
    let withoutGPU: Bool
    let billing: String
    let usage: ResourceUsage?
    let panel: URL?

    init(_ row: JSON) throws {
        id = string(row["uuid"])
        status = string(row["status"])
        guard !id.isEmpty, !status.isEmpty else { throw ServiceError.format }
        ssh = status == "running" ? SSHLogin(row) : nil
        if status == "running", let start = row["started_at"] as? JSON,
           start["Valid"] as? Bool == true, let time = start["Time"] as? String {
            startedAt = try? Date(time, strategy: .iso8601)
        } else {
            startedAt = nil
        }
        name = string(row["name"]).trimmed
        machineID = string(row["machine_id"])
        location = [string(row["region_name"]), string(row["machine_alias"])].filter { !$0.isEmpty }.joined(separator: " · ")
        gpu = string(row["snapshot_gpu_alias_name"])
        cards = integer(row["req_gpu_amount"])
        idleCards = integer(row["gpu_idle_num"]).flatMap { $0 >= 0 ? $0 : nil }
        if row["charge_type"] as? String == "prepay", let expiry = row["expired_at"] as? JSON,
           expiry["Valid"] as? Bool == true, let time = expiry["Time"] as? String {
            reservedUntil = try? Date(time, strategy: .iso8601)
        } else {
            reservedUntil = nil
        }
        withoutGPU = string(row["start_mode"]) == "non_gpu" && ["running", "starting"].contains(status)
        billing = string(row["charge_type"])
        usage = ResourceUsage(row["usage_info"] as? JSON)
        panel = Self.panelURL(row)
    }

    enum Availability: String {
        case sufficient = "GPU 充足"
        case insufficient = "GPU 不足"
        case unknown = "GPU 余量未知"
    }

    var availability: Availability {
        guard let cards, cards > 0 else { return .unknown }
        if let reservedUntil, reservedUntil > Date() { return .sufficient }
        guard let idleCards else { return .unknown }
        return idleCards >= cards ? .sufficient : .insufficient
    }

    var running: Bool { status == "running" }
    func uptime(at now: Date) -> String? {
        guard let startedAt, now >= startedAt else { return nil }
        let seconds = Int(now.timeIntervalSince(startedAt))
        let days = seconds / 86400
        let clock = String(format: "%02d:%02d:%02d", seconds / 3600 % 24, seconds / 60 % 60, seconds % 60)
        return days > 0 ? "\(days) 天 \(clock)" : clock
    }

    var title: String { name.isEmpty ? (gpu.isEmpty ? "容器实例" : gpu) : name }
    var gpuText: String {
        let hardware = gpu.isEmpty ? "GPU" : gpu
        return cards.map { "\(hardware) × \($0)" } ?? hardware
    }
    var billingText: String {
        switch billing {
        case "payg": return "按量计费"
        case "prepay": return "包时计费"
        default: return billing
        }
    }
    var statusText: String {
        switch status {
        case "running": return withoutGPU ? "无卡运行中" : "运行中"
        case "starting": return "开机中"
        case "shutting_down": return "关机中"
        case "shutdown": return "已关机"
        case "shutdown_by_starting_error": return "开机失败"
        case "shutdown_by_running_error": return "异常关机"
        case "creating", "record_inserted": return "创建中"
        case "create_failed": return "创建失败"
        case "migrating": return "迁移中"
        default: return status
        }
    }
    var action: ServerPower? {
        switch status {
        case "shutdown", "shutdown_by_starting_error", "shutdown_by_running_error": return .start
        case "running": return .stop
        default: return nil
        }
    }

    // 使用控制台为该实例提供的独立面板地址，仅在用户查看时加载。
    static func panelURL(_ row: JSON) -> URL? {
        let domain = string(row["jupyter_domain"])
        let ticket = string(row["jupyter_token"])
        guard !ticket.isEmpty, var url = URLComponents(string: "https://" + domain),
              let host = url.host?.lowercased(),
              host.hasSuffix(".autodl.com") || host.hasSuffix(".seetacloud.com") else { return nil }
        url.path = "/"
        url.queryItems = [URLQueryItem(name: "token", value: ticket)]
        return url.url
    }
}

struct ServerSpecs {
    let cpuName: String
    let cores: Double?
    let memory: Int?
    let cardMemory: Int?
    let price: Int?
    let usage: ResourceUsage?
    let panel: URL?

    init(_ row: JSON) {
        let spec = row["machine_info_snapshot"] as? JSON
        cpuName = string(spec?["cpu_name"])
        cores = Double(string(spec?["cpu_used"]))
        memory = integer(spec?["mem_used"])
        cardMemory = integer((spec?["gpu_type"] as? JSON)?["memory"])
        price = integer(row["payg_price"])
        usage = ResourceUsage(row["usage_info"] as? JSON)
        panel = Server.panelURL(row)
    }
}

struct GPUReading {
    struct Card: Identifiable {
        let id: Int
        let load: Double
        let memoryMiB: Int
    }

    let cards: [Card]
    var load: Double { cards.reduce(0) { $0 + $1.load } / Double(cards.count) }
    var memoryMiB: Int { cards.reduce(0) { $0 + $1.memoryMiB } }

    init?(_ rows: [JSON]?, expected: Int?) {
        guard let rows, !rows.isEmpty, expected == nil || expected == rows.count else { return nil }
        let result = rows.compactMap { row -> Card? in
            guard let index = integer(row["i"]), let percent = Double(string(row["u"])),
                  (0...100).contains(percent), let used = integer(row["m"]), used >= 0 else { return nil }
            return Card(id: index, load: percent / 100, memoryMiB: used)
        }
        guard result.count == rows.count else { return nil }
        cards = result.sorted { $0.id < $1.id }
    }
}

struct ResourceUsage {
    let cpuPercent: Double?
    let cores: Double?
    let memory: Int?
    let limit: Int?
    let rootUsed: Int?
    let rootTotal: Int?
    let dataUsed: Int?
    let dataTotal: Int?
    let gpu: GPUReading?
    let time: Date
    let fromPanel: Bool

    // AutoPanel 每个时间点同时记录 GPU、CPU、内存和磁盘，显存和内存的单位为 MiB。
    init?(panel row: JSON, system: JSON, expected: Int?) {
        guard let timestamp = integer(row["t"]), let sample = row["n"] as? JSON else { return nil }
        time = Date(timeIntervalSince1970: Double(timestamp))
        fromPanel = true
        gpu = GPUReading(sample["g"] as? [JSON], expected: expected)
        cpuPercent = Double(string(sample["c"]))
        cores = Double(string(system["lc"])).flatMap { $0 > 0 ? $0 / 10 : nil }
        memory = Double(string(sample["m"])).map { Int($0 * 1_048_576) }
        limit = integer(system["mem"])
        rootUsed = integer(sample["sys_u"])
        rootTotal = integer(system["sys_t"])
        dataUsed = integer(sample["data_u"])
        dataTotal = integer(system["data_t"])
    }

    init?(_ data: JSON?, cores: Double? = nil) {
        guard let data else { return nil }
        time = Date()
        fromPanel = false
        gpu = nil
        self.cores = cores
        cpuPercent = Double(string(data["cpu_usage_percent"]))
        memory = integer(data["mem_usage"])
        limit = integer(data["mem_limit"])
        rootUsed = integer(data["root_fs_used_size"])
        rootTotal = integer(data["root_fs_total_size"])
        dataUsed = integer(data["data_disk_used_size"])
        dataTotal = integer(data["data_disk_total_size"])
        guard cpuPercent != nil || memory != nil || dataUsed != nil || rootUsed != nil else { return nil }
    }

    // AutoDL 的 100% 代表占满一个 CPU 核。
    func cpuLoad(_ capacity: Double?) -> Double? {
        guard let cpuPercent, let count = cores ?? capacity, count > 0 else { return nil }
        return cpuPercent / count / 100
    }
    var memoryLoad: Double? {
        guard let memory, let limit, limit > 0 else { return nil }
        return Double(memory) / Double(limit)
    }
}

extension AutoDL {
    func instances() async throws -> [Server] {
        var results: [Server] = []
        var page = 1
        while true {
            let data = try await call("/instance", body: [
                "page_index": page, "page_size": 50, "status": [], "charge_type": [],
                "sub_name": "", "unbind_sub_user": false
            ])
            guard let response = data as? JSON, let rows = response["list"] as? [JSON] else { throw ServiceError.format }
            results += try rows.map(Server.init)
            if page >= (integer(response["max_page"]) ?? 1) || rows.isEmpty { return results }
            page += 1
        }
    }

    func specs(_ id: String) async throws -> ServerSpecs {
        guard let data = try await call("/instance/snapshot", query: ["instance_uuid": id]) as? JSON
        else { throw ServiceError.format }
        return ServerSpecs(data)
    }

    func usage(_ id: String) async throws -> ResourceUsage {
        guard let data = try await call("/instance/monitor", query: ["instance_uuid": id]) as? JSON,
              let metrics = ResourceUsage(data["UsageInfo"] as? JSON ?? data["usage_info"] as? JSON,
                                          cores: Double(string(data["cpu_number"]))) else { throw ServiceError.format }
        return metrics
    }

    func panelUsage(_ panel: URL, expected: Int?, since: Int) async -> [ResourceUsage]? {
        guard var url = URLComponents(url: panel, resolvingAgainstBaseURL: false),
              let ticket = url.queryItems?.first(where: { $0.name == "token" })?.value else { return nil }
        url.path = "/autopanel/v1/monitor"
        url.queryItems = [URLQueryItem(name: "from", value: String(since)), URLQueryItem(name: "end", value: "0")]
        guard let endpoint = url.url else { return nil }
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 4)
        request.httpShouldHandleCookies = false
        request.setValue(ticket, forHTTPHeaderField: "AutodlAutoPanelToken")
        guard let (bytes, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let body = try? JSONSerialization.jsonObject(with: bytes) as? JSON,
              let data = body["data"] as? JSON, let system = data["sys"] as? JSON,
              let rows = data["nl"] as? [JSON] else { return nil }
        let points = rows.compactMap { ResourceUsage(panel: $0, system: system, expected: expected) }
        guard let latest = points.last, latest.time.timeIntervalSinceNow >= -20 else { return nil }
        return points
    }

    func power(_ action: ServerPower, for server: Server) async throws {
        guard server.action == action, action != .start || server.availability == .sufficient else { throw Problem("实例状态已变化，请刷新后重试。") }
        _ = try await call(action.path, body: ["instance_uuid": server.id])
    }
}

struct PowerRequest: Identifiable {
    let server: Server
    let action: ServerPower
    let price: Int?
    var id: String { server.id }
    var waitForGPU = false

    func matches(_ item: Server) -> Bool {
        item.id == id && item.status == server.status && item.gpuText == server.gpuText &&
        item.machineID == server.machineID && item.location == server.location && item.billing == server.billing
    }

    var explanation: String {
        let target = "\(server.title) · \(server.id)\n\(server.location) · \(server.gpuText)\n\n"
        if action == .stop {
            let release = server.billing == "payg" && !server.withoutGPU ? "关机后 GPU 会释放，再次开机可能需要等待空闲卡。" : ""
            return target + "正在运行的训练和进程将中断，请先保存进度。" + release
        }
        if server.billing == "payg" {
            let rate = price.map { "当前整机报价 \(yuan($0))/时。" } ?? "当前报价暂不可用。"
            return target + "将以有卡模式启动这台已有实例并按量计费。" + rate + "实际费用以 AutoDL 为准。"
        }
        return target + "将在原实例上开机，沿用现有计费方案。"
    }
}

@MainActor
final class ServerCenter: ObservableObject {
    @Published private(set) var servers: [Server] = []
    @Published private(set) var selection: String?
    @Published private(set) var specs: ServerSpecs?
    @Published private(set) var samples: [ResourceUsage] = []
    @Published private(set) var updated: Date?
    @Published private(set) var loading = false
    @Published private(set) var failure: String?
    @Published private(set) var detailIssue: String?
    @Published private(set) var submitting = false
    @Published private(set) var revision = 0
    @Published var notice: String?
    @Published var showingPanel = false
    private var pending: [String: (state: String, until: Date)] = [:]

    var current: Server? { servers.first { $0.id == selection } }
    var waiting: Bool { selection.flatMap { pending[$0] } != nil }
    var panelURL: URL? { current?.running == true ? (current?.panel ?? specs?.panel) : nil }
    var request: PowerRequest? {
        guard let server = current, let action = server.action, !waiting, !submitting, failure == nil else { return nil }
        if action == .start && (server.availability != .sufficient || (specs == nil && detailIssue == nil)) { return nil }
        return PowerRequest(server: server, action: action, price: specs?.price)
    }

    var waitRequest: PowerRequest? {
        guard let server = current, server.action == .start, server.availability != .sufficient,
              !waiting, !submitting, failure == nil, let specs, (server.cards ?? 0) > 0,
              !server.gpu.isEmpty, !server.billing.isEmpty, server.billing != "payg" || specs.price != nil else { return nil }
        return PowerRequest(server: server, action: .start, price: specs.price, waitForGPU: true)
    }

    // 只查询和启动确认过的原实例，不依赖当前选中的行。
    func tryOriginal(_ target: PowerRequest, via api: AutoDL) async throws -> Bool {
        guard target.waitForGPU, target.action == .start, target.server.action == .start,
              let fresh = try await api.instances().first(where: { $0.id == target.id }),
              target.matches(fresh) else {
            throw Problem("原实例已消失，或状态、主机、配置已变化。")
        }
        guard fresh.availability == .sufficient else { return false }
        if fresh.billing == "payg" {
            guard let price = target.price, try await api.specs(target.id).price == price else {
                throw Problem("原实例报价已变化或无法核实，请重新确认。")
            }
        }
        try Task.checkCancellation()
        guard !submitting, pending[target.id] == nil else { return false }
        submitting = true
        defer { submitting = false; refresh() }
        do {
            try await api.power(.start, for: fresh)
        } catch ServiceError.refused(let reason) {
            if isGPUShortage(reason) { return false }
            throw ServiceError.refused(reason)
        } catch ServiceError.auth {
            throw ServiceError.auth
        } catch {
            pending[target.id] = (fresh.status, Date().addingTimeInterval(30))
            throw Problem("开机结果未确认，请在控制台核实。不会重复提交。")
        }
        pending[target.id] = (fresh.status, Date().addingTimeInterval(30))
        return true
    }

    func select(_ id: String) {
        guard selection != id, !submitting else { return }
        selection = id
        clearDetail()
        refresh()
    }

    private func clearDetail() {
        samples = []
        specs = nil
        notice = nil
        detailIssue = nil
        showingPanel = false
    }

    func leave() {
        clearDetail()
        servers = []
        updated = nil
        failure = nil
    }

    func refresh() { revision += 1 }

    func observe(_ api: AutoDL) async {
        while !Task.isCancelled && !submitting {
            let interval = await reload(api)
            do { try await Task.sleep(for: .seconds(interval)) } catch { return }
        }
    }

    @discardableResult
    func reload(_ api: AutoDL) async -> Int {
        let version = revision
        loading = true
        defer { if version == revision { loading = false } }
        do {
            let items = try await api.instances()
            guard !Task.isCancelled, version == revision else { return 5 }
            let old = current
            servers = items
            updated = Date()
            failure = nil
            pending = pending.filter { id, value in
                value.until > Date() && items.first(where: { $0.id == id })?.status == value.state
            }
            if current == nil { selection = (items.first(where: \.running) ?? items.first)?.id }
            if old?.id != selection || old?.status != current?.status || old?.withoutGPU != current?.withoutGPU { clearDetail() }
            guard let server = current else { return 5 }

            detailIssue = nil
            if specs == nil || !server.running {
                do {
                    let detail = try await api.specs(server.id)
                    guard !Task.isCancelled, version == revision else { return 5 }
                    specs = detail
                } catch ServiceError.throttled { throw ServiceError.throttled }
                catch {
                    guard !Task.isCancelled, version == revision else { return 5 }
                    specs = nil
                    detailIssue = "配置读取失败，\(error.localizedDescription)"
                }
            }
            guard server.running else { return 5 }
            if let panel = panelURL, !server.withoutGPU {
                let cutoff = Date().addingTimeInterval(-1800)
                let since = samples.last.flatMap { $0.fromPanel ? $0.time.addingTimeInterval(-5) : nil } ?? cutoff
                let points = await api.panelUsage(panel, expected: server.cards, since: Int(max(cutoff, since).timeIntervalSince1970))
                guard !Task.isCancelled, version == revision else { return 5 }
                if let points, let first = points.first {
                    let previous = samples.filter { $0.fromPanel && $0.time >= cutoff && $0.time < first.time }
                    samples = previous + points
                    return 5
                }
            }
            let point: ResourceUsage
            do {
                point = try await api.usage(server.id)
            } catch ServiceError.throttled { throw ServiceError.throttled }
            catch {
                guard !Task.isCancelled, version == revision else { return 5 }
                guard let summary = server.usage else {
                    detailIssue = "实时用量暂不可用，\(error.localizedDescription)"
                    samples = []
                    return 5
                }
                point = summary
            }
            guard !Task.isCancelled, version == revision else { return 5 }
            if samples.last?.fromPanel == true { samples = [] }
            samples.append(point)
            if samples.count > 60 { samples.removeFirst() }
        } catch {
            guard !Task.isCancelled, version == revision else { return 5 }
            failure = error.localizedDescription
            if case ServiceError.throttled = error { return 60 }
        }
        return 5
    }

    func submit(_ confirmation: PowerRequest, via api: AutoDL) async {
        guard !submitting else { return }
        guard let live = request, live.id == confirmation.id, live.action == confirmation.action,
              live.server.gpuText == confirmation.server.gpuText, live.server.billing == confirmation.server.billing,
              live.action == .stop || live.price == confirmation.price else {
            notice = "实例状态、配置或价格已变化，请核对后重新操作。"
            return
        }
        submitting = true
        loading = false
        refresh()
        defer { submitting = false; refresh() }
        let operation = live.action.rawValue
        var target = live.server
        if live.action == .start {
            let latest: [Server]
            do {
                latest = try await api.instances()
            } catch {
                failure = "无法核实 GPU 余量，未提交开机。"
                return
            }
            guard let fresh = latest.first(where: { $0.id == live.id }), current?.id == live.id,
                  live.matches(fresh) else {
                notice = "实例状态或配置已变化，未提交开机。"
                return
            }
            guard fresh.availability == .sufficient else {
                servers = latest
                notice = "确认时原主机\(fresh.availability.rawValue)，未提交开机。"
                return
            }
            target = fresh
        }
        do {
            try await api.power(live.action, for: target)
            notice = nil
        } catch ServiceError.refused(let reason) {
            notice = "\(operation)未受理，\(reason)"
            return
        } catch ServiceError.auth {
            notice = ServiceError.auth.localizedDescription
            return
        } catch {
            notice = "\(operation)结果未确认，请先核对实例状态。应用不会自动重试。"
        }
        pending[live.id] = (live.server.status, Date().addingTimeInterval(30))
    }
}
