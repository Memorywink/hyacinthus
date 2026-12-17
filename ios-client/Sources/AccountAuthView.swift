import SwiftUI

/// 账号注册 / 登录（云端账号）。注册成功会在主机云端创建一个独立容器实例保存该账号数据。
/// 作为首屏门禁（isGate = true）时没有「关闭」按钮，未登录无法进入主界面，并可就地修改云端服务地址。
struct AccountAuthView: View {
    enum Mode { case register, login }
    private enum Field { case username, password, confirm }

    /// 作为首屏登录门禁时使用：不显示「关闭」，并显示云端服务地址输入框（可改公网/Tailscale 地址）。
    var isGate: Bool = false
    /// 用户完成后回调一句结果文案（成功时带容器号，失败时带原因）。
    var onDone: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var mode: Mode = .register

    @State private var username = ""
    @State private var password = ""
    @State private var confirmPassword = ""
    @State private var showPassword = false
    @State private var showConfirm = false
    @State private var agreed = false

    @State private var usernameError = ""
    @State private var passwordError = ""
    @State private var confirmError = ""
    @State private var submitError = ""
    @State private var busy = false
    @State private var showAgreement = false
    @State private var showPrivacy = false
    @State private var cloudBase = ""
    @State private var hasCloudBase = CloudClient.shared.configured

    @FocusState private var focus: Field?

    private let brand = Color(red: 0, green: 180.0 / 255.0, blue: 42.0 / 255.0)
    private let brandLight = Color(red: 0, green: 204.0 / 255.0, blue: 90.0 / 255.0)
    private let fieldFill = Color(red: 247.0 / 255.0, green: 248.0 / 255.0, blue: 250.0 / 255.0)
    private let danger = Color(red: 0.96, green: 0.20, blue: 0.20)

    private let usernamePattern = "^[A-Za-z0-9_]{4,20}$"
    private let passwordPattern = "^(?=.*[A-Za-z])(?=.*\\d)\\S{6,20}$"

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(mode == .register ? "注册账号" : "登录账号")
                        .font(.system(size: 28, weight: .bold))
                        .foregroundStyle(Color(red: 0.07, green: 0.08, blue: 0.09))
                        .padding(.top, 28)

                    Text(mode == .register
                         ? "注册后将为你分配一个专属云端容器来保存账号数据"
                         : "使用已注册的云端账号登录")
                        .font(.system(size: 13))
                        .foregroundStyle(Color(red: 0.55, green: 0.57, blue: 0.60))
                        .padding(.top, 8)

                    if isGate {
                        cloudBaseConfig
                            .padding(.top, 16)
                    }

                    // 账号
                    VStack(alignment: .leading, spacing: 6) {
                        TextField("请设置账号", text: $username)
                            .font(.system(size: 16))
                            .foregroundStyle(Color(red: 0.07, green: 0.08, blue: 0.09))
                            .focused($focus, equals: .username)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .keyboardType(.asciiCapable)
                            .submitLabel(.next)
                            .onSubmit { focus = .password }
                            .padding(.horizontal, 16)
                            .frame(height: 48)
                            .background(RoundedRectangle(cornerRadius: 12).fill(fieldFill))
                            .onChange(of: focus) { value in
                                if value != .username { validateUsername() }
                            }
                        if !usernameError.isEmpty {
                            errorLabel(usernameError)
                        } else if mode == .register {
                            hintLabel("支持 4-20 位字母、数字、下划线组合")
                        }
                    }
                    .padding(.top, 32)

                    // 密码
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Group {
                                if showPassword {
                                    TextField("请设置密码", text: $password)
                                } else {
                                    SecureField("请设置密码", text: $password)
                                }
                            }
                            .font(.system(size: 16))
                            .foregroundStyle(Color(red: 0.07, green: 0.08, blue: 0.09))
                            .focused($focus, equals: .password)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(mode == .register ? .next : .done)
                            .onSubmit {
                                if mode == .register { focus = .confirm } else { submit() }
                            }
                            .onChange(of: focus) { value in
                                if value != .password { validatePassword() }
                            }
                            Button { showPassword.toggle() } label: {
                                Image(systemName: showPassword ? "eye.slash" : "eye")
                                    .font(.system(size: 17))
                                    .foregroundStyle(Color(red: 0.60, green: 0.62, blue: 0.66))
                                    .frame(width: 32, height: 44)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(showPassword ? "隐藏密码" : "显示密码")
                        }
                        .padding(.horizontal, 16)
                        .frame(height: 48)
                        .background(RoundedRectangle(cornerRadius: 12).fill(fieldFill))
                        if !passwordError.isEmpty {
                            errorLabel(passwordError)
                        } else if mode == .register {
                            hintLabel("建议 6-20 位，包含字母 + 数字组合")
                        }
                    }
                    .padding(.top, 18)

                    if mode == .register {
                        // 确认密码
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                Group {
                                    if showConfirm {
                                        TextField("请再次输入密码", text: $confirmPassword)
                                    } else {
                                        SecureField("请再次输入密码", text: $confirmPassword)
                                    }
                                }
                                .font(.system(size: 16))
                                .foregroundStyle(Color(red: 0.07, green: 0.08, blue: 0.09))
                                .focused($focus, equals: .confirm)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .submitLabel(.done)
                                .onSubmit { submit() }
                                .onChange(of: focus) { value in
                                    if value != .confirm { validateConfirm() }
                                }
                                Button { showConfirm.toggle() } label: {
                                    Image(systemName: showConfirm ? "eye.slash" : "eye")
                                        .font(.system(size: 17))
                                        .foregroundStyle(Color(red: 0.60, green: 0.62, blue: 0.66))
                                        .frame(width: 32, height: 44)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(showConfirm ? "隐藏密码" : "显示密码")
                            }
                            .padding(.horizontal, 16)
                            .frame(height: 48)
                            .background(RoundedRectangle(cornerRadius: 12).fill(fieldFill))
                            if !confirmError.isEmpty {
                                errorLabel(confirmError)
                            }
                        }
                        .padding(.top, 18)

                        // 协议勾选
                        agreementRow
                            .padding(.top, 22)
                    }

                    if !submitError.isEmpty {
                        errorLabel(submitError)
                            .padding(.top, 14)
                    }

                    Spacer(minLength: 120)
                }
                .padding(.horizontal, 24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Color.white)
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 14) {
                    Button { submit() } label: {
                        ZStack {
                            if busy { ProgressView().tint(.white) }
                            else {
                                Text(mode == .register ? "注册" : "登录")
                                    .font(.system(size: 17, weight: .semibold))
                                    .foregroundStyle(.white)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .background(
                            Group {
                                if canSubmit && !busy {
                                    LinearGradient(colors: [brandLight, brand],
                                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                                } else {
                                    Color(red: 0.80, green: 0.82, blue: 0.85)
                                }
                            }
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 24))
                    }
                    .buttonStyle(.plain)
                    .disabled(!canSubmit || busy)

                    HStack(spacing: 2) {
                        Text(mode == .register ? "已有账号？" : "还没有账号？")
                            .font(.system(size: 14))
                            .foregroundStyle(Color(red: 0.55, green: 0.57, blue: 0.60))
                        Button(mode == .register ? "去登录" : "去注册") {
                            switchMode(mode == .register ? .login : .register)
                        }
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(brand)
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 10)
                .padding(.bottom, 8)
                .background(Color.white)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    if !isGate {
                        Button("关闭") { dismiss() }
                            .foregroundStyle(Color(red: 0.40, green: 0.42, blue: 0.46))
                    }
                }
            }
            .onAppear {
                cloudBase = CloudClient.shared.customBase()
                hasCloudBase = CloudClient.shared.configured
            }
            .sheet(isPresented: $showAgreement) {
                LegalTextView(title: "用户协议", bodyText: Self.userAgreementText)
            }
            .sheet(isPresented: $showPrivacy) {
                LegalTextView(title: "隐私政策", bodyText: Self.privacyPolicyText)
            }
        }
    }

    // MARK: - 子视图

    /// 首屏门禁时的云端服务地址配置：始终可见，可改成手机当前网络能访问的地址。
    private var cloudBaseConfig: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(hasCloudBase
                 ? "云端服务地址（当前：\(CloudClient.shared.customBase().isEmpty ? CloudClient.shared.builtinDomain : CloudClient.shared.customBase())；手机不在同一局域网／5G 下请改成可访问的地址）"
                 : "首次使用请先填写云端服务地址")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(hasCloudBase ? Color(red: 0.40, green: 0.42, blue: 0.46) : Color(red: 1.0, green: 0.49, blue: 0.0))
            HStack(spacing: 8) {
                TextField("如 http://192.168.71.62:3000", text: $cloudBase)
                    .font(.system(size: 14))
                    .foregroundStyle(Color(red: 0.07, green: 0.08, blue: 0.09))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .padding(.horizontal, 12)
                    .frame(height: 44)
                    .background(RoundedRectangle(cornerRadius: 12).fill(fieldFill))
                Button("保存地址") {
                    CloudClient.shared.setCustomBase(cloudBase)
                    cloudBase = CloudClient.shared.customBase()
                    hasCloudBase = CloudClient.shared.configured
                    if !hasCloudBase { submitError = "地址为空，无法注册或登录" }
                    else { submitError = "" }
                }
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .frame(height: 44)
                .background(RoundedRectangle(cornerRadius: 12).fill(brand))
                .buttonStyle(.plain)
            }
        }
    }

    private var agreementRow: some View {
        HStack(alignment: .center, spacing: 6) {
            Button {
                agreed.toggle()
            } label: {
                Image(systemName: agreed ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 20))
                    .foregroundStyle(agreed ? brand : Color(red: 0.75, green: 0.77, blue: 0.80))
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(agreed ? "已同意协议" : "未同意协议")

            Text("我已阅读并同意")
                .font(.system(size: 13))
                .foregroundStyle(Color(red: 0.40, green: 0.42, blue: 0.46))
                .lineLimit(1)
                .layoutPriority(1)

            Button("《用户协议》") { showAgreement = true }
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(brand)
                .buttonStyle(.plain)

            Button("《隐私政策》") { showPrivacy = true }
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(brand)
                .buttonStyle(.plain)
        }
    }

    private func errorLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(danger)
            .padding(.leading, 4)
    }

    private func hintLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(Color(red: 0.62, green: 0.64, blue: 0.67))
            .padding(.leading, 4)
    }

    // MARK: - 校验

    private var canSubmit: Bool {
        if mode == .register {
            return !username.isEmpty && !password.isEmpty && !confirmPassword.isEmpty && agreed
        }
        return !username.isEmpty && !password.isEmpty
    }

    @discardableResult
    private func validateUsername() -> Bool {
        let name = username.trimmingCharacters(in: .whitespaces)
        if name.isEmpty {
            usernameError = "请输入账号"
            return false
        }
        let ok = name.range(of: usernamePattern, options: .regularExpression) != nil
        usernameError = ok ? "" : "账号需为 4-20 位字母、数字或下划线"
        return ok
    }

    @discardableResult
    private func validatePassword() -> Bool {
        if password.isEmpty {
            passwordError = "请输入密码"
            return false
        }
        if mode == .register {
            let ok = password.range(of: passwordPattern, options: .regularExpression) != nil
            passwordError = ok ? "" : "密码需为 6-20 位，且同时包含字母和数字"
            return ok
        }
        passwordError = ""
        return true
    }

    @discardableResult
    private func validateConfirm() -> Bool {
        if confirmPassword.isEmpty {
            confirmError = "请再次输入密码"
            return false
        }
        if confirmPassword != password {
            confirmError = "两次输入的密码不一致"
            return false
        }
        confirmError = ""
        return true
    }

    private func switchMode(_ next: Mode) {
        mode = next
        usernameError = ""
        passwordError = ""
        confirmError = ""
        submitError = ""
        confirmPassword = ""
        agreed = false
    }

    // MARK: - 提交

    private func submit() {
        guard canSubmit, !busy else { return }
        submitError = ""
        let okUser = validateUsername()
        let okPwd = validatePassword()
        let okConfirm = mode == .register ? validateConfirm() : true
        guard okUser, okPwd, okConfirm else { return }

        if !CloudClient.shared.configured {
            submitError = "未配置云端服务地址：请先填写上方「云端服务地址」并保存"
            return
        }
        let name = username.trimmingCharacters(in: .whitespaces)
        let currentMode = mode
        busy = true
        focus = nil
        Task {
            do {
                let info: CloudAccountInfo
                if currentMode == .register {
                    info = try await CloudClient.shared.registerAccount(username: name, password: password)
                } else {
                    info = try await CloudClient.shared.loginAccount(username: name, password: password)
                }
                await MainActor.run {
                    busy = false
                    let msg = currentMode == .register
                        ? "注册成功，已创建云端容器 \(info.containerId)"
                        : "登录成功：\(info.username)"
                    onDone(msg)
                    if !isGate { dismiss() }
                }
            } catch {
                await MainActor.run {
                    busy = false
                    submitError = error.localizedDescription
                }
            }
        }
    }

    // MARK: - 协议文本

    static let userAgreementText = """
    用户协议

    1. 本应用「高达课堂」为个人学习辅助工具，与学堂在线、雨课堂无隶属关系。
    2. 注册云端账号后，你同意由本服务托管你的雨课堂会话 Cookie（加密保存），用于同账号会话同步、动态码代签与 AI 辅助。
    3. 你应仅使用本人账号，不得将账号用于代刷、代签等违反学校纪律的用途；由此产生的后果由你自行承担。
    4. 你可以随时在设置页撤回云端共享或退出账号，服务端将删除对应会话与权限。
    5. 服务按现状提供，不承诺可用性与准确性；AI 生成的答案可能出错，请自行核对。
    6. 账号仅限本人使用，不得出借、转让或批量注册。
    """

    static let privacyPolicyText = """
    隐私政策

    1. 我们收集的信息：你主动注册的用户名与密码（密码仅以加盐哈希形式保存，不保存明文）、雨课堂 Cookie（使用 AES-256-GCM 加密保存）、课堂号与签到结果。
    2. 信息用途：仅为实现会话同步、动态码代签、AI 辅助答题以及你本人查看记录。
    3. 存储位置：数据保存在主机上的独立容器实例内，不同账号互相隔离。
    4. 保存期限：在你撤回云端共享或注销账号时删除对应会话数据。
    5. 信息共享：除完成上述功能所必需外，不向第三方提供你的信息。
    6. 你可以随时在设置页撤回云端共享，撤回后仅保留本机功能。
    """
}

/// 协议/政策全文展示。
struct LegalTextView: View {
    let title: String
    let bodyText: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                Text(bodyText)
                    .font(.system(size: 14))
                    .lineSpacing(5)
                    .foregroundStyle(Color(red: 0.20, green: 0.22, blue: 0.25))
                    .padding(20)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Color.white)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .background(Color.white)
        }
    }
}
