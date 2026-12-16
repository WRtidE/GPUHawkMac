import SwiftUI

struct SettingsView: View {
    @ObservedObject var model: Workspace
    @State private var draft: Preferences
    @State private var token: String
    @State private var key: String
    @State private var message = ""
    @State private var saving = false
    @State private var tab = 0

    @State private var signIn: Bool
    @State private var advanced = false

    init(model: Workspace, signIn: Bool = false) {
        _signIn = State(initialValue: signIn)
        self.model = model
        _draft = State(initialValue: model.config)
        _token = State(initialValue: model.token)
        _key = State(initialValue: model.pushKey)
    }

    var body: some View {
        if signIn {
            SignInView(subUser: $draft.subUser, save: { session in
                try await model.save(draft, login: session, key: key, verify: true)
            }, manual: {
                advanced = true
                signIn = false
            }, cancel: { model.panel = nil })
        } else {
            preferences
        }
    }

    var preferences: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                Text("偏好设置").font(.title2.bold())
                Spacer()
                Picker("设置", selection: $tab) {
                    Text("AutoDL 账号").tag(0)
                    Text("开机镜像").tag(1)
                    Text("通知与监控").tag(2)
                }.pickerStyle(.segmented).labelsHidden().frame(width: 336)
            }
            Group {
                switch tab {
                case 0: account
                case 1: image
                default: delivery
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            Divider()
            HStack {
                if saving { ProgressView().controlSize(.small) }
                Text(message).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                Spacer()
                Button("取消") { model.panel = nil }.keyboardShortcut(.cancelAction)
                Button(tab == 0 && !token.trimmed.isEmpty ? "验证并保存" : "保存") {
                    saving = true
                    message = ""
                    Task {
                        do { try await model.save(draft, login: token, key: key, verify: tab == 0) }
                        catch { message = error.localizedDescription }
                        saving = false
                    }
                }.keyboardShortcut(.defaultAction)
            }
        }.padding(26).frame(width: 570, height: 416)
            .disabled(saving).interactiveDismissDisabled(saving)
            .onChange(of: tab) { _, _ in message = "" }
    }

    var account: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: "person.crop.circle.fill").font(.system(size: 32)).foregroundStyle(accent)
                VStack(alignment: .leading, spacing: 3) {
                    Text(token.isEmpty ? "登录 AutoDL" : model.connected ? "AutoDL 已连接" : "请重新登录").font(.headline)
                    if let date = expiry(token) {
                        Text(date < Date() ? "登录已过期" : "到期日 " + date.formatted(date: .numeric, time: .omitted))
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text("在应用内完成官网登录").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button(token.isEmpty ? "账号密码登录" : "重新登录") { signIn = true }.buttonStyle(.borderedProminent)
            }
            Label("密码只交给 AutoDL 官网。GPUHawk 将登录会话存入本机钥匙串。", systemImage: "lock.fill")
                .font(.caption).foregroundStyle(.secondary)
            Divider()
            DisclosureGroup("手动连接", isExpanded: $advanced) {
                VStack(alignment: .leading, spacing: 10) {
                    SecureField("网页登录 Token", text: $token)
                    Toggle("使用 AutoDL 子账号", isOn: $draft.subUser)
                    Text("粘贴官网请求标头中 authorization 的值。开发者 Token 不适用。")
                        .font(.caption).foregroundStyle(.secondary)
                }.padding(.top, 7)
            }
            if !token.isEmpty {
                Button("清除本机登录", role: .destructive) {
                    token = ""
                    message = "点「保存」移除本机登录。"
                }
            }
        }
    }

    var image: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text("公共镜像地址").font(.headline)
                Spacer()
                Button("恢复默认") { draft.image = defaultImage }
            }
            TextField("镜像地址", text: $draft.image, axis: .vertical).lineLimit(2...3)
            Text("默认使用 PyTorch 2.5.1 · Python 3.12 · CUDA 12.4 · Ubuntu 22.04").font(.caption).foregroundStyle(.secondary)
            Divider()
            Text("私有镜像 UUID").font(.headline)
            TextField("可选，填写后优先使用", text: $draft.privateImage)
            Text("请核对镜像与目标显卡的兼容性。自动开机创建新实例，不扩容数据盘。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    var delivery: some View {
        VStack(alignment: .leading, spacing: 14) {
            Toggle("收到系统通知时播放提示音", isOn: $draft.sound)
            Toggle("监控期间防止 Mac 闲置睡眠", isOn: $draft.keepAwake)
            Text("关窗后菜单栏继续监控。合盖或手动睡眠会暂停查询。").font(.caption).foregroundStyle(.secondary)
            Divider()
            Picker("微信推送", selection: $draft.push) {
                ForEach(PushChannel.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.frame(width: 300)
            .onChange(of: draft.push) { _, channel in
                key = channel == .none ? "" : (try? Keychain.get(channel.rawValue)) ?? ""
                message = ""
            }
            if draft.push != .none {
                HStack {
                    SecureField(draft.push.hint, text: $key)
                    Button("发送测试") {
                        saving = true
                        Task {
                            do {
                                try await sendPush(draft.push, key: key.trimmed, title: "GPUHawk 测试", detail: "AutoDL 库存提醒已连接。")
                                message = "推送平台已接收测试消息。"
                            } catch { message = "发送失败，请检查网络和推送密钥。" }
                            saving = false
                        }
                    }.disabled(key.trimmed.isEmpty)
                }
                Text("推送会向所选平台发送匹配机器和开机状态。密钥保存在本机钥匙串。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
