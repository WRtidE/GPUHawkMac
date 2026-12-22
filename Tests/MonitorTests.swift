import AppKit

private typealias Object = [String: Any]

private final class Stub: URLProtocol {
    static var replies: [(String, Any)] = []
    static var bodies: [Object] = []
    static var queries: [String] = []
    static var paths: [String] = []
    static var headers: [String] = []

    static func load(_ responses: [(String, Any)]) {
        precondition(replies.isEmpty, "未完成上一组请求")
        replies = responses
        paths = []
        queries = []
        bodies = []
        headers = []
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let url = request.url!
        let path = url.path
        precondition(!Stub.replies.isEmpty, "意外的额外请求 \(path)")
        let (suffix, response) = Stub.replies.removeFirst()
        precondition(path.hasSuffix(suffix), "预期 \(suffix)，实际 \(path)")
        if path == "/autopanel/v1/monitor" {
            precondition(request.value(forHTTPHeaderField: "AutodlAutoPanelToken") == "test/+&")
            precondition(url.host == "test.region.autodl.com" && request.httpMethod == "GET")
        }
        Stub.paths.append(path)
        Stub.queries.append(url.query ?? "")
        Stub.headers.append(request.value(forHTTPHeaderField: "Authorization") ?? "")
        if request.httpMethod == "POST" {
            var data = request.httpBody ?? Data()
            if data.isEmpty, let stream = request.httpBodyStream {
                stream.open()
                defer { stream.close() }
                var buffer = [UInt8](repeating: 0, count: 4096)
                while stream.hasBytesAvailable {
                    let count = stream.read(&buffer, maxLength: buffer.count)
                    if count <= 0 { break }
                    data.append(contentsOf: buffer.prefix(count))
                }
            }
            Stub.bodies.append(try! JSONSerialization.jsonObject(with: data) as! Object)
        }
        if let failure = response as? URLError {
            client?.urlProtocol(self, didFailWithError: failure)
            return
        }
        let status = response as? Int ?? 200
        let http = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
        let data = try! JSONSerialization.data(withJSONObject: response is Int ? [:] as Object : response)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
}

@main
@MainActor
struct MonitorTests {
    static func main() async throws {
        let sessionConfig = URLSessionConfiguration.ephemeral
        sessionConfig.protocolClasses = [Stub.self]
        let service = AutoDL(token: "test-only", subUser: true, session: URLSession(configuration: sessionConfig))
        let gpu = "RTX 4090"
        let stock = "/machine/region/gpu_type", machines = "/user/machine/list", order = "/order/instance/create/payg"
        func ok(_ data: Any) -> Object { ["code": "Success", "data": data] }
        func region(_ sign: String, _ visibility: String = "all") -> Object {
            ["data_center": "west", "region_sign": sign, "region_name": "西北B区", "visible": visibility, "used_for": "all"]
        }
        func inventory(_ count: Int) -> (String, Any) {
            (stock, ok([[gpu: ["idle_gpu_num": count, "total_gpu_num": 8]]]))
        }
        func machine(_ id: String, _ idle: Int, _ price: Int?) -> Object {
            var row: Object = ["machine_id": id, "gpu_idle_num": idle, "gpu_number": 8, "mem_per_gpu": 32 << 30]
            if let price { row["payg_price"] = price }
            return row
        }
        func page(_ rows: [Object], _ last: Int = 1) -> (String, Any) {
            (machines, ok(["list": rows, "max_page": last]))
        }
        Stub.load([("/machine/gpu_type", ok([["gpu_name": gpu, "gpu_memory": 24 << 30], ["gpu_name": "CPU"]])),
                   ("/region/list", ok([region("west-B"), region("west-C"), region("hidden", "none")]))])
        let models = try await service.catalog()
        let regions = try await service.regions()
        precondition(models == [GPU(name: gpu, gb: 24)])
        precondition(regions.count == 1 && regions[0].signs == ["west-B", "west-C"])
        precondition(Stub.headers == ["", ""])
        let names = ["future", "vGPU-32GB", "RTX 5090", "H800", "RTX PRO 6000", "5090-96GB"]
        Stub.load([("/machine/gpu_type", ok(names.map { ["gpu_name": $0] }))])
        let ranked = try await service.catalog()
        precondition(ranked.map(\.name) == ["H800", "RTX PRO 6000", "RTX 5090", "5090-96GB", "vGPU-32GB", "future"])
        precondition(ranked[3].speedText == "≈3806" && ranked.last?.speedText == "—")
        let main = AutoDL(token: "main-test", session: service.session)
        Stub.load([("/api/v1/wallet", ok(["assets": 12345, "voucher_balance": "2700"])),
                   ("/api/v1/wallet", ok(["assets": 0])),
                   ("/api/v1/sub_user/wallet", ok(["assets": -30, "payment_method": "share"])),
                   ("/api/v1/sub_user/wallet", ok(["assets": "8000", "payment_method": "virtual"])),
                   ("/api/v1/wallet", ok(["voucher_balance": 3200])),
                   ("/api/v1/wallet", 403)])
        let balance = try await main.wallet()
        precondition(balance.label == "账户余额" && yuan(balance.assets) == "¥12.345" && balance.vouchers.map(yuan) == "¥2.70")
        let empty = try await main.wallet()
        precondition(yuan(empty.assets) == "¥0.00" && empty.vouchers == nil)
        let shared = try await service.wallet()
        precondition(shared.label == "共享余额" && yuan(shared.assets) == "¥-0.03")
        let virtual = try await service.wallet()
        precondition(virtual.label == "虚拟余额" && virtual.assets == 8000)
        do { _ = try await main.wallet(); preconditionFailure("缺少余额时返回了金额") }
        catch ServiceError.format {}
        do { _ = try await main.wallet(); preconditionFailure("未识别余额权限错误") }
        catch ServiceError.auth {}
        precondition(Stub.bodies.isEmpty && Stub.headers == ["main-test", "main-test", "test-only", "test-only", "main-test", "main-test"])
        let midnight = try Date("2026-01-01T16:00:00Z", strategy: .iso8601)
        let before = midnight.addingTimeInterval(-8)
        let day = DailySpending.day(at: before)
        precondition(day == "2026-01-01" && DailySpending.day(at: midnight) == "2026-01-02")
        precondition(DailySpending.refreshDelay(from: before) == 8 && DailySpending.refreshDelay(from: midnight) == 60)
        let daily = "/bill/list"
        let first: Object = ["uuid":"a", "created_at":"2025-12-31T16:00:00Z", "bill_type":"charge", "asset":"3105"]
        let second: Object = ["uuid":"b", "created_at":day + "T12:05:00+08:00", "bill_type":"charge", "asset":240]
        func bills(_ rows: [Object], pages: Int = 1) -> (String,Any) {
            (daily, ok(["list": rows, "max_page": pages] as Object))
        }
        Stub.load([bills([first, ["bill_type":"refund","asset":850], ["bill_type":"recharge","asset":9000]]),
                   bills([second], pages:2), bills([second, first], pages:2),
                   ("/sub_user" + daily, ok(["list": NSNull(), "max_page":0] as Object))])
        let spending = try await main.spending(on: day)
        precondition(spending.amount(on: before) == 3105 && spending.amount(on: midnight) == nil)
        let refreshed = try await main.spending(on: day)
        precondition(refreshed.amount == 3345 && integer(Stub.bodies.last?["page_index"]) == 2)
        let noCharges = try await service.spending(on: day)
        precondition(noCharges.amount == 0)
        precondition(Stub.bodies.allSatisfy { string($0["date_from"]) == day && string($0["date_to"]) == day &&
            string($0["bill_type"]) == "charge" })
        Stub.load([bills([["bill_type":"charge","created_at":day+"T00:00:00Z"]]),
                   bills([["bill_type":"charge","created_at":"2025-12-31T00:00:00Z","asset":300]]),
                   bills([first],pages:2), bills([],pages:2)])
        for _ in 0..<3 {
            do { _ = try await main.spending(on: day); preconditionFailure("显示了错误或不完整的账单") }
            catch ServiceError.format {}
        }
        let west = regions[0]
        let east = Region(id: "east", name: "B", signs: ["east"])
        Stub.load([page([machine("idle", 4, 2400), machine("rented", 0, 1799), machine("unknown", 0, nil)]), page([])])
        let quote = try await service.referencePrice(gpu, regions: [west,east])
        let unpriced = try await service.referencePrice("H800", regions: [east])
        precondition(quote == 1799 && unpriced == nil)
        precondition(Stub.bodies[0]["region_sign_list"] as? [String] == ["west-B","west-C","east"])
        precondition(Stub.bodies[0]["gpu_idle_num"] as? Int == 0 && Stub.bodies[1]["region_sign_list"] as? [String] == ["east"])
        var config = Preferences()
        config.count = 2
        precondition((try? config.validate(gpus: models, locations: regions, buy: true)) == nil)
        for value in ["0", "-1", "1.1111", "2元", "10.5.2"] {
            config.priceText = value
            precondition(config.price == nil)
        }
        config.priceText = "2.501"
        config.privateImage = "private-uuid"
        try config.validate(gpus: models, locations: regions, buy: true)
        precondition(config.price == 2501 && yuan(config.price! * config.count) == "¥5.002")
        var submission = [Bool]()
        func scan(_ buy: Bool = true, _ targets: [Region]? = nil) async throws -> Turn {
            submission = []
            return try await Monitor(service: service, config: config, regions: targets ?? [west], buy: buy)
                .scan(onUpdate: { _, _ in }, submitting: { submission.append($0) })
        }

        Stub.load([inventory(1)])
        let under = try await scan()
        precondition(under.matches.isEmpty && submission.isEmpty)
        let unsuitable = [machine("split", 1, 900), machine("over", 2, 2502), machine("missing", 2, nil), machine("zero", 2, 0)]
        Stub.load([inventory(4), page(unsuitable)])
        let filtered = try await scan()
        precondition(filtered.matches.isEmpty && submission.isEmpty)
        let eligible = machine("chosen", 2, 2501)
        Stub.load([inventory(4), page([eligible, machine("best", 3, 1985)])])
        let alert = try await scan(false)
        precondition(alert.snapshots["west"]?.candidates[gpu]?.id == "best" && submission.isEmpty)

        var alerts = Availability()
        precondition(alerts.update(alert).count == 1)
        precondition(alerts.update(alert).isEmpty)
        precondition(alerts.update(Turn(throttled: true)).isEmpty)
        precondition(alerts.update(alert).isEmpty)
        precondition(alerts.update(under).isEmpty)
        precondition(alerts.update(alert).count == 1)

        Stub.load([inventory(2), page(unsuitable, 2), page([eligible], 2), (order, ok(["instance": "created"]))])
        let placed = try await scan(true, [west, east])
        precondition(placed.terminal?.title == "AutoDL 已受理开机" && submission == [true, false])
        precondition(Stub.paths.allSatisfy { $0.hasPrefix("/api/v1/sub_user/") } && Stub.headers.allSatisfy { $0 == "test-only" })
        precondition(Stub.bodies[2]["page_index"] as? Int == 2)
        let info = Stub.bodies.last!["instance_info"] as! Object
        let price = Stub.bodies.last!["price_info"] as! Object
        precondition(info["machine_id"] as? String == "chosen" && price["machine_id"] as? String == "chosen")
        precondition(info["req_gpu_amount"] as? Int == 2 && price["num"] as? Int == 2)
        precondition(info["private_image_uuid"] as? String == "private-uuid" && info["image"] as? String == defaultImage)
        precondition(Stub.replies.isEmpty)

        let full = (order, ["code": "Error", "msg": "当前主机已满租，请更换其它主机"] as Any)
        let rented = (order, ["code": "Error", "msg": "该主机已租满，请更换主机重新创建实例"] as Any)
        let accepted = (order, ok(["instance": "created"]) as Any)
        let cheap = machine("first", 2, 1100)
        func submittedIDs() -> [String] {
            Stub.bodies.compactMap { ($0["instance_info"] as? Object)?["machine_id"] as? String }
        }
        Stub.load([inventory(4), page([eligible, cheap] + unsuitable), full, accepted])
        let switched = try await scan(true, [west, east])
        precondition(submittedIDs() == ["first", "chosen"] && switched.terminal?.title == "AutoDL 已受理开机")
        precondition(switched.failures.count == 1 && switched.failures[0].contains("继续抢卡"))
        precondition(switched.snapshots[west.id]?.candidates[gpu]?.id == "chosen")
        precondition(submission == [true, false, true, false])

        Stub.load([inventory(2), page([cheap], 2), rented, page([cheap, eligible], 2), full, inventory(2), page(unsuitable)])
        let exhausted = try await scan(true, [west, east])
        precondition(submittedIDs() == ["first", "chosen"] && exhausted.terminal == nil && exhausted.matches.isEmpty)
        precondition(exhausted.snapshots[west.id]?.candidates.isEmpty == true && exhausted.snapshots.count == 2)
        Stub.load([inventory(2), page([cheap]), accepted])
        let retry = try await scan()
        precondition(retry.terminal?.title == "AutoDL 已受理开机" && submittedIDs() == ["first"])

        let other = "RTX 5090"
        config.models = [gpu, other]
        let stored = try JSONEncoder().encode(config)
        let restored = try JSONDecoder().decode(Preferences.self, from: stored)
        precondition(restored.models == [gpu,other])
        let both = (stock, ok([[gpu: ["idle_gpu_num": 2, "total_gpu_num": 8],
                                other: ["idle_gpu_num": 4, "total_gpu_num": 8]]]) as Any)
        for _ in 0..<3 {
            Stub.load([both, page([cheap]), rented, page([eligible]), full])
            let waiting = try await scan()
            precondition(waiting.terminal == nil && waiting.failures.count == 2)
            precondition(submittedIDs() == ["first", "chosen"] && waiting.matches.isEmpty)
        }
        Stub.load([both, page([cheap]), rented, page([eligible]), accepted])
        let fallback = try await scan()
        precondition(fallback.terminal?.detail.contains(other) == true && submittedIDs() == ["first", "chosen"])
        precondition(Stub.bodies.compactMap { $0["gpu_type_name"] as? [String] } == [[gpu], [other]])
        precondition(Stub.paths.filter { $0.hasSuffix(stock) }.count == 1)
        Stub.load([both, page(unsuitable), both, page([eligible]), accepted])
        let priority = try await scan(true, [west,east])
        precondition(priority.matches.first?.gpu == gpu && priority.snapshots[east.id]?.candidates[gpu] != nil)
        Stub.load([both, page([eligible]), page([cheap])])
        let multi = try await scan(false)
        precondition(multi.snapshots[west.id]?.candidates.count == 2 && multi.matches.map(\.gpu) == [gpu,other])
        precondition(submittedIDs().isEmpty && alerts.update(multi).map(\.gpu) == [other])
        precondition(alerts.update(multi).isEmpty)
        Stub.load([both, page([cheap, eligible]), full, (order, URLError(.timedOut))])
        let lostResponse = try await scan()
        precondition(lostResponse.terminal?.title == "开机结果待核实" && submittedIDs() == ["first", "chosen"])
        config.models = [gpu]

        Stub.load([inventory(4), page([eligible]), (order, URLError(.timedOut))])
        let uncertain = try await scan(true, [west,east])
        precondition(uncertain.terminal?.title == "开机结果待核实" && submission == [true, false])
        Stub.load([inventory(4), page([eligible]), (order, ["code":"Error", "msg":"余额不足"])])
        let declined = try await scan(true, [west,east])
        precondition(declined.terminal?.detail == "余额不足" && submission == [true,false])
        Stub.load([(stock, 429)])
        let limited = try await scan(true, [west,east])
        precondition(limited.throttled && submission.isEmpty)
        Stub.load([(stock, ["code":"AuthorizeFailed"])])
        do { _ = try await scan(); preconditionFailure("登录失效仍在扫描") }
        catch ServiceError.auth {}

        config.pins = [Pin(id: "chosen", alias: "A", regionID: west.id, regionName: west.name, gpu: gpu)]
        precondition((try? config.validate(gpus: models, locations: regions, buy: true)) == nil)
        Stub.load([page(unsuitable, 2), page([eligible], 2)])
        let pinned = try await scan(false)
        precondition(pinned.matches.first?.key == "chosen" && submission.isEmpty)
        precondition(Stub.bodies[0]["gpu_idle_num"] as? Int == 0)
        config.pins = []
        Stub.load([inventory(2), page([eligible])])
        let cancelled = Task { @MainActor in
            try await Monitor(service: service, config: config, regions: [west], buy: true)
                .scan(onUpdate: { _, snapshot in
                    if !snapshot.candidates.isEmpty { withUnsafeCurrentTask { $0?.cancel() } }
                }, submitting: { _ in preconditionFailure("已停止仍在提交") })
        }
        do { _ = try await cancelled.value; preconditionFailure("取消无效") } catch is CancellationError {}
        precondition(Stub.replies.isEmpty)

        let active: Object = ["uuid": "active", "name": "训练", "status": "running", "charge_type": "payg",
                              "started_at": ["Time":"2026-01-01T08:00:00+08:00", "Valid":true] as Object,
                              "snapshot_gpu_alias_name": "RTX 4090", "req_gpu_amount": 2,
                              "jupyter_domain": "test.region.autodl.com:8443", "jupyter_token": "test/+&"]
        let stopped: Object = ["uuid": "stopped", "status": "shutdown", "gpu_idle_num": 1, "charge_type": "payg",
                               "snapshot_gpu_alias_name": "RTX 5090", "req_gpu_amount": 1]
        let bootTime = try Date("2026-01-01T00:00:00Z", strategy: .iso8601)
        let running = try Server(active)
        precondition(running.uptime(at: bootTime.addingTimeInterval(-1)) == nil)
        precondition(running.uptime(at: bootTime) == "00:00:00")
        precondition(running.uptime(at: bootTime.addingTimeInterval(86399)) == "23:59:59")
        precondition(running.uptime(at: bootTime.addingTimeInterval(86400)) == "1 天 00:00:00")
        precondition(running.uptime(at: bootTime.addingTimeInterval(176523)) == "2 天 01:02:03")
        var session = active
        session["status"] = "shutdown"
        let poweredOff = try Server(session)
        precondition(poweredOff.startedAt == nil)
        session["status"] = "running"
        session["start_mode"] = "non_gpu"
        session["started_at"] = ["Time":"2026-01-01T01:00:00Z", "Valid":true] as Object
        let restarted = try Server(session)
        precondition(restarted.uptime(at: bootTime.addingTimeInterval(3612)) == "00:00:12")
        session["created_at"] = "2025-12-01T01:00:00Z"
        for value in [NSNull(), ["Time":"0001-01-01T00:00:00Z", "Valid":false] as Object,
                      ["Time":"invalid", "Valid":true] as Object] as [Any] {
            session["started_at"] = value
            let missing = try Server(session)
            precondition(missing.uptime(at: bootTime) == nil)
        }
        print("通过：开机时区、跨天运行时长、关机、无卡重启和开机时间缺失。")
        do {
            let board = NSPasteboard.withUniqueName()
            defer { board.releaseGlobally() }
            let clipboard = SSHClipboard(board)
            var row = active
            row["ssh_command"] = " ssh -p 2200 root@train.example.org \n"
            row["root_password"] = " demo!$ +& "
            let login = try Server(row).ssh!
            precondition(clipboard.copy(.command, from: login))
            precondition(board.string(forType: .string) == "ssh -p 2200 root@train.example.org")
            precondition(clipboard.copy(.link, from: login))
            precondition(board.string(forType: .string) == "ssh://root@train.example.org:2200")
            precondition(clipboard.copy(.password, from: login))
            precondition(board.string(forType: .string) == " demo!$ +& ")
            precondition(board.types?.contains(.init("org.nspasteboard.ConcealedType")) == true)
            board.clearContents()
            board.setString("其他内容", forType: .string)
            clipboard.clearPassword()
            precondition(board.string(forType: .string) == "其他内容")
            let noPassword = SSHLogin(["proxy_host": "demo.example.org", "ssh_port": "2222"])
            precondition(noPassword.value(.command) == "ssh -p 2222 root@demo.example.org")
            precondition(!clipboard.copy(.password, from: noPassword))
            precondition(board.string(forType: .string) == "其他内容")
            precondition(clipboard.copy(.password, from: login))
            clipboard.clearPassword()
            precondition(board.string(forType: .string) == nil)
            row["status"] = "shutdown"
            let offline = try Server(row)
            precondition(offline.ssh == nil)
            precondition(SSHLogin(["ssh_command":"ssh -p 2200 root@demo.example.org\nother"]).value(.command) == nil)
            print("通过：SSH 命令、链接、独立复制密码、密码清除、剪贴板替换、关机与字段缺失。")
        }
        let summary: Object = ["cpu_usage_percent": 375.0, "mem_usage": 8 << 30, "mem_limit": 32 << 30,
                               "data_disk_used_size": 0, "data_disk_total_size": 50 << 30]
        let spec: Object = ["machine_info_snapshot": ["cpu_name":"CPU", "cpu_used": 12, "mem_used": 32 << 30,
                              "gpu_type":["memory":24 << 30]] as Object, "payg_price": 3100]
        let detail = ("/instance/snapshot", ok(spec) as Any)
        let metrics = ("/instance/monitor", ok(["UsageInfo": summary, "cpu_number": 15] as Object) as Any)
        func list(_ rows: [Object], pages: Int = 1) -> (String, Any) {
            ("/instance", ok(["list": rows, "max_page": pages] as Object))
        }
        let panelEndpoint = "/autopanel/v1/monitor"
        let now = Int(Date().timeIntervalSince1970)
        let sampleClock = now - 3
        let idleGPU = ["i": 0, "u": 0, "m": 512]
        let busyGPU = ["i": 1, "u": 100, "m": 8192]
        func panel(_ timestamp: Int, _ cards: [Object]) -> (String, Any) {
            let info: Object = ["lc": 120, "mem": 32 << 30, "sys_t": 32 << 30, "data_t": 64 << 30]
            let values: Object = ["g": cards, "c": 300.0, "m": 4096, "sys_u": 1234, "data_u": 7890]
            let row: Object = ["t": timestamp, "n": values]
            return (panelEndpoint, ["code": "success", "data": ["sys":info, "nl":[row]] as Object] as Object)
        }
        let live = ServerCenter()
        Stub.load([list([active]), detail, panel(sampleClock, [busyGPU,idleGPU])])
        await live.reload(service)
        let sample = live.samples.last!
        precondition(sample.time == Date(timeIntervalSince1970: Double(sampleClock)))
        precondition(sample.gpu?.load == 0.5 && sample.gpu?.memoryMiB == 8704)
        precondition(sample.gpu?.cards.first?.load == 0 && sample.gpu?.cards.last?.load == 1)
        precondition(sample.cpuLoad(nil) == 0.25 && sample.memory == 4 << 30 && sample.dataUsed == 7890)
        precondition(Stub.headers.last == "" && Stub.queries.last?.contains("token") == false)
        Stub.load([list([active]),panel(sampleClock, [busyGPU,idleGPU])])
        await live.reload(service)
        precondition(live.samples.count == 1)
        Stub.load([list([active]),panel(now, [idleGPU])])
        await live.reload(service)
        precondition(live.samples.count == 2 && live.samples.last?.gpu == nil && live.samples.last?.memory != nil)
        precondition(GPUReading([busyGPU], expected: 1)?.load == 1)
        precondition(GPUReading([idleGPU], expected: 1)?.load == 0)
        precondition(GPUReading([["i":0,"m":0]], expected: 1) == nil)
        Stub.load([list([active]),panel(now - 120, [busyGPU,idleGPU]),metrics])
        await live.reload(service)
        precondition(live.samples.last?.gpu == nil && live.samples.last?.cpuLoad(nil) == 0.25)
        print("通过：AutoPanel 同时刻采样、显存单位、多卡平均与汇总、真实零值、缺数、过期数据与基础监控回退。")

        let servers = ServerCenter()
        let offlinePanel = (panelEndpoint, 503 as Any)
        Stub.load([list([stopped], pages: 2),list([active], pages: 2),detail,offlinePanel,metrics])
        await servers.reload(service)
        precondition(servers.current?.id == "active" && servers.servers.count == 2)
        precondition(servers.request?.action == .stop && servers.samples.last?.memoryLoad == 0.25)
        precondition(servers.samples.last?.cpuLoad(12) == 0.25 && servers.specs?.cardMemory == 24 << 30)
        precondition(servers.samples.last?.dataUsed == 0 && servers.specs?.price == 3100)
        precondition(servers.panelURL?.host == "test.region.autodl.com")
        precondition(Server.panelURL(["jupyter_domain": "demo.region.seetacloud.com:8443",
                                      "jupyter_token": "test"])?.port == 8443)
        precondition(URLComponents(url: servers.panelURL!, resolvingAgainstBaseURL: false)?.queryItems?.first?.value == "test/+&")
        precondition(Stub.paths.allSatisfy { $0.hasPrefix("/api/v1/sub_user/instance") || $0 == panelEndpoint })
        precondition(Stub.bodies[1]["page_index"] as? Int == 2)
        precondition(Stub.queries[2] == "instance_uuid=active" && Stub.queries.last == "instance_uuid=active")
        let shutdown = servers.request!
        servers.select("stopped")
        await servers.submit(shutdown, via: service)
        precondition(Stub.paths.count == 5 && servers.samples.isEmpty && servers.panelURL == nil)
        Stub.load([list([stopped,active]), detail])
        await servers.reload(service)
        let boot = servers.request!
        precondition(boot.action == .start && boot.explanation.contains("¥3.10"))
        var fullHost = stopped
        fullHost["gpu_idle_num"] = 0
        var multiCardHost = stopped
        multiCardHost["req_gpu_amount"] = 2
        var unknown = stopped
        unknown.removeValue(forKey: "gpu_idle_num")
        for row in [fullHost, multiCardHost, unknown] {
            Stub.load([list([row]), detail])
            await servers.reload(service)
            precondition(servers.request == nil)
            precondition(servers.current?.availability == (row["gpu_idle_num"] == nil ? .unknown : .insufficient))
        }
        multiCardHost["gpu_idle_num"] = 2
        let exact = try Server(multiCardHost)
        precondition(exact.availability == .sufficient)
        var reserved = fullHost
        reserved["charge_type"] = "prepay"
        reserved["expired_at"] = ["Valid": true, "Time": "2099-01-01T00:00:00Z"]
        let prepaid = try Server(reserved)
        precondition(prepaid.availability == .sufficient)
        reserved["expired_at"] = ["Valid": true, "Time": "2020-01-01T00:00:00Z"]
        let expired = try Server(reserved)
        precondition(expired.availability == .insufficient)
        Stub.load([list([stopped]), detail, list([fullHost])])
        await servers.reload(service)
        await servers.submit(boot, via: service)
        precondition(Stub.paths.count == 3 && servers.request == nil && !servers.waiting && servers.notice?.contains("不足") == true)
        Stub.load([list([stopped]), detail, ("/instance", URLError(.timedOut))])
        await servers.reload(service)
        await servers.submit(boot, via: service)
        precondition(Stub.paths.count == 3 && servers.failure != nil && !servers.waiting && servers.request == nil)
        Stub.load([list([stopped]), detail, list([stopped]), ("/instance/power_on", ok(NSNull()))])
        await servers.reload(service)
        await servers.submit(boot, via: service)
        await servers.submit(boot, via: service)
        precondition(Stub.bodies.last as? [String:String] == ["instance_uuid": "stopped"] && servers.waiting)
        var starting = stopped
        starting["status"] = "starting"
        Stub.load([list([starting,active]),detail])
        await servers.reload(service)
        precondition(servers.request == nil && servers.samples.isEmpty && !servers.waiting)
        servers.select("active")
        Stub.load([list([active]), detail, offlinePanel, metrics, ("/instance/power_off", URLError(.timedOut))])
        await servers.reload(service)
        await servers.submit(servers.request!, via: service)
        precondition(servers.waiting && servers.notice?.contains("未确认") == true && servers.request == nil)
        precondition(Stub.bodies.last as? [String:String] == ["instance_uuid": "active"])
        Stub.load([list([stopped]),detail,list([stopped]),("/instance/power_on",["code":"Error","msg":"当前主机已满租"])])
        await servers.reload(service)
        await servers.submit(servers.request!, via: service)
        precondition(!servers.waiting && servers.notice?.contains("满租") == true && Stub.replies.isEmpty)
        Stub.load([("/instance", 429)])
        let delay = await servers.reload(service)
        precondition(delay == 60 && servers.request == nil)
        print("通过：实例分页、子账号、配置、CPU / 内存、监控入口、切换实例、开关机参数、过渡状态、重复提交、超时、满租、限流。")

        let original = ServerCenter()
        Stub.load([list([fullHost]), detail])
        await original.reload(service)
        let watch = original.waitRequest!
        original.leave()
        var otherInstance = stopped
        otherInstance["uuid"] = "otherInstance"
        Stub.load([list([otherInstance, fullHost]), list([unknown])])
        for _ in 0..<2 {
            let accepted = try await original.tryOriginal(watch, via: service)
            precondition(!accepted)
        }
        var moved = stopped
        moved["machine_id"] = "otherInstance-host"
        var repriced = spec
        repriced["payg_price"] = 4200
        Stub.load([list([otherInstance]), list([moved]), list([starting]), list([stopped]), ("/instance/snapshot", ok(repriced))])
        for _ in 0..<4 {
            do {
                _ = try await original.tryOriginal(watch, via: service)
                preconditionFailure("原机或报价变化必须停止")
            } catch is Problem {}
        }
        Stub.load([list([stopped]), detail, ("/instance/power_on", ["code":"Error","msg":"当前主机已满租"]),
                   list([otherInstance, stopped]), detail, ("/instance/power_on", ok(NSNull()))])
        let lost = try await original.tryOriginal(watch, via: service)
        let bootAccepted = try await original.tryOriginal(watch, via: service)
        precondition(!lost && bootAccepted && Stub.bodies.last as? [String:String] == ["instance_uuid":"stopped"])
        Stub.load([list([stopped]), detail, ("/instance/power_on", URLError(.timedOut))])
        do {
            _ = try await ServerCenter().tryOriginal(watch, via: service)
            preconditionFailure("提交超时不能自动重试")
        } catch let error as Problem { precondition(error.localizedDescription.contains("未确认")) }
        print("通过：只等原机、切换页面、余量未知、主机变化、报价变化、满租继续等待、提交超时停止。")

        let workspace = Workspace(session: service.session)
        let targets = [gpu, "RTX 3090", "RTX 5090"]
        workspace.gpus = targets.map { GPU(name: $0, gb: $0 == "RTX 5090" ? 32 : 24) }
        workspace.regions = [west, east]
        workspace.token = "test-only"
        workspace.buy = true
        let emptyStock = ["idle_gpu_num": 0, "total_gpu_num": 8]
        let allModels = (stock, ok([[gpu: emptyStock, targets[1]: emptyStock,
                                    targets[2]: ["idle_gpu_num": 1, "total_gpu_num": 8]]]) as Any)
        Stub.load([allModels, allModels, page([cheap]), page([eligible])])
        workspace.config.regions = [west.id]
        workspace.toggleModel(targets[1])
        workspace.toggleModel(targets[2])
        workspace.config.regions.insert(east.id)
        workspace.config.priceText = "1.50"
        precondition(!workspace.busy)
        for _ in 0..<100 where workspace.events.isEmpty { try await Task.sleep(for: .milliseconds(30)) }
        precondition(workspace.snapshots.count == 2 && workspace.idle == 2)
        precondition(workspace.snapshots.values.allSatisfy { $0.checked == Set(targets) })
        precondition(workspace.snapshots[west.id]?.candidates[targets[2]]?.id == "first")
        precondition(workspace.snapshots[east.id]?.candidates.isEmpty == true)
        precondition(!workspace.running && workspace.rounds == 0 && workspace.note == nil)
        precondition(Stub.paths.count == 4 && Stub.replies.isEmpty && submittedIDs().isEmpty)
        Stub.load([("/wallet", ok(["assets": 12345])), (daily, 403)])
        workspace.refreshWallet()
        for _ in 0..<100 where workspace.wallet == nil || workspace.walletLoading {
            try await Task.sleep(for: .milliseconds(20))
        }
        precondition(Stub.replies.isEmpty && workspace.wallet?.assets == 12345 && workspace.spendingText == "暂不可用")
        print("通过：北京时间跨日、消费与退款、子账号零消费、账单缺失与账单无权限时保留余额。")
        print("通过：待机连续切换筛选条件后只查询最终选择的三款型号、两个地区，按限价匹配，不启动监控或下单。")
        print("通过：目录、性能降序、分区时价、地区、账号、余额、代金券、子账号额度、限价、同机多卡、分页、仅提醒、库存恢复提醒、指定机器、订单参数、满租换机、连续三轮租满后继续、下一轮重试、多型号优先级、库存复用、成功即停、超时停单、拒单、限流、登录失效、取消。")
    }
}
