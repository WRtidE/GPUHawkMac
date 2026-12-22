import SwiftUI
import Charts
import WebKit

struct ServersView: View {
    @ObservedObject var model: Workspace
    @ObservedObject var store: ServerCenter
    @State private var confirmation: PowerRequest?
    @State private var search = ""
    @State private var cursor: Date?

    private var filtered: [Server] {
        store.servers.filter { item in
            search.trimmed.isEmpty || [item.title, item.id, item.location, item.gpu].joined(separator: " ").localizedCaseInsensitiveContains(search.trimmed)
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 266).background(.bar)
            Divider()
            VStack(alignment: .leading, spacing: 18) {
                toolbar
                if let target = model.original {
                    HStack {
                        Image(systemName: "timer")
                        Text("等待原机 · " + target.server.title + " · " + target.server.location).lineLimit(1)
                        Spacer()
                        Button("停止等待") { model.stop() }.disabled(store.submitting)
                    }.foregroundStyle(accent)
                }
                if let error = store.failure {
                    Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
                if let server = store.current {
                    header(server)
                    if store.showingPanel, let url = store.panelURL {
                        LivePanel(url: url).id(server.id)
                    } else {
                        overview(server)
                    }
                } else if store.loading {
                    ProgressView("正在读取 AutoDL 实例…").frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ContentUnavailableView(store.failure == nil ? "暂无容器实例" : "无法载入实例", systemImage: "server.rack",
                                           description: Text(store.failure == nil ? "在 AutoDL 租用的容器实例会显示在这里。" : "请刷新重试，或返回库存监控重新登录。"))
                }
            }
            .padding(.horizontal, 26).padding(.top, 41).padding(.bottom, 20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(nsColor: .textBackgroundColor))
        }
        .task(id: store.revision) { await store.observe(model.api) }
        .onChange(of: store.selection) { _, _ in cursor = nil }
        .onDisappear { store.leave() }
        .sheet(item: $confirmation) { item in
            VStack(alignment: .leading, spacing: 16) {
                Text(item.waitForGPU ? "只等这台实例，有卡自动开机？" :
                     item.action == .start ? "确认启动已有实例？" : "确认关机并中断当前任务？")
                    .font(.title3.bold())
                Text(item.explanation).fixedSize(horizontal: false, vertical: true)
                if item.waitForGPU {
                    Text("每 5 秒检查原主机，卡够后自动开机。满租继续等，不另租。可随时停止等待，退出应用也会停止。")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Spacer()
                    Button("取消") { confirmation = nil }.keyboardShortcut(.cancelAction)
                    Button(item.waitForGPU ? "确认等待并自动开机" : "确认" + item.action.rawValue) {
                        confirmation = nil
                        if item.waitForGPU { model.start(original: item) }
                        else { Task { await store.submit(item, via: model.api) } }
                    }.buttonStyle(.borderedProminent).tint(item.action == .stop ? .red : accent)
                }
            }.padding(24).frame(width: 430)
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 16) {
            Button { model.showingServers = false } label: {
                HStack {
                    ActionLabel(text: "返回库存监控", icon: "chevron.left")
                    Spacer()
                    if model.running { Text(model.status).font(.caption).foregroundStyle(mint) }
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).foregroundStyle(accent).disabled(store.submitting)
            HStack {
                Text("我的服务器").font(.system(size: 21, weight: .bold))
                Spacer()
                Text("\(store.servers.filter(\.running).count) / \(store.servers.count) 运行中")
                    .font(.caption).monospacedDigit().foregroundStyle(.secondary)
            }
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("搜索名称、型号或地区", text: $search).textFieldStyle(.plain)
                if !search.isEmpty {
                    Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain)
                }
            }.padding(.horizontal, 10).frame(height: 32).background(.secondary.opacity(0.09), in: RoundedRectangle(cornerRadius: 8))
            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(filtered) { item in
                        let selected = store.selection == item.id
                        Button { store.select(item.id) } label: {
                            VStack(alignment: .leading, spacing: 7) {
                                HStack {
                                    Text(item.title).font(.headline).lineLimit(1)
                                    Spacer(minLength: 4)
                                    status(item)
                                }
                                HStack(spacing: 4) {
                                    Text(item.name.isEmpty ? item.id : item.gpuText).font(.system(size: 12)).lineLimit(1)
                                    Spacer(minLength: 0)
                                    if item.action == .start {
                                        availabilityLabel(item)
                                    } else if item.startedAt != nil {
                                        uptime(item, compact: true).font(.caption)
                                    }
                                }
                                Text(item.location.isEmpty ? item.id : item.location).font(.caption).lineLimit(1).foregroundStyle(.secondary)
                            }
                            .padding(12).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                            .background(selected ? accent.opacity(0.09) : Color.clear, in: RoundedRectangle(cornerRadius: 11))
                            .overlay(RoundedRectangle(cornerRadius: 11).stroke(selected ? accent.opacity(0.3) : .clear))
                        }.buttonStyle(.plain).disabled(store.submitting)
                    }
                    if filtered.isEmpty && !search.isEmpty { Text("没有匹配的实例").foregroundStyle(.secondary).padding(.top, 10) }
                }.padding(1)
            }
            WalletView(model: model)
        }.padding(.horizontal, 18).padding(.top, 45).padding(.bottom, 20)
    }

    private func availabilityLabel(_ server: Server) -> some View {
        let state: Server.Availability = store.failure == nil ? server.availability : .unknown
        return Text(state.rawValue).font(.caption.weight(.medium)).fixedSize()
            .foregroundStyle(state == .sufficient ? mint : Color.orange)
    }

    private func status(_ item: Server) -> some View {
        let color = item.running ? mint : item.action == .start ? Color.secondary : Color.orange
        return HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(item.statusText).font(.system(size: 11, weight: .medium)).lineLimit(1)
        }.foregroundStyle(color).fixedSize()
    }

    private func uptime(_ server: Server, compact: Bool = false) -> some View {
        let lastUpdate = store.failure == nil ? nil : store.updated
        return TimelineView(.periodic(from: .now, by: 1)) { tick in
            let duration = server.uptime(at: lastUpdate ?? tick.date) ?? "—"
            HStack(spacing: 4) {
                Image(systemName: "clock")
                Text(compact ? duration : "已运行 \(duration)").monospacedDigit()
            }
        }
        .foregroundStyle(.secondary).fixedSize()
        .help(server.startedAt.map { "本次开机 " + $0.formatted(date: .numeric, time: .standard) } ?? "暂无本次开机时间")
    }

    private var toolbar: some View {
        HStack(spacing: 13) {
            Text("实例监控").font(.system(size: 22, weight: .bold))
            if let time = store.updated {
                Text("\(time, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).second(.twoDigits)) 更新 · 每 5 秒")
                    .font(.caption).monospacedDigit().foregroundStyle(.secondary)
            }
            Spacer()
            Button { NSWorkspace.shared.open(consoleURL) } label: {
                ActionLabel(text: "实例控制台", icon: "arrow.up.right.square")
            }.buttonStyle(.plain).foregroundStyle(.secondary)
            Divider().frame(height: 16)
            Button { store.refresh() } label: {
                Image(systemName: "arrow.clockwise").font(.system(size: 15, weight: .medium))
            }.buttonStyle(.plain).keyboardShortcut("r").disabled(store.loading || store.submitting).help("刷新实例  ⌘R")
        }
    }

    private func header(_ server: Server) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Text(server.title).font(.system(size: 18, weight: .semibold)).lineLimit(1)
                status(server)
                if server.running { uptime(server).font(.callout) }
                Spacer(minLength: 4)
                if store.showingPanel {
                    Button("返回概览") { store.showingPanel = false }
                } else if store.panelURL != nil {
                    Button { store.showingPanel = true } label: {
                        Label("GPU 实时监控", systemImage: "waveform.path.ecg")
                    }.help("在应用内查看 AutoPanel 的每卡使用率和显存")
                }
                if store.submitting || store.waiting {
                    ProgressView().controlSize(.small)
                    Text(store.submitting ? "正在提交" : "等待状态更新").font(.caption)
                } else if let action = server.action {
                    Button { confirmation = store.request } label: {
                        Label(action.rawValue, systemImage: "power").padding(.horizontal, 5)
                    }.buttonStyle(.borderedProminent).tint(action == .start ? accent : .red)
                     .disabled(store.request == nil || model.original?.id == server.id)
                }
            }
            ViewThatFits(in: .horizontal) {
                connectionRow(server, compact: false)
                connectionRow(server, compact: true)
            }
            if server.action == .start {
                HStack(spacing: 8) {
                    availabilityLabel(server)
                    if store.failure != nil || server.availability == .unknown {
                        Text("等待原主机更新余量，暂不可开机")
                    } else if let until = server.reservedUntil, until > Date() {
                        Text("包时实例已预留 GPU")
                    } else if let idle = server.idleCards, let required = server.cards {
                        Text("原主机空闲 \(idle) 张 · 需要 \(required) 张")
                    }
                    if server.availability != .sufficient && model.original == nil {
                        Spacer()
                        if model.running {
                            Text("请先停止库存监控")
                        } else {
                            Button("有卡自动开机") { confirmation = store.waitRequest }
                                .disabled(store.waitRequest == nil || model.busy)
                                .help("只等这台原实例，需先读取配置和报价")
                        }
                    }
                }.font(.caption).foregroundStyle(.secondary)
            }
            if let notice = store.notice {
                HStack {
                    Text(notice).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button { store.notice = nil } label: { Image(systemName: "xmark.circle") }.buttonStyle(.plain)
                }.font(.callout).foregroundStyle(accent)
            }
            if let issue = store.detailIssue { Text(issue).font(.caption).foregroundStyle(.orange) }
        }
        .padding(17).background(accent.opacity(0.065), in: RoundedRectangle(cornerRadius: 14))
    }

    private func connectionRow(_ server: Server, compact: Bool) -> some View {
        HStack(spacing: 9) {
            Text(server.id).font(.system(.caption, design: .monospaced)).fixedSize().textSelection(.enabled)
            Text(server.location).lineLimit(1).help(server.location)
            Spacer(minLength: 2)
            if let ssh = server.ssh {
                SSHButtons(login: ssh, clipboard: model.sshClipboard, compact: compact)
                    .id(server.id)
                    .disabled(store.waiting || store.submitting || store.failure != nil)
                Spacer(minLength: 2)
            }
            Text(server.billingText).fixedSize()
            if server.billing == "payg", !server.withoutGPU, let price = store.specs?.price {
                Text("\(yuan(price))/时").fontWeight(.medium).foregroundStyle(.primary).fixedSize()
            }
        }.font(.system(size: 12)).foregroundStyle(.secondary)
    }

    private func overview(_ server: Server) -> some View {
        let spec = store.specs
        let selected = cursor.flatMap { time in store.samples.first(where: { $0.time == time }) }
        let sample = selected ?? store.samples.last
        let disk = server.running ? sample : (spec?.usage ?? server.usage)
        let cores = sample?.cores ?? (server.withoutGPU ? nil : spec?.cores)
        let capacity = sample?.limit ?? (server.withoutGPU ? nil : spec?.memory)
        let cpu = sample?.cpuLoad(cores)
        let gpu = sample?.gpu
        let multi = (server.cards ?? 1) > 1
        return ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                HStack(spacing: 14) {
                    Image(systemName: "cpu").font(.system(size: 25)).foregroundStyle(accent)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(server.withoutGPU ? "无卡模式" : server.gpuText).font(.title3.bold())
                        Text(server.withoutGPU ? "原配置 " + server.gpuText : "单卡显存 " + capacityText(spec?.cardMemory))
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 5) {
                        Text(cores.map { "\($0.formatted()) vCPU" } ?? "CPU").font(.headline)
                        Text(spec?.cpuName ?? "").font(.callout).foregroundStyle(.secondary).lineLimit(1)
                    }
                }.padding(.vertical, 6)
                HStack(spacing: 11) {
                    if !server.withoutGPU {
                        metric(multi ? "GPU 平均" : "GPU", icon: "display", fraction: gpu?.load, color: gpuTint,
                               detail: gpu.map { "显存 \($0.memoryMiB) MiB" } ?? (server.running ? "暂无读数" : server.statusText))
                    }
                    metric("CPU 总占比", icon: "cpu", fraction: cpu, color: accent,
                           detail: sample?.cpuPercent.map { String(format: "%.2f 核 · %.1f%%", $0 / 100, $0) } ?? "—")
                        .help("大字为占分配总核数的比例。下方与 AutoPanel 一致，100% 表示占满 1 核。")
                    metric("内存", icon: "memorychip", fraction: sample?.memoryLoad, color: mint,
                           detail: usageText(sample?.memory, capacity))
                    metric(server.running ? "数据盘" : "数据盘 · 上次记录", icon: "externaldrive", fraction: ratio(disk?.dataUsed, disk?.dataTotal), color: .orange,
                           detail: usageText(disk?.dataUsed, disk?.dataTotal))
                }
                if multi, let gpu {
                    DisclosureGroup("每卡用量") {
                        ForEach(gpu.cards) { card in
                            HStack(spacing: 12) {
                                Text("GPU \(card.id)").frame(width: 55, alignment: .leading)
                                bar(card.load, color: gpuTint)
                                Text(card.load.formatted(.percent)).frame(width: 54, alignment: .trailing)
                                Text("显存 \(card.memoryMiB) MiB").frame(width: 137, alignment: .trailing)
                            }.font(.callout).monospacedDigit().padding(.vertical, 4)
                        }
                    }.foregroundStyle(gpuTint)
                }
                HStack {
                    Label(server.running ? "系统盘" : "系统盘 · 上次记录", systemImage: "internaldrive")
                    Text(usageText(disk?.rootUsed, disk?.rootTotal)).monospacedDigit().foregroundStyle(.secondary)
                    Spacer()
                    if server.running && !server.withoutGPU && gpu == nil && sample != nil {
                        Text("GPU 数据暂不可用").foregroundStyle(.secondary)
                    }
                    if let sample {
                        Text(selected != nil ? "历史采样" : sample.fromPanel ? "AutoPanel 采样" : "基础监控更新")
                        Text(sample.time, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).second(.twoDigits)).monospacedDigit()
                    }
                }.font(.callout)
                Divider()
                if server.running {
                    LoadHistory(points: store.samples, cores: cores, cursor: $cursor)
                } else {
                    ContentUnavailableView(server.statusText, systemImage: "power",
                                           description: Text("实例运行后可查看实时资源用量。"))
                        .frame(height: 165)
                }
            }.padding(.horizontal, 2).padding(.bottom, 8)
        }
    }

    private func capacityText(_ bytes: Int?) -> String {
        guard let bytes, bytes > 0 else { return "—" }
        return (Double(bytes) / 1_073_741_824).formatted(.number.precision(.fractionLength(0...1))) + " GB"
    }

    private func usageText(_ used: Int?, _ total: Int?) -> String {
        guard let used else { return total == nil ? "—" : "容量 " + capacityText(total) }
        return String(format: "%.1f / ", Double(used) / 1_073_741_824) + capacityText(total)
    }

    private func ratio(_ used: Int?, _ total: Int?) -> Double? {
        guard let used, let total, total > 0 else { return nil }
        return Double(used) / Double(total)
    }

    private func bar(_ fraction: Double?, color: Color) -> some View {
        GeometryReader { area in
            Capsule().fill(.secondary.opacity(0.13))
                .overlay(alignment: .leading) {
                    Capsule().fill(color).frame(width: area.size.width * min(1, max(0, fraction ?? 0)))
                }
        }.frame(height: 6)
    }

    private func metric(_ name: String, icon: String, fraction: Double?, color: Color, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(name, systemImage: icon).font(.system(size: 13, weight: .medium)).foregroundStyle(color)
            Text(fraction.map { $0.formatted(.percent.precision(.fractionLength(0...1))) } ?? "—")
                .font(.system(size: 25, weight: .semibold, design: .rounded))
            bar(fraction, color: color)
            Text(detail).font(.callout).lineLimit(1).minimumScaleFactor(0.82).foregroundStyle(.secondary)
        }.monospacedDigit().padding(13).frame(maxWidth: .infinity, alignment: .leading)
            .background(.secondary.opacity(0.065), in: RoundedRectangle(cornerRadius: 12))
    }
}

private let gpuTint = Color(red: 0.58, green: 0.29, blue: 0.88)

private struct SSHButtons: View {
    let login: SSHLogin
    let clipboard: SSHClipboard
    let compact: Bool
    @State private var feedback: SSHLogin.Field?
    @State private var success = false

    var body: some View {
        HStack(spacing: compact ? 10 : 13) {
            button(.command, compact ? "SSH 命令" : "复制 SSH 命令", "terminal", "复制可在终端执行的 SSH 命令")
            button(.link, compact ? "链接" : "复制链接", "link", "复制 ssh:// 链接，供 SSH 客户端使用")
            button(.password, compact ? "密码" : "复制密码", "key", "复制 SSH 密码到本机，60 秒后自动清除")
        }
        .fixedSize()
        .buttonStyle(.plain)
        .task(id: feedback) {
            guard feedback != nil else { return }
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            feedback = nil
        }
    }

    private func button(_ field: SSHLogin.Field, _ title: String, _ icon: String, _ hint: String) -> some View {
        let available = login.value(field) != nil
        return Button {
            success = clipboard.copy(field, from: login)
            feedback = field
        } label: {
            HStack(spacing: 4) {
                Image(systemName: icon)
                Text(title)
            }
            .opacity(feedback == field ? 0 : 1)
            .overlay {
                if feedback == field {
                    Text(success ? "已复制" : "失败").foregroundStyle(success ? mint : .red).fixedSize()
                }
            }
            .contentShape(Rectangle())
        }
        .disabled(!available)
        .foregroundStyle(available ? accent : .secondary)
        .help(available ? hint : "AutoDL 暂未提供此项，请刷新实例或查看控制台")
    }
}

private struct LoadHistory: View {
    let points: [ResourceUsage]
    let cores: Double?
    @Binding var cursor: Date?

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 14) {
                Text("资源趋势").font(.headline)
                Text(points.last?.fromPanel == true ? "近 30 分钟 · 悬停查看读数" : "悬停查看读数").foregroundStyle(.secondary)
                Spacer()
                if points.contains(where: { $0.gpu != nil }) {
                    Label("GPU", systemImage: "circle.fill").foregroundStyle(gpuTint)
                }
                Label("CPU 总占比", systemImage: "circle.fill").foregroundStyle(accent)
                Label("内存", systemImage: "circle.fill").foregroundStyle(mint)
            }.font(.caption)
            if points.count < 2 {
                Text("采集两次用量后显示趋势").font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 116)
            } else {
                history
                    .chartOverlay { proxy in
                        GeometryReader { geometry in
                            Rectangle().fill(.clear).contentShape(Rectangle())
                                .onContinuousHover { phase in
                                    guard case .active(let position) = phase, let frame = proxy.plotFrame,
                                          geometry[frame].contains(position),
                                          let time: Date = proxy.value(atX: position.x - geometry[frame].minX) else {
                                        cursor = nil
                                        return
                                    }
                                    let nearest = points.min { abs($0.time.timeIntervalSince(time)) < abs($1.time.timeIntervalSince(time)) }
                                    if cursor != nearest?.time { cursor = nearest?.time }
                                }
                        }
                    }
                    .frame(height: 148)
            }
        }.onDisappear { cursor = nil }
    }

    private var history: some View {
        let groups = points.split { $0.gpu == nil }
        return Chart {
            ForEach(points, id: \.time) { point in
                if let load = point.cpuLoad(cores) {
                    LineMark(x: .value("时间", point.time), y: .value("CPU 总占比", load), series: .value("资源", "CPU"))
                        .foregroundStyle(accent)
                }
                if let load = point.memoryLoad {
                    LineMark(x: .value("时间", point.time), y: .value("内存", load), series: .value("资源", "内存"))
                        .foregroundStyle(mint)
                }
            }
            ForEach(groups.indices, id: \.self) { index in
                ForEach(groups[index], id: \.time) { point in
                    if let load = point.gpu?.load {
                        LineMark(x: .value("时间", point.time), y: .value("GPU", load), series: .value("资源", "GPU\(index)"))
                            .foregroundStyle(gpuTint)
                    }
                }
            }
            if let cursor {
                RuleMark(x: .value("采样", cursor)).foregroundStyle(Color.secondary.opacity(0.6))
            }
        }
        .chartYScale(domain: 0...1)
        .chartYAxis { AxisMarks(values: [0.0, 0.5, 1.0]) { _ in AxisGridLine(); AxisValueLabel(format: Decimal.FormatStyle.Percent()) } }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 5)) { _ in
                AxisValueLabel(format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits), collisionResolution: .greedy,
                               horizontalSpacing: 6)
            }
        }
    }
}

private struct LivePanel: View {
    let url: URL
    @State private var error = false
    @State private var loading = true
    @State private var attempt = 0

    var body: some View {
        ZStack {
            if error {
                ContentUnavailableView {
                    Label("AutoPanel 暂时无法连接", systemImage: "network.slash")
                } description: {
                    Text("刚开机时，监控服务可能需要一点时间启动。")
                } actions: {
                    Button("重新加载") { attempt += 1; loading = true; error = false }
                }
            } else {
                PanelBrowser(url: url, loading: $loading, error: $error).id(attempt)
                if loading { ProgressView("连接实例监控…") }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct PanelBrowser: NSViewRepresentable {
    let url: URL
    @Binding var loading: Bool
    @Binding var error: Bool

    func makeCoordinator() -> Delegate { Delegate(self) }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: .zero, configuration: configuration)
        web.pageZoom = 0.72
        web.navigationDelegate = context.coordinator
        web.load(URLRequest(url: url, timeoutInterval: 20))
        return web
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {}
    static func dismantleNSView(_ nsView: WKWebView, coordinator: Delegate) {
        nsView.navigationDelegate = nil
        nsView.stopLoading()
    }

    final class Delegate: NSObject, WKNavigationDelegate {
        let view: PanelBrowser
        init(_ view: PanelBrowser) { self.view = view }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { view.loading = false }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            if (error as NSError).code != NSURLErrorCancelled { view.error = true }
        }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            if (error as NSError).code != NSURLErrorCancelled { view.error = true }
        }
        func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                     decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
            if response.isForMainFrame, let http = response.response as? HTTPURLResponse, http.statusCode >= 400 {
                view.error = true
                decisionHandler(.cancel)
            } else { decisionHandler(.allow) }
        }
    }
}
