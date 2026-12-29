import SwiftUI

private struct SimSharePayload: Identifiable {
    let id = UUID()
    let items: [Any]
}

struct StandaloneSimulatorView: View {
    @EnvironmentObject private var sim: NCTSimulatorViewModel
    @Binding var appearanceRaw: Int

    @State private var selectedPanel: SimDeckPanel = .ride
    @State private var showFilePicker = false
    @State private var showLibrary = false
    @State private var showFullscreen = false
    @State private var showLandscapeHUD = true
    @State private var sharePayload: SimSharePayload? = nil

    var body: some View {
        GeometryReader { geo in
            let isLandscape = geo.size.width > geo.size.height
            let isPhoneLandscape = sim.isLoaded && isLandscape && geo.size.height < 520
            let isIPadLandscape = isLandscape && geo.size.height >= 520

            Group {
                if isPhoneLandscape {
                    landscapeCockpitView
                } else if isIPadLandscape {
                    iPadSplitStudioView
                } else {
                    portraitStudioView
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(CockpitTheme.canvas.ignoresSafeArea())
            .onAppear {
                sim.refreshJITStatus()
                sim.restoreLastThemeIfPresent()
                if sim.isLoaded && sim.isRunning {
                    sim.startLoop()
                }
            }
            .onDisappear {
                sim.stopLoop()
            }
            .sheet(isPresented: $showFilePicker) {
                DocumentPickerView { urls in
                    if let url = urls.first {
                        sim.loadTheme(from: url)
                        Haptics.light()
                    }
                }
            }
            .sheet(isPresented: $showLibrary) {
                ThemeLibrarySheet(sim: sim) {
                    showLibrary = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                        showFilePicker = true
                    }
                }
            }
            .sheet(item: $sharePayload) { payload in
                ShareSheetView(items: payload.items)
            }
            .fullScreenCover(isPresented: $showFullscreen) {
                FullscreenCockpitView(isPresented: $showFullscreen)
                    .environmentObject(sim)
            }
        }
    }

    // MARK: - Top Studio Header Bar

    private var studioHeaderBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Text("NCT模拟器")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(CockpitTheme.textPrimary)

                Button {
                    selectedPanel = .engine
                    Haptics.light()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: sim.isUsingJIT ? "bolt.fill" : (sim.jitAvailable ? "bolt" : "cpu"))
                            .font(.system(size: 10, weight: .bold))
                        Text(sim.isUsingJIT ? "JIT" : (sim.jitAvailable ? "JIT就绪" : "TCI"))
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                    }
                    .foregroundStyle(sim.isUsingJIT ? CockpitTheme.accentButtonText : (sim.jitAvailable ? CockpitTheme.accent : CockpitTheme.textSecondary))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(sim.isUsingJIT ? CockpitTheme.accent : (sim.jitAvailable ? CockpitTheme.accentSoft : CockpitTheme.fieldBackground))
                    .clipShape(Capsule())
                }
            }

            Spacer()

            Button {
                showLibrary = true
            } label: {
                Image(systemName: "square.stack.3d.up")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(CockpitTheme.textPrimary)
                    .frame(width: 32, height: 32)
                    .background(CockpitTheme.card)
                    .clipShape(Circle())
            }
            .accessibilityLabel("主题库")

            Button {
                showFilePicker = true
            } label: {
                Label("导入", systemImage: "folder.badge.plus")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(CockpitTheme.accentButtonText)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(CockpitTheme.accent)
                    .clipShape(Capsule())
            }

            Menu {
                if sim.isLoaded {
                    Button {
                        if let url = sim.exportScreenshotURL() {
                            Haptics.success()
                            sharePayload = SimSharePayload(items: [url])
                        }
                    } label: {
                        Label("导出 854×480 截图", systemImage: "camera.viewfinder")
                    }

                    Button {
                        sim.hotReloadCurrentTheme()
                        Haptics.light()
                    } label: {
                        Label("热重载当前主题", systemImage: "arrow.clockwise")
                    }

                    Divider()
                }

                ForEach(AppAppearance.allCases) { mode in
                    Button {
                        appearanceRaw = mode.rawValue
                    } label: {
                        if appearanceRaw == mode.rawValue {
                            Label(mode.title, systemImage: "checkmark")
                        } else {
                            Text(mode.title)
                        }
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(CockpitTheme.textPrimary)
                    .frame(width: 32, height: 32)
                    .background(CockpitTheme.card)
                    .clipShape(Circle())
            }
            .accessibilityLabel("更多选项")
        }
        .padding(.horizontal, 14)
        .padding(.top, 6)
        .padding(.bottom, 6)
    }

    // MARK: - Portrait Cockpit Studio (Pinned Live Stage + Scrollable Controls)

    private var portraitStudioView: some View {
        VStack(spacing: 0) {
            studioHeaderBar

            // Pinned non-scrolling Cockpit Stage + Handlebar
            VStack(spacing: 8) {
                CockpitPinnedStageView(
                    sim: sim,
                    emptySubtitle: "支持从「文件」、微信或隔空投送直接打开 .nct；开启 JIT 可跑满 60 FPS 原画",
                    onImport: { showFilePicker = true },
                    onFullscreen: { showFullscreen = true }
                )

                if sim.isLoaded {
                    CockpitCompactHandlebarBar(sim: sim)
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 8)

            // Independently scrollable Control Deck below the pinned screen
            ScrollView {
                VStack(spacing: 12) {
                    if let err = sim.loadError {
                        CockpitErrorBanner(message: err)
                    }

                    if sim.savedThemes.count > 1 {
                        quickSwitchBar
                    }

                    CockpitControlDeckCard(sim: sim, controls: sim.controls, selectedPanel: $selectedPanel)
                }
                .padding(.horizontal, 14)
                .padding(.top, 2)
                .padding(.bottom, 24)
            }
        }
    }

    // MARK: - iPad Split Studio (Left Pinned Stage, Right Control Deck)

    private var iPadSplitStudioView: some View {
        VStack(spacing: 0) {
            studioHeaderBar

            HStack(alignment: .top, spacing: 14) {
                VStack(spacing: 10) {
                    CockpitPinnedStageView(
                        sim: sim,
                        emptySubtitle: "支持从「文件」、微信或隔空投送直接打开 .nct；开启 JIT 可跑满 60 FPS 原画",
                        onImport: { showFilePicker = true },
                        onFullscreen: { showFullscreen = true }
                    )

                    if sim.isLoaded {
                        CockpitCompactHandlebarBar(sim: sim)
                    }

                    if sim.savedThemes.count > 1 {
                        quickSwitchBar
                    }

                    if let err = sim.loadError {
                        CockpitErrorBanner(message: err)
                    }

                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity)

                ScrollView {
                    CockpitControlDeckCard(sim: sim, controls: sim.controls, selectedPanel: $selectedPanel)
                        .padding(.bottom, 20)
                }
                .frame(width: 380)
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
        }
    }

    private var quickSwitchBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(sim.savedThemes.prefix(8)) { entry in
                    let isCurrent = sim.loadedFileName == entry.fileName && sim.isLoaded
                    Button {
                        if !isCurrent {
                            sim.loadSavedTheme(entry)
                            Haptics.light()
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: isCurrent ? "checkmark.circle.fill" : "gauge.with.dots.needle.33percent")
                                .font(.caption2.weight(.bold))
                            Text(entry.displayName)
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                        }
                        .foregroundStyle(isCurrent ? CockpitTheme.accentButtonText : CockpitTheme.textPrimary)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(isCurrent ? CockpitTheme.accent : CockpitTheme.card)
                        .clipShape(Capsule())
                        .overlay(
                            Capsule()
                                .stroke(isCurrent ? CockpitTheme.accent : CockpitTheme.border, lineWidth: 1)
                        )
                    }
                }
            }
            .padding(.horizontal, 2)
        }
    }

    // MARK: - Auto-Adapting Landscape Full-Bleed Cockpit

    private var landscapeCockpitView: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if sim.hasFrame {
                CockpitLayerView(presenter: sim.framePresenter)
                    .equatable()
                    .aspectRatio(854.0 / 480.0, contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            showLandscapeHUD.toggle()
                        }
                    }
                    .gesture(
                        DragGesture(minimumDistance: 36, coordinateSpace: .local)
                            .onEnded { value in
                                guard abs(value.translation.width) > abs(value.translation.height) else { return }
                                Haptics.light()
                                sim.sendRollerScroll(value.translation.width < 0 ? 1 : -1)
                            }
                    )
            }

            if showLandscapeHUD {
                VStack {
                    HStack(spacing: 10) {
                        FullscreenHUDPill(title: sim.themeDisplayName, stats: sim.hudStats)

                        Spacer()

                        Button {
                            sim.setQualityMode(sim.qualityMode.next)
                            Haptics.light()
                        } label: {
                            Text(sim.qualityMode.label)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(.black.opacity(0.65))
                                .clipShape(Capsule())
                        }

                        Button {
                            if let url = sim.exportScreenshotURL() {
                                Haptics.success()
                                sharePayload = SimSharePayload(items: [url])
                            }
                        } label: {
                            Image(systemName: "camera.viewfinder")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(8)
                                .background(.black.opacity(0.65))
                                .clipShape(Circle())
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 12)

                    Spacer()

                    HStack(spacing: 10) {
                        Button { sim.sendRollerScroll(-1); Haptics.light() } label: {
                            Image(systemName: "chevron.up").frame(width: 40, height: 34)
                        }
                        Button { sim.sendRollerClick(); Haptics.light() } label: {
                            Image(systemName: "circle.inset.filled").frame(width: 40, height: 34)
                        }
                        Button { sim.sendRollerScroll(1); Haptics.light() } label: {
                            Image(systemName: "chevron.down").frame(width: 40, height: 34)
                        }
                        Button { sim.sendBackClick(); Haptics.light() } label: {
                            Image(systemName: "arrow.uturn.backward").frame(width: 40, height: 34)
                        }
                        Button {
                            sim.demoRideEnabled.toggle()
                            if sim.demoRideEnabled { sim.setRunning(true) }
                            Haptics.light()
                        } label: {
                            Text(sim.demoRideEnabled ? "演示中" : "演示")
                                .font(.caption.weight(.bold))
                                .padding(.horizontal, 10)
                                .frame(height: 34)
                        }
                        Button {
                            sim.setRunning(!sim.isRunning)
                            Haptics.light()
                        } label: {
                            Image(systemName: sim.isRunning ? "pause.fill" : "play.fill")
                                .frame(width: 36, height: 34)
                        }
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.black.opacity(0.65))
                    .clipShape(Capsule())
                    .padding(.bottom, 12)
                }
                .transition(.opacity)
            }
        }
        .statusBarHidden(true)
    }
}

// MARK: - Saved Theme Library Sheet

private struct ThemeLibrarySheet: View {
    @ObservedObject var sim: NCTSimulatorViewModel
    let onImportNew: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if sim.savedThemes.isEmpty {
                    VStack(spacing: 14) {
                        Image(systemName: "square.stack.3d.up.slash")
                            .font(.system(size: 38, weight: .light))
                            .foregroundStyle(CockpitTheme.accent)
                        Text("暂无已保存的主题")
                            .font(.headline)
                            .foregroundStyle(CockpitTheme.textPrimary)
                        Text("成功渲染的 .nct 主题会自动收录到这里，方便一键切换。")
                            .font(.caption)
                            .foregroundStyle(CockpitTheme.textSecondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 32)
                        Button("导入 .nct 文件", action: onImportNew)
                            .buttonStyle(CockpitPrimaryButtonStyle())
                            .padding(.horizontal, 48)
                            .padding(.top, 4)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(CockpitTheme.canvas.ignoresSafeArea())
                } else {
                    List {
                        ForEach(sim.savedThemes) { entry in
                            let isCurrent = sim.loadedFileName == entry.fileName && sim.isLoaded
                            Button {
                                sim.loadSavedTheme(entry)
                                Haptics.light()
                                dismiss()
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: isCurrent ? "checkmark.circle.fill" : "gauge.with.dots.needle.67percent")
                                        .font(.title3)
                                        .foregroundStyle(isCurrent ? CockpitTheme.accent : CockpitTheme.textSecondary)

                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack(spacing: 6) {
                                            Text(entry.displayName)
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(CockpitTheme.textPrimary)
                                            Text("API \(entry.apiVersion)")
                                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                                                .foregroundStyle(CockpitTheme.accent)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(CockpitTheme.accentSoft)
                                                .clipShape(Capsule())
                                        }

                                        Text(entrySubtitle(entry))
                                            .font(.caption2)
                                            .foregroundStyle(CockpitTheme.textSecondary)
                                            .lineLimit(1)
                                    }

                                    Spacer()
                                }
                                .padding(.vertical, 4)
                            }
                            .listRowBackground(CockpitTheme.card)
                        }
                        .onDelete { offsets in
                            for idx in offsets {
                                sim.deleteSavedTheme(sim.savedThemes[idx])
                            }
                        }
                    }
                    .scrollContentBackground(.hidden)
                    .background(CockpitTheme.canvas.ignoresSafeArea())
                }
            }
            .navigationTitle("主题库 (\(sim.savedThemes.count))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        onImportNew()
                    } label: {
                        Label("导入", systemImage: "plus")
                    }
                }
            }
        }
    }

    private func entrySubtitle(_ entry: SavedThemeEntry) -> String {
        let kb = entry.fileBytes / 1024
        var parts = ["\(entry.fileName) · \(kb) KB"]
        if !entry.author.isEmpty { parts.append(entry.author) }
        if !entry.version.isEmpty { parts.append("v\(entry.version)") }
        return parts.joined(separator: " · ")
    }
}
