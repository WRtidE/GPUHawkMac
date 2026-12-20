import Foundation

typealias JSON = [String: Any]

func integer(_ value: Any?) -> Int? {
    if let n = value as? Int { return n }
    if let s = value as? String { return Int(s) }
    return nil
}

func string(_ value: Any?) -> String {
    if let s = value as? String { return s }
    return (value as? NSNumber)?.stringValue ?? ""
}

enum ServiceError: LocalizedError {
    case auth, throttled, format, refused(String)

    var errorDescription: String? {
        switch self {
        case .auth: return "AutoDL 登录失效或无权限，请重新连接并检查子账号选项。"
        case .throttled: return "AutoDL 限流，稍后再试。"
        case .format: return "未能识别 AutoDL 返回的数据。"
        case .refused(let reason): return reason
        }
    }
}

struct Page {
    let machines: [Machine]
    let last: Int
}

struct AutoDL {
    let token: String
    let subUser: Bool
    let session: URLSession

    init(token: String = "", subUser: Bool = false, session: URLSession = .shared) {
        self.token = token
        self.subUser = subUser
        self.session = session
    }

    func call(_ path: String, query: [String: String] = [:], publicRead: Bool = false, body: JSON? = nil) async throws -> Any {
        try Task.checkCancellation()
        let prefix = !publicRead && subUser ? "/sub_user" : ""
        var url = URL(string: "https://www.autodl.com/api/v1" + prefix + path)!
        if !query.isEmpty { url.append(queryItems: query.map { URLQueryItem(name: $0.key, value: $0.value) }) }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        let page = path.hasPrefix("/instance") ? "console/instance/list" : "create"
        request.setValue("https://www.autodl.com/" + page, forHTTPHeaderField: "Referer")
        request.httpShouldHandleCookies = false
        if !publicRead {
            guard !token.isEmpty else { throw ServiceError.auth }
            request.setValue(token, forHTTPHeaderField: "Authorization")
        }
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch status {
        case 401, 403: throw ServiceError.auth
        case 429: throw ServiceError.throttled
        case 200..<300: break
        default: throw Problem("AutoDL 返回 HTTP \(status)")
        }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? JSON,
              let code = json["code"] as? String else { throw ServiceError.format }
        switch code {
        case "Success": return json["data"] ?? NSNull()
        case "AuthorizeFailed": throw ServiceError.auth
        default:
            let message = string(json["msg"])
            throw ServiceError.refused(message.isEmpty ? code : message)
        }
    }

    func wallet() async throws -> Wallet {
        guard let data = try await call("/wallet") as? JSON,
              let assets = integer(data["assets"]) else { throw ServiceError.format }
        let method = string(data["payment_method"])
        let label = subUser ? (method == "share" ? "共享余额" : method.isEmpty ? "子账号余额" : "虚拟余额") : "账户余额"
        return Wallet(label: label, assets: assets, vouchers: subUser ? nil : integer(data["voucher_balance"]))
    }

    func spending(on day: String) async throws -> DailySpending {
        // 日结汇总可能滞后，按交易时间累计当天已入账的消费。
        var page = 1
        var total = 0
        var seen = Set<String>()
        while true {
            let payload: JSON = ["bill_type": "charge", "date_from": day, "date_to": day,
                                 "order_uuid": "", "sub_name": "", "page_index": page, "page_size": 100]
            guard let data = try await call("/bill/list", body: payload) as? JSON,
                  let last = integer(data["max_page"]) else { throw ServiceError.format }
            if page == 1, last == 0, data["list"] is NSNull { break }
            guard let rows = data["list"] as? [JSON], !rows.isEmpty || (page == 1 && last <= 1)
            else { throw ServiceError.format }
            for row in rows {
                guard let type = row["bill_type"] as? String else { throw ServiceError.format }
                guard type == "charge" else { continue }
                guard let timestamp = row["created_at"] as? String,
                      let date = try? Date(timestamp, strategy: .iso8601),
                      DailySpending.day(at: date) == day,
                      let amount = integer(row["asset"]), amount >= 0 else { throw ServiceError.format }
                let id = string(row["uuid"])
                if !id.isEmpty && !seen.insert(id).inserted { continue }
                total += amount
            }
            if page >= last { break }
            page += 1
        }
        return DailySpending(day: day, amount: total)
    }

    func catalog() async throws -> [GPU] {
        guard let records = try await call("/machine/gpu_type", publicRead: true) as? [JSON] else { throw ServiceError.format }
        var seen = Set<String>()
        let gpus = records.compactMap { row -> GPU? in
            let name = string(row["gpu_name"])
            guard !name.isEmpty, !name.hasPrefix("CPU"), seen.insert(name).inserted else { return nil }
            return GPU(name: name, gb: (integer(row["gpu_memory"]) ?? 0) >> 30)
        }
        guard !gpus.isEmpty else { throw ServiceError.format }
        return gpus.sorted { ($0.speed ?? 0) > ($1.speed ?? 0) }
    }

    func regions() async throws -> [Region] {
        guard let records = try await call("/region/list", publicRead: true) as? [JSON] else { throw ServiceError.format }
        var result = [Region]()
        for row in records where string(row["used_for"]) == "all" && string(row["visible"]) == "all" {
            let id = string(row["data_center"])
            let sign = string(row["region_sign"])
            guard !id.isEmpty, !sign.isEmpty else { continue }
            if let i = result.firstIndex(where: { $0.id == id }) {
                result[i].signs.append(sign)
            } else {
                result.append(Region(id: id, name: row["region_name"] as? String ?? id, signs: [sign]))
            }
        }
        guard !result.isEmpty else { throw ServiceError.format }
        return result
    }

    func inventory(_ region: Region) async throws -> [String: Stock] {
        let data = try await call("/machine/region/gpu_type", body: ["region_sign_list": region.signs])
        guard let groups = data as? [Any] else { throw ServiceError.format }
        var result = [String: Stock]()
        for case let group as JSON in groups {
            for (name, raw) in group {
                guard let counts = raw as? JSON, let total = integer(counts["total_gpu_num"]) else { continue }
                result[name] = Stock(idle: integer(counts["idle_gpu_num"]) ?? 0, total: total)
            }
        }
        if !groups.isEmpty && result.isEmpty { throw ServiceError.format }
        return result
    }

    func page(_ signs: [String], gpu: String, need: Int = 0, index: Int = 1) async throws -> Page {
        let data = try await call("/user/machine/list", body: [
            "charge_type": "payg", "default_order": true, "gpu_idle_num": need,
            "gpu_type_name": [gpu], "page_index": index, "page_size": 50,
            "region_sign_list": signs
        ])
        guard let dict = data as? JSON, dict["list"] != nil else { throw ServiceError.format }
        let items = (dict["list"] as? [JSON] ?? []).compactMap { row -> Machine? in
            let id = string(row["machine_id"])
            guard !id.isEmpty else { return nil }
            let name = string(row["machine_alias"])
            let base = row["machine_base_info"] as? JSON
            let memory = (integer(row["mem_per_gpu"]) ?? 0) >> 30
            let cpu = string(row["cpu_per_gpu"])
            let price = integer(row["payg_price"])
            return Machine(id: id, alias: name.isEmpty ? id : name,
                           stock: Stock(idle: integer(row["gpu_idle_num"]) ?? 0, total: integer(row["gpu_number"]) ?? 0),
                           price: (price ?? 0) > 0 ? price : nil,
                           cpu: cpu.isEmpty ? "—" : cpu + " 核", memory: memory > 0 ? "\(memory) GB" : "—",
                           cuda: string(row["highest_cuda_version"]), processor: string(base?["cpu_name"]))
        }
        return Page(machines: items.sorted { ($0.price ?? Int.max) < ($1.price ?? Int.max) },
                    last: max(1, integer(dict["max_page"]) ?? 1))
    }

    func referencePrice(_ gpu: String, regions: [Region]) async throws -> Int? {
        let signs = regions.flatMap(\.signs)
        guard !signs.isEmpty else { return nil }
        let offers = try await page(signs, gpu: gpu)
        return offers.machines.compactMap(\.price).min()
    }

    func watched(_ region: Region, gpu: String, config: Preferences) async throws -> [Machine] {
        var remaining = Set(config.pins.filter { $0.regionID == region.id }.map(\.id))
        var matches: [Machine] = []
        var number = 1
        while !remaining.isEmpty {
            let result = try await page(region.signs, gpu: gpu, index: number)
            for machine in result.machines where remaining.remove(machine.id) != nil { matches.append(machine) }
            if number >= result.last { break }
            number += 1
        }
        return matches
    }

    func order(machine: Machine, config: Preferences) async throws {
        guard config.pins.isEmpty, config.price != nil, config.matches(machine) else {
            throw Problem("机器不符合开机条件。")
        }
        _ = try await call("/order/instance/create/payg", body: [
            "instance_info": [
                "charge_type": "payg", "expand_data_disk": 0, "image": config.image.trimmed,
                "machine_id": machine.id, "req_gpu_amount": config.count, "private_image_uuid": config.privateImage.trimmed
            ] as JSON,
            "price_info": [
                "charge_type": "payg", "expand_data_disk": 0, "machine_id": machine.id, "num": config.count
            ] as JSON
        ])
    }
}
