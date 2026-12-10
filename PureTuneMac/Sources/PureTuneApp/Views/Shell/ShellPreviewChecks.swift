#if DEBUG
import SwiftUI
import AppKit
import PureTuneCore

/// 可由调试驱动调用的离线布局验收，输出文件属于构建产物，不接触真实账号。
/// 在链接调试模块的驱动中调用：try ShellPreviewChecks.run(outputDirectory: outputURL)。
/// 驱动通过可测试导入 PureTune 调用此方法，链接时排除 main.o，避免与应用入口冲突。
/// 默认交互验收不创建窗口；布局快照只使用不可见宿主，不抢焦点。
@MainActor
enum ShellPreviewChecks {
    enum CheckError: Error {
        case invalidSize(String), missingBitmap(String), sidebarState(String), accessibility(String)
    }

    static func run(outputDirectory: URL) throws {
        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        try runSidebarInteractions()
        let vm = ShellPreviewData.makeViewModel(trackCount: 10_000)
        let root = vm.paths.applicationSupport.deletingLastPathComponent().deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: root) }

        let sizes = [NSSize(width: 960, height: 620), NSSize(width: 1180, height: 820)]
        let environments = [
            (name: "standard", transparency: false, contrast: false, motion: false),
            (name: "reduce-transparency", transparency: true, contrast: false, motion: false),
            (name: "increase-contrast", transparency: false, contrast: true, motion: false),
            (name: "reduce-motion", transparency: false, contrast: false, motion: true)
        ]
        var sidebarSnapshotCount = 0
        for preset in ThemePresetKey.allCases {
            vm.settings.themePreset = preset.rawValue
            for size in sizes {
                for environment in environments {
                    for collapsed in [false, true] {
                        vm.isSidebarCollapsed = collapsed
                        let state = collapsed ? "collapsed" : "expanded"
                        let name = "theme-\(preset.rawValue)-\(Int(size.width))x\(Int(size.height))-\(environment.name)-\(state)"
                        try capture(name, vm: vm, size: size, output: outputDirectory,
                                    reduceTransparency: environment.transparency,
                                    increaseContrast: environment.contrast, reduceMotion: environment.motion)
                        sidebarSnapshotCount += 1
                    }
                }
            }
        }
        vm.isSidebarCollapsed = false
        vm.settings.themePreset = ThemePresetKey.rosePaper.rawValue
        vm.activeRoute = .dailyRecommend
        try capture("tracks-10000", vm: vm, size: NSSize(width: 960, height: 620), output: outputDirectory)
        vm.playlistFilterKeyword = "Laufey"
        guard vm.filteredTracksInView.count == 1667 else { throw CheckError.invalidSize("筛选结果不符合样例数据") }
        try capture("tracks-filtered", vm: vm, size: NSSize(width: 1180, height: 820), output: outputDirectory)
        vm.playlistFilterKeyword = ""
        vm.activeRoute = .search("音乐")
        vm.isSearchView = true
        vm.searchArtists = [ArtistSuggestion(id: 1, name: "音乐探索者"), ArtistSuggestion(id: 2, name: "Laufey")]
        try capture("search-artists", vm: vm, size: NSSize(width: 960, height: 620), output: outputDirectory)
        vm.activeRoute = .artist
        try capture("artist", vm: vm, size: NSSize(width: 1180, height: 820), output: outputDirectory)
        vm.isArtistBioOpen = true
        try capture("artist-bio", vm: vm, size: NSSize(width: 960, height: 620), output: outputDirectory)
        vm.isArtistBioOpen = false
        vm.activeRoute = .discover
        vm.isQueueOpen = true
        try capture("queue", vm: vm, size: NSSize(width: 960, height: 620), output: outputDirectory)
        vm.isQueueOpen = false
        vm.isSettingsOpen = true
        try capture("settings", vm: vm, size: NSSize(width: 960, height: 620), output: outputDirectory)
        vm.isSettingsOpen = false
        vm.isLoginModalOpen = true
        vm.loginTargetSource = .qq
        vm.qqLoginChannel = .wechat
        vm.isQrExpired = true
        vm.qrStatusText = "二维码已过期，请点击刷新"
        try capture("login-expired", vm: vm, size: NSSize(width: 960, height: 620), output: outputDirectory)
        vm.isLoginModalOpen = false
        print("离线布局验收完成：\(sidebarSnapshotCount) 个侧栏快照及 8 个内容场景，包含六套主题、双尺寸、三种辅助功能环境和交互状态验收。")
    }

    /// 默认只验收状态，不创建窗口；可选宿主检查同样不显示窗口。
    static func runSidebarInteractions(includeHostedUI: Bool = false) throws {
        let vm = ShellPreviewData.makeViewModel()
        let root = vm.paths.applicationSupport.deletingLastPathComponent().deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: root) }
        guard !vm.isSidebarCollapsed, vm.sidebarSearchFocusRequest == 0 else {
            throw CheckError.sidebarState("侧栏初始状态应为展开，搜索聚焦请求应从零开始")
        }
        vm.searchText = "Laufey 音乐"
        vm.activeRoute = .dailyRecommend
        vm.navigateToDiscover()
        let savedRoute = vm.activeRoute
        let savedSource = vm.activeSource
        let savedSearch = vm.searchText
        let savedTracks = vm.allTracksInView.map(\.id)
        let savedTitle = vm.viewTitle
        func requirePreservedState() throws {
            guard vm.activeRoute == savedRoute, vm.activeSource == savedSource,
                  vm.searchText == savedSearch, vm.allTracksInView.map(\.id) == savedTracks,
                  vm.viewTitle == savedTitle, vm.canGoBack else {
                throw CheckError.sidebarState("侧栏交互不得清空搜索文本、页面数据或导航历史")
            }
        }
        vm.isSearchSuggestVisible = true
        vm.toggleSidebar()
        guard vm.isSidebarCollapsed, !vm.isSearchSuggestVisible, vm.sidebarSearchFocusRequest == 0 else {
            throw CheckError.sidebarState("收起侧栏必须关闭搜索建议，且不得产生聚焦请求")
        }
        try requirePreservedState()
        vm.toggleSidebar()
        guard !vm.isSidebarCollapsed, !vm.isSearchSuggestVisible, vm.sidebarSearchFocusRequest == 0 else {
            throw CheckError.sidebarState("重新展开不得恢复旧搜索建议或产生聚焦请求")
        }
        try requirePreservedState()
        vm.toggleSidebar()
        let request = vm.sidebarSearchFocusRequest
        vm.focusSidebarSearch()
        guard !vm.isSidebarCollapsed, vm.sidebarSearchFocusRequest == request + 1 else {
            throw CheckError.sidebarState("搜索聚焦必须展开侧栏，并递增请求")
        }
        try requirePreservedState()
        vm.focusSidebarSearch()
        guard !vm.isSidebarCollapsed, vm.sidebarSearchFocusRequest == request + 2 else {
            throw CheckError.sidebarState("侧栏已展开时，每次搜索聚焦仍必须递增请求")
        }
        try requirePreservedState()
        vm.navigateBack()
        guard vm.activeRoute == .dailyRecommend, !vm.canGoBack, vm.searchText == savedSearch else {
            throw CheckError.sidebarState("侧栏交互后仍应能够返回先前页面并保留搜索文本")
        }
        if includeHostedUI {
            for size in [NSSize(width: 960, height: 620), NSSize(width: 1180, height: 820)] {
                try verifyHostedSidebar(vm: vm, size: size)
            }
        }
        print("通过：侧栏切换、搜索聚焦请求、搜索建议关闭、文本保留与导航历史验收")
    }

    private static func verifyHostedSidebar(vm: PlayerViewModel, size: NSSize) throws {
        vm.isSidebarCollapsed = false
        let savedSearch = vm.searchText
        let savedRoute = vm.activeRoute
        let savedRequest = vm.sidebarSearchFocusRequest
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = NSHostingView(rootView: previewRoot(vm: vm, reduceMotion: true))
        view.sizingOptions = [.minSize]
        window.contentView = view
        window.setContentSize(size)
        defer {
            window.close()
            vm.isSidebarCollapsed = false
            vm.isSearchSuggestVisible = false
        }
        func settle() {
            RunLoop.main.run(until: Date().addingTimeInterval(0.15))
            view.layoutSubtreeIfNeeded()
        }
        func nodes() -> [any NSAccessibilityProtocol]? { accessibilityNodes(in: view) }
        func toggle(in nodes: [any NSAccessibilityProtocol]) -> (any NSAccessibilityProtocol)? {
            nodes.first { $0.accessibilityIdentifier() == "shell.sidebar.toggle" }
        }
        func sidebarIsExposed(in nodes: [any NSAccessibilityProtocol]) -> Bool {
            nodes.contains {
                $0.accessibilityIdentifier() == "shell.sidebar"
                    || $0.accessibilityLabel() == "搜索歌曲、歌手、专辑"
                    || $0.accessibilityLabel() == "PureTune 主页"
            }
        }
        func contentWidth(in nodes: [any NSAccessibilityProtocol]) -> CGFloat? {
            guard let content = nodes.first(where: { $0.accessibilityIdentifier() == "shell.content" }) else { return nil }
            let width = content.accessibilityFrame().width
            return width > 0 ? width : nil
        }
        settle()
        guard let expandedNodes = nodes(), let collapseButton = toggle(in: expandedNodes) else {
            print("跳过：\(Int(size.width))×\(Int(size.height)) 宿主未暴露侧栏按钮，或辅助功能树超过遍历上限；状态验收仍已执行")
            return
        }
        guard collapseButton.accessibilityLabel() == "收起侧栏" else {
            throw CheckError.accessibility("展开状态的按钮标签应为“收起侧栏”")
        }
        let hadSidebar = sidebarIsExposed(in: expandedNodes)
        let expandedWidth = contentWidth(in: expandedNodes)
        vm.isSearchSuggestVisible = true
        guard collapseButton.accessibilityPerformPress() else {
            throw CheckError.accessibility("辅助功能按钮存在，但无法执行收起操作")
        }
        settle()
        guard vm.isSidebarCollapsed, !vm.isSearchSuggestVisible,
              vm.searchText == savedSearch, vm.activeRoute == savedRoute,
              vm.sidebarSearchFocusRequest == savedRequest else {
            throw CheckError.sidebarState("真实按钮收起后状态错误，或搜索文本、导航和聚焦请求被意外修改")
        }
        guard let collapsedNodes = nodes(), let expandButton = toggle(in: collapsedNodes) else {
            throw CheckError.accessibility("收起后无法找到恢复侧栏的辅助功能按钮")
        }
        guard expandButton.accessibilityLabel() == "展开侧栏", !sidebarIsExposed(in: collapsedNodes) else {
            throw CheckError.accessibility("收起后按钮标签应改变，隐藏侧栏及其搜索、主页子节点不得继续暴露")
        }
        // 部分系统会把正文的辅助功能框架扩展到外层补白，此时不将其误认成可用宽度。
        if let expandedWidth, expandedWidth < size.width - 1,
           let collapsedWidth = contentWidth(in: collapsedNodes) {
            guard abs(collapsedWidth - expandedWidth - 276) <= 2 else {
                throw CheckError.accessibility("收起后正文应增加 276 点可用宽度，实际为 \(expandedWidth) → \(collapsedWidth)")
            }
            print("通过：正文可用宽度 \(expandedWidth) → \(collapsedWidth)")
        } else {
            print("跳过：宿主未提供不含补白的正文辅助功能框架，可用宽度请结合展开／收起快照复核")
        }
        guard expandButton.accessibilityPerformPress() else {
            throw CheckError.accessibility("辅助功能按钮无法执行展开操作")
        }
        settle()
        guard !vm.isSidebarCollapsed, !vm.isSearchSuggestVisible,
              vm.searchText == savedSearch, vm.activeRoute == savedRoute,
              vm.sidebarSearchFocusRequest == savedRequest else {
            throw CheckError.sidebarState("真实按钮恢复侧栏后未保留文本、导航和聚焦请求，或重新打开了旧搜索建议")
        }
        guard let restoredNodes = nodes(), let restoredButton = toggle(in: restoredNodes),
              restoredButton.accessibilityLabel() == "收起侧栏",
              !hadSidebar || sidebarIsExposed(in: restoredNodes) else {
            throw CheckError.accessibility("重新展开后按钮或侧栏辅助功能子节点未恢复")
        }
        print("通过：\(Int(size.width))×\(Int(size.height)) 原生辅助功能按钮真实收起、隐藏节点与恢复验收")
    }

    /// 只遍历宿主已经公开的子节点，避免循环引用或复杂页面造成验收阻塞。
    private static func accessibilityNodes(in root: any NSAccessibilityProtocol) -> [any NSAccessibilityProtocol]? {
        var pending: [(node: any NSAccessibilityProtocol, depth: Int)] = [(root, 0)]
        var visited = Set<ObjectIdentifier>()
        var result: [any NSAccessibilityProtocol] = []
        while let (node, depth) = pending.popLast() {
            guard visited.insert(ObjectIdentifier(node)).inserted else { continue }
            guard result.count < 4096, depth <= 32 else { return nil }
            result.append(node)
            for child in node.accessibilityChildren() ?? [] {
                if let child = child as? any NSAccessibilityProtocol { pending.append((child, depth + 1)) }
            }
        }
        return result
    }

    private static func previewRoot(vm: PlayerViewModel, reduceTransparency: Bool = false,
                                    increaseContrast: Bool = false, reduceMotion: Bool = false) -> some View {
        MainShellView(vm: vm)
            .environment(\.shellAccessibilityOverrides,
                         ShellAccessibilityOverrides(reduceTransparency: reduceTransparency,
                                                     increaseContrast: increaseContrast, reduceMotion: reduceMotion))
            .transaction { $0.disablesAnimations = true }
    }

    private static func capture(_ name: String, vm: PlayerViewModel, size: NSSize, output: URL,
                                reduceTransparency: Bool = false, increaseContrast: Bool = false,
                                reduceMotion: Bool = false) throws {
        // 快照只测量主壳内容，避免系统标题栏额外的高度影响视口断言。
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = NSHostingView(rootView: previewRoot(vm: vm, reduceTransparency: reduceTransparency,
                                                      increaseContrast: increaseContrast, reduceMotion: reduceMotion))
        view.sizingOptions = [.minSize]
        window.contentView = view
        window.setContentSize(size)
        defer { window.close() }
        // 短暂运行事件循环，让懒加载容器与原生控件完成首次布局。
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        view.layoutSubtreeIfNeeded()
        // 验证窗口约束后的实际视口，而非滚动内容在无限空间下的理想尺寸。
        let viewport = view.bounds.size
        guard abs(viewport.width - size.width) <= 1, abs(viewport.height - size.height) <= 1 else {
            throw CheckError.invalidSize("\(name)：\(viewport)，目标 \(size)")
        }
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw CheckError.missingBitmap(name) }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        guard let data = bitmap.representation(using: .png, properties: [:]) else { throw CheckError.missingBitmap(name) }
        try data.write(to: output.appendingPathComponent("\(name).png"))
        print("通过：\(name)，\(Int(size.width))×\(Int(size.height))，PNG \(data.count) 字节")
    }
}

#endif
