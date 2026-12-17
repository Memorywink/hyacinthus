import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var app: AppState
    @State private var showLogin = false
    @State private var showSwitch = false
    @State private var showConsent = false
    @State private var aiAuto = false
    @State private var alertMessage: String?
    /// 共享方式开关：0 = 仅本地，1 = 云端共享
    @State private var cloudChoice = 0
    @State private var cloudStatusText = "未登录"
    @State private var cloudBusy = false
    @State private var cloudBaseInput = ""
    @State private var showAuth = false
    @State private var accountAuthText = ""
    /// 下次扫码登录使用的服务节点，与登录页共享同一选择。
    @AppStorage("preferredSiteHost") private var preferredSiteHost = YktSites.standard.host

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("设置")
                        .font(.system(size: 22, weight: .bold))
                        .padding(.top, 8)

                    SectionTitle(text: "账号")
                    Card {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(app.active?.display ?? "未登录")
                                .font(.system(size: 17, weight: .semibold))
                            Text(accountDetail)
                                .font(.system(size: 13))
                                .foregroundStyle(Theme.onSurfaceVariant)
                            HStack(spacing: 10) {
                                Button("扫码登录") { showLogin = true }
                                    .buttonStyle(FilledButtonStyle())
                                Button("切换账号") { showSwitch = true }
                                    .buttonStyle(TonalButtonStyle())
                                    .disabled(app.accounts.count <= 1)
                                Button("退出登录") { logout() }
                                    .buttonStyle(TonalButtonStyle())
                            }
                            .padding(.top, 4)
                            Divider()
                            Text(accountAuthText)
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.onSurfaceVariant)
                            HStack(spacing: 10) {
                                Button("注册 / 登录账号") { showAuth = true }
                                    .buttonStyle(TonalButtonStyle())
                                if !CloudClient.shared.accountUsername().isEmpty {
                                    Button("退出云端账号") { logoutCloudAccount() }
                                        .buttonStyle(TonalButtonStyle())
                                }
                            }
                        }
                    }

                    SectionTitle(text: "服务器")
                    Card {
                        VStack(alignment: .leading, spacing: 8) {
                            Picker("服务节点", selection: $preferredSiteHost) {
                                ForEach(YktSites.all) { site in
                                    Text(site.name).tag(site.host)
                                }
                            }
                            .pickerStyle(.menu)
                            Text("下次扫码登录使用「\(YktSites.resolve(preferredSiteHost).name)」")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.onSurfaceVariant)
                            if let account = app.active {
                                Text("当前账号：\(YktSites.resolve(account.server).name) · \(account.server)")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(Theme.onSurfaceVariant)
                            }
                        }
                    }

                    cloudSection

                    SectionTitle(text: "AI 辅助")
                    Card {
                        VStack(alignment: .leading, spacing: 8) {
                            Toggle("自动答题", isOn: $aiAuto)
                                .disabled(!cloudReady)
                                .onChange(of: aiAuto) { value in setAiAuto(value) }
                            Text("开启后，云端会在你未打开应用时用本账号自动作答。"
                                 + "需要云端 AI 权限（用动态码扫码入课后自动获得）。"
                                 + "可能答错、提交过快或触发风控，请自行评估风险。")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.onSurfaceVariant)
                        }
                    }

                    SectionTitle(text: "存储")
                    Card {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("课件图片保留 12 小时，最多约 5 份课件。")
                                .font(.system(size: 13))
                                .foregroundStyle(Theme.onSurfaceVariant)
                            Button("清空课件缓存") {
                                Task {
                                    await SlideCache.shared.clear()
                                    await PresentationCache.shared.clear()
                                    alertMessage = "课件缓存已清空"
                                }
                            }
                            .buttonStyle(TonalButtonStyle())
                        }
                    }

                    SectionTitle(text: "网页")
                    Card {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("官方网页仅用于查看原始页面，日常功能都在本应用内。")
                                .font(.system(size: 13))
                                .foregroundStyle(Theme.onSurfaceVariant)
                            Link("打开\(YktSites.resolve(app.active?.server).name)网页",
                                 destination: URL(string: currentSiteBase + "/web")!)
                                .font(.system(size: 14, weight: .medium))
                        }
                    }

                    SectionTitle(text: "关于")
                    Card {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(appVersionText)
                                .font(.system(size: 14, weight: .medium))
                            Text("GitHub 开源：ZYTEric/hyacinthus（AGPL-3.0）\n"
                                 + "公开版不含自建服务、私密密钥与答题密钥。")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.onSurfaceVariant)
                            Text("第三方组件：Apple 系统框架（AVFoundation 等）。\n"
                                 + "图标：Rednotes Moonlight。\n"
                                 + "雨课堂为学堂在线旗下产品，本项目与其无隶属关系。")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.onSurfaceVariant)
                            Link("打开开源项目",
                                 destination: URL(string: "https://github.com/ZYTEric/hyacinthus")!)
                                .font(.system(size: 14, weight: .medium))
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 24)
            }
            .background(Theme.background)
            .sheet(isPresented: $showLogin) {
                LoginView { account in
                    app.save(account)
                    showLogin = false
                    alertMessage = "登录成功：\(account.display)"
                }
            }
            .sheet(isPresented: $showSwitch) {
                AccountSwitchSheet()
                    .environmentObject(app)
            }
            .sheet(isPresented: $showAuth) {
                AccountAuthView { message in
                    alertMessage = message
                }
            }
            .alert("提示", isPresented: Binding(
                get: { alertMessage != nil },
                set: { if !$0 { alertMessage = nil } }
            )) {
                Button("好", role: .cancel) {}
            } message: {
                Text(alertMessage ?? "")
            }
            .alert("云端共享说明", isPresented: $showConsent) {
                Button("同意并开启共享") { setCloud(true) }
                Button("仅本地", role: .cancel) { setCloud(false) }
            } message: {
                Text("开启共享后：\n\n"
                     + "• 当前账号的雨课堂会话会被加密保存在自建服务；\n"
                     + "• 同学扫到动态码时，云端会为同课堂成员自动签到；\n"
                     + "• 共享会话可解锁 AI 辅助答题；\n"
                     + "• 每次登录或切换账号都会自动同步最新会话；\n"
                     + "• 可随时撤回，撤回后只保留本地功能。\n\n"
                     + "不同意也可以继续使用本机签到、课件和 PDF 导出。")
            }
            .onAppear {
                refreshAi()
                refreshCloud()
                refreshAccountAuth()
                cloudBaseInput = CloudClient.shared.customBase()
            }
            .onChange(of: app.activeUID) { _ in
                refreshAi()
                refreshCloud()
                // 登录或切换账号后立刻补问一次云端共享：否则新账号永远不会进代签池。
                if let account = app.active, !CloudClient.shared.consentDecided(account.uid) {
                    showConsent = true
                }
            }
            .task {
                if let account = app.active,
                   !CloudClient.shared.consentDecided(account.uid) {
                    showConsent = true
                }
            }
        }
    }

    @ViewBuilder
    private var cloudSection: some View {
        SectionTitle(text: "云端共享")
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text(cloudStatusText)
                        .font(.system(size: 15, weight: .medium))
                    Spacer()
                    if cloudBusy { ProgressView() }
                }
                cloudPicker
                Text(cloudBaseHint)
                    .font(.system(size: 12))
                    .foregroundStyle(CloudClient.shared.configured ? Theme.onSurfaceVariant : Color.orange)
                HStack(spacing: 8) {
                    TextField("云端服务地址，如 https://你的域名", text: $cloudBaseInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .font(.system(size: 13))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 10).stroke(Color.gray.opacity(0.4)))
                    Button("保存地址") { saveCloudBase() }
                        .buttonStyle(TonalButtonStyle())
                        .disabled(cloudBusy)
                }
                Text("仅本地：只在本机使用，不向云端同步会话。"
                     + "云端共享：当前账号的雨课堂会话加密保存在自建服务，"
                     + "同学扫到动态码时云端为同课堂成员自动签到，并解锁 AI 辅助。"
                     + "随时可切回仅本地，之后也能再次打开云端共享。")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.onSurfaceVariant)
                HStack(spacing: 10) {
                    Button("隐私说明") { showConsent = true }
                        .buttonStyle(FilledButtonStyle())
                        .disabled(app.active == nil)
                    Button("重新同步") { resyncCloud() }
                        .buttonStyle(TonalButtonStyle())
                        .disabled(app.active == nil || cloudChoice != 1 || cloudBusy)
                }
            }
        }
    }

    private var cloudPicker: some View {
        Picker("共享方式", selection: Binding(
            get: { cloudChoice },
            set: { value in setCloud(value == 1) }
        )) {
            Text("仅本地").tag(0)
            Text("云端共享").tag(1)
        }
        .pickerStyle(.segmented)
        .disabled(app.active == nil || cloudBusy)
    }

    private var appVersionText: String {
        let info = Bundle.main.infoDictionary
        let name = (info?["CFBundleDisplayName"] as? String) ?? "高达课堂"
        let short = (info?["CFBundleShortVersionString"] as? String) ?? ""
        let build = (info?["CFBundleVersion"] as? String) ?? ""
        return build.isEmpty ? "\(name) \(short)" : "\(name) \(short)（\(build)）"
    }

    /// 云端共享是否可用（已同意且已拿到云端令牌）。
    private var cloudReady: Bool {
        guard let account = app.active else { return false }
        return CloudClient.shared.consentAgreed(account.uid)
            && CloudClient.shared.registered(account.uid)
    }

    /// 从 CloudClient 的本地状态刷新界面上的开关与状态文案。
    private func refreshCloud() {
        guard let account = app.active else {
            cloudChoice = 0
            cloudStatusText = "未登录"
            return
        }
        if !CloudClient.shared.configured {
            cloudStatusText = "未配置云端服务地址"
        }
        let agreed = CloudClient.shared.consentAgreed(account.uid)
        cloudChoice = agreed ? 1 : 0
        if !CloudClient.shared.configured {
            return
        }
        if agreed {
            if CloudClient.shared.registered(account.uid) {
                cloudStatusText = "已共享到云端"
            } else {
                let error = CloudClient.shared.syncError(account.uid)
                cloudStatusText = error.isEmpty ? "已开启，正在同步…" : "同步失败：\(error)"
            }
        } else {
            cloudStatusText = CloudClient.shared.consentDecided(account.uid) ? "仅本地模式" : "尚未选择共享方式"
        }
    }

    /// 切换共享方式：true = 开启云端共享，false = 切回仅本地（撤回云端共享）。
    private func setCloud(_ enabled: Bool) {
        guard let account = app.active else { return }
        let uid = account.uid

        if enabled {
            if !CloudClient.shared.configured {
                cloudChoice = 0
                refreshCloud()
                alertMessage = "开启失败：未配置云端服务地址。请在下方填写自建服务地址（如 http://服务器IP:端口）并点「保存地址」，再拨到「云端共享」。"
                return
            }
            let alreadyReady = CloudClient.shared.consentAgreed(uid) && CloudClient.shared.registered(uid)
            CloudClient.shared.setConsent(uid, agree: true)
            cloudChoice = 1
            if alreadyReady {
                refreshCloud()
                alertMessage = "云端共享已开启"
                return
            }
            cloudBusy = true
            cloudStatusText = "正在同步到云端…"
            Task {
                await app.cloudSyncAll()
                await MainActor.run {
                    cloudBusy = false
                    refreshCloud()
                    if CloudClient.shared.registered(uid) {
                        alertMessage = "已开启云端共享"
                    } else {
                        let error = CloudClient.shared.syncError(uid)
                        alertMessage = error.isEmpty ? "已开启云端共享，正在等待同步" : "开启失败：\(error)"
                    }
                }
            }
            return
        }

        // 切回仅本地：通知服务端删除会话/课堂池/AI 权限，再清掉本机令牌。
        let wasCloud = CloudClient.shared.consentAgreed(uid) || CloudClient.shared.registered(uid)
        cloudChoice = 0
        cloudBusy = true
        cloudStatusText = "正在撤回云端共享…"
        Task {
            try? await CloudClient.shared.setAutoAnswer(uid: uid, enabled: false)
            if CloudClient.shared.registered(uid) {
                await CloudClient.shared.revokeServer(uid: uid)
            }
            await MainActor.run {
                CloudClient.shared.revoke(uid)
                UserDefaults.standard.set(false, forKey: "aiAuto:\(uid)")
                if app.active?.uid == uid { aiAuto = false }
                cloudBusy = false
                refreshCloud()
                alertMessage = wasCloud ? "已撤回云端共享，当前为仅本地模式" : "当前为仅本地模式"
            }
        }
    }

    /// 手动把当前账号重新同步一次到云端（失败时可在状态里看到原因）。
    private func resyncCloud() {
        guard let account = app.active else { return }
        let uid = account.uid
        if !CloudClient.shared.configured {
            alertMessage = "未配置云端服务地址：请先在上方填写并保存地址"
            return
        }
        cloudBusy = true
        cloudStatusText = "正在同步到云端…"
        Task {
            await app.cloudSyncAll()
            await MainActor.run {
                cloudBusy = false
                refreshCloud()
                if CloudClient.shared.registered(uid) {
                    alertMessage = "云端共享已同步"
                } else {
                    let error = CloudClient.shared.syncError(uid)
                    alertMessage = error.isEmpty ? "同步未完成，请稍后再试" : "同步失败：\(error)"
                }
            }
        }
    }

    private func refreshAccountAuth() {
        let name = CloudClient.shared.accountUsername()
        if name.isEmpty {
            accountAuthText = "尚未登录云端账号（用于注册/登录并在主机云端创建专属容器）"
        } else {
            let cid = CloudClient.shared.accountContainerId()
            accountAuthText = "云端账号：\(name)" + (cid.isEmpty ? "" : " · 容器 \(cid)")
        }
    }

    private func logoutCloudAccount() {
        CloudClient.shared.logoutAccount()
        refreshAccountAuth()
        alertMessage = "已退出云端账号（云端容器数据保留）"
    }

    private var cloudBaseHint: String {
        let custom = CloudClient.shared.customBase()
        if !custom.isEmpty { return "当前云端服务地址：\(custom)" }
        if !CloudClient.shared.builtinDomain.isEmpty {
            return "使用内置云端服务：\(CloudClient.shared.builtinDomain)"
        }
        return "未配置云端服务地址：请在下方填写自建服务地址（如 http://服务器IP:端口 或 https://你的域名）后点「保存地址」"
    }

    private func saveCloudBase() {
        CloudClient.shared.setCustomBase(cloudBaseInput)
        cloudBaseInput = CloudClient.shared.customBase()
        refreshCloud()
        if CloudClient.shared.configured {
            alertMessage = cloudChoice == 1 ? "地址已保存，点「重新同步」即可上传会话" : "地址已保存"
        } else {
            alertMessage = "地址为空：云端共享不可用，仅保留本机功能"
        }
    }

    private func refreshAi() {
        guard let uid = app.active?.uid else {
            aiAuto = false
            return
        }
        aiAuto = UserDefaults.standard.bool(forKey: "aiAuto:\(uid)")
    }

    private func setAiAuto(_ enabled: Bool) {
        guard let uid = app.active?.uid, cloudReady else { return }
        UserDefaults.standard.set(enabled, forKey: "aiAuto:\(uid)")
        Task { try? await CloudClient.shared.setAutoAnswer(uid: uid, enabled: enabled) }
    }

    /// 当前账号所属节点的网页根地址；未登录时用主站。
    private var currentSiteBase: String {
        YktSites.resolve(app.active?.server).base
    }

    private var accountDetail: String {
        guard let account = app.active else {
            return "扫码登录后可使用签到、实时课堂与答题"
        }
        let school = account.school.isEmpty ? "未绑定学校" : account.school
        let site = YktSites.resolve(account.server).name
        let count = app.accounts.count > 1 ? " · 本机 \(app.accounts.count) 个账号" : ""
        return "\(site) · \(school) · \(account.uid)\(count)"
    }

    private func logout() {
        guard app.active != nil else { return }
        app.removeActive()
        if let next = app.active {
            alertMessage = "已切换到 \(next.display)"
        } else {
            alertMessage = "已退出登录"
        }
    }
}

/// 账号切换面板：iPad 上不能再用 confirmationDialog（会被压成顶部一条细气泡）。
struct AccountSwitchSheet: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(app.accounts) { account in
                    Button {
                        app.activate(account.uid)
                        dismiss()
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(account.display)
                                    .font(.system(size: 16, weight: .medium))
                                    .foregroundStyle(Theme.onSurface)
                                Text(account.uid)
                                    .font(.system(size: 12, design: .monospaced))
                                    .foregroundStyle(Theme.onSurfaceVariant)
                            }
                            Spacer()
                            if account.uid == app.activeUID {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(Theme.primary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("切换账号")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
            .presentationDetents([.medium, .large])
        }
    }
}
