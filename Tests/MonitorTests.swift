import Foundation

private typealias Object = [String: Any]

private final class Stub: URLProtocol {
    static var replies: [(String, Any)] = []
    static var bodies: [Object] = []
    static var paths: [String] = []
    static var headers: [String] = []

    static func load(_ responses: [(String, Any)]) {
        precondition(replies.isEmpty, "未完成上一组请求")
        replies = responses
        paths = []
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
        Stub.paths.append(path)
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
        print("通过：目录、性能降序、分区时价、地区、账号、余额、代金券、子账号额度、限价、同机多卡、分页、仅提醒、库存恢复提醒、指定机器、订单参数、满租换机、连续三轮租满后继续、下一轮重试、多型号优先级、库存复用、成功即停、超时停单、拒单、限流、登录失效、取消。")
    }
}
