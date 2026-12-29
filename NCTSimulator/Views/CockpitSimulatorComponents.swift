import Metal
import QuartzCore
import SwiftUI
import UIKit

enum SimDeckPanel: Int, CaseIterable, Identifiable {
    case ride = 0
    case lights = 1
    case scene = 2
    case theme = 3
    case engine = 4

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .ride: return "骑行"
        case .lights: return "灯光"
        case .scene: return "场景"
        case .theme: return "主题"
        case .engine: return "引擎"
        }
    }

    var icon: String {
        switch self {
        case .ride: return "speedometer"
        case .lights: return "lightbulb.fill"
        case .scene: return "cloud.sun.fill"
        case .theme: return "slider.horizontal.3"
        case .engine: return "cpu"
        }
    }
}

// MARK: - Pinned 854x480 Live Cockpit Stage

struct CockpitPinnedStageView: View {
    @ObservedObject var sim: NCTSimulatorViewModel
    let emptySubtitle: String
    let onImport: () -> Void
    let onFullscreen: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.black)

                if sim.hasFrame {
                    CockpitLayerView(presenter: sim.framePresenter)
                        .equatable()
                        .aspectRatio(854.0 / 480.0, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                } else if sim.isLoading {
                    VStack(spacing: 8) {
                        ProgressView()
                            .tint(CockpitTheme.accent)
                            .scaleEffect(1.05)
                        Text(sim.jitAvailable ? "正在启动 ARM64 JIT 引擎…" : "正在初始化 ARMv7 离线引擎…")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(CockpitTheme.textSecondary)
                    }
                } else {
                    emptyScreenPlaceholder
                }

                if let toast = sim.toastText {
                    VStack {
                        Text(toast)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5)
                            .background(.black.opacity(0.78))
                            .clipShape(Capsule())
                            .overlay(Capsule().stroke(CockpitTheme.accent.opacity(0.6), lineWidth: 1))
                            .padding(.top, 8)
                        Spacer()
                    }
                    .transition(.opacity)
                }
            }
            .aspectRatio(854.0 / 480.0, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(sim.isLoaded ? CockpitTheme.accent.opacity(0.45) : CockpitTheme.border, lineWidth: 1.2)
            )

            if sim.isLoaded {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text(sim.themeDisplayName)
                                .font(.caption.weight(.bold))
                                .foregroundStyle(CockpitTheme.textPrimary)
                                .lineLimit(1)

                            Text("API \(sim.themeAPIVersion)")
                                .font(.system(size: 9, weight: .bold, design: .monospaced))
                                .foregroundStyle(CockpitTheme.accent)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(CockpitTheme.accentSoft)
                                .clipShape(Capsule())

                            CockpitEngineBadge(stats: sim.hudStats)
                        }
                        CockpitHUDStatusLine(stats: sim.hudStats)
                    }

                    Spacer(minLength: 4)

                    Button {
                        sim.setQualityMode(sim.qualityMode.next)
                        Haptics.light()
                    } label: {
                        Text(sim.qualityMode.label)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(sim.qualityMode == .native ? CockpitTheme.textPrimary : CockpitTheme.accent)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(sim.qualityMode == .native ? CockpitTheme.fieldBackground : CockpitTheme.accentSoft)
                            .clipShape(Capsule())
                    }
                    .accessibilityLabel("切换渲染画质模式")

                    Button {
                        sim.demoRideEnabled.toggle()
                        if sim.demoRideEnabled && !sim.isRunning {
                            sim.setRunning(true)
                        }
                        Haptics.light()
                    } label: {
                        Image(systemName: sim.demoRideEnabled ? "waveform.path.ecg" : "figure.outdoor.cycle")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(sim.demoRideEnabled ? CockpitTheme.accentButtonText : CockpitTheme.textPrimary)
                            .frame(width: 28, height: 26)
                            .background(sim.demoRideEnabled ? CockpitTheme.accent : CockpitTheme.fieldBackground)
                            .clipShape(Circle())
                    }
                    .accessibilityLabel(sim.demoRideEnabled ? "关闭自动演示" : "开启自动演示")

                    Button {
                        sim.setRunning(!sim.isRunning)
                        Haptics.light()
                    } label: {
                        Image(systemName: sim.isRunning ? "pause.fill" : "play.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(CockpitTheme.textPrimary)
                            .frame(width: 28, height: 26)
                            .background(CockpitTheme.fieldBackground)
                            .clipShape(Circle())
                    }
                    .accessibilityLabel(sim.isRunning ? "暂停模拟" : "继续模拟")

                    Button(action: onFullscreen) {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(CockpitTheme.textPrimary)
                            .frame(width: 28, height: 26)
                            .background(CockpitTheme.fieldBackground)
                            .clipShape(Circle())
                    }
                    .accessibilityLabel("全屏座舱")
                }
            }
        }
        .padding(10)
        .background(CockpitTheme.card)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(CockpitTheme.border, lineWidth: 1)
        )
    }

    private var emptyScreenPlaceholder: some View {
        VStack(spacing: 10) {
            Image(systemName: "gauge.with.dots.needle.67percent")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(CockpitTheme.accent)

            VStack(spacing: 4) {
                Text("NCT 离线主题模拟器")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                Text(emptySubtitle)
                    .font(.caption2)
                    .foregroundStyle(Color.white.opacity(0.65))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 18)
            }

            Button(action: onImport) {
                Label("选择 .nct 主题文件", systemImage: "folder.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(CockpitTheme.accentButtonText)
                    .padding(.horizontal, 15)
                    .padding(.vertical, 7)
                    .background(CockpitTheme.accent)
                    .clipShape(Capsule())
            }
        }
        .padding(12)
    }
}

struct CockpitErrorBanner: View {
    let message: String

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(CockpitTheme.warning)
                .padding(.top, 1)
            Text(message)
                .font(.caption)
                .foregroundStyle(CockpitTheme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(CockpitTheme.warning.opacity(0.12))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(CockpitTheme.warning.opacity(0.35), lineWidth: 1)
        )
    }
}

// MARK: - Compact Tactile Handlebar Strip & Theme Tabs

struct CockpitCompactHandlebarBar: View {
    @ObservedObject var sim: NCTSimulatorViewModel

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                rollerButton(title: "上滚", icon: "chevron.up") {
                    sim.sendRollerScroll(-1)
                }
                rollerButton(title: "确认", icon: "circle.inset.filled", accent: true) {
                    sim.sendRollerClick()
                }
                rollerButton(title: "下滚", icon: "chevron.down") {
                    sim.sendRollerScroll(1)
                }
                rollerButton(title: "返回", icon: "arrow.uturn.backward") {
                    sim.sendBackClick()
                }
            }

            let visibleTabs = sim.tabs.filter { !$0.hidden }
            if visibleTabs.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(visibleTabs) { tab in
                            let active = (sim.currentPageId == tab.pageId)
                            Button {
                                sim.selectTab(index: tab.index)
                                Haptics.light()
                            } label: {
                                Label(tab.displayTitle, systemImage: tab.systemImage)
                                    .font(.system(size: 11, weight: active ? .bold : .medium))
                                    .foregroundStyle(active ? CockpitTheme.accentButtonText : CockpitTheme.textSecondary)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 5)
                                    .background(active ? CockpitTheme.accent : CockpitTheme.fieldBackground)
                                    .clipShape(Capsule())
                            }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(CockpitTheme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(CockpitTheme.border, lineWidth: 1)
        )
    }

    private func rollerButton(title: String, icon: String, accent: Bool = false, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.light()
            action()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .bold))
                Text(title)
                    .font(.caption.weight(.semibold))
            }
            .foregroundStyle(accent ? CockpitTheme.accent : CockpitTheme.textPrimary)
            .frame(maxWidth: .infinity)
            .frame(height: 34)
            .background(accent ? CockpitTheme.accentSoft : CockpitTheme.fieldBackground)
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(accent ? CockpitTheme.accent.opacity(0.45) : CockpitTheme.border, lineWidth: 1)
            )
        }
    }
}

// MARK: - Ergonomic 5-Tab Control Deck

struct CockpitControlDeckCard: View {
    @ObservedObject var sim: NCTSimulatorViewModel
    @Binding var selectedPanel: SimDeckPanel
    @Environment(\.openURL) private var openURL

    var body: some View {
        CockpitCard {
            HStack(spacing: 6) {
                ForEach(SimDeckPanel.allCases) { panel in
                    let active = selectedPanel == panel
                    Button {
                        selectedPanel = panel
                        Haptics.light()
                    } label: {
                        VStack(spacing: 3) {
                            Image(systemName: panel.icon)
                                .font(.system(size: 13, weight: .semibold))
                            Text(panel.title)
                                .font(.system(size: 11, weight: active ? .bold : .medium))
                        }
                        .foregroundStyle(active ? CockpitTheme.accentButtonText : CockpitTheme.textSecondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(active ? CockpitTheme.accent : CockpitTheme.fieldBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }
            }

            switch selectedPanel {
            case .ride:
                ridePanel
            case .lights:
                lightsPanel
            case .scene:
                scenePanel
            case .theme:
                themeAndInspectPanel
            case .engine:
                enginePanel
            }
        }
    }

    private var ridePanel: some View {
        VStack(spacing: 12) {
            // 1-tap Scenario Presets
            VStack(alignment: .leading, spacing: 6) {
                Text("场景预设")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(CockpitTheme.textSecondary)
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                    ForEach(SimRidePreset.allCases) { preset in
                        Button {
                            sim.applyRidePreset(preset)
                            Haptics.light()
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: preset.icon)
                                    .font(.caption.weight(.semibold))
                                Text(preset.title)
                                    .font(.caption.weight(.semibold))
                            }
                            .foregroundStyle(CockpitTheme.textPrimary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .background(CockpitTheme.fieldBackground)
                            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .stroke(CockpitTheme.border, lineWidth: 1)
                            )
                        }
                    }
                }
            }

            // Gear selector row
            VStack(alignment: .leading, spacing: 6) {
                Text("档位")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(CockpitTheme.textSecondary)
                HStack(spacing: 6) {
                    ForEach(SimGearPreset.allCases) { g in
                        let selected = sim.gear == g
                        Button {
                            sim.gear = g
                            if g.isParked {
                                sim.speedKmh = 0
                                sim.powerW = 0
                            } else if sim.speedKmh == 0 {
                                sim.speedKmh = 28
                                sim.powerW = 1600
                            }
                            sim.requestImmediateRender()
                            Haptics.light()
                        } label: {
                            Text(g.shortLabel)
                                .font(.system(.caption, design: .monospaced).weight(.bold))
                                .foregroundStyle(selected ? CockpitTheme.accentButtonText : CockpitTheme.textPrimary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 7)
                                .background(selected ? CockpitTheme.accent : CockpitTheme.fieldBackground)
                                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        }
                    }
                }
            }

            sliderRow(
                title: sim.mphUnit ? "车速 (mph)" : "车速 (km/h)",
                valueText: "\(Int(sim.mphUnit ? sim.speedKmh * 0.621371 : sim.speedKmh))",
                value: $sim.speedKmh,
                range: 0...120,
                step: 1
            )

            sliderRow(
                title: "功率 (W · 负值为回收)",
                valueText: String(format: "%.2f kW", sim.powerW / 1000.0),
                value: $sim.powerW,
                range: -1500...4500,
                step: 50
            )

            sliderRow(
                title: "电量",
                valueText: "\(Int(sim.batteryPct))%",
                value: $sim.batteryPct,
                range: 0...100,
                step: 1
            )

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                toggleChip(title: "氮气喷射", icon: "flame.fill", isOn: $sim.nitroOn, tint: CockpitTheme.warning)
                toggleChip(title: "充电中", icon: "bolt.batteryblock.fill", isOn: $sim.charging, tint: CockpitTheme.accent)
                toggleChip(title: "已充满", icon: "battery.100", isOn: $sim.batteryFull, tint: CockpitTheme.accent)
                toggleChip(title: "英制 mph", icon: "speedometer", isOn: $sim.mphUnit, tint: CockpitTheme.accent)
            }
        }
    }

    private var lightsPanel: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
            toggleChip(title: "左转向", icon: "arrow.left", isOn: $sim.turnLeft, tint: CockpitTheme.accent)
            toggleChip(title: "右转向", icon: "arrow.right", isOn: $sim.turnRight, tint: CockpitTheme.accent)
            toggleChip(title: "双闪", icon: "exclamationmark.triangle.fill", isOn: $sim.hazardLights, tint: CockpitTheme.warning)
            toggleChip(title: "近光灯", icon: "light.beacon.min", isOn: $sim.lowBeam, tint: CockpitTheme.accent)
            toggleChip(title: "远光灯", icon: "headlight.high.beam.fill", isOn: $sim.highBeam, tint: .blue)
            toggleChip(title: "刹车", icon: "hand.raised.fill", isOn: $sim.brakeOn, tint: CockpitTheme.danger)
            toggleChip(title: "巡航", icon: "gauge.with.needle", isOn: $sim.cruiseOn, tint: CockpitTheme.accent)
            toggleChip(title: "边撑", icon: "figure.stand", isOn: $sim.sideStand, tint: CockpitTheme.warning)
            toggleChip(title: "ABS 故障", icon: "abs.brakesignal", isOn: $sim.absFault, tint: CockpitTheme.danger)
            toggleChip(title: "TCS 关闭", icon: "car.rear.and.tire.marks", isOn: $sim.tcsOff, tint: CockpitTheme.warning)
            toggleChip(title: "蓝牙连接", icon: "dot.radiowaves.left.and.right", isOn: $sim.btConnected, tint: .cyan)
            toggleChip(title: "简洁模式", icon: "sparkles", isOn: $sim.minimalMode, tint: CockpitTheme.accent)
        }
    }

    private var scenePanel: some View {
        VStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text("天气")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(CockpitTheme.textSecondary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(SimWeatherPreset.allCases) { w in
                            let sel = sim.weather == w
                            Button {
                                sim.weather = w
                                sim.requestImmediateRender()
                            } label: {
                                Text(w.label)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(sel ? CockpitTheme.accentButtonText : CockpitTheme.textPrimary)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(sel ? CockpitTheme.accent : CockpitTheme.fieldBackground)
                                    .clipShape(Capsule())
                            }
                        }
                    }
                }
            }

            sliderRow(
                title: "气温",
                valueText: "\(Int(sim.tempC))°C",
                value: $sim.tempC,
                range: -10...45,
                step: 1
            )

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                toggleChip(title: "夜间模式", icon: "moon.stars.fill", isOn: $sim.isNight, tint: .indigo)
                toggleChip(title: "导航卡片", icon: "location.north.fill", isOn: $sim.navOn, tint: CockpitTheme.accent)
                toggleChip(title: "音乐播放", icon: "music.note", isOn: $sim.mediaPlaying, tint: CockpitTheme.accent)
                toggleChip(title: "音乐小卡", icon: "rectangle.inset.bottomleft.filled", isOn: $sim.mediaCard, tint: CockpitTheme.accent)
                toggleChip(title: "模拟来电", icon: "phone.fill", isOn: $sim.incomingCall, tint: .green)
                toggleChip(title: "危险告警", icon: "bell.badge.fill", isOn: $sim.alertActive, tint: CockpitTheme.danger)
            }

            if sim.navOn {
                VStack(alignment: .leading, spacing: 6) {
                    Text("导航转向")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(CockpitTheme.textSecondary)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(SimNavTurnPreset.allCases) { t in
                                let sel = sim.navTurn == t
                                Button {
                                    sim.navTurn = t
                                    sim.requestImmediateRender()
                                } label: {
                                    Text(t.label)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(sel ? CockpitTheme.accentButtonText : CockpitTheme.textPrimary)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(sel ? CockpitTheme.accent : CockpitTheme.fieldBackground)
                                        .clipShape(Capsule())
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private var themeAndInspectPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !sim.settings.isEmpty {
                Text("主题自定义设置")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(CockpitTheme.textSecondary)
                ForEach(sim.settings) { s in
                    settingRow(s)
                }
                Divider().overlay(CockpitTheme.border)
            }

            Text("包结构体检")
                .font(.caption.weight(.semibold))
                .foregroundStyle(CockpitTheme.textSecondary)

            if let rep = sim.packageReport {
                ForEach(Array(rep.summaryLines.enumerated()), id: \.offset) { _, line in
                    HStack(alignment: .top, spacing: 6) {
                        Circle()
                            .fill(CockpitTheme.accent)
                            .frame(width: 5, height: 5)
                            .padding(.top, 6)
                        Text(line)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(CockpitTheme.textPrimary)
                            .textSelection(.enabled)
                    }
                }

                if sim.isLoaded {
                    Text("内存分配：常规 \(sim.themeAllocBytes) B · 高速 \(sim.themeFastAllocBytes) B · 原生加速 \(sim.hleHookCount) 项 · 认领 0x\(String(sim.themeOwnParts, radix: 16, uppercase: true))")
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(CockpitTheme.textSecondary)
                }
            } else {
                Text("导入任意 .nct（支持 NCT1 与 NCT4）即可查看包结构体检报告。")
                    .font(.caption)
                    .foregroundStyle(CockpitTheme.textSecondary)
            }

            if !sim.logs.isEmpty {
                Divider().overlay(CockpitTheme.border)
                Text("主题运行日志 (\(sim.logs.count))")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(CockpitTheme.textSecondary)
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(sim.logs.suffix(12).enumerated()), id: \.offset) { _, log in
                        Text(log)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(CockpitTheme.textSecondary)
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.black.opacity(0.35))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }
    }

    private var enginePanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Live JIT Status Banner
            HStack(spacing: 10) {
                Image(systemName: sim.isUsingJIT ? "bolt.fill" : (sim.jitAvailable ? "bolt.badge.checkmark.fill" : "cpu"))
                    .font(.title3)
                    .foregroundStyle(sim.isUsingJIT || sim.jitAvailable ? CockpitTheme.accent : CockpitTheme.warning)

                VStack(alignment: .leading, spacing: 2) {
                    Text(sim.isUsingJIT ? "当前运行：ARM64 原生 JIT 加速" : (sim.jitAvailable ? "已获系统 JIT 权限（未开启强制/正待重载）" : "当前运行：零 JIT 安全解释器 (TCI)"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(CockpitTheme.textPrimary)
                    Text("CS_DEBUGGED: \(sim.jitCSDebugged ? "已激活" : "未开启") · MAP_JIT: \(sim.jitAvailable ? "可用" : "受限")")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(CockpitTheme.textSecondary)
                }
                Spacer()
            }
            .padding(10)
            .background(CockpitTheme.fieldBackground)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            // Engine Mode Selector
            VStack(alignment: .leading, spacing: 6) {
                Text("执行引擎模式")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(CockpitTheme.textSecondary)
                HStack(spacing: 6) {
                    ForEach(SimEngineMode.allCases) { mode in
                        let sel = sim.engineMode == mode
                        Button {
                            sim.setEngineMode(mode)
                            Haptics.light()
                        } label: {
                            Text(mode.label)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(sel ? CockpitTheme.accentButtonText : CockpitTheme.textPrimary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .background(sel ? CockpitTheme.accent : CockpitTheme.fieldBackground)
                                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        }
                    }
                }
            }

            // Quality Mode Selector
            VStack(alignment: .leading, spacing: 6) {
                Text("渲染画质策略")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(CockpitTheme.textSecondary)
                HStack(spacing: 6) {
                    ForEach(SimQualityMode.allCases) { q in
                        let sel = sim.qualityMode == q
                        Button {
                            sim.setQualityMode(q)
                            Haptics.light()
                        } label: {
                            Text(q.label)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(sel ? CockpitTheme.accentButtonText : CockpitTheme.textPrimary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 7)
                                .background(sel ? CockpitTheme.accent : CockpitTheme.fieldBackground)
                                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        }
                    }
                }
                Text("开启 JIT 后默认使用「原画」60 FPS；未开 JIT 时建议使用「自动」或「流畅」，隔行已修复防撕裂。")
                    .font(.caption2)
                    .foregroundStyle(CockpitTheme.textSecondary)
            }

            // 1-Tap External JIT Enablers (TrollStore / StikDebug) + Refresh
            VStack(alignment: .leading, spacing: 6) {
                Text("一键启用外部 JIT")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(CockpitTheme.textSecondary)

                HStack(spacing: 8) {
                    Button {
                        if let url = URL(string: "apple-magnifier://enable-jit?bundle-id=com.ninecockpit.nctsimulator") {
                            openURL(url)
                        }
                    } label: {
                        Label("TrollStore", systemImage: "wand.and.stars")
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(CockpitSecondaryButtonStyle())

                    Button {
                        if let url = URL(string: "stikjit://enable-jit?bundle-id=com.ninecockpit.nctsimulator") {
                            openURL(url)
                        }
                    } label: {
                        Label("StikDebug", systemImage: "ant.fill")
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(CockpitSecondaryButtonStyle())
                }

                Button {
                    sim.hotReloadCurrentTheme()
                    Haptics.light()
                } label: {
                    Label("重新检测 JIT 并热重载引擎", systemImage: "arrow.clockwise")
                }
                .buttonStyle(CockpitPrimaryButtonStyle())
            }
        }
    }

    @ViewBuilder
    private func settingRow(_ s: SimSettingDescriptor) -> some View {
        let curVal = sim.settingValues[s.index] ?? s.defVal
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.label.isEmpty ? s.id : s.label)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(CockpitTheme.textPrimary)
                    if !s.note.isEmpty {
                        Text(s.note)
                            .font(.caption2)
                            .foregroundStyle(CockpitTheme.textSecondary)
                    }
                }
                Spacer()

                if s.type == 1 {
                    Toggle("", isOn: Binding(
                        get: { curVal != 0 },
                        set: { sim.updateSetting(index: s.index, value: $0 ? 1 : 0) }
                    ))
                    .labelsHidden()
                    .tint(CockpitTheme.accent)
                } else if s.type == 0 {
                    Text("\(curVal)\(s.unit)")
                        .font(.system(.caption, design: .monospaced).weight(.semibold))
                        .foregroundStyle(CockpitTheme.accent)
                }
            }

            if s.type == 2 && !s.options.isEmpty {
                HStack(spacing: 6) {
                    ForEach(Array(s.options.enumerated()), id: \.offset) { optIdx, title in
                        let selected = Int(curVal) == optIdx
                        Button {
                            sim.updateSetting(index: s.index, value: Int32(optIdx))
                            Haptics.light()
                        } label: {
                            Text(title)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(selected ? CockpitTheme.accentButtonText : CockpitTheme.textPrimary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                                .background(selected ? CockpitTheme.accent : CockpitTheme.fieldBackground)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                    }
                }
            } else if s.type == 0 && s.maxVal > s.minVal {
                Slider(
                    value: Binding(
                        get: { Double(curVal) },
                        set: { sim.updateSetting(index: s.index, value: Int32($0.rounded())) }
                    ),
                    in: Double(s.minVal)...Double(s.maxVal),
                    step: Double(max(1, s.step))
                )
                .tint(CockpitTheme.accent)
            }
        }
        .padding(10)
        .background(CockpitTheme.fieldBackground)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func sliderRow(
        title: String,
        valueText: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double
    ) -> some View {
        VStack(spacing: 4) {
            HStack {
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(CockpitTheme.textSecondary)
                Spacer()
                Text(valueText)
                    .font(.system(.caption, design: .monospaced).weight(.bold))
                    .foregroundStyle(CockpitTheme.accent)
            }
            Slider(value: value, in: range, step: step) { _ in
                sim.requestImmediateRender()
            }
            .onChange(of: value.wrappedValue) { _ in
                sim.requestImmediateRender()
            }
            .tint(CockpitTheme.accent)
        }
    }

    private func toggleChip(title: String, icon: String, isOn: Binding<Bool>, tint: Color) -> some View {
        Button {
            isOn.wrappedValue.toggle()
            sim.requestImmediateRender()
            Haptics.light()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.caption2.weight(.bold))
                Text(title)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(isOn.wrappedValue ? .black : CockpitTheme.textSecondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .padding(.horizontal, 6)
            .background(isOn.wrappedValue ? tint : CockpitTheme.fieldBackground)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(isOn.wrappedValue ? tint.opacity(0.8) : CockpitTheme.border, lineWidth: 1)
            )
        }
    }
}

// MARK: - Fullscreen Cockpit Preview

struct FullscreenCockpitView: View {
    @EnvironmentObject private var sim: NCTSimulatorViewModel
    @Binding var isPresented: Bool
    @State private var showControls: Bool = true

    var body: some View {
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
                            showControls.toggle()
                        }
                    }
            }

            if showControls {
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
                                .background(.black.opacity(0.6))
                                .clipShape(Capsule())
                        }

                        Button {
                            isPresented = false
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.title2)
                                .foregroundStyle(.white.opacity(0.85))
                        }
                    }
                    .padding()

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
                    .padding(.bottom, 16)
                }
                .transition(.opacity)
            }
        }
    }
}

struct CockpitEngineBadge: View {
    @ObservedObject var stats: CockpitHUDStats

    var body: some View {
        Text(stats.usingJIT ? "⚡ JIT" : "TCI")
            .font(.system(size: 9, weight: .bold, design: .monospaced))
            .foregroundStyle(stats.usingJIT ? Color.black : CockpitTheme.textSecondary)
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(stats.usingJIT ? CockpitTheme.accent : CockpitTheme.fieldBackground)
            .clipShape(Capsule())
    }
}

struct CockpitHUDStatusLine: View {
    @ObservedObject var stats: CockpitHUDStats

    var body: some View {
        Text(String(format: "%.0f FPS · %.1f ms (U:%.1f D:%.1f) · %d 条带", stats.fps, stats.frameMs, stats.updateMs, stats.drawMs, stats.dirtyStrips))
            .font(.system(size: 10, design: .monospaced))
            .foregroundStyle(CockpitTheme.textSecondary)
            .lineLimit(1)
    }
}

struct FullscreenHUDPill: View {
    let title: String
    @ObservedObject var stats: CockpitHUDStats

    var body: some View {
        Text("\(title) · \(stats.usingJIT ? "⚡JIT" : "TCI") · \(stats.liveSpeedKmh) km/h · \(String(format: "%.0f", stats.fps)) FPS")
            .font(.system(.caption, design: .monospaced).weight(.semibold))
            .foregroundStyle(.white.opacity(0.9))
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(.black.opacity(0.6))
            .clipShape(Capsule())
    }
}

// MARK: - Metal CAMetalLayer + CALayer Fallback Host

final class CockpitMetalHostView: UIView {
    private let usesMetal: Bool
    private weak var presenter: CockpitFramePresenter?
    private let fallbackLayer = CALayer()

    override class var layerClass: AnyClass {
        MTLCreateSystemDefaultDevice() != nil ? CAMetalLayer.self : CALayer.self
    }

    init(presenter: CockpitFramePresenter) {
        self.usesMetal = presenter.isMetalReady
        self.presenter = presenter
        super.init(frame: .zero)
        backgroundColor = .black
        isOpaque = true

        if usesMetal, let metalLayer = self.layer as? CAMetalLayer {
            presenter.attachMetal(metalLayer)
        } else {
            fallbackLayer.drawsAsynchronously = false
            layer.addSublayer(fallbackLayer)
            presenter.attach(fallbackLayer)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil, usesMetal, let ml = layer as? CAMetalLayer {
            presenter?.attachMetal(ml)
            presenter?.presentCachedTexture(to: ml)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if usesMetal, let ml = layer as? CAMetalLayer {
            ml.drawableSize = CGSize(width: Int(NCT_SIM_W), height: Int(NCT_SIM_H))
            if window != nil && bounds.width >= 2 && bounds.height >= 2 {
                presenter?.presentCachedTexture(to: ml)
            }
        } else {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            fallbackLayer.frame = bounds
            CATransaction.commit()
        }
    }
}

struct CockpitLayerView: UIViewRepresentable, Equatable {
    let presenter: CockpitFramePresenter

    static func == (lhs: CockpitLayerView, rhs: CockpitLayerView) -> Bool {
        lhs.presenter === rhs.presenter
    }

    func makeUIView(context: Context) -> CockpitMetalHostView {
        CockpitMetalHostView(presenter: presenter)
    }

    func updateUIView(_ uiView: CockpitMetalHostView, context: Context) {
        if uiView.layer is CAMetalLayer, let ml = uiView.layer as? CAMetalLayer {
            presenter.attachMetal(ml)
        }
    }
}
