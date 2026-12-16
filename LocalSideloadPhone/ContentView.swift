import SwiftUI

struct ContentView: View {
    @EnvironmentObject var pairing: PairService
    @State private var showCode = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if pairing.peers.isEmpty {
                        Text("还没有配对设备。点右上角「查看配对码」，"
                           + "把码给电脑端，或在手机上输入电脑显示的码。")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(pairing.peers) { peer in
                            NavigationLink {
                                DeviceView(peer: peer)
                            } label: {
                                VStack(alignment: .leading) {
                                    Text(peer.name).font(.headline)
                                    Text("\(peer.model) · iOS \(peer.ios) · \(peer.host)")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                } header: {
                    Text("选择手机")
                }
                Section("状态") {
                    Text(pairing.status).font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("选择手机")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("查看配对码") { showCode = true }
                }
            }
            .sheet(isPresented: $showCode) { PairCodeView() }
        }
    }
}

struct PairCodeView: View {
    @EnvironmentObject var pairing: PairService
    @Environment(\.dismiss) var dismiss
    @State private var pin = ""
    @State private var host = ""
    @State private var message = ""
    @State private var busy = false

    var body: some View {
        NavigationStack {
            Form {
                Section("我的配对码（给电脑端输入）") {
                    HStack {
                        Text(pairing.code)
                            .font(.system(size: 44, weight: .bold, design: .monospaced))
                            .foregroundColor(.red)
                        Spacer()
                        Button("刷新") { pairing.refreshCode() }
                    }
                    Text("10 分钟有效；配对码只用于本机与电脑之间确认身份。")
                        .font(.caption).foregroundStyle(.secondary)
                }

                Section("局域网里发现的电脑") {
                    Button("扫描设备") { pairing.scan() }
                    if pairing.discovered.isEmpty {
                        Text("未发现。可直接在下方填电脑的局域网 IP。")
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        ForEach(pairing.discovered) { p in
                            Button {
                                host = p.host
                            } label: {
                                HStack {
                                    VStack(alignment: .leading) {
                                        Text(p.name)
                                        Text(p.host).font(.caption).foregroundStyle(.secondary)
                                    }
                                    if host == p.host { Spacer(); Image(systemName: "checkmark") }
                                }
                            }
                        }
                    }
                }

                Section("输入电脑的配对码") {
                    TextField("电脑 IP，例如 192.168.1.20", text: $host)
                        .textInputAutocapitalization(.never).keyboardType(.decimalPad)
                    TextField("6 位配对码", text: $pin)
                        .keyboardType(.numberPad)
                        .font(.system(.title2, design: .monospaced))
                    Button {
                        busy = true
                        pairing.pair(host: host, code: pin) { ok, msg in
                            DispatchQueue.main.async {
                                busy = false
                                message = msg
                                if ok { dismiss() }
                            }
                        }
                    } label: {
                        if busy { ProgressView() } else { Text("配对") }
                    }
                    .disabled(busy || host.isEmpty || pin.count != 6)
                    if !message.isEmpty {
                        Text(message).font(.caption)
                            .foregroundColor(message.contains("不正确") || message.contains("连不上") ? .red : .green)
                    }
                }
            }
            .navigationTitle("进行配对")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}

struct DeviceView: View {
    let peer: PeerInfo

    var body: some View {
        TabView {
            InfoTab(title: "签名安装", detail:
                "在电脑端「网络模式」里选中这台手机，选 IPA 并签名安装。\n\n"
                + "手机端不参与签名，也不需要安装任何额外 App。")
                .tabItem { Label("签名安装", systemImage: "square.and.arrow.down") }

            InfoTab(title: "我的应用 / 续签", detail:
                "已安装 App 列表与 6 天续签由电脑端管理。\n"
                + "配对码正确后，电脑端可直接通过网络续签。")
                .tabItem { Label("我的应用 / 续签", systemImage: "app.badge") }

            InfoTab(title: "证书管理", detail:
                "证书申请、名额查询与吊销全部在电脑端完成。")
                .tabItem { Label("证书管理", systemImage: "key") }

            InfoTab(title: "环境诊断", detail:
                "设备：\(peer.name)\n型号：\(peer.model)\niOS：\(peer.ios)\n地址：\(peer.host)\n\n"
                + "免费开发者证书签名出来的 App 不能在自己手机上安装其他 App，"
                + "这是 iOS 的系统限制；手机端只承担配对码与在线确认。")
                .tabItem { Label("环境诊断", systemImage: "stethoscope") }
        }
        .navigationTitle(peer.name)
    }
}

struct InfoTab: View {
    let title: String
    let detail: String
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(title).font(.title2.bold())
                Text(detail).font(.body)
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
