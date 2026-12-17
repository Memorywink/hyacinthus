import SwiftUI
import UIKit

struct LoginView: View {
    let onLogin: (Account) -> Void

    @Environment(\.dismiss) private var dismiss
    @AppStorage("preferredSiteHost") private var preferredSiteHost = YktSites.standard.host
    @State private var site: YktSite = YktSites.standard
    @State private var qr: QrInfo?
    @State private var image: UIImage?
    @State private var status = "正在获取二维码…"
    @State private var pollTask: Task<Void, Never>?

    // 局域网中继设置
    @State private var showRelay = false
    @State private var relayHost = YktRelay.host
    @State private var relayPort = String(YktRelay.port)
    @State private var relayMessage = ""

    // Cookie 登录
    @State private var showCookie = false
    @State private var cookieText = ""
    @State private var cookieBusy = false
    @State private var cookieStatus = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    Text("使用微信扫码登录雨课堂")
                        .font(.system(size: 16, weight: .semibold))

                    sitePicker

                    ZStack {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(Theme.surface)
                            .frame(width: 260, height: 260)
                        if let image {
                            Image(uiImage: image)
                                .resizable()
                                .interpolation(.none)
                                .scaledToFit()
                                .frame(width: 230, height: 230)
                        } else {
                            ProgressView()
                        }
                    }

                    Text(status)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.onSurfaceVariant)
                        .multilineTextAlignment(.center)

                    Button("刷新二维码") { load() }
                        .buttonStyle(TonalButtonStyle())

                    Button {
                        cookieStatus = ""
                        showCookie = true
                    } label: {
                        HStack {
                            Text("扫码不可用？改用 Cookie 登录")
                                .font(.system(size: 14, weight: .medium))
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundStyle(Theme.primary)
                        .padding(.horizontal, 4)
                    }

                    relaySettings
                }
                .padding(20)
            }
            .background(Theme.background)
            .navigationTitle("扫码登录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
            .onAppear {
                let preferred = YktSites.resolve(preferredSiteHost)
                if preferred.host != site.host { site = preferred }
                load()
            }
            .onDisappear {
                pollTask?.cancel()
                pollTask = nil
            }
            .sheet(isPresented: $showCookie) { cookieSheet }
        }
    }

    // MARK: - 服务节点

    private var sitePicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("服务节点")
                .font(.system(size: 12))
                .foregroundStyle(Theme.onSurfaceVariant)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 2) {
                ForEach(YktSites.all) { item in
                    Button {
                        guard site.id != item.id else { return }
                        site = item
                        preferredSiteHost = item.host
                        load()
                    } label: {
                        Text(item.name)
                            .font(.system(size: 12, weight: site.id == item.id ? .semibold : .regular))
                            .foregroundStyle(site.id == item.id ? Theme.onSurface : Theme.onSurfaceVariant)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .padding(.vertical, 8)
                            .frame(maxWidth: .infinity)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(site.id == item.id ? Theme.surface : Color.clear)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .background(Color(uiColor: .secondarySystemFill))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    // MARK: - 中继设置

    private var relaySettings: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation { showRelay.toggle() }
            } label: {
                HStack {
                    Text("中继设置（局域网转发，可选）")
                        .font(.system(size: 13, weight: .medium))
                    Spacer()
                    Image(systemName: showRelay ? "chevron.up" : "chevron.down")
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(Theme.onSurfaceVariant)
            }
            .buttonStyle(.plain)

            if showRelay {
                Card {
                    VStack(alignment: .leading, spacing: 8) {
                        TextField("中继主机，如 192.168.71.62", text: $relayHost)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled(true)
                            .keyboardType(.URL)
                            .font(.system(size: 14))
                        TextField("端口，默认 8899", text: $relayPort)
                            .keyboardType(.numberPad)
                            .font(.system(size: 14))
                        HStack(spacing: 10) {
                            Button("保存") { saveRelay() }
                                .buttonStyle(TonalButtonStyle())
                            Button("测试中继") { testRelay() }
                                .buttonStyle(TonalButtonStyle())
                        }
                        if !relayMessage.isEmpty {
                            Text(relayMessage)
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.onSurfaceVariant)
                        }
                        Text("留空＝直连雨课堂。填了主机后，扫码轮询由主机代发，手机只连内网。")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.onSurfaceVariant)
                    }
                }
            }
        }
        .padding(.top, 4)
    }

    private func saveRelay() {
        let host = relayHost.trimmingCharacters(in: .whitespacesAndNewlines)
        YktRelay.host = host
        if let value = Int(relayPort.trimmingCharacters(in: .whitespacesAndNewlines)), value > 0 {
            YktRelay.port = value
        }
        relayPort = String(YktRelay.port)
        relayMessage = host.isEmpty ? "已清空中继地址，将直连雨课堂" : "已保存：\(host):\(YktRelay.port)"
    }

    private func testRelay() {
        saveRelay()
        relayMessage = "正在测试中继…"
        Task {
            do {
                let text = try await YktAPI.shared.probeRelay()
                await MainActor.run { relayMessage = text }
            } catch {
                await MainActor.run { relayMessage = "中继不可用：" + error.localizedDescription }
            }
        }
    }

    // MARK: - 二维码登录

    private func load() {
        pollTask?.cancel()
        qr = nil
        image = nil
        status = "正在获取二维码…"
        let current = site
        pollTask = Task {
            do {
                let info = try await YktAPI.shared.qrPreInfo(site: current.base)
                let decoded = await decode(info.image)
                await MainActor.run {
                    qr = info
                    image = decoded
                    status = "请用微信扫码，登录后自动完成"
                }
                poll(info, site: current)
            } catch {
                await MainActor.run { status = error.localizedDescription }
            }
        }
    }

    private func poll(_ info: QrInfo, site: YktSite) {
        pollTask = Task {
            var errors = 0
            while !Task.isCancelled {
                do {
                    if let result = try await YktAPI.shared.pollLogin(token: info.token, site: site.base) {
                        let account = Account(uid: result.uid, name: result.name,
                                              school: result.school, cookie: result.cookie,
                                              server: site.base)
                        await MainActor.run { onLogin(account) }
                        return
                    }
                    errors = 0
                } catch {
                    if let yktError = error as? YktError {
                        switch yktError {
                        case .message(let text) where text.contains("过期"):
                            await MainActor.run { status = text }
                            return
                        default:
                            break
                        }
                    }
                    errors += 1
                    if errors > 4 {
                        await MainActor.run {
                            status = "网络波动，重连失败，请点「刷新二维码」重试（\(error.localizedDescription)）"
                        }
                        return
                    }
                    await MainActor.run { status = "网络波动，正在重连 (\(errors)/4) …" }
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    continue
                }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    private func decode(_ text: String) async -> UIImage? {
        if text.hasPrefix("data:"), let comma = text.firstIndex(of: ",") {
            let base64 = String(text[text.index(after: comma)...])
            if let data = Data(base64Encoded: base64) { return UIImage(data: data) }
        }
        if text.hasPrefix("http"), let url = URL(string: text),
           let response = try? await URLSession.shared.data(from: url) {
            return UIImage(data: response.0)
        }
        if let data = Data(base64Encoded: text) { return UIImage(data: data) }
        return nil
    }

    // MARK: - Cookie 登录

    private var cookieSheet: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                Text("在浏览器登录 \(site.name)（\(site.base)）后，复制请求头里的 Cookie（含 sessionid）粘贴到这里。")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.onSurfaceVariant)
                TextEditor(text: $cookieText)
                    .font(.system(size: 13))
                    .frame(minHeight: 140)
                    .padding(8)
                    .background(Theme.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled(true)
                if !cookieStatus.isEmpty {
                    Text(cookieStatus)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.onSurfaceVariant)
                }
                Button(cookieBusy ? "正在验证…" : "用这个 Cookie 登录") { loginWithCookie() }
                    .buttonStyle(FilledButtonStyle())
                    .disabled(cookieBusy)
                Spacer()
            }
            .padding(20)
            .background(Theme.background)
            .navigationTitle("Cookie 登录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("关闭") { showCookie = false }
                }
            }
        }
    }

    private func loginWithCookie() {
        let cookie = cookieText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cookie.isEmpty else {
            cookieStatus = "请先粘贴 Cookie"
            return
        }
        cookieBusy = true
        cookieStatus = "正在验证 Cookie…"
        let base = site.base
        Task {
            do {
                let profile = try await YktAPI.shared.userProfile(cookie: cookie, site: base)
                let account = Account(uid: profile.uid, name: profile.name,
                                      school: profile.school, cookie: cookie, server: base)
                await MainActor.run {
                    cookieBusy = false
                    showCookie = false
                    onLogin(account)
                }
            } catch {
                await MainActor.run {
                    cookieBusy = false
                    cookieStatus = error.localizedDescription
                }
            }
        }
    }
}
