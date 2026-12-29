# NCT模拟器 (NCTSimulator)

纯离线、免 JIT 的 iOS `.nct` 主题模拟器（基于 Unicorn-TCI ARMv7-A Thumb-2 + VFPv4 + NEON 解释执行与原生 `libncg` 加速），支持 iOS 16+、TrollStore 及常规自签安装。

- **Bundle ID**: `com.ninecockpit.nctsimulator`
- **显示名称**: `NCT模拟器`
- **核心能力**:
  - 支持 `NCT1` 开发包 854×480 实时交互预览（自动/流畅/极速/原画画质切换）
  - 支持 `NCT4` 正式包结构体检（CRC32、装载空间、签发信息、UUID）
  - 注册 `.nct` 文件关联，支持从「文件」、微信、隔空投送直接打开
  - 内置主题库与横屏全屏座舱模式
