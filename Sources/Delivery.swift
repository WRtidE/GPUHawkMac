import AppKit
import UserNotifications
import Security

@MainActor
final class SSHClipboard {
    private let board: NSPasteboard
    private var passwordChange: Int?

    init(_ board: NSPasteboard) { self.board = board }

    func copy(_ field: SSHLogin.Field, from login: SSHLogin) -> Bool {
        guard let value = login.value(field) else { return false }
        let item = NSPasteboardItem()
        guard item.setString(value, forType: .string) else { return false }
        if field == .password {
            item.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
        }
        board.prepareForNewContents(with: .currentHostOnly)
        guard board.writeObjects([item]) else { return false }
        if field == .password {
            let change = board.changeCount
            passwordChange = change
            Task { [weak self] in
                try await Task.sleep(for: .seconds(60))
                if self?.passwordChange == change { self?.clearPassword() }
            }
        }
        return true
    }

    func clearPassword() {
        if board.changeCount == passwordChange { board.clearContents() }
        passwordChange = nil
    }
}

enum Keychain {
    private static func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "GPUHawk for Mac", kSecAttrAccount as String: account]
    }

    static func get(_ account: String) throws -> String {
        var request = query(account)
        request[kSecReturnData as String] = true
        var value: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &value)
        if status == errSecItemNotFound { return "" }
        guard status == errSecSuccess, let data = value as? Data, let text = String(data: data, encoding: .utf8)
        else { throw Problem("无法读取钥匙串（\(status)）。") }
        return text
    }

    static func set(_ account: String, _ value: String) throws {
        let item = query(account)
        if value.isEmpty {
            let status = SecItemDelete(item as CFDictionary)
            if status != errSecSuccess && status != errSecItemNotFound { throw Problem("无法删除钥匙串条目（\(status)）。") }
            return
        }
        let field = [kSecValueData as String: Data(value.utf8)]
        var status = SecItemUpdate(item as CFDictionary, field as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(item.merging(field) { _, new in new } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Problem("无法写入钥匙串（\(status)）。") }
    }
}

func sendPush(_ channel: PushChannel, key: String, title: String, detail: String) async throws {
    typealias JSON = [String: Any]
    var address: String
    var fields: JSON
    var expected: Int
    let message = title + "\n" + detail
    guard !key.isEmpty else { throw Problem("请填写推送密钥。") }
    switch channel {
    case .none: return
    case .pushplus:
        address = "https://www.pushplus.plus/send"
        fields = ["token": key, "title": title, "content": detail, "template": "txt"]
        expected = 200
    case .wxpusher:
        address = "https://wxpusher.zjiecode.com/api/send/message/simple-push"
        fields = ["spt": key, "summary": title, "content": message, "contentType": 1]
        expected = 1000
    case .wecom:
        let id = URLComponents(string: key)?.queryItems?.first(where: { $0.name == "key" })?.value ?? key
        address = "https://qyapi.weixin.qq.com/cgi-bin/webhook/send?key=" + id
        fields = ["msgtype": "text", "text": ["content": message]]
        expected = 0
    case .serverchan:
        if let match = key.firstMatch(of: #/^sctp([0-9]+)t/#) {
            address = "https://\(match.1).push.ft07.com/send/\(key).send"
        } else {
            address = "https://sctapi.ftqq.com/\(key).send"
        }
        fields = ["title": title, "desp": detail]
        expected = 0
    }
    guard let url = URL(string: address) else { throw Problem("请检查推送密钥格式。") }
    var request = URLRequest(url: url, timeoutInterval: 10)
    request.httpMethod = "POST"
    if channel == .serverchan {
        var form = URLComponents()
        form.queryItems = fields.map { URLQueryItem(name: $0.key, value: $0.value as? String) }
        request.httpBody = form.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B").data(using: .utf8)
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
    } else {
        request.httpBody = try JSONSerialization.data(withJSONObject: fields)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    }
    let (data, _) = try await URLSession.shared.data(for: request)
    guard let response = try? JSONSerialization.jsonObject(with: data) as? JSON,
          response[channel == .wecom ? "errcode" : "code"] as? Int == expected ||
          (channel == .wxpusher && response["success"] as? Bool == true) else {
        throw Problem("推送未被接收，请检查渠道和密钥。")
    }
}

@MainActor
func localNotification(_ notice: Notice, sound: Bool) {
    let content = UNMutableNotificationContent()
    content.title = notice.title
    content.body = notice.detail
    if sound { content.sound = .default }
    let request = UNNotificationRequest(identifier: notice.id.uuidString, content: content, trigger: nil)
    UNUserNotificationCenter.current().add(request)
    NSApp.requestUserAttention(.informationalRequest)
}
