import SwiftUI

let accent = Color(red: 0.22, green: 0.33, blue: 0.91)
let mint = Color(red: 0.06, green: 0.68, blue: 0.48)

struct ActionLabel: View {
    let text: String
    let icon: String
    var body: some View {
        Label(text, systemImage: icon).font(.system(size: 13, weight: .medium))
    }
}

struct PrimaryStyle: ButtonStyle {
    var color: Color = accent
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.white).frame(maxWidth: .infinity).frame(height: 42)
            .background(color.gradient, in: RoundedRectangle(cornerRadius: 11))
            .opacity(!enabled ? 0.46 : configuration.isPressed ? 0.7 : 1)
    }
}

struct MainView: View {
    @ObservedObject var model: Workspace

    var body: some View {
        Group {
            if model.showingServers && model.connected {
                ServersView(model: model, store: model.serverCenter)
            } else {
                inventory
            }
        }
        .frame(minWidth: 960, minHeight: 650)
        .ignoresSafeArea()
        .tint(accent)
        .alert(item: $model.note) { notice in
            if notice.console {
                return Alert(title: Text(notice.title), message: Text(notice.detail),
                             primaryButton: .default(Text("查看控制台")) { NSWorkspace.shared.open(consoleURL) },
                             secondaryButton: .cancel(Text("关闭")))
            }
            return Alert(title: Text(notice.title), message: Text(notice.detail), dismissButton: .default(Text("好")))
        }
    }

    private var inventory: some View {
        HStack(spacing: 0) {
            Sidebar(model: model).frame(width: 282).background(.bar)
            Divider()
            VStack(spacing: 0) {
                VStack(spacing: 22) {
                    HStack(spacing: 12) {
                        Text("库存监控").font(.system(size: 23, weight: .bold))
                        HStack(spacing: 6) {
                            Circle().fill(model.busy ? mint : Color.secondary).frame(width: 7, height: 7)
                            Text(model.status).font(.system(size: 12, weight: .medium))
                        }.padding(.horizontal, 10).padding(.vertical, 5)
                            .background(.secondary.opacity(0.09), in: Capsule())
                        Spacer()
                        if model.connected {
                            Button { model.showingServers = true } label: {
                                ActionLabel(text: "我的服务器", icon: "server.rack")
                                    .padding(.horizontal, 12).frame(height: 30)
                                    .background(accent.opacity(0.09), in: RoundedRectangle(cornerRadius: 8))
                            }.buttonStyle(.plain).foregroundStyle(accent).help("查看实例用量与开关机  ⌘2")
                        }
                        Button { NSWorkspace.shared.open(consoleURL) } label: {
                            ActionLabel(text: "实例控制台", icon: "arrow.up.right.square")
                        }.buttonStyle(.plain).foregroundStyle(.secondary)
                        Divider().frame(height: 16)
                        Button { model.refresh() } label: {
                            if model.refreshing { ProgressView().controlSize(.small) }
                            else { Image(systemName: "arrow.clockwise").font(.system(size: 15, weight: .medium)) }
                        }.buttonStyle(.plain).disabled(model.busy).help("刷新型号和库存  ⌘R")
                            .keyboardShortcut("r")
                    }
                    if model.connected {
                        Summary(model: model)
                    } else {
                        Welcome(model: model)
                    }
                    Inventory(model: model)
                }.padding(.horizontal, 28).padding(.top, 42)
                Divider()
                Button { model.panel = .events } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "terminal")
                        if let last = model.events.first {
                            Text(last.time, style: .time).monospacedDigit()
                            Text(last.message).lineLimit(1).foregroundStyle(last.warning ? Color.orange : Color.secondary)
                        } else { Text("正在读取 AutoDL 目录…") }
                        Spacer()
                        Text("运行记录")
                        Image(systemName: "chevron.right").font(.caption)
                    }.font(.system(size: 12)).foregroundStyle(.secondary).padding(.horizontal, 28)
                        .frame(height: 40).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }.background(Color(nsColor: .textBackgroundColor))
        }
        .sheet(item: $model.panel) { page in
            switch page {
            case .login: SettingsView(model: model, signIn: true)
            case .settings: SettingsView(model: model)
            case .events: EventView(model: model)
            case let .machines(region, gpu): MachinesView(model: model, region: region, gpu: gpu)
            }
        }
        .alert("确认自动开机并按量付费？", isPresented: $model.confirm) {
            Button("取消", role: .cancel) {}
            Button("确认并开始抢卡", role: .destructive) { model.start() }
        } message: {
            let p = model.config
            let rate = p.price ?? 0
            let image = p.privateImage.trimmed.isEmpty ? p.image : "私有镜像 " + p.privateImage
            Text("按优先级选择其中一款 · 每台 \(p.count) 张 · \(p.subUser ? "子账号" : "主账号")\n\(p.models.joined(separator: " → "))\n\(model.targets.map(\.name).joined(separator: "、"))\n每卡限价 \(yuan(rate))/时，合计最高报价 \(yuan(rate * p.count))/时\n\(image)\n\n匹配后立即创建 1 台新实例并停止监控。按提交前报价筛选，实际费用以 AutoDL 为准。用完请在「我的服务器」关机。")
        }
    }
}

private struct Sidebar: View {
    @ObservedObject var model: Workspace
    @Environment(\.colorScheme) var scheme
    @State private var pickingModels = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(nsImage: NSApplication.shared.applicationIconImage).resizable().frame(width: 41, height: 41)
                Text("GPUHawk").font(.system(size: 21, weight: .bold, design: .rounded))
                Spacer()
                Button { model.panel = .settings } label: {
                    Image(systemName: "gearshape").font(.system(size: 16))
                }.buttonStyle(.plain).disabled(model.busy).help("账号、镜像和推送  ⌘,")
                    .keyboardShortcut(",", modifiers: .command)
            }.padding(.top, 39).padding(.bottom, 22)
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 19) {
                    Picker("监控方式", selection: $model.buy) {
                        Text("仅提醒").frame(width: 104).tag(false)
                        Text("自动开机").frame(width: 104).tag(true)
                    }.pickerStyle(.segmented).labelsHidden().disabled(model.busy || !model.config.pins.isEmpty)
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            label("GPU 型号 · 可多选")
                            Spacer()
                            if model.config.models.count > 1 {
                                label("按勾选顺序优先")
                            }
                        }
                        Button { pickingModels.toggle() } label: {
                            HStack {
                                Image(systemName: "cpu")
                                Text(model.config.targetText).lineLimit(1).fontWeight(.medium)
                                Spacer()
                                Image(systemName: "chevron.up.chevron.down").font(.caption)
                            }.padding(.horizontal, 10).frame(height: 34).foregroundStyle(accent)
                                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                                .overlay(RoundedRectangle(cornerRadius: 8).stroke(.secondary.opacity(0.16)))
                        }.buttonStyle(.plain).disabled(model.refreshing || model.gpus.isEmpty || !model.config.pins.isEmpty)
                            .popover(isPresented: $pickingModels, arrowEdge: .trailing) {
                                ModelPicker(model: model)
                            }
                        if model.config.models.count > 1 {
                            Text(model.config.models.joined(separator: " → "))
                                .font(.caption).foregroundStyle(.secondary).lineLimit(3)
                                .help(model.config.models.joined(separator: " → "))
                        }
                    }
                    locations.disabled(model.busy)
                    Divider()
                    VStack(spacing: 14) {
                        HStack {
                            Text("单机卡数")
                            Spacer()
                            Stepper(value: $model.config.count, in: 1...8) {
                                Text("\(model.config.count) 张").monospacedDigit()
                            }.fixedSize()
                        }
                        HStack(spacing: 7) {
                            Text("每卡限价")
                            Spacer()
                            TextField(model.buy ? "必填" : "不限", text: $model.config.priceText)
                                .multilineTextAlignment(.trailing).frame(width: 72)
                            Text("元/时").foregroundStyle(.secondary)
                        }
                        HStack {
                            Text("轮询间隔")
                            Spacer()
                            Picker("轮询间隔", selection: $model.config.interval) {
                                ForEach([3, 5, 8, 10, 15, 20, 30, 45, 60, 120, 300], id: \.self) { Text("\($0) 秒").tag($0) }
                            }.labelsHidden().frame(width: 94)
                        }
                    }.disabled(model.busy)
                    if model.buy {
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: "bolt.fill")
                            Text(model.config.price.map { "整机报价上限 \(yuan($0 * model.config.count))/时。开机后按量计费。" } ?? "请设置每卡限价。匹配后自动创建 1 台付费实例。")
                        }.font(.system(size: 12)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                    }
                    if !model.config.pins.isEmpty {
                        label("指定机器 · 仅提醒")
                        ForEach(model.config.pins) { pin in
                            HStack {
                                Text("\(pin.regionName) / \(pin.alias)").lineLimit(1)
                                Spacer()
                                Button { model.config.pins.removeAll { $0.id == pin.id } } label: {
                                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                                }.buttonStyle(.plain).disabled(model.busy)
                            }
                        }
                    }
                }.padding(.horizontal, 2).padding(.bottom, 8)
            }
            Spacer(minLength: 8)
            if model.connected {
                WalletView(model: model)
            }
            Button { model.panel = model.connected ? .settings : .login } label: {
                HStack(spacing: 7) {
                    Circle().fill(model.connected ? mint : Color.secondary).frame(width: 7, height: 7)
                    Text("AutoDL").fontWeight(.medium)
                    Spacer()
                    Text(model.connected ? (model.config.subUser ? "子账号" : "已连接") : "未连接").foregroundStyle(.secondary)
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                }.font(.system(size: 12)).contentShape(Rectangle())
            }.buttonStyle(.plain).padding(.vertical, 14).disabled(model.busy)
            Button {
                if model.running { model.stop() } else { model.prepare() }
            } label: {
                Label(model.submitting ? "正在提交开机…" : model.running ? "停止监控" : model.buy ? "开始抢卡" : "开始监控",
                      systemImage: model.running ? "stop.fill" : model.buy ? "bolt.fill" : "play.fill")
            }.buttonStyle(PrimaryStyle(color: model.running ? .red : accent))
                .disabled(model.refreshing || model.submitting)
        }.padding(.horizontal, 21).padding(.bottom, 22)
    }

    func label(_ value: String) -> some View {
        Text(value).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
    }

    var locations: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                label("地区")
                Spacer()
                Button("全部") { model.config.regions.removeAll() }
                    .buttonStyle(.plain).font(.system(size: 12, weight: .medium))
                    .foregroundStyle(model.config.regions.isEmpty ? accent : Color.secondary)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 7) {
                ForEach(model.regions) { region in
                    let chosen = model.config.regions.contains(region.id)
                    Button {
                        if chosen { model.config.regions.remove(region.id) } else { model.config.regions.insert(region.id) }
                    } label: {
                        Text(region.name).font(.system(size: 12, weight: chosen ? .semibold : .regular))
                            .lineLimit(1).minimumScaleFactor(0.8).padding(.horizontal, 4).frame(maxWidth: .infinity).frame(height: 29)
                            .foregroundStyle(chosen ? .white : Color.primary)
                            .background(chosen ? accent : Color.primary.opacity(scheme == .dark ? 0.09 : 0.045),
                                        in: RoundedRectangle(cornerRadius: 7))
                    }.buttonStyle(.plain)
                }
            }
        }.disabled(!model.config.pins.isEmpty)
    }
}

private struct ModelPicker: View {
    @ObservedObject var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var filter = ""
    @State private var priceError: String?

    private var filtered: [GPU] {
        let query = filter.trimmed.replacingOccurrences(of: " ", with: "")
        return model.gpus.filter { query.isEmpty || ($0.name + $0.memory).replacingOccurrences(of: " ", with: "").localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text("已选 \(model.config.models.count) 款").font(.headline)
                Spacer()
                if model.busy { Text("监控中 · 仅查看").font(.caption).foregroundStyle(.secondary) }
                else { Button("清空") { model.config.models = [] } }
                Button("完成") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            TextField("搜索型号或显存", text: $filter)
            HStack {
                Text("型号")
                Spacer()
                Text("ViT FP16 ↓  张/秒")
                Text("显存").frame(width: 50, alignment: .trailing)
                Text("元/卡/时").frame(width: 75, alignment: .trailing)
            }.font(.caption).foregroundStyle(.secondary).padding(.horizontal, 7)
            ScrollView {
                LazyVStack(spacing: 3) {
                    ForEach(filtered) { gpu in
                        let index = model.config.models.firstIndex(of: gpu.name)
                        Button { model.toggleModel(gpu.name) } label: {
                            HStack(spacing: 10) {
                                Image(systemName: index == nil ? "square" : "checkmark.square.fill")
                                    .foregroundStyle(index == nil ? Color.secondary : accent)
                                Text(gpu.name).lineLimit(1)
                                Spacer()
                                if let index { Text("#\(index + 1)").foregroundStyle(accent) }
                                Text(gpu.speedText).monospacedDigit().frame(width: 54, alignment: .trailing).help(gpu.benchmark)
                                Text(gpu.memory).font(.caption).foregroundStyle(.secondary).frame(width: 50, alignment: .trailing)
                                quote(for: gpu.name)
                                    .frame(width: 75, alignment: .trailing)
                            }.padding(.horizontal, 7).frame(height: 30).contentShape(Rectangle())
                                .background(index == nil ? Color.clear : accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                        }.buttonStyle(.plain)
                    }
                }
            }
            VStack(spacing: 4) {
                Text(priceError ?? (model.connected ? "参考价取所选地区首批机器的最低按量报价，含已租机器。" : "登录 AutoDL 后可查看各型号的每卡时价。"))
                    .foregroundStyle(priceError == nil ? Color.secondary : Color.orange)
                Text("≈ 为同类卡性能参考值。按勾选顺序抢卡，成功一台即停。").foregroundStyle(.secondary)
            }.font(.caption)
        }.padding(16).frame(width: 490, height: 460)
            .task(id: filter) {
                priceError = nil
                do { try await model.loadPrices(filtered.map(\.name)) }
                catch { if !Task.isCancelled { priceError = "查价暂停 · " + error.localizedDescription } }
            }
    }

    @ViewBuilder
    private func quote(for name: String) -> some View {
        if let quote = model.prices[name] {
            Text(quote.value.map(yuan) ?? "—")
                .font(.system(size: 13, weight: .medium)).monospacedDigit()
                .help("报价查询于 \(quote.date.formatted(date: .omitted, time: .standard))")
        } else {
            Text(model.connected && priceError == nil ? "…" : "—").foregroundStyle(.secondary)
        }
    }
}

struct WalletView: View {
    @ObservedObject var model: Workspace

    var body: some View {
        VStack(spacing: 7) {
            HStack(spacing: 7) {
                Image(systemName: "wallet.pass.fill").foregroundStyle(accent)
                Text(model.wallet?.label ?? "账户余额").font(.system(size: 12, weight: .medium))
                Spacer(minLength: 2)
                if let amount = model.wallet?.assets {
                    Text(yuan(amount)).font(.system(size: 16, weight: .semibold, design: .rounded))
                        .monospacedDigit().foregroundStyle(amount < 0 ? Color.orange : Color.primary)
                        .lineLimit(1).minimumScaleFactor(0.75)
                } else {
                    Text(model.walletLoading ? "查询中" : "暂不可用").font(.caption).foregroundStyle(.secondary)
                }
                Button { model.refreshWallet() } label: {
                    Image(systemName: "arrow.clockwise").font(.system(size: 12, weight: .medium))
                        .frame(width: 18, height: 18)
                }.buttonStyle(.plain).disabled(model.walletLoading).help("刷新余额和今日花费")
            }
            if let wallet = model.wallet {
                HStack(spacing: 7) {
                    Image(systemName: "calendar").foregroundStyle(accent)
                    Text("今日花费")
                    Spacer(minLength: 2)
                    Text(model.spendingText).fontWeight(.semibold).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.75)
                        .padding(.trailing, 25)
                }
                .font(.system(size: 12))
                .help("按北京时间统计今天已入账的消费。充值和退款不计入，账单可能有延迟。")
                HStack {
                    if let voucher = wallet.vouchers { Text("代金券 \(yuan(voucher))") }
                    Spacer()
                    Text("\(wallet.updated, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute()) 更新")
                }.font(.caption).monospacedDigit().foregroundStyle(.secondary)
            }
        }.padding(.horizontal, 11).padding(.vertical, 10)
            .background(accent.opacity(0.065), in: RoundedRectangle(cornerRadius: 10))
            .help(model.walletError ?? "每分钟自动刷新")
    }
}

private struct Welcome: View {
    @ObservedObject var model: Workspace
    var body: some View {
        ZStack(alignment: .leading) {
            LinearGradient(colors: [Color(red: 0.095, green: 0.13, blue: 0.3), Color(red: 0.16, green: 0.26, blue: 0.69)],
                           startPoint: .leading, endPoint: .trailing)
            Radar()
            VStack(alignment: .leading, spacing: 9) {
                Text("连接 AutoDL 查看实时库存").font(.system(size: 20, weight: .semibold))
                Text("选择目标 GPU，有卡时通知你或自动开机。").foregroundStyle(.white.opacity(0.8))
                HStack(spacing: 19) {
                    Button { model.panel = .login } label: {
                        ActionLabel(text: "账号密码登录", icon: "person.crop.circle")
                            .padding(.horizontal, 15).frame(height: 32)
                            .foregroundStyle(Color(red: 0.13, green: 0.2, blue: 0.54))
                            .background(.white, in: RoundedRectangle(cornerRadius: 8))
                    }.buttonStyle(.plain).disabled(model.busy)
                    Button { NSWorkspace.shared.open(marketURL) } label: {
                        HStack(spacing: 5) { Text("打开官网"); Image(systemName: "arrow.up.right").font(.caption) }
                    }.buttonStyle(.plain)
                }.padding(.top, 9)
            }.foregroundStyle(.white).padding(.leading, 25)
        }.frame(height: 154).clipShape(RoundedRectangle(cornerRadius: 16))
    }
}

private struct Radar: View {
    var body: some View {
        Canvas { context, size in
            let center = CGPoint(x: size.width - 135, y: size.height * 0.52)
            for radius in stride(from: 32.0, through: 192, by: 32) {
                let rect = CGRect(x: center.x-radius, y: center.y-radius, width: radius*2, height: radius*2)
                context.stroke(Path(ellipseIn: rect), with: .color(.white.opacity(0.24 - radius / 1080)), lineWidth: 1)
            }
            for i in 0..<12 {
                let angle = Double(i) * .pi / 6
                var line = Path()
                line.move(to: center)
                line.addLine(to: CGPoint(x: center.x + 192*cos(angle), y: center.y + 192*sin(angle)))
                context.stroke(line, with: .color(.white.opacity(0.12)), lineWidth: 0.75)
            }
            var sweep = Path()
            sweep.move(to: center)
            sweep.addArc(center: center, radius: 128, startAngle: .degrees(-30), endAngle: .degrees(28), clockwise: false)
            sweep.closeSubpath()
            context.fill(sweep, with: .linearGradient(Gradient(colors: [.cyan.opacity(0.65), .clear]),
                                                       startPoint: CGPoint(x: center.x, y: center.y-45),
                                                       endPoint: CGPoint(x: center.x+35, y: center.y+25)))
            var ray = Path()
            ray.move(to: center)
            ray.addLine(to: CGPoint(x: center.x + 110.85, y: center.y-64))
            context.stroke(ray, with: .color(.cyan), lineWidth: 1.6)
            for (x, y) in [(-53.0, -36.0), (81, -16), (40, 48), (-118, 49)] {
                for r in [8.0, 3.6] {
                    let rect = CGRect(x: center.x+x-r, y: center.y+y-r, width: 2*r, height: 2*r)
                    context.fill(Path(ellipseIn: rect), with: .color(Color(red: 0.4, green: 1, blue: 0.89).opacity(r == 8 ? 0.2 : 1)))
                }
            }
            context.draw(Image(systemName: "cpu.fill").resizable(), in: CGRect(x: center.x-17, y: center.y-17, width: 34, height: 34))
        }.foregroundStyle(.white).allowsHitTesting(false)
    }
}

private struct Summary: View {
    @ObservedObject var model: Workspace

    var body: some View {
        HStack(spacing: 22) {
            VStack(alignment: .leading, spacing: 7) {
                Text(model.config.models.count > 1 ? "\(model.config.models.count) 款 GPU · 合计空闲" : "\(model.config.targetText) · 空闲卡数").font(.system(size: 13, weight: .medium)).lineLimit(1)
                HStack(alignment: .lastTextBaseline, spacing: 7) {
                    Text(model.snapshots.isEmpty ? "—" : "\(model.idle)").font(.system(size: 36, weight: .bold, design: .rounded))
                    Text("张").foregroundStyle(.secondary)
                }
                Text("已更新 \(model.snapshots.count) / \(model.targets.count) 个地区").font(.caption).foregroundStyle(.secondary)
            }.frame(minWidth: 145, alignment: .leading)
            Divider().frame(height: 72)
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Text("空闲趋势").fontWeight(.medium)
                    Spacer()
                    if let date = model.next {
                        Text("下轮查询").foregroundStyle(.secondary)
                        Text(date, style: .timer).monospacedDigit().frame(width: 50, alignment: .trailing)
                    } else { Text("已监控 \(model.rounds) 轮").foregroundStyle(.secondary) }
                }.font(.system(size: 12))
                if model.history.count < 2 {
                    Text("采集两轮完整库存后显示趋势").font(.caption).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    Canvas { ctx, size in
                        let high = Double(max(1, model.history.max() ?? 0))
                        var path = Path()
                        for (i,n) in model.history.enumerated() {
                            let p = CGPoint(x: size.width*Double(i)/Double(model.history.count-1),
                                            y: 4+(size.height-10)*(1-Double(n)/high))
                            if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
                        }
                        ctx.stroke(path, with: .color(accent), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
                        path.addLine(to: CGPoint(x: size.width,y: size.height))
                        path.addLine(to: CGPoint(x: 0,y: size.height))
                        ctx.fill(path, with: .linearGradient(Gradient(colors: [accent.opacity(0.26), .clear]), startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
                    }
                }
            }
        }.padding(.horizontal, 23).padding(.vertical, 20).frame(height: 136)
            .background(accent.opacity(0.065), in: RoundedRectangle(cornerRadius: 15))
    }
}
