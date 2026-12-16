import SwiftUI

struct Inventory: View {
    @ObservedObject var model: Workspace
    @State private var search = ""
    @State private var catalog = false
    @State private var focus = ""

    private var filtered: [GPU] {
        model.gpus.filter { gpu in
            let query = search.trimmed.replacingOccurrences(of: " ", with: "")
            return query.isEmpty || (gpu.name + gpu.memory).replacingOccurrences(of: " ", with: "").localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                if model.connected && model.config.pins.isEmpty {
                    Picker("浏览库存", selection: $catalog) {
                        Text("目标库存").tag(false)
                        Text("全部型号").tag(true)
                    }.pickerStyle(.segmented).labelsHidden().frame(width: 190)
                } else if model.connected {
                    Text("指定机器").font(.system(size: 16, weight: .semibold))
                } else {
                    Text("型号目录").font(.system(size: 16, weight: .semibold))
                    Text("\(model.gpus.count) 款 · \(model.regions.count) 个地区").font(.system(size: 12)).foregroundStyle(.secondary)
                }
                Spacer()
                if !model.connected || catalog {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("搜索型号或显存", text: $search).textFieldStyle(.plain)
                        if !search.isEmpty {
                            Button { search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }.buttonStyle(.plain)
                        }
                    }.padding(.horizontal, 10).frame(width: 189, height: 30)
                        .background(.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                } else {
                    if model.config.models.count > 1 {
                        Picker("筛选显示", selection: $focus) {
                            Text("全部目标").tag("")
                            ForEach(model.config.models, id: \.self) { Text($0).tag($0) }
                        }.labelsHidden().frame(width: 176)
                    }
                    Button { NSWorkspace.shared.open(marketURL) } label: { ActionLabel(text: "前往租用", icon: "arrow.up.right") }
                        .buttonStyle(.plain).foregroundStyle(accent).frame(height: 30)
                }
            }
            if !model.connected || catalog { gpuList }
            else if model.config.pins.isEmpty { regions }
            else { pinned }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .onChange(of: model.config.models) { _, names in if !names.contains(focus) { focus = "" } }
            .onChange(of: model.running) { _, started in if started { catalog = false } }
    }

    var gpuList: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text("GPU 型号").frame(maxWidth: .infinity, alignment: .leading)
                Text("ViT FP16 ↓").frame(width: 78).help("AutoDL 单卡前向吞吐量（张/秒），≈ 表示参考同类卡")
                Text("显存").frame(width: 120, alignment: .leading)
                if model.connected { Text("所选地区空闲").frame(width: 95) }
                Text("监控目标").frame(width: 80)
            }.columnStyle()
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(filtered) { gpu in
                        let selected = model.config.models.contains(gpu.name)
                        Button {
                            model.toggleModel(gpu.name)
                        } label: {
                            HStack(spacing: 12) {
                                HStack(spacing: 10) {
                                    Image(systemName: "cpu").font(.system(size: 15))
                                        .foregroundStyle(selected ? accent : Color.secondary)
                                    Text(gpu.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                                }.frame(maxWidth: .infinity, alignment: .leading)
                                Text(gpu.speedText).monospacedDigit().frame(width: 78).help(gpu.benchmark)
                                HStack(spacing: 10) {
                                    Text(gpu.memory).monospacedDigit().frame(width: 51, alignment: .leading)
                                    ZStack(alignment: .leading) {
                                        Capsule().fill(.secondary.opacity(0.13)).frame(width: 55)
                                        Capsule().fill(selected ? accent : accent.opacity(0.55))
                                            .frame(width: 55 * min(1, Double(gpu.gb)/96))
                                    }.frame(height: 5)
                                }.frame(width: 120, alignment: .leading)
                                if model.connected {
                                    let counts = model.snapshots.values.compactMap { $0.table[gpu.name]?.idle }
                                    Text(counts.isEmpty ? "—" : String(counts.reduce(0, +))).monospacedDigit().frame(width: 95)
                                }
                                if selected {
                                    Label("已选", systemImage: "checkmark.circle.fill").foregroundStyle(accent).frame(width: 80)
                                } else {
                                    Text("添加").foregroundStyle(.secondary).frame(width: 80)
                                }
                            }.padding(.horizontal, 14).frame(height: 43).contentShape(Rectangle())
                                .background(selected ? accent.opacity(0.07) : Color.clear, in: RoundedRectangle(cornerRadius: 7))
                        }.buttonStyle(.plain).disabled(model.busy || !model.config.pins.isEmpty)
                        Divider().opacity(0.5)
                    }
                    if filtered.isEmpty {
                        Text(model.gpus.isEmpty ? (model.refreshing ? "正在加载…" : "暂无目录，点击右上角刷新") : "没有匹配的 GPU")
                            .foregroundStyle(.secondary).padding(35)
                    }
                }
            }
        }
    }

    var regions: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Text("地区").frame(width: 86, alignment: .leading)
                Text("空闲 / 总数").frame(width: 98, alignment: .leading)
                Text("匹配机器").frame(maxWidth: .infinity, alignment: .leading)
                Text("每卡时价").frame(width: 78, alignment: .leading)
                Text("更新时间").frame(width: 77)
                Text("操作").frame(width: 64)
            }.columnStyle()
            ScrollView {
                LazyVStack(spacing: 0) {
                    if model.config.models.isEmpty {
                        Text("请在左侧勾选要监控的 GPU 型号").foregroundStyle(.secondary).padding(35)
                    }
                    ForEach(model.config.models.filter { focus.isEmpty || focus == $0 }, id: \.self) { gpu in
                        // 同一地区会出现在多个型号下，将地区行的标识限定在各自的型号内。
                        VStack(spacing: 0) {
                            if model.config.models.count > 1 {
                                HStack {
                                    Text(gpu).font(.headline)
                                    Spacer()
                                    let count = model.snapshots.values.compactMap { $0.table[gpu]?.idle }
                                    if !count.isEmpty { Text("空闲 \(count.reduce(0, +)) 张").font(.caption).foregroundStyle(.secondary) }
                                }.padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 6)
                            }
                            ForEach(model.targets) { region in
                                regionRow(region, gpu: gpu)
                                Divider().opacity(0.5)
                            }
                        }
                    }
                }
            }
        }
    }

    private func regionRow(_ region: Region, gpu: String) -> some View {
        let data = model.snapshots[region.id]
        let stock = data?.table[gpu]
        let machine = data?.candidates[gpu]
        return HStack(spacing: 6) {
            Text(region.name).fontWeight(.medium).frame(width: 86, alignment: .leading)
            Text(stock.map { "\($0.idle) / \($0.total)" } ?? (data == nil ? "—" : "无此型号"))
                .monospacedDigit().foregroundStyle(machine == nil ? Color.secondary : mint).frame(width: 98, alignment: .leading)
            Text(machine?.alias ?? (data?.checked.contains(gpu) == true && stock != nil ? "无匹配" : "—"))
                .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            Text(machine?.quote ?? "—").monospacedDigit().frame(width: 78, alignment: .leading)
            Text(data?.date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute().second()) ?? "—")
                .font(.caption).monospacedDigit().foregroundStyle(.secondary).frame(width: 77)
            Button("明细 ›") { model.panel = .machines(region, gpu) }
                .buttonStyle(.plain).foregroundStyle(accent).frame(width: 64)
        }.padding(.horizontal, 14).frame(height: 44)
            .background(machine == nil ? Color.clear : mint.opacity(0.085), in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle()).onTapGesture(count: 2) { model.panel = .machines(region, gpu) }
    }

    var pinned: some View {
        VStack(spacing: 0) {
            HStack {
                Text("地区 / 机器").frame(maxWidth: .infinity, alignment: .leading)
                Text("空闲 / 总数").frame(width: 120)
                Text("每卡时价").frame(width: 100)
                Text("状态").frame(width: 100)
            }.columnStyle()
            ScrollView {
                ForEach(model.config.pins) { pin in
                    let result = model.snapshots[pin.regionID]
                    let machine = result?.watched.first { $0.id == pin.id }
                    let available = machine.map(model.config.matches) ?? false
                    HStack {
                        Text("\(pin.regionName) / \(pin.alias)").frame(maxWidth: .infinity, alignment: .leading)
                        Text(machine.map { "\($0.stock.idle) / \($0.stock.total)" } ?? "—").frame(width: 120)
                        Text(machine?.quote ?? "—").frame(width: 100)
                        Text(available ? "可用" : result == nil ? "待查询" : machine == nil ? "未找到" : "未满足")
                            .foregroundStyle(available ? mint : Color.secondary).frame(width: 100)
                    }.padding(.horizontal, 14).frame(height: 42)
                    Divider()
                }
            }
        }
    }
}

extension View {
    func columnStyle() -> some View {
        self.font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
            .padding(.horizontal, 14).frame(height: 34)
            .background(.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 7))
    }
}

struct MachinesView: View {
    @ObservedObject var model: Workspace
    let region: Region
    let gpu: String
    @State private var rows = [Machine]()
    @State private var page = 1
    @State private var last = 1
    @State private var error = ""
    @State private var loading = false
    @State private var query = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("\(region.name) · \(gpu)").font(.title2.bold())
                Spacer()
                TextField("在本页搜索机器", text: $query).frame(width: 155)
            }
            HStack {
                Text("机器").frame(width: 105, alignment: .leading)
                Text("空闲").frame(width: 54)
                Text("每卡时价").frame(width: 74)
                Text("CPU/卡").frame(width: 66)
                Text("内存/卡").frame(width: 72)
                Text("CUDA").frame(width: 60)
                Text("CPU 型号").frame(maxWidth: .infinity, alignment: .leading)
                Text("仅提醒").frame(width: 72)
            }.columnStyle()
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(rows.filter { query.isEmpty || $0.alias.localizedCaseInsensitiveContains(query) || $0.id.contains(query) }) { machine in
                        let pinned = model.config.pins.contains { $0.id == machine.id }
                        HStack {
                            Text(machine.alias).lineLimit(1).frame(width: 105, alignment: .leading).help(machine.id)
                            Text("\(machine.stock.idle)/\(machine.stock.total)").frame(width: 54)
                            Text(machine.quote).frame(width: 74)
                            Text(machine.cpu).frame(width: 66)
                            Text(machine.memory).frame(width: 72)
                            Text(machine.cuda).frame(width: 60)
                            Text(machine.processor).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).help(machine.processor)
                            Button(pinned ? "移除" : "盯这台") { model.pin(machine, at: region, gpu: gpu) }
                                .disabled(model.busy).frame(width: 72)
                        }.font(.system(size: 12)).padding(.horizontal, 14).frame(height: 40)
                        Divider()
                    }
                    if loading { ProgressView().padding(25) }
                    else if !error.isEmpty { Text(error).foregroundStyle(.orange).padding(25) }
                    else if rows.isEmpty { Text("暂无机器").foregroundStyle(.secondary).padding(25) }
                }
            }
            HStack {
                Button("上一页") { page -= 1 }.disabled(page <= 1 || loading)
                Text("\(page) / \(last)").monospacedDigit()
                Button("下一页") { page += 1 }.disabled(page >= last || loading)
                Spacer()
                Text(model.busy ? "停止监控后可指定机器" : "指定后仅监控所选机器，并切换到仅提醒").foregroundStyle(.secondary)
                Spacer()
                Button("完成") { model.panel = nil }.keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 874, height: 510)
        .task(id: page) {
            rows = []
            loading = true
            error = ""
            do {
                let result = try await model.api.page(region.signs, gpu: gpu, index: page)
                rows = result.machines
                last = result.last
            } catch let problem { error = problem.localizedDescription }
            loading = false
        }
    }
}

struct EventView: View {
    @ObservedObject var model: Workspace
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("运行记录").font(.title2.bold())
                Spacer()
                Button("完成") { model.panel = nil }.keyboardShortcut(.defaultAction)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 9) {
                    ForEach(model.events) { event in
                        HStack(alignment: .top, spacing: 13) {
                            Text(event.time.formatted(date: .omitted, time: .standard)).monospacedDigit().foregroundStyle(.secondary)
                            Text(event.message).foregroundStyle(event.warning ? Color.orange : Color.primary).textSelection(.enabled)
                        }
                        Divider()
                    }
                }
            }
        }.padding(24).frame(width: 670, height: 420)
    }
}
