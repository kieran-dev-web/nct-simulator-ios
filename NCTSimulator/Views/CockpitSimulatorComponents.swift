import SwiftUI
import UIKit

enum SimDeckPanel: Int, CaseIterable, Identifiable {
    case ride = 0
    case lights = 1
    case scene = 2
    case settings = 3
    case inspect = 4

    var id: Int { rawValue }
    var title: String {
        switch self {
        case .ride: return "骑行"
        case .lights: return "灯光"
        case .scene: return "场景"
        case .settings: return "设置"
        case .inspect: return "体检"
        }
    }
}

// MARK: - 854x480 16:9 Live Cockpit Screen Card

struct CockpitScreenCardView: View {
    @ObservedObject var sim: NCTSimulatorViewModel
    let emptySubtitle: String
    let onImport: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color.black)

                if sim.hasFrame {
                    CockpitLayerView(presenter: sim.framePresenter)
                        .equatable()
                        .aspectRatio(854.0 / 480.0, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                } else if sim.isLoading {
                    VStack(spacing: 10) {
                        ProgressView()
                            .tint(CockpitTheme.accent)
                            .scaleEffect(1.1)
                        Text("正在初始化 ARMv7 离线引擎…")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(CockpitTheme.textSecondary)
                    }
                } else {
                    emptyScreenPlaceholder
                }

                // Floating theme toast banner
                if let toast = sim.toastText {
                    VStack {
                        Text(toast)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(.black.opacity(0.75))
                            .clipShape(Capsule())
                            .overlay(Capsule().stroke(CockpitTheme.accent.opacity(0.6), lineWidth: 1))
                            .padding(.top, 10)
                        Spacer()
                    }
                    .transition(.opacity)
                }
            }
            .aspectRatio(854.0 / 480.0, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(sim.isLoaded ? CockpitTheme.accent.opacity(0.45) : CockpitTheme.border, lineWidth: 1.2)
            )

            // Status + transport bar under the screen
            if sim.isLoaded {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(sim.themeDisplayName)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(CockpitTheme.textPrimary)
                                .lineLimit(1)
                            Text("API \(sim.themeAPIVersion)")
                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                                .foregroundStyle(CockpitTheme.accent)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(CockpitTheme.accentSoft)
                                .clipShape(Capsule())
                        }
                        CockpitHUDStatusLine(stats: sim.hudStats)
                    }

                    Spacer()

                    Button {
                        sim.setQualityMode(sim.qualityMode.next)
                        Haptics.light()
                    } label: {
                        Label(sim.qualityMode.label, systemImage: "gauge.with.dots.needle.33percent")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(sim.qualityMode == .native ? CockpitTheme.textPrimary : CockpitTheme.accent)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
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
                        Label("演示", systemImage: sim.demoRideEnabled ? "waveform.path.ecg" : "play.circle")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(sim.demoRideEnabled ? CockpitTheme.accentButtonText : CockpitTheme.textPrimary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(sim.demoRideEnabled ? CockpitTheme.accent : CockpitTheme.fieldBackground)
                            .clipShape(Capsule())
                    }

                    Button {
                        sim.setRunning(!sim.isRunning)
                        Haptics.light()
                    } label: {
                        Image(systemName: sim.isRunning ? "pause.fill" : "play.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(CockpitTheme.textPrimary)
                            .frame(width: 32, height: 30)
                            .background(CockpitTheme.fieldBackground)
                            .clipShape(Circle())
                    }
                    .accessibilityLabel(sim.isRunning ? "暂停模拟" : "继续模拟")
                }
            }
        }
        .padding(12)
        .background(CockpitTheme.card)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(CockpitTheme.border, lineWidth: 1)
        )
    }

    private var emptyScreenPlaceholder: some View {
        VStack(spacing: 12) {
            Image(systemName: "gauge.with.dots.needle.67percent")
                .font(.system(size: 32, weight: .light))
                .foregroundStyle(CockpitTheme.accent)

            VStack(spacing: 4) {
                Text("纯离线 NCT 主题模拟器")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                Text(emptySubtitle)
                    .font(.caption2)
                    .foregroundStyle(Color.white.opacity(0.65))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 20)
            }

            Button(action: onImport) {
                Label("选择 .nct 主题文件", systemImage: "folder.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(CockpitTheme.accentButtonText)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(CockpitTheme.accent)
                    .clipShape(Capsule())
            }
        }
        .padding(16)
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

// MARK: - Handlebar Roller & Page Switcher

struct CockpitRollerAndTabsCard: View {
    @ObservedObject var sim: NCTSimulatorViewModel

    var body: some View {
        CockpitCard {
            HStack(spacing: 8) {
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
                                    .font(.caption.weight(active ? .semibold : .medium))
                                    .foregroundStyle(active ? CockpitTheme.accentButtonText : CockpitTheme.textSecondary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(active ? CockpitTheme.accent : CockpitTheme.fieldBackground)
                                    .clipShape(Capsule())
                            }
                        }
                    }
                }
            }
        }
    }

    private func rollerButton(title: String, icon: String, accent: Bool = false, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.light()
            action()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.caption.weight(.bold))
                Text(title)
                    .font(.caption.weight(.semibold))
            }
            .foregroundStyle(accent ? CockpitTheme.accent : CockpitTheme.textPrimary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .background(accent ? CockpitTheme.accentSoft : CockpitTheme.fieldBackground)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(accent ? CockpitTheme.accent.opacity(0.45) : CockpitTheme.border, lineWidth: 1)
            )
        }
    }
}

// MARK: - Interactive Control Deck

struct CockpitControlDeckCard: View {
    @ObservedObject var sim: NCTSimulatorViewModel
    @Binding var selectedPanel: SimDeckPanel

    var body: some View {
        CockpitCard {
            Picker("控制面板", selection: $selectedPanel) {
                ForEach(SimDeckPanel.allCases) { p in
                    Text(p.title).tag(p)
                }
            }
            .pickerStyle(.segmented)

            switch selectedPanel {
            case .ride:
                ridePanel
            case .lights:
                lightsPanel
            case .scene:
                scenePanel
            case .settings:
                themeSettingsPanel
            case .inspect:
                inspectPanel
            }
        }
    }

    private var ridePanel: some View {
        VStack(spacing: 12) {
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

    private var themeSettingsPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            if sim.settings.isEmpty {
                Text("当前主题未声明自定义主题设置项。")
                    .font(.caption)
                    .foregroundStyle(CockpitTheme.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 12)
            } else {
                ForEach(sim.settings) { s in
                    settingRow(s)
                }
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

    private var inspectPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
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
                    Divider().overlay(CockpitTheme.border)
                    Text("运行时内存：普通分配 \(sim.themeAllocBytes) B · 高速缓冲 \(sim.themeFastAllocBytes) B · 原生加速 \(sim.hleHookCount) 个 libncg 函数 · 认领部件 0x\(String(sim.themeOwnParts, radix: 16, uppercase: true))")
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
                sim.syncInputToRuntime()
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

// MARK: - Fullscreen Landscape-Friendly Cockpit Preview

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

struct CockpitHUDStatusLine: View {
    @ObservedObject var stats: CockpitHUDStats

    var body: some View {
        Text(String(format: "%.0f FPS · %.1f ms (U:%.1f D:%.1f) · %d 条带", stats.fps, stats.frameMs, stats.updateMs, stats.drawMs, stats.dirtyStrips))
            .font(.system(size: 11, design: .monospaced))
            .foregroundStyle(CockpitTheme.textSecondary)
    }
}

struct FullscreenHUDPill: View {
    let title: String
    let speedKmh: Int
    @ObservedObject var stats: CockpitHUDStats

    var body: some View {
        Text("\(title) · \(speedKmh) km/h · \(String(format: "%.0f", stats.fps)) FPS")
            .font(.system(.caption, design: .monospaced).weight(.semibold))
            .foregroundStyle(.white.opacity(0.9))
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(.black.opacity(0.6))
            .clipShape(Capsule())
    }
}

final class CockpitLayerHostView: UIView {
    let displayLayer = CALayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        isOpaque = true
        displayLayer.drawsAsynchronously = true
        layer.addSublayer(displayLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        displayLayer.frame = bounds
        CATransaction.commit()
    }
}

struct CockpitLayerView: UIViewRepresentable, Equatable {
    let presenter: CockpitFramePresenter

    static func == (lhs: CockpitLayerView, rhs: CockpitLayerView) -> Bool {
        lhs.presenter === rhs.presenter
    }

    func makeUIView(context: Context) -> CockpitLayerHostView {
        let view = CockpitLayerHostView()
        presenter.attach(view.displayLayer)
        return view
    }

    func updateUIView(_ uiView: CockpitLayerHostView, context: Context) {
        presenter.attach(uiView.displayLayer)
    }
}
