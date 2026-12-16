import Foundation
import Network
import UIKit

/// 与电脑端 core/pairing.py 完全同一套协议：
///   UDP 48913 广播 "LOCALSIDELOAD-WHO" -> INFO <json>
///   TCP 48912: PAIR <json> -> OK <json> / ERR <reason>；PING -> PONG
/// 手机端只做配对码与设备身份，不安装 App（免费证书做不到）。

struct PeerInfo: Codable, Identifiable {
    var id: String
    var name: String
    var model: String
    var ios: String
    var host: String
}

struct PairRequest: Codable {
    var code: String
    var id: String
    var name: String
    var model: String
    var ios: String
}

struct PairReply: Codable {
    var name: String
    var model: String
    var ios: String
    var id: String
    var host: String = ""
}

final class PairService: ObservableObject {
    @Published var code: String = ""
    @Published var codeExpires: Date = .distantPast
    @Published var peers: [PeerInfo] = []
    @Published var discovered: [PeerInfo] = []
    @Published var status: String = "未启动"
    @Published var lastError: String = ""

    private let port: NWEndpoint.Port = NWEndpoint.Port(integerLiteral: 48912)
    private let udpPort: NWEndpoint.Port = NWEndpoint.Port(integerLiteral: 48913)
    private let queue = DispatchQueue(label: "localsideload.pair", qos: .userInitiated)
    private var listener: NWListener?
    private var udpListener: NWListener?
    private var started = false
    private let magic = "LOCALSIDELOAD-WHO"

    private let codeKey = "pair_code"
    private let timeKey = "pair_code_at"
    private let peersKey = "paired_peers"
    private let ttl: TimeInterval = 600

    var deviceName: String { UIDevice.current.name }
    var deviceModel: String { UIDevice.current.model }
    var deviceIOS: String { UIDevice.current.systemVersion }

    init() {
        loadOrMakeCode()
        loadPeers()
    }

    // MARK: - 配对码
    private func loadOrMakeCode() {
        let d = UserDefaults.standard
        if let saved = d.string(forKey: codeKey),
           let at = d.object(forKey: timeKey) as? Date,
           Date().timeIntervalSince(at) < ttl {
            code = saved
            codeExpires = at.addingTimeInterval(ttl)
        } else {
            refreshCode()
        }
    }

    func refreshCode() {
        code = String(Int.random(in: 100_000...999_999))
        codeExpires = Date().addingTimeInterval(ttl)
        let d = UserDefaults.standard
        d.set(code, forKey: codeKey)
        d.set(codeExpires, forKey: timeKey)
    }

    func check(_ incoming: String) -> Bool {
        if Date() > codeExpires { refreshCode() }
        return incoming.trimmingCharacters(in: .whitespacesAndNewlines) == code
    }

    // MARK: - 持久化
    private func loadPeers() {
        guard let data = UserDefaults.standard.data(forKey: peersKey),
              let list = try? JSONDecoder().decode([PeerInfo].self, from: data) else { return }
        peers = list
    }

    private func savePeers() {
        if let data = try? JSONEncoder().encode(peers) {
            UserDefaults.standard.set(data, forKey: peersKey)
        }
    }

    func forget(_ peer: PeerInfo) {
        peers.removeAll { $0.id == peer.id }
        savePeers()
    }

    // MARK: - 服务
    /// 真正打开本机端口：TCP 48912 供别人连接，UDP 48913 应答发现广播。
    /// 两个 listener 都必须起来，否则电脑端既连不上也扫不到这台手机。
    func start() {
        guard !started else { return }
        started = true
        // TCP：接收电脑主动发起的 PAIR / WHO / PING
        do {
            let l = try NWListener(using: .tcp, on: port)
            l.newConnectionHandler = { [weak self] conn in self?.handle(conn) }
            l.stateUpdateHandler = { [weak self] state in
                if case .failed(let e) = state {
                    DispatchQueue.main.async { self?.status = "TCP 服务失败：\(e.localizedDescription)" }
                }
            }
            l.start(queue: queue)
            listener = l
        } catch {
            DispatchQueue.main.async { self.status = "TCP 服务启动失败：\(error.localizedDescription)" }
            return
        }
        // UDP：电脑端 discover() 会广播 LOCALSIDELOAD-WHO，必须应答 INFO，
        // 否则电脑「扫描设备」里看不到这台手机，也就无法只凭配对码连过来。
        do {
            let u = try NWListener(using: .udp, on: udpPort)
            u.newConnectionHandler = { [weak self] conn in self?.handleUDP(conn) }
            u.stateUpdateHandler = { [weak self] state in
                if case .failed(let e) = state {
                    DispatchQueue.main.async { self?.status = "UDP 服务失败：\(e.localizedDescription)" }
                }
            }
            u.start(queue: queue)
            udpListener = u
        } catch {
            DispatchQueue.main.async { self.status = "UDP 服务启动失败：\(error.localizedDescription)" }
            return
        }
        DispatchQueue.main.async { self.status = "配对服务已启动（TCP \(self.port) / UDP \(self.udpPort)）" }
    }

    /// 电脑 UDP 广播问 WHO，回一行 INFO <json>（带本机 host，方便对方直连）。
    private func handleUDP(_ conn: NWConnection) {
        conn.start(queue: queue)
        conn.receive(minimumIncompleteLength: 1, maximumLength: 1024) { [weak self] data, _, _, _ in
            guard let self = self else { conn.cancel(); return }
            let text = String(data: data ?? Data(), encoding: .utf8) ?? ""
            if text.trimmingCharacters(in: .whitespacesAndNewlines) == self.magic {
                let reply = "INFO " + self.infoJSON()
                conn.send(content: Data(reply.utf8), completion: .contentProcessed { _ in conn.cancel() })
            } else {
                conn.cancel()
            }
        }
    }

    private func handle(_ conn: NWConnection) {
        conn.start(queue: queue)
        readLine(conn, buffer: Data()) { [weak self] line in
            guard let self = self else { return }
            let parts = line.split(separator: " ", maxSplits: 1)
            let cmd = parts.first.map(String.init) ?? ""
            var reply: String
            switch cmd {
            case "WHO":
                reply = "INFO " + self.infoJSON()
            case "PING":
                reply = "PONG"
            case "PAIR":
                do {
                    let payload = parts.count > 1 ? String(parts[1]) : "{}"
                    let req = try JSONDecoder().decode(PairRequest.self, from: Data(payload.utf8))
                    if !self.check(req.code) {
                        reply = "ERR wrong code"
                    } else {
                        let peer = PeerInfo(id: req.id.isEmpty ? req.name : req.id,
                                            name: req.name, model: req.model,
                                            ios: req.ios, host: "")
                        DispatchQueue.main.async {
                            if !self.peers.contains(where: { $0.id == peer.id }) {
                                self.peers.append(peer)
                                self.savePeers()
                            }
                            self.status = "已与 \(peer.name) 配对"
                        }
                        reply = "OK " + self.infoJSON()
                    }
                } catch {
                    reply = "ERR bad request"
                }
            default:
                reply = "ERR unknown command"
            }
            conn.send(content: Data((reply + "\n").utf8), completion: .contentProcessed { _ in
                conn.cancel()
            })
        }
    }

    private func infoJSON() -> String {
        let info = PairReply(name: deviceName, model: deviceModel,
                             ios: deviceIOS, id: "phone")
        let data = try? JSONEncoder().encode(info)
        return data.flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }

    private func readLine(_ conn: NWConnection, buffer: Data,
                          done: @escaping (String) -> Void) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, complete, _ in
            guard let self = self else { return }
            var buf = buffer
            if let d = data { buf.append(d) }
            if let nl = buf.firstIndex(of: 0x0A) {
                let line = String(data: buf[..<nl], encoding: .utf8) ?? ""
                done(line)
            } else if complete {
                done(String(data: buf, encoding: .utf8) ?? "")
            } else {
                self.readLine(conn, buffer: buf, done: done)
            }
        }
    }

    // MARK: - 发现电脑
    func scan() {
        lastError = ""
        discovered = []
        let c = NWConnection(host: "255.255.255.255", port: udpPort, using: .udp)
        c.stateUpdateHandler = { [weak self] state in
            guard let self = self else { return }
            if case .ready = state {
                c.send(content: Data(self.magic.utf8), completion: .contentProcessed { _ in
                    c.send(content: Data(self.magic.utf8), completion: .contentProcessed { _ in })
                })
                self.udpReceive(c)
            } else if case .failed(let e) = state {
                DispatchQueue.main.async { self.lastError = e.localizedDescription }
            }
        }
        c.start(queue: queue)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { c.cancel() }
    }

    private func udpReceive(_ conn: NWConnection) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 2048) { [weak self] data, _, complete, _ in
            guard let self = self, !complete, let data = data else { return }
            let text = String(data: data, encoding: .utf8) ?? ""
            if text.hasPrefix("INFO "),
               let info = try? JSONDecoder().decode(PairReply.self, from: Data(String(text.dropFirst(5)).utf8)) {
                let endpoint = info.host
                DispatchQueue.main.async {
                    if !endpoint.isEmpty, !self.discovered.contains(where: { $0.host == endpoint }) {
                        self.discovered.append(PeerInfo(id: info.id, name: info.name,
                                                        model: info.model, ios: info.ios,
                                                        host: endpoint))
                    }
                }
            }
            self.udpReceive(conn)
        }
    }

    // MARK: - 只凭配对码配对（不用填 IP）
    /// 先扫描同网段的电脑，再逐个把配对码发过去校验，谁对上就连谁。
    func pairByCode(_ code: String, completion: @escaping (Bool, String) -> Void) {
        let pin = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard pin.count == 6 else {
            completion(false, "请输入 6 位配对码")
            return
        }
        // 复用发现逻辑：等 2.5 秒收集应答，然后对每个地址尝试配对。
        scan()
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) { [weak self] in
            guard let self = self else { return }
            let hosts = self.discovered.compactMap { $0.host.isEmpty ? nil : $0.host }
            if hosts.isEmpty {
                completion(false, "没有发现电脑。请确认电脑已进入「网络模式」，两端在同一 WiFi。")
                return
            }
            self.tryPair(hosts: hosts, code: pin, index: 0, completion: completion)
        }
    }

    private func tryPair(hosts: [String], code: String, index: Int,
                         completion: @escaping (Bool, String) -> Void) {
        if index >= hosts.count {
            completion(false, "配对码没有匹配到任何电脑，请核对电脑屏幕上显示的数字。")
            return
        }
        pair(host: hosts[index], code: code) { [weak self] ok, msg in
            if ok { completion(true, msg) }
            else { self?.tryPair(hosts: hosts, code: code, index: index + 1, completion: completion) }
        }
    }

    // MARK: - 主动配对
    func pair(host: String, code: String, completion: @escaping (Bool, String) -> Void) {
        let host = host.trimmingCharacters(in: .whitespacesAndNewlines)
        let code = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty, !code.isEmpty else {
            completion(false, "请填写对方地址和 6 位配对码")
            return
        }
        let conn = NWConnection(host: NWEndpoint.Host(host), port: port, using: .tcp)
        conn.stateUpdateHandler = { [weak self] state in
            guard let self = self else { return }
            if case .ready = state {
                let req = PairRequest(code: code, id: "phone", name: self.deviceName,
                                      model: self.deviceModel, ios: self.deviceIOS)
                let payload = (try? JSONEncoder().encode(req)) ?? Data("{}".utf8)
                let text = "PAIR " + (String(data: payload, encoding: .utf8) ?? "{}") + "\n"
                conn.send(content: Data(text.utf8), completion: .contentProcessed { _ in
                    self.readLine(conn, buffer: Data()) { reply in
                        if reply.hasPrefix("OK ") {
                            let info = try? JSONDecoder().decode(PairReply.self,
                                from: Data(String(reply.dropFirst(3)).utf8))
                            // 用对方局域网 IP 作为稳定 id，避免所有电脑都叫 "pc" 而互相覆盖
                            let peer = PeerInfo(id: host,
                                                name: info?.name ?? host,
                                                model: info?.model ?? "",
                                                ios: info?.ios ?? "", host: host)
                            DispatchQueue.main.async {
                                if !self.peers.contains(where: { $0.id == peer.id }) {
                                    self.peers.append(peer)
                                    self.savePeers()
                                }
                                self.status = "已与 \(peer.name) 配对"
                            }
                            completion(true, "已与 \(peer.name) 配对")
                        } else if reply.hasPrefix("ERR wrong code") {
                            completion(false, "配对码不正确，请核对电脑上显示的 6 位数字")
                        } else {
                            completion(false, reply.isEmpty ? "对方没有回复" : reply)
                        }
                        conn.cancel()
                    }
                })
            } else if case .failed(let e) = state {
                completion(false, "连不上 \(host)：\(e.localizedDescription)")
            }
        }
        conn.start(queue: queue)
    }
}
