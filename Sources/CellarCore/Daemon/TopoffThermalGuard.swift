import Foundation

// MARK: - 0.23.30 macOS 27 充电热保护——限充域通道「热钳」（方案 §2.3；CellarCore 决策纯函数）

/// 27 上充电热保护的决策纯函数（26 守卫 `ThermalGuard` 的 27 对偶，方案 §2.2）：
/// 26 守卫的三处调用点全部经 SMC 控制后端（CHTE 充电使能键）动作，27 上该键族
/// 删除、后端为空，守卫不可达；27 的限充执法经另一条通道（限充域 `Topoff` 状态机
/// + daemon 汇聚路由），该通道原本没有任何温度输入。本枚举每拍推进热锁存并产出
/// 「有效域上限」交给通道状态机：未过热时等于汇聚目标；过热时等于当前电量
///（钳值——系统充电代理跟随域值即停充），冷却后恢复原目标。状态机本体不感知
/// 热钳的存在——幂等写、读回签名、轻量重申、失速检测原样消费这个目标（§2.1）。
///
/// 锁存（`State`）是 daemon 内存态、不持久化：重启丢失，首拍按当时温度重新判定，
/// 仍在暂停阈值以上则重新进入并写钳值（§2.4）。26 的滞回借「充电现态」承载
///（无状态）；27 的退出必须伴随一次显式写回目标，需要锁存承载。
public enum TopoffThermalGuard {
    public struct State: Equatable, Sendable {      // 内存态，不持久化
        public var active = false
        public var clampPercent = 0                 // active 时有效
        public var reassertPending = false          // 进入拍的下一拍无条件重申一次
        /// 合成默认 init 为 internal——daemon（跨模块）构造初始态
        ///（`var thermalClamp = TopoffThermalGuard.State()`）需要 public。
        public init() {}
    }
    public enum Edge: Equatable, Sendable { case enter(Int), exit }
    public struct Decision: Equatable, Sendable {
        public let state: State
        public let limit: Int                       // 有效域上限 = min(目标, 钳值)
        public let edge: Edge?
        public let reassert: Bool                   // 仅进入后的下一拍为 true
    }

    /// 每拍推进。pause / resume 自 policy 派生（与 26 守卫同一来源；未配置由
    /// daemon 侧展开 `.default` 40/37）。
    public static func tick(
        state: State, target: Int, percent: Int, temperatureC: Double,
        externalConnected: Bool, policy: ThermalPolicy
    ) -> Decision {
        let pauseC = Double(policy.pauseCentiC) / 100
        let resumeC = pauseC - Double(policy.hysteresisCentiC) / 100
        var s = state
        if !s.active {
            // 进入门三联（理由见下方三条）：
            // - 要求外接：钳的是充电，电池供电时无充电可停，进入只会产生无意义的
            //   域写；回插后首拍即进入（≤ 30 s，远小于域机制的分钟级跟随时延）。
            // - 要求电量 < 目标：电量已不低于目标时，目标本身就让系统停充，无需
            //   钳——26 case 1（限充停充不标热暂停）的对偶。
            // - t < resume 亦不进入（低于恢复点，无暂停可言）。
            guard temperatureC >= pauseC, externalConnected, percent < target else {
                return Decision(state: s, limit: target, edge: nil, reassert: false)
            }
            s.active = true
            s.clampPercent = percent
            s.reassertPending = true
            return Decision(state: s, limit: percent, edge: .enter(percent), reassert: false)
        }
        if temperatureC < resumeC {
            // 保持到 t < resume 才退出：滞回防边界抖动（与 26 同口径）。异常温度
            // 读数（SMC 采集层按 [10, 90] °C 过滤、两键皆败快照抛错本拍不评估——
            // 与 26 同构；仅 Pack 层原始值可解析出 0 / 负值）落本臂——fail-open，
            // 方向与 26 守卫旁路（「无温度数据，热守卫跳过一 tick」）相同，不会
            // 把电池永久钉在低电量。
            s.active = false
            s.reassertPending = false
            return Decision(state: s, limit: target, edge: .exit, reassert: false)
        }
        if externalConnected {
            // 钳值只下移不上爬：写入钳值后系统代理要数分钟才跟随，期间电量可能
            // 再涨 1–2 %，若钳值跟着电量走就永远停不下来。电池供电时不下移——
            // 电量逐 % 下降，跟随会产生逐 % 的域写抖动；回插首拍一次性下移到
            // 当前电量。
            s.clampPercent = min(s.clampPercent, percent)   // 只下移，不上爬
        }
        // limit = min(target, 钳值)：用户在钳在位期间把上限调到钳值以下时，用户
        // 的上限更严，优先（限充语义优先于热钳）。
        let reassert = s.reassertPending
        s.reassertPending = false
        return Decision(state: s, limit: min(target, s.clampPercent), edge: nil, reassert: reassert)
    }

    /// 热钳在位时修正通道计划：写值一律钳到有效目标；违规证据不累计。
    /// - 清零 `violationTicks`：系统代理跟随慢是域机制固有时延，不是通道失效证据；
    ///   若照常累计，一次热事件就可能消耗 strike，三次即降级——而降级稳态写值
    ///   `max(目标, 80)` 会直接顶掉热钳。轻量重申（`notifyOnly`，5 min 冷却）照常
    ///   发出，用于催促代理。
    /// - 改写写值：`healTick` 的自愈失败臂 / 超时臂写 `degradedWriteValue(for:)` =
    ///   `max(目标, 80)`，钳在位时必须换成钳值。
    public static func adjust(
        plan: TopoffTickPlan, clampActive: Bool, limit: Int
    ) -> TopoffTickPlan {
        guard clampActive else { return plan }
        var state = plan.state
        state.violationTicks = 0
        return TopoffTickPlan(
            writeLimit: plan.writeLimit.map { _ in limit },
            state: state, notifyOnly: plan.notifyOnly, strikeFired: plan.strikeFired)
    }

    /// 热钳是否**实际生效** = 锁存在位 ∧ 热钳把守护进程持有的域值压到「无热钳基线」之下。
    /// 持有值 = min(目标, 钳值)；基线：
    /// - 非降级：目标——钳值 ≥ 目标时持有值就是目标，停充原因是限充而非热钳
    ///   （26 对偶 = `ThermalGuard` case 1：限充停充不标热暂停；到达路径：fullOnce
    ///   窗内以 100 为目标进入、窗毕回到更低的上限；用户在暂停期间把上限调到钳值以下）；
    /// - 降级稳态：`Topoff.degradedWriteValue(for: 目标)` = max(目标, 80)——降级稳态
    ///   本就不执行低于 80 的上限，持有值只要低于这个基线就是热钳的约束，故目标 < 80
    ///   时锁存在位即实效。
    /// 消费点 = 观察段 lastAction「暂停中」门，而 App 对账静默经 `isTempPauseAction`
    /// 与之同源：App 在降级稳态不因 `.active` 静默、期望值正是 max(目标, 80)——若此处
    /// 在「降级 ∧ 钳值 ≥ 目标 ∧ 目标 < 80」的角上返回 false，App 会读到 60 ≠ 80 而补偿
    /// 写 80，抹掉热钳，且守护进程不回写（降级对账写是簿记门）。
    /// **不能用「电量 ≥ 目标」代替钳值**：代理跟随慢的几分钟里电量可暂时高于目标而
    /// 钳值仍有效。
    public static func isEffective(state: State, target: Int, degraded: Bool) -> Bool {
        guard state.active else { return false }
        let held = min(target, state.clampPercent)
        let baseline = degraded ? Topoff.degradedWriteValue(for: target) : target
        return held < baseline
    }
}
