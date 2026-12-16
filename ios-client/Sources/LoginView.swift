import SwiftUI
import UIKit

struct LoginView: View {
    let onLogin: (Account) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var qr: QrInfo?
    @State private var image: UIImage?
    @State private var status = "正在获取二维码…"
    @State private var pollTask: Task<Void, Never>?
    @State private var autoRefreshCount = 0
    @State private var manualCookie = ""
    @State private var manualTask: Task<Void, Never>?
    /// 登录节点：与设置页共享选择，微信扫码登录后账号绑定到该服务环境。
    @AppStorage("preferredSiteHost") private var preferredSiteHost = YktSites.standard.host
    private var selectedSite: YktSite { YktSites.resolve(preferredSiteHost) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                Text("使用微信扫码登录雨课堂")
                    .font(.system(size: 16, weight: .semibold))

                VStack(alignment: .leading, spacing: 6) {
                    Text("服务节点")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.onSurfaceVariant)
                    Picker("服务节点", selection: $preferredSiteHost) {
                        ForEach(YktSites.all) { site in
                            Text(site.name).tag(site.host)
                        }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: preferredSiteHost) { _ in load() }
                }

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

                DisclosureGroup("扫码不可用？改用 Cookie 登录") {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("在电脑浏览器登录雨课堂后，复制请求头里的 Cookie 粘贴到这里。")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.onSurfaceVariant)
                        TextField("Cookie", text: $manualCookie, axis: .vertical)
                            .lineLimit(3...6)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .textFieldStyle(.roundedBorder)
                        Button("用 Cookie 登录") { loginWithCookie() }
                            .buttonStyle(TonalButtonStyle())
                            .disabled(manualCookie.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    .padding(.top, 8)
                }
                .font(.system(size: 13))
                Spacer()
            }
            .padding(24)
            .background(Theme.background)
            .navigationTitle("扫码登录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
            .onAppear { load() }
            .onDisappear {
                pollTask?.cancel()
                pollTask = nil
                manualTask?.cancel()
                manualTask = nil
            }
        }
    }

    private func load(auto: Bool = false) {
        if !auto { autoRefreshCount = 0 }
        pollTask?.cancel()
        qr = nil
        image = nil
        status = "正在获取二维码…"
        pollTask = Task {
            do {
                let info = try await YktAPI.shared.qrPreInfo(site: selectedSite.base)
                let decoded = await decode(info.image)
                await MainActor.run {
                    qr = info
                    image = decoded
                    status = "请用微信扫码，登录后自动完成"
                }
                poll(info)
            } catch {
                await MainActor.run { status = error.localizedDescription }
            }
        }
    }

    private func poll(_ info: QrInfo) {
        pollTask = Task {
            /// 登录接口本身会阻塞约 30 秒等待扫码确认。网络波动时重试而不是退出，
            /// 否则微信端会提示“登录失败”，而 App 已经停止监听该二维码。
            var retry = 0
            while !Task.isCancelled {
                do {
                    if let result = try await YktAPI.shared.pollLogin(token: info.token,
                                                                       site: selectedSite.base) {
                        let account = Account(uid: result.uid, name: result.name,
                                              school: result.school, cookie: result.cookie,
                                              server: selectedSite.base)
                        await MainActor.run { onLogin(account) }
                        return
                    }
                    retry = 0
                    await MainActor.run { status = "请在微信中确认登录；超时将自动刷新二维码" }
                } catch {
                    let text = error.localizedDescription
                    let transient = text.contains("网络请求失败") || text.contains("网络超时")
                    if transient && retry < 4 {
                        retry += 1
                        await MainActor.run { status = "网络波动，正在重连（\(retry)/4）…" }
                        try? await Task.sleep(nanoseconds: 1_500_000_000)
                        continue
                    }
                    await MainActor.run { status = text }
                    if text.contains("二维码已过期") || text.contains("50400") {
                        let canRefresh = await MainActor.run { () -> Bool in
                            if autoRefreshCount < 2 {
                                autoRefreshCount += 1
                                return true
                            }
                            return false
                        }
                        if canRefresh {
                            try? await Task.sleep(nanoseconds: 800_000_000)
                            if !Task.isCancelled { await MainActor.run { self.load(auto: true) } }
                        } else {
                            await MainActor.run { status = "二维码已过期，请手动点击刷新二维码" }
                        }
                    }
                    return
                }
                try? await Task.sleep(nanoseconds: 3_000_000_000)
            }
        }
    }

    /// 备用登录方式：直接使用浏览器里的 Cookie 换取账号信息。
    private func loginWithCookie() {
        let cookie = manualCookie.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cookie.isEmpty else { return }
        manualTask?.cancel()
        manualTask = Task {
            await MainActor.run { status = "正在校验 Cookie…" }
            do {
                let profile = try await YktAPI.shared.userProfile(cookie: cookie,
                                                                  site: selectedSite.base)
                let account = Account(uid: profile.uid, name: profile.name,
                                      school: profile.school, cookie: cookie,
                                      server: selectedSite.base)
                await MainActor.run { onLogin(account) }
            } catch {
                await MainActor.run { status = "Cookie 不可用：\(error.localizedDescription)" }
            }
        }
    }

    private func decode(_ text: String) async -> UIImage? {
        if text.hasPrefix("data:"), let comma = text.firstIndex(of: ",") {
            let base64 = String(text[text.index(after: comma)...])
            if let data = Data(base64Encoded: base64) { return UIImage(data: data) }
        }
        if text.hasPrefix("http"), let url = URL(string: text),
           let (data, _) = try? await URLSession.shared.data(from: url) {
            return UIImage(data: data)
        }
        if let data = Data(base64Encoded: text) { return UIImage(data: data) }
        return nil
    }
}
