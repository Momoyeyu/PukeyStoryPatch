> **【非官方粉丝衍生作品 / Unofficial Fan-made Derivative Work】**
> 本模组框架为粉丝自制非官方工具，与 WHO YOU / Alliance Arts Inc. 无任何关联，亦不代表任何官方内容。需正版《PUKEY GODDESS SHOT TRICK》方可运行。

# PukeyModFramework (v0.5.0)

面向《PUKEY GODDESS SHOT TRICK》（UE 5.8 / `/Script/Bacchus`）的 UE4SS Lua 模组宿主与共享核心库（`Mods/shared/PukeyFramework/`）。

## 提供能力
- `PF.Conn`：安全 UObject 连接、解包（`Unwrap`）与查找
- `PF.Hooks`：带防重复与异常隔离的 Hook 注册/注销与地图生命周期事件
- `PF.Values`：统一单线程调度器（`Values.Lock` / `Values.RegisterTick`），彻底避免 UE4SS 多 `LoopAsync` 并发栈崩溃
- `PF.Assets`：免烘焙运行时本地图片加载与 UMG/材质替换（支持 `Scripts/config/assets_rules.lua` 声明式配置）
- `PF.Gameplay`：快捷键绑定、UE 控制台命令、全局时间膨胀与规则覆写
- `PF.UI`：原生游戏内哥特画框 UMG 面板构建器（支持自定义标题/尺寸/倾斜角，内置贴图防 GC 强引用与跨地图重置）
- `PF.Game`：针对 `/Script/Bacchus` 的高层封装（酒精/硬币/手牌上限/桌面酒杯左到右透视/把戏限制解除）
- `PF.Inspector`：运行时对象反射探针与快照导出

## 开发者快捷键
- `F8`：导出当前场景快照至 `ue4ss/PukeySnapshot.txt`
- `F9`：导出 UHT 兼容头文件工程至 `ue4ss/UHTHeaderDump/`
- `F11`：导出 `.usmap` 映射文件
