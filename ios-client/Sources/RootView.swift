import SwiftUI

struct RootView: View {
    @StateObject private var app = AppState()
    @State private var tab = 0
    /// 必须先登录/注册高达课堂云端账号才能进入主界面。
    @State private var authed = CloudClient.shared.isAccountLoggedIn()
    @State private var gateMessage = ""

    var body: some View {
        Group {
            if authed {
                TabView(selection: $tab) {
                    LessonsView()
                        .tabItem { Label("上课", systemImage: "play.rectangle") }
                        .tag(0)
                    CoursewareView()
                        .tabItem { Label("课件", systemImage: "rectangle.stack") }
                        .tag(1)
                    SettingsView()
                        .tabItem { Label("设置", systemImage: "gearshape") }
                        .tag(2)
                }
                .tint(Theme.primary)
                .background(Theme.background)
            } else {
                AccountAuthView(isGate: true) { message in
                    gateMessage = message
                    authed = CloudClient.shared.isAccountLoggedIn()
                }
            }
        }
        .environmentObject(app)
        .onReceive(NotificationCenter.default.publisher(for: .accountAuthChanged)) { _ in
            authed = CloudClient.shared.isAccountLoggedIn()
        }
    }
}
