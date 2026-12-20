import Foundation

struct Problem: LocalizedError {
    let errorDescription: String?
    init(_ description: String) { errorDescription = description }
}

struct GPU: Identifiable, Equatable {
    let name: String
    let gb: Int
    var id: String { name }
    var memory: String { gb > 0 ? "\(gb) GB" : "—" }

    // AutoDL 单卡 ViT-B/16 FP16 前向吞吐，取第 1–4 轮平均图片数/秒。
    // https://www.autodl.com/docs/gpu_perf/
    private static let throughput = [
        "H800": 5816, "RTX PRO 6000": 5278, "RTX 5090": 3806, "RTX 5090 D": 3777,
        "PRO 6000 Max-Q": 3735, "RTX 6000D": 3387, "RTX PRO 5000": 2894,
        "vGPU-48GB": 2517, "RTX 4090D": 2359, "H20": 2263, "RTX 4090": 2027,
        "vGPU-32GB": 1740, "A100": 1692, "V100": 1079, "RTX 3090": 1046,
        "RTX 3080 Ti": 929, "RTX 3080": 918, "RTX 2080 Ti": 807, "RTX A4000": 659,
        "RTX 3060": 405, "Tesla T4": 361, "GTX 1080 Ti": 165, "TITAN Xp": 147
    ]
    private static let reference = [
        "5090-96GB": "RTX 5090", "vGPU-48GB-425W": "vGPU-48GB", "vGPU-48GB-350W": "vGPU-48GB",
        "H20-NVLink": "H20", "A100-PCIE-40GB": "A100", "A800-80GB-NVLink": "A100", "A800-80GB": "A100",
        "V100-SXM2-32GB": "V100", "V100-32GB": "V100", "RTX 3080x2": "RTX 3080", "RTX 2080 Ti x2": "RTX 2080 Ti"
    ]
    var speed: Int? { Self.throughput[Self.reference[name] ?? name] }
    var speedText: String {
        guard let speed else { return "—" }
        return (Self.reference[name] == nil ? "" : "≈") + String(speed)
    }
    var benchmark: String {
        guard speed != nil else { return "暂无可比数据" }
        let source = Self.reference[name].map { "参考 " + $0 } ?? "AutoDL 实测"
        return "\(source) · 单卡 ViT FP16 前向 · \(speedText) 张/秒"
    }
}

struct Region: Identifiable, Equatable {
    let id: String
    let name: String
    var signs: [String]
}

struct Stock: Equatable {
    let idle: Int
    let total: Int
}

struct Wallet {
    let label: String
    let assets: Int
    let vouchers: Int?
    let updated = Date()
}

struct DailySpending {
    let day: String
    let amount: Int

    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return calendar
    }()

    static func day(at date: Date) -> String {
        date.formatted(Date.ISO8601FormatStyle(timeZone: calendar.timeZone).year().month().day())
    }

    static func refreshDelay(from date: Date) -> TimeInterval {
        let midnight = calendar.dateInterval(of: .day, for: date)!.end
        return min(60, midnight.timeIntervalSince(date))
    }

    func amount(on date: Date) -> Int? {
        day == Self.day(at: date) ? amount : nil
    }
}

struct Machine: Identifiable, Equatable {
    let id: String
    let alias: String
    let stock: Stock
    let price: Int?  // 千分之一元 / 卡 / 小时
    let cpu: String
    let memory: String
    let cuda: String
    let processor: String

    var quote: String { price.map(yuan) ?? "未知" }
}

struct Pin: Identifiable, Codable, Equatable {
    let id: String
    let alias: String
    let regionID: String
    let regionName: String
    let gpu: String
}

enum PushChannel: String, CaseIterable, Codable {
    case none = "关闭", pushplus = "PushPlus", wxpusher = "WxPusher", serverchan = "Server酱", wecom = "企业微信群机器人"

    var hint: String {
        switch self {
        case .none: return ""
        case .pushplus: return "PushPlus Token"
        case .wxpusher: return "极简推送 SPT"
        case .serverchan: return "SendKey"
        case .wecom: return "Webhook 地址或 Key"
        }
    }
}

let defaultImage = "hub.kce.ksyun.com/autodl-image/torch:cuda12.4-cudnn-devel-ubuntu22.04-py312-torch2.5.1"

struct Preferences: Codable, Equatable {
    var gpu = "RTX 4090"
    var additionalGPUs: [String]?
    var models: [String] {
        get {
            if let pin = pins.first { return [pin.gpu] }
            return gpu.isEmpty ? [] : [gpu] + (additionalGPUs ?? [])
        }
        set {
            gpu = newValue.first ?? ""
            additionalGPUs = Array(newValue.dropFirst())
        }
    }

    var targetText: String {
        if models.isEmpty { return "选择型号" }
        if models.count == 1 { return models[0] }
        return "\(models[0]) 等 \(models.count) 款"
    }

    var regions = Set<String>()
    var count = 1
    var priceText = ""
    var interval = 5
    var image = defaultImage
    var privateImage = ""
    var subUser = false
    var pins = [Pin]()
    var push = PushChannel.none
    var sound = true
    var keepAwake = true

    var price: Int? {
        let raw = priceText.trimmed
        guard raw.range(of: #"^[0-9]{1,5}(\.[0-9]{1,3})?$"#, options: .regularExpression) != nil,
              let amount = Decimal(string: raw, locale: Locale(identifier: "en_US_POSIX")), amount > 0
        else { return nil }
        return NSDecimalNumber(decimal: amount * 1000).intValue
    }

    func matches(_ machine: Machine) -> Bool {
        guard machine.stock.idle >= count else { return false }
        if priceText.trimmed.isEmpty { return true }
        guard let cap = price, let quote = machine.price, quote > 0 else { return false }
        return quote <= cap
    }

    func selected(_ all: [Region]) -> [Region] {
        all.filter { regions.isEmpty || regions.contains($0.id) }
    }

    func validate(gpus: [GPU], locations: [Region], buy: Bool) throws {
        guard !locations.isEmpty, !gpus.isEmpty else { throw Problem("型号或地区尚未加载，请刷新目录。") }
        guard !models.isEmpty, Set(models).isSubset(of: Set(gpus.map(\.name))) else {
            throw Problem("请在目录中选择有效的 GPU 型号。")
        }
        let known = Set(locations.map(\.id))
        guard regions.isSubset(of: known), pins.allSatisfy({ known.contains($0.regionID) && models.contains($0.gpu) })
        else { throw Problem("地区或机器已变更，请重新选择。") }
        if buy || !priceText.trimmed.isEmpty {
            guard price != nil else { throw Problem("请输入大于 0 的每卡每小时限价，最多三位小数。") }
        }
        if buy {
            guard pins.isEmpty else { throw Problem("指定机器仅支持提醒。") }
            guard !image.trimmed.isEmpty || !privateImage.trimmed.isEmpty else { throw Problem("请在设置中填写开机镜像。") }
        }
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

func yuan(_ value: Int) -> String {
    let digits = value % 10 == 0 ? 2 : 3
    return "¥" + String(format: "%.*f", locale: Locale(identifier: "en_US_POSIX"), digits, Double(value) / 1000)
}

func expiry(_ token: String) -> Date? {
    let parts = token.split(separator: ".")
    guard parts.count == 3 else { return nil }
    var encoded = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
    encoded += String(repeating: "=", count: (4 - encoded.count % 4) % 4)
    guard let data = Data(base64Encoded: encoded),
          let payload = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let exp = payload["exp"] as? Double else { return nil }
    return Date(timeIntervalSince1970: exp)
}

struct Snapshot {
    var table: [String: Stock]
    var date = Date()
    var candidates: [String: Machine] = [:]
    var watched: [Machine] = []
    var checked = Set<String>()
}

struct Notice: Identifiable {
    let id = UUID()
    let title: String
    let detail: String
    var console = false
}
