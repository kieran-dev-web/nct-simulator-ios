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
            let isPhoneLandscape = sim.isLoaded && geo.size.width > geo.size.height && geo.size.height < 520

            Group {
                if isPhoneLandscape {
                    landscapeCockpitView
                } else {
                    portraitMainView
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onAppear {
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

    // MARK: - Portrait / iPad Cockpit Workspace

    private var portraitMainView: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    if sim.savedThemes.count > 1 {
                        quickSwitchBar
                    }

                    CockpitScreenCardView(
                        sim: sim,
                        emptySubtitle: "支持从「文件」、微信或隔空投送直接打开 .nct；NCT1 原包支持 854×480 零 JIT 实时交互，NCT4 支持结构体检",
                        onImport: { showFilePicker = true }
                    )

                    if let err = sim.loadError {
                        CockpitErrorBanner(message: err)
                    }

                    if sim.isLoaded {
                        CockpitRollerAndTabsCard(sim: sim)
                    }

                    if sim.isLoaded || sim.packageReport != nil {
                        CockpitControlDeckCard(sim: sim, selectedPanel: $selectedPanel)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 28)
            }
            .background(CockpitTheme.canvas.ignoresSafeArea())
            .navigationTitle("NCT模拟器")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarLeading) {
                    Button {
                        showFilePicker = true
                    } label: {
                        Label("导入", systemImage: "folder.badge.plus")
                            .font(.subheadline.weight(.semibold))
                    }

                    Button {
                        showLibrary = true
                    } label: {
                        Image(systemName: "square.stack.3d.up")
                    }
                    .accessibilityLabel("主题库")
                }

                ToolbarItemGroup(placement: .topBarTrailing) {
                    Menu {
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
                        Image(systemName: "circle.lefthalf.filled")
                    }
                    .accessibilityLabel("外观主题")

                    if sim.isLoaded {
                        Button {
                            if let url = sim.exportScreenshotURL() {
                                Haptics.success()
                                sharePayload = SimSharePayload(items: [url])
                            }
                        } label: {
                            Image(systemName: "camera.viewfinder")
                        }
                        .accessibilityLabel("导出截图")

                        Button {
                            showFullscreen = true
                        } label: {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                        }
                        .accessibilityLabel("全屏预览")
                    }
                }
            }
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
            }

            if showLandscapeHUD {
                VStack {
                    HStack(spacing: 10) {
                        FullscreenHUDPill(title: sim.themeDisplayName, speedKmh: Int(sim.speedKmh), stats: sim.hudStats)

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
