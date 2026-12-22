import Foundation

func isGPUShortage(_ reason: String) -> Bool {
    let text = reason.filter { !$0.isWhitespace }
    return ["已满租", "已租满", "空闲GPU不足", "GPU数量不足", "已被租用", "GPU资源不足", "GPU不足"].contains(where: text.contains)
}

struct Match {
    let key: String
    let gpu: String
    let message: String
}

struct Turn {
    var snapshots: [String: Snapshot] = [:]
    var matches: [Match] = []
    var observed = Set<String>()
    var failures: [String] = []
    var terminal: Notice?
    var throttled = false
}

struct Availability {
    private var active = Set<String>()

    mutating func update(_ turn: Turn) -> [Match] {
        let fresh = turn.matches.filter { !active.contains($0.key) }
        active.subtract(turn.observed)
        active.formUnion(turn.matches.map(\.key))
        return fresh
    }
}

@MainActor
struct Monitor {
    let service: AutoDL
    let config: Preferences
    let regions: [Region]
    let buy: Bool

    func scan(onUpdate: (String, Snapshot) -> Void, submitting: (Bool) -> Void) async throws -> Turn {
        var turn = Turn()
        var unavailable = Set<String>()
        for (priority, gpu) in config.models.enumerated() {
            for region in regions {
                try Task.checkCancellation()
                do {
                    if !config.pins.isEmpty {
                        let machines = try await service.watched(region, gpu: gpu, config: config)
                        let snapshot = Snapshot(table: [:], watched: machines)
                        turn.snapshots[region.id] = snapshot
                        onUpdate(region.id, snapshot)
                        turn.observed.formUnion(config.pins.filter { $0.regionID == region.id }.map(\.id))
                        for machine in machines where config.matches(machine) {
                            turn.matches.append(Match(key: machine.id, gpu: gpu, message: description(region, gpu, machine)))
                        }
                        continue
                    }

                    // 每个地区的库存表包含所有型号，同一轮内按型号优先级复用。
                    if priority == 0 {
                        let table = try await service.inventory(region)
                        turn.snapshots[region.id] = Snapshot(table: table)
                    }
                    guard var snapshot = turn.snapshots[region.id] else { continue }
                    let key = region.id + "/" + gpu
                    if let stock = snapshot.table[gpu], stock.idle >= config.count {
                        onUpdate(region.id, snapshot)
                        let match = try await firstMatch(in: region, gpu: gpu) { machine in
                            guard buy else { return true }
                            guard !unavailable.contains(machine.id) else { return false }
                            var pending = snapshot
                            pending.candidates[gpu] = machine
                            onUpdate(region.id, pending)
                            switch try await submit(machine, in: region, gpu: gpu, submitting: submitting) {
                            case .unavailable(let reason):
                                unavailable.insert(machine.id)
                                turn.failures.append("\(region.name) · \(gpu) · \(machine.alias) · \(reason) · 继续抢卡")
                                onUpdate(region.id, snapshot)
                                return false
                            case .stop(let notice):
                                turn.terminal = notice
                                return true
                            }
                        }
                        if let match {
                            snapshot.candidates[gpu] = match
                            turn.matches.append(Match(key: key, gpu: gpu, message: description(region, gpu, match)))
                        }
                    }
                    turn.observed.insert(key)
                    snapshot.checked.insert(gpu)
                    turn.snapshots[region.id] = snapshot
                    onUpdate(region.id, snapshot)
                    if turn.terminal != nil { return turn }
                } catch ServiceError.auth {
                    throw ServiceError.auth
                } catch ServiceError.throttled {
                    turn.throttled = true
                    return turn
                } catch {
                    try Task.checkCancellation()
                    turn.failures.append("\(region.name) · \(gpu) · \(error.localizedDescription)")
                }
            }
        }
        return turn
    }

    private func firstMatch(in region: Region, gpu: String, accept: (Machine) async throws -> Bool) async throws -> Machine? {
        var number = 1
        while true {
            let page = try await service.page(region.signs, gpu: gpu, need: config.count, index: number)
            for machine in page.machines where config.matches(machine) {
                if try await accept(machine) { return machine }
            }
            if number >= page.last { return nil }
            number += 1
        }
    }

    private enum OrderResult {
        case unavailable(String)
        case stop(Notice)
    }

    private func submit(_ machine: Machine, in region: Region, gpu: String, submitting: (Bool) -> Void) async throws -> OrderResult {
        try Task.checkCancellation()
        submitting(true)
        defer { submitting(false) }
        let message = description(region, gpu, machine)
        do {
            try await service.order(machine: machine, config: config)
            return .stop(Notice(title: "AutoDL 已受理开机", detail: "\(message)\n已停止监控。可在「我的服务器」查看实例并关机。", console: true))
        } catch ServiceError.refused(let reason) {
            if isGPUShortage(reason) {
                return .unavailable(reason)
            }
            return .stop(Notice(title: "AutoDL 拒绝开机", detail: reason, console: true))
        } catch ServiceError.auth {
            throw ServiceError.auth
        } catch {
            return .stop(Notice(title: "开机结果待核实", detail: "\(message)\n\(error.localizedDescription) 已停止提交，请先到控制台核对实例。", console: true))
        }
    }

    private func description(_ region: Region, _ gpu: String, _ machine: Machine) -> String {
        let rate = machine.price.map { "\(yuan($0))/卡/时，合计 \(yuan($0 * config.count))/时" } ?? "报价未知"
        return "\(region.name) · \(machine.alias) · \(gpu) × \(config.count) · \(rate)"
    }
}
