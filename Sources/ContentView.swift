import SwiftUI

struct ContentView: View {
    @StateObject private var model = WebViewModel()
    @State private var buttonPos: CGPoint? = nil
    @State private var dragStartPos: CGPoint? = nil
    @State private var buttonDocked = true
    @State private var pulse = false

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .top) {
                model.backdropColor
                    .ignoresSafeArea()
                    .animation(.easeInOut(duration: 0.3),
                               value: model.backdropColor)
                WebView(model: model)
                    .ignoresSafeArea(.container,
                                     edges: [.bottom, .leading, .trailing])
                if model.isLoading && model.progress < 1 {
                    ProgressView(value: model.progress)
                        .progressViewStyle(.linear)
                        .tint(.orange)
                }
                menuButton(in: geo.size)
                if model.showSplash {
                    splashOverlay.transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.25), value: model.showSplash)
        }
        .preferredColorScheme(model.backdropIsDark ? .dark : .light)
        .sheet(isPresented: $model.showMenu) {
            menuSheet.presentationDetents([.medium, .large])
        }
    }

    private var menuSheet: some View {
        NavigationStack {
            List {
                Section("导航") {
                    Button {
                        model.showMenu = false
                        model.loadHome()
                    } label: { Label("推荐", systemImage: "play.rectangle") }
                    Button {
                        model.showMenu = false
                        model.navigate(
                            to: "https://www.kuaishou.com/myFollow")
                    } label: { Label("关注", systemImage: "person.2") }
                    Button {
                        model.showMenu = false
                        model.navigate(to: "https://live.kuaishou.com/")
                    } label: { Label("直播", systemImage: "dot.radiowaves.left.and.right") }
                    Button {
                        model.showMenu = false
                        model.navigate(
                            to: "https://www.kuaishou.com/search/video")
                    } label: { Label("搜索", systemImage: "magnifyingglass") }
                    Button {
                        model.showMenu = false
                        model.navigate(
                            to: "https://www.kuaishou.com/profile")
                    } label: { Label("我的", systemImage: "person.crop.circle") }
                    Button {
                        model.showMenu = false
                        model.openLogin()
                    } label: { Label("登录", systemImage: "key") }
                }
                Section("浏览") {
                    Button {
                        model.showMenu = false
                        model.loadHome()
                    } label: { Label("回推荐页", systemImage: "house") }
                    Button {
                        model.showMenu = false
                        model.reload()
                    } label: {
                        Label("刷新", systemImage: "arrow.clockwise")
                    }
                    Button {
                        model.showMenu = false
                        model.openInSafari()
                    } label: {
                        Label("在 Safari 打开", systemImage: "safari")
                    }
                }
                Section("播放") {
                    ForEach([0.5, 0.75, 1.0, 1.25, 1.5, 2.0],
                            id: \.self) { r in
                        Button {
                            model.setRate(r)
                        } label: {
                            HStack {
                                Label(r == 1 ? "倍速 1x（正常）"
                                             : "倍速 \(r, specifier: "%g")x",
                                      systemImage: "gauge.with.dots.needle.50percent")
                                Spacer()
                                if model.playbackRate == r {
                                    Image(systemName: "checkmark")
                                        .foregroundColor(.orange)
                                }
                            }
                        }
                    }
                    Button {
                        model.setSound(!model.soundOn)
                    } label: {
                        Label(model.soundOn ? "声音：开（点按静音）"
                                            : "声音：关（点按开启）",
                              systemImage: model.soundOn
                              ? "speaker.wave.2" : "speaker.slash")
                    }
                }
                Section("滑动灵敏度") {
                    ForEach([("sensitive", "灵敏（小幅滑动切换）"),
                             ("standard", "标准"),
                             ("dull", "迟钝（大幅滑动切换）")],
                            id: \.0) { level, title in
                        Button {
                            model.setSwipeSensitivity(level)
                        } label: {
                            HStack {
                                Label(title,
                                      systemImage: "hand.draw")
                                Spacer()
                                if model.swipeSensitivity == level {
                                    Image(systemName: "checkmark")
                                        .foregroundColor(.orange)
                                }
                            }
                        }
                    }
                }
                Section("诊断") {
                    HStack {
                        Label(model.diagText, systemImage: "stethoscope")
                            .font(.footnote)
                        Spacer()
                        Button("刷新") { model.refreshDiag() }
                            .font(.footnote)
                    }
                }
                Section("显示") {
                    Button {
                        model.showMenu = false
                        model.toggleUA()
                    } label: {
                        Label(model.desktopMode
                              ? "当前：桌面版（点按切移动版）"
                              : "当前：移动版（点按切桌面版）",
                              systemImage: model.desktopMode
                              ? "desktopcomputer" : "iphone")
                    }
                }
                Section("应用") {
                    Button {
                        model.showMenu = false
                        model.clearCache()
                    } label: {
                        Label("清除缓存（保留登录）",
                              systemImage: "arrow.triangle.2.circlepath")
                    }
                    HStack {
                        Label("关于", systemImage: "info.circle")
                        Spacer()
                        Text("快手网页版套壳 v1.0.8")
                            .foregroundColor(.secondary)
                    }
                }
            }
            .navigationTitle("快手网页版")
            .onAppear { model.refreshDiag() }
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private var splashOverlay: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 18) {
                Image(systemName: "play.fill")
                    .font(.system(size: 34, weight: .bold))
                    .foregroundColor(.white)
                    .frame(width: 76, height: 76)
                    .background(
                        RoundedRectangle(cornerRadius: 18)
                            .fill(LinearGradient(
                                colors: [Color(red: 1.0, green: 0.31, blue: 0),
                                         Color(red: 1.0, green: 0.59, blue: 0)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing))
                    )
                    .shadow(color: .orange.opacity(0.35), radius: 18,
                            x: 0, y: 6)
                    .scaleEffect(pulse ? 1.06 : 1.0)
                    .animation(.easeInOut(duration: 0.9)
                        .repeatForever(autoreverses: true), value: pulse)
                VStack(spacing: 4) {
                    Text("快手网页版")
                        .font(.system(size: 30, weight: .bold))
                        .foregroundColor(.white)
                    Text("kuaishou.com")
                        .font(.footnote)
                        .foregroundColor(.white.opacity(0.55))
                }
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.15))
                    Capsule().fill(Color.orange)
                        .frame(width: 160 * max(0.08, min(1, model.progress)))
                        .animation(.easeOut(duration: 0.3),
                                   value: model.progress)
                }
                .frame(width: 160, height: 4)
            }
        }
        .onAppear { pulse = true }
    }

    private func menuButton(in size: CGSize) -> some View {
        let defaultPos = CGPoint(x: size.width - 2, y: size.height - 160)
        let pos = buttonPos ?? defaultPos
        return Image(systemName: "play.circle.fill")
            .font(.system(size: 26, weight: .semibold))
            .foregroundStyle(.orange.opacity(buttonDocked ? 0.55 : 0.95))
            .shadow(color: .black.opacity(0.4), radius: 4, x: 0, y: 1)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
            .position(pos)
            .animation(.easeOut(duration: 0.25), value: buttonPos)
            .animation(.easeOut(duration: 0.25), value: buttonDocked)
            .gesture(
                DragGesture(minimumDistance: 8)
                    .onChanged { value in
                        if dragStartPos == nil {
                            dragStartPos = pos
                            buttonDocked = false
                        }
                        let start = dragStartPos ?? pos
                        buttonPos = CGPoint(
                            x: start.x + value.translation.width,
                            y: start.y + value.translation.height)
                    }
                    .onEnded { _ in
                        let current = buttonPos ?? defaultPos
                        let snappedX = current.x < size.width / 2
                            ? 2 : size.width - 2
                        let clampedY = min(max(current.y, 90),
                                           size.height - 70)
                        buttonPos = CGPoint(x: snappedX, y: clampedY)
                        dragStartPos = nil
                        buttonDocked = true
                    }
            )
            .onTapGesture { model.showMenu = true }
    }
}
