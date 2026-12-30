# NCT模拟器 (NCTSimulator) v1.1.3

面向 iOS 16+ / iOS 26 / iOS 27 的独立 `.nct` 座舱主题模拟器，内置 **ARM64 原生 JIT (`UnicornJIT.framework`) + 零 JIT 安全解释器 (`UnicornTCI.framework`) 双引擎** 与全新 **座舱工作台 UI**，完美兼容 TrollStore（巨魔）、StikDebug / SideJITServer 以及常规自签安装（未开 JIT 自动无感降级 TCI，绝不闪退）。

- **Bundle ID**: `com.ninecockpit.nctsimulator`
- **显示名称**: `NCT模拟器`
- **当前版本**: `1.1.3`

## v1.1.3 模拟器深度性能优化（彻底解决真机卡顿）
- **恢复 Apple Silicon 大核调度与 3 线程并行**：将模拟器渲染线程与 `dispatch_apply_f` 从小核受限的 `utility` QoS 恢复为 `default` QoS（仍严格让步于 `userInteractive` 主线程），TCI 并行度恢复为 3 worker，并**移除逐帧 `usleep` 限速**，显著提升零 JIT 帧率。
- **补齐 `ncg_text_draw` 原生 HLE Hook 与热点光栅化加速**：补充 `STUB_HLE_TEXT_DRAW` 精确特征码（拦截重型主题每帧数千次字形绘制调用）；为 `hle_round_rect_common` 增加纯平内部 `memset`/整型快路径与空心边框跳空快路径；为 `NCG_FMT_Z8` 增加同锚点顺序线性解码；采用 Bayer 4 相隔行更新，消除扫屏波纹。
- **双缓冲 UMA Metal 异步呈现**：升级为双 `MTLTexture` 异步 `metalQueue` 提交并跳过零脏条带静态帧，保证 60 FPS 满速渲染的同时维持 App 界面 120Hz 丝滑滚动。

## v1.1.2 界面丝滑优化与体验升级
- **彻底解决 App 界面卡顿**：将 Metal 纹理上传与 `CAMetalLayer.nextDrawable()` 100% 移出主线程并增加非阻塞背压；拆分独立 `CockpitControls` 消除滑块/开关触发整页 SwiftUI 重绘；后台渲染与并行线程降为 `utility` QoS 并将主线程 HUD 唤醒频率由 60Hz 降至 2Hz。
- **8 项体验打磨**：回前台自动无感切换 JIT、全屏座舱自动横屏与截图/切页、手动调节自动退出演示、支持主题颜色与动作设置、画布左右滑切页/双击全屏与车把长按、防熄屏常亮开关、高对比度开关与更大热区。

## v1.1.1 实测加固与核心能力

1. **全新座舱工作台 UI (Cockpit Studio)**
   - **顶部常驻仪表视窗 + 紧凑车把控制条**：竖屏调节车速、功率、灯光与场景开关时，`854×480` 仪表画面与四键车把（上滚 / 确认 / 下滚 / 返回 + 页面胶囊）始终固定在顶部视野内，不再滚出屏幕。
   - **五栏人体工学控制台**：`骑行`（含一键场景预设：城市巡航 / 狂暴氮气 / 能量回收 / 驻车充电）、`灯光`、`场景`、`主题`（主题自定义设置 + `NCT1`/`NCT4` 包结构体检 + 日志）、`引擎`（实时 JIT 状态诊断、执行引擎切换、画质策略切换、一键唤起 TrollStore / StikDebug 开启 JIT 与热重载）。
   - **多端自适应布局**：iPhone 横屏自动切换无黑边全屏仪表与轻触显隐 HUD；iPad 横屏采用「左常驻仪表 + 右独立滚动控制台」双栏工作台布局。

2. **原生 ARM64 JIT + 零 JIT 双引擎架构**
   - 内嵌 `UnicornJIT.framework`（原生 ARM64 TCG JIT 动态翻译）与 `UnicornTCI.framework`（强化版零 JIT 解释器），运行时按需 `dlopen` 动态加载。
   - 启动时通过 `csops(CS_OPS_STATUS)` 检测 `CS_DEBUGGED` 与 `MAP_JIT` 可用性：**开启 JIT 时自动启用 JIT 并默认切至 60 FPS「原画」满帧渲染；未开启 JIT 时 100% 安全回退至零 JIT 解释器**。
   - 仅保留安全 `get-task-allow` 签名权限（不含会导致巨魔或常规自签启动即崩溃的受限 PPL 权限），支持巨魔 `Open with JIT` / `apple-magnifier://enable-jit` 及 `StikDebug` / `SideJITServer` / `AltJIT`。

3. **流畅模式画面撕裂与渲染性能修复**
   - 修复「流畅 / 极速 / 自动」隔行渲染模式下单帧脏条带被提前清零导致的垂直百叶窗撕裂与数字残影问题（改为 `pending_dirty` 累积追踪，仅清除当帧已绘制条带；页面/档位/告警切换帧强制全量刷新）。
   - 升级为原生 Metal `CAMetalLayer` + `MTLBlitCommandEncoder` 硬件合成管线（带 4 槽 `BGRX` 零拷贝回退），彻底消除真机掉帧、闪烁与图层缓存残留。
   - 修正原生 `libncg` HLE 加速中 `alpha == 255` 微透偏差与长文本空格字形槽位占用问题。
