import Foundation

// MARK: - charge-to-full 系统维护充满感知与退让（状态机纯函数；CellarCore 决策
// 纯函数，照 CalibrationCoexistence.swift 同目录同形态）
//
// 沿革：0.23.25 立项（任务书 docs/plans/phase9-0.23.25-maintenance-fullcharge.md
// §2.2）；**0.23.26 维护充满感知修正（2026-12-07）**——首次真机事件验收未过，
// 判定前提按实证重写。
//
// 背景：macOS 27 powerd batterygauging 维护「上次充满 staleness」——距上次充满
// ≥21 天后的首次 AC 变化评估（拔电或插电均可）发起 `Charge To Full System Level
// Request:1`（系统级闩锁，跨睡眠保持）→ 插电后 `SOC limit policy suspend due to
// mitigation active:1` → **无视 MCL 物理充满 100%**（99% 尾段可拖 30 min+）。
// 缠斗逻辑上赢不了——本类型识别该形态并**配合让位**，充满后自动恢复执法。
//
// 12-07 事件钉死的三条事实（推翻 0.23.25 头注的部分归纳）：
// ① **域不被覆写**——域文件全程 = 用户上限（本次 80），读回与写入一致；
//    PowerUIAgent 日志 `Battery mitigations are in place, MCL will be ignored`
//    ——无视发生在 powerd 层。0.23.25 指纹首条件「读回 == 100」对真实事件
//    **不可达**（旧正例的「读回 limit=100」实为 daemon 启动态读回〔写入 nil〕∨
//    Cellar 自己关断清理写 100——误归因）。
// ② 通知 `com.apple.system.powersources.chargingtofulloverride` 仅在 0→1 上升沿
//    **post 一次**（插电时不重发），且 post 时刻在 DarkWake 内回调未触发——
//    快路径不可依赖，**行为指纹是主路径**。
// ③ 状态不持久化（B8——照 CalibrationCoexistence.State 先例）：daemon 重启后由
//    指纹在窗内重识别（空窗 ≈ 指纹窗 + 1~2 拍 ≈ 6 min，期间回既有缠斗——良性）。
//
// 识别两通道（任一满足）：
// ① **通知快路径**——边沿拍立即进入（无指纹门、受进入配额；误报代价 = 一次退让观察窗，
//    系统按上限停充后 2 拍内自证退出）；
// ② **行为指纹（主路径）**——连续 ≥10 拍：`域签名一致 ∧ 外接 ∧ 充电 ∧
//    percent > max(target, 原生地板 80) + violationMargin`。
//    - 域签名一致 = 既有覆写签名规则（Topoff 两键：`读回 limit == 写入 limit ∧
//      featureState == 1`）的否定面——真实事件形态即「签名一致 → 违规拍正常计数
//      （agent 无视域）」，与「机制关闭」的覆写形态互斥（后者归既有覆写自愈链）；
//    - 原生地板：target < 80 的机器物理停在 80——不带地板会把 80~82 的正常停充
//      顶带误判为越限；
//    - 10 拍（5 min）：留存日志约 7.5 万拍里，越限充电 run 只有两次真实维护事件
//      超过 8 拍（另一形态「finishing charge at 100%」瞬态 8 拍）——3 拍太短；
//      12-07 真机轨迹回放：首个越限拍起第 10 拍进入（86%）。
//    - mode 非 active 拍惰性：关断后电池正常充向 100 是用户意图；且关断后读回臂
//      不可达、锁存停在关断前的 true，不惰性会每 10 拍虚假「进入」一次（评审 P2）。
//
// 校准识别让位（daemon 侧接线）：维护充满退让中、或指纹命中但进入配额耗尽的拍，
// 校准识别（CalibrationCoexistence——≥95% 充电 10 拍）识别态清零且不推进——两识别
// 在 ≥95% 充电段同形（12-07 真机事件实际由校准识别兜底承接：横幅把系统维护充满标成
// 「校准疑似」且两横幅并存），维护充满识别更具体，由它独占回合标注；校准识别在维护
// 充满退出拍从空态重新计窗。
//
// 退让进入配额：24 h 内最多 3 次，通知与指纹共用（Darwin 通知无按名 ACL、任何
// 本地进程可伪造——不能当不可伪造的权威信号放行）——指纹形状与持续性「agent 无视域」
// 形态同形，每轮进入清 violationTicks 会饿死 strike/降级链；耗尽后交还既有链并一次性
// warn（见 `entryBudget`）。
//
// 退让态逐拍证据（三态）——**不再依赖域读回变化**（域从头到尾不变）：
// - `overrideObserved`：外接 ∧ 充电 ∧ percent > 阈值——override 在位，维持；
// - `clear`：域签名不一致（域被外部改写——既有覆写自愈链必须接管）∨ 外接 ∧
//   未充电 ∧ percent ≥ target（系统已按上限停充 / 充满完成）；
// - `absent`（维持）：
//   - 采样缺席；未外接（电池态无证据——请求闩锁跨电池期与睡眠保持，插电后续充；
//     电池时间不计入超时）；
//   - 外接 ∧ 充电 ∧ percent ≤ 阈值（上限内充电——系统守上限的前兆，不构成清除）；
//   - 外接 ∧ 未充电 ∧ percent < target。
// 连续 ≥2 拍 clear 才退出（1 拍 charging=false 抖动实证存在——12-07 21:00 插电口
// flap；clear 中断即清零重窗）。
//
// 退出四臂（任一满足即退出——daemon 侧 B6 边沿重申写）：
// ① 连续 2 拍 clear；
// ② **外接超时 2h 强退**（只计外接时长——电池态拍清锚；时基由调用方注入，daemon
//    传清醒时钟〔与看门狗同时基〕——外接着合盖睡眠不计时；正常 < 1h；兜底系统
//    hang，强退记 warn）；
// ③ 域由限充链之外掌权（完全放开窗 ∨ 动作活跃 ∨ mode 非 active）——惰性拍：非
//    退让态不进（显式放开充到 100 是意图，不是 override）、退让态立即退出（窗/
//    动作序列/关断清理掌权域写——`windowExit`）；
// ④ mode 非 active 的关断清理守卫（daemon 结构）保留为冗余保险——臂③已在推进拍
//    先行退出，守卫处的状态清零不再可达有效退让态。
//
// 退让语义（B5 红线——执法主干零改动）：Topoff.swift 纯函数本体零改动；
// 退让 = 调用侧早退（strike 验证窗 + 超带轻量重申 + 域随写卫生三臂静默）+
// violationTicks 清零 + **退出边沿显式重申写 target**（B6：channelTick 幂等写仅在
// `lastWrittenLimit != target` 时发射，退让期账面值保持 =target——恢复必须边沿
// 显式重申；边沿写失败兜底 = 既有读回覆写签名重写臂）。
//
// 数据流：tick 消费**上拍锁存的域签名判定**（`state.lastDomainConsistent`）——
// 进入前由既有五臂读回预检回填、退让期由 maintenance-scoped 读回（周期 10 min）
// 回填；本拍注入值回写 state（daemon 传 state 自身字段时为幂等回写）。

/// charge-to-full 维护充满常量与识别状态机（判定纯函数段见同目录
/// MaintenanceFullCharge+Evidence.swift）。
public enum MaintenanceFullCharge {
    /// 行为指纹持续窗（10 拍 = 5 min，30s 心跳）——与校准识别窗
    /// `CalibrationCoexistence.detectionTicks` 同值（关系由 CellarCoreCheck 钉面）；
    /// 阈值（max(target,80)+2）低于校准门 95，target ≤ 90 时不晚于校准识别进入
    ///（daemon 侧据此让校准识别让位，见 DaemonCore+Topoff.swift calibrationYield）。
    public static let fingerprintTicksRequired = 10
    /// 退出确认拍数（连续 clear 拍数——1 拍 charging=false 抖动不退出）。
    public static let exitConfirmTicks = 2
    /// maintenance-scoped 读回节奏（周期 10 min——照健康稳态周期采样成本口径；
    /// 信号边沿拍立即一次另计，见 `readbackDue`）。退让期域签名「被外部改写」
    /// 证据的刷新节奏。与 `Topoff.periodicReadbackInterval` 同值但语义独立——
    /// 勿合并常量。
    public static let readbackInterval: TimeInterval = 600
    /// 外接超时强退（只计外接时长；正常 < 1h；2h 兜底系统 hang——强退记 warn：
    /// 缠斗回既有链，strike 链接管，诚实降级语义不变）。
    public static let timeout: TimeInterval = 2 * 3600
    /// 退让进入配额：`episodeBudgetWindow` 内最多 `entryBudget` 次——**通知与指纹
    /// 两通道共用**。动机一（评审 P2）：指纹形状与持续性「agent 无视域」形态在
    /// 可观测面同一——真实维护充满约 21 天一次、约 1 h 充到 100%；若每次进入都清
    /// violationTicks、回合间只累计 10 拍 < strike 验证窗 20 拍，持续性形态会让
    /// strike/降级/CHIE 链永远走不到、横幅长期误标「维护充满」。动机二：Darwin
    /// 通知没有按名字的 ACL——2026-12-08 本机实证非特权进程（uid 501）
    /// `notify_post` 到 `com.apple.system.powersources.*` 返回 NOTIFY_STATUS_OK，
    /// 通知可被任何本地进程伪造；退让退出需连续 2 拍 clear（稳态约 60 s），不设限
    /// 时每分钟一次伪造即可让三臂近乎持续冻结。配额耗尽后不进入（交还既有链，
    /// daemon 上升沿一次性 warn）。余量 3 次容忍同一事件的多次中断重入（AC 口
    /// 抖动致 2 拍 clear 提前退出 → 10 拍后重入）、超时强退循环与中途重启后的
    /// 指纹重识别。**特赦清零面**（连同簿记一起清零）：mode 关断守卫 / fullOnce
    /// 窗清 / daemon 重启（B8）——均为用户或罕见事件驱动。
    public static let entryBudget = 3
    /// 配额滚动窗长（24 h，按 tick 注入的时基计——daemon 传清醒时钟，睡眠不计时）。
    public static let episodeBudgetWindow: TimeInterval = 24 * 3600

    /// 识别运行时状态（daemon 锁内内存态；**不持久化**——B8，见文件头注）。
    public struct State: Equatable, Sendable {
        /// 退让态（true = 三臂早退中——wire `DaemonStatus.maintenanceFullChargeActive`
        /// 数据源）。
        public var active: Bool
        /// 外接计时锚（超时 2h 强退的计时起点）：退让态下首个「外接」拍起锚；
        /// 电池态/采样缺席拍清锚——**超时只计外接时长**（系统请求闩锁跨电池期与
        /// 睡眠保持；按进入时刻计墙钟会让通知路径在插电前就超时失效并误报
        /// 「超时强退」warn）。通知路径在电池态进入时为 nil。
        public var extAnchor: Date?
        /// 最近一次域签名一致性判定（上拍锁存值；nil = 从未读过/读失败/键缺席
        /// ——证据不足，指纹不推进、退让态维持）。进入前由既有五臂读回预检回填
        ///（daemon 侧读回臂）、退让期由 maintenance-scoped 读回回填。
        public var lastDomainConsistent: Bool?
        /// 行为指纹连续命中计数（识别窗推进；指纹失效拍清零）。
        public var fingerprintTicks: Int
        /// 退让态连续 clear 拍计数（≥ `exitConfirmTicks` 退出；中断清零重窗）。
        public var clearTicks: Int
        /// 进入配额簿记（**跨回合保留**——退出不清）：窗起点（窗内首次进入拍）与
        /// 窗内已进入次数（通知与指纹共用）。见 `entryBudget`。
        public var budgetWindowStart: Date?
        public var entries: Int

        public init(
            active: Bool = false, extAnchor: Date? = nil,
            lastDomainConsistent: Bool? = nil,
            fingerprintTicks: Int = 0, clearTicks: Int = 0,
            budgetWindowStart: Date? = nil, entries: Int = 0
        ) {
            self.active = active
            self.extAnchor = extAnchor
            self.lastDomainConsistent = lastDomainConsistent
            self.fingerprintTicks = fingerprintTicks
            self.clearTicks = clearTicks
            self.budgetWindowStart = budgetWindowStart
            self.entries = entries
        }

        /// 空状态（daemon 启动初值；重启即空 = B8 重启语义——指纹窗内重识别，
        /// 配额簿记零）。
        public static let empty = State()
    }

    /// 每拍推进结果（daemon 依此做边沿副作用：进出 persistLog + LogEvent /
    /// violationTicks 清零 / B6 退出边沿重申写 / 超时强退 warn）。
    public struct TickOutcome: Equatable, Sendable {
        /// 推进后的状态。
        public let state: State
        /// 逐臂计划（suspendEnforcementArms 三臂早退 + violationTicksReset 证据优先）。
        public let plan: Plan
        /// 进入拍（false→true 边沿）：daemon persistLog 进入 + violationTicks 清零。
        public let risingEdge: Bool
        /// 退出拍（true→false 边沿）：daemon persistLog 退出 + B6 边沿重申写。
        public let fallingEdge: Bool
        /// 超时强退（fallingEdge ∧ 臂②——daemon warn 日志面，可溯源）。
        public let timeoutExit: Bool
        /// 域由限充链之外掌权退出（fallingEdge ∧ 臂③——完全放开窗/动作活跃/
        /// mode 非 active 接管）。
        public let windowExit: Bool
        /// 进入被配额拒绝的拍（通知边沿或指纹满窗命中，非退让态）——daemon 上升沿一次性 warn。
        public let entrySuppressed: Bool

        public init(
            state: State, plan: Plan, risingEdge: Bool, fallingEdge: Bool,
            timeoutExit: Bool = false, windowExit: Bool = false,
            entrySuppressed: Bool = false
        ) {
            self.state = state
            self.plan = plan
            self.risingEdge = risingEdge
            self.fallingEdge = fallingEdge
            self.timeoutExit = timeoutExit
            self.windowExit = windowExit
            self.entrySuppressed = entrySuppressed
        }
    }

    /// 逐臂计划（照 CalibrationCoexistence.SuppressionPlan 逐臂消费形态——纯值，
    /// daemon 按字段逐臂消费；CellarCoreCheck 场景域钉死）。
    public struct Plan: Equatable, Sendable {
        /// 三臂早退（配合语义核心：不与系统抢域写）：① strike 验证窗不推进
        /// （channelTick/healTick 不调用）；② 超带轻量重申不发（notifyOnly 随之
        /// 静默）；③ 域随写卫生暂停。daemon 消费点：topoffConvergenceRouteLocked
        /// maintenance 早退臂（五臂读回预检与两写臂全在早退面之后——零触达）。
        public let suspendEnforcementArms: Bool
        /// 进入边沿拍 violationTicks 清零（证据优先——照校准抑制 R1-P2-4 同款；
        /// 退让开始即不带旧违规证据，防出退让后首拍误 strike）。
        public let violationTicksReset: Bool

        public init(suspendEnforcementArms: Bool, violationTicksReset: Bool) {
            self.suspendEnforcementArms = suspendEnforcementArms
            self.violationTicksReset = violationTicksReset
        }
    }

    // MARK: 状态机

    /// 识别状态机每拍推进（纯函数，判定次序即契约）：
    /// - **域由限充链之外掌权拍**（`domainOwnedElsewhere`——daemon 并入传入：完全
    ///   放开窗 ∨ 动作活跃 ∨ mode 非 active）：非退让态 → 指纹计数清零、通知不进入
    ///   （惰性）；退让态 → 立即退出（windowExit）。
    /// - **退让态**：逐拍证据 clear → clearTicks+1，满 `exitConfirmTicks` 退出；
    ///   其余证据 clearTicks 清零；随后外接超时 2h 强退（timeoutExit——电池态拍清锚不计时）。
    /// - **非退让态**：通知边沿拍（signalPending）→ 立即进入（risingEdge）；否则指纹
    ///   命中计数 +1，满 `fingerprintTicksRequired` 进入；两通道共用进入配额——窗内
    ///   次数耗尽则 `entrySuppressed`（不推进不进入）；未命中清零。
    /// - `domainConsistent`：上拍锁存值（daemon 传 `state.lastDomainConsistent`
    ///   ——幂等回写）；推进结果把注入值回写 state。
    /// - `now`：**超时/配额窗的时基由调用方决定**——daemon 传清醒时钟读数
    ///   （`HeartbeatWatchdog.awakeNow()`：外接着合盖睡眠时墙钟照走，按墙钟计会让
    ///   醒来首拍误报「外接超时强退」；睡眠期间外接着不走表才符合「外接 2 h 未
    ///   清除」语义）。纯函数本身与时基无关。
    public static func tick(
        state: State,
        signalPending: Bool,
        domainConsistent: Bool?,
        percent: Int?,
        externalConnected: Bool?,
        isCharging: Bool?,
        target: Int,
        domainOwnedElsewhere: Bool = false,
        now: Date
    ) -> TickOutcome {
        var s = state
        s.lastDomainConsistent = domainConsistent
        let inputs = (domainConsistent, percent, externalConnected, isCharging, target)
        if domainOwnedElsewhere {
            if !s.active {
                s.fingerprintTicks = 0
                return stay(s)
            }
            return exitOutcome(&s, timeoutExit: false, windowExit: true)
        }
        if s.active {
            return advanceActive(
                &s, evidence: exitEvidence(
                    domainConsistent: inputs.0, percent: inputs.1,
                    externalConnected: inputs.2, isCharging: inputs.3, target: inputs.4),
                externalConnected: inputs.2, now: now)
        }
        return advanceInactive(
            &s, signalPending: signalPending, matched: fingerprintMatches(
                domainConsistent: inputs.0, percent: inputs.1,
                externalConnected: inputs.2, isCharging: inputs.3, target: inputs.4),
            externalConnected: inputs.2, now: now)
    }

    /// 维持拍（无进出边沿）。
    private static func stay(_ s: State) -> TickOutcome {
        TickOutcome(
            state: s, plan: suppressionPlan(active: s.active),
            risingEdge: false, fallingEdge: false)
    }

    /// 退出拍：回合域字段清空（域签名锁存与进入配额簿记〔通知与指纹共用〕跨回合保留）。
    private static func exitOutcome(
        _ s: inout State, timeoutExit: Bool, windowExit: Bool
    ) -> TickOutcome {
        s.active = false
        s.extAnchor = nil
        s.fingerprintTicks = 0
        s.clearTicks = 0
        return TickOutcome(
            state: s, plan: suppressionPlan(active: false),
            risingEdge: false, fallingEdge: true,
            timeoutExit: timeoutExit, windowExit: windowExit)
    }

    /// 退让态推进（电池态/采样缺席清锚维持 → 外接起锚 → 臂① 连续 clear →
    /// 臂② 外接超时 2h；其余维持）。
    private static func advanceActive(
        _ s: inout State, evidence: ExitEvidence, externalConnected: Bool?, now: Date
    ) -> TickOutcome {
        // 电池态/采样缺席：无证据维持，且不计入超时（锚清除——请求闩锁跨电池期保持）。
        guard externalConnected == true else {
            s.extAnchor = nil
            s.clearTicks = 0
            return stay(s)
        }
        if s.extAnchor == nil { s.extAnchor = now }
        switch evidence {
        case .clear:
            s.clearTicks += 1
            if s.clearTicks >= exitConfirmTicks {
                return exitOutcome(&s, timeoutExit: false, windowExit: false)
            }
        case .overrideObserved, .absent:
            s.clearTicks = 0
        }
        if let anchor = s.extAnchor, now.timeIntervalSince(anchor) >= timeout {
            return exitOutcome(&s, timeoutExit: true, windowExit: false)
        }
        return stay(s)
    }

    /// 非退让态推进（进入通道① 通知边沿立即进入 → ② 指纹窗；两通道共用进入配额）。
    private static func advanceInactive(
        _ s: inout State, signalPending: Bool, matched: Bool,
        externalConnected: Bool?, now: Date
    ) -> TickOutcome {
        // 配额窗滚动：窗龄超过窗长 → 计数清零、窗关闭（下一次进入重开窗）。
        if let start = s.budgetWindowStart,
           now.timeIntervalSince(start) > episodeBudgetWindow {
            s.budgetWindowStart = nil
            s.entries = 0
        }
        guard signalPending || matched else {
            s.fingerprintTicks = 0
            return stay(s)
        }
        // 配额门：窗内进入次数耗尽 → 不进入（entrySuppressed）——通知与指纹同门
        //（通知可伪造，见 `entryBudget`）。指纹命中拍逐拍上报且计数保持清零：
        // daemon 的上升沿闩锁在整段持续形态内保持置位，只告警一次。
        guard s.entries < entryBudget else {
            s.fingerprintTicks = 0
            return TickOutcome(
                state: s, plan: suppressionPlan(active: false),
                risingEdge: false, fallingEdge: false, entrySuppressed: true)
        }
        if signalPending {
            if s.budgetWindowStart == nil { s.budgetWindowStart = now }
            s.entries += 1
            return enter(&s, externalConnected: externalConnected, now: now)
        }
        s.fingerprintTicks += 1
        if s.fingerprintTicks >= fingerprintTicksRequired {
            if s.budgetWindowStart == nil { s.budgetWindowStart = now }
            s.entries += 1
            return enter(&s, externalConnected: externalConnected, now: now)
        }
        return stay(s)
    }

    /// 进入拍（risingEdge）：回合字段复位——外接计时锚 = 外接进入取本拍、电池态/
    /// 采样缺席进入为 nil。
    private static func enter(
        _ s: inout State, externalConnected: Bool?, now: Date
    ) -> TickOutcome {
        s.active = true
        s.extAnchor = externalConnected == true ? now : nil
        s.fingerprintTicks = 0
        s.clearTicks = 0
        return TickOutcome(
            state: s, plan: suppressionPlan(active: true),
            risingEdge: true, fallingEdge: false)
    }

    /// maintenance-scoped 读回到期判定（早退臂节奏纯函数钉面，照
    /// `Topoff.periodicReadbackDue` 先例）：信号边沿拍恒 due（立即一次）；nil =
    /// 首拍即读；`now − last ≥ readbackInterval` → due（≥ 边界钉面）。**读尝试即
    /// 推进**簿记归 daemon（评审 P2-2 先例——失败不加速重试）。
    public static func readbackDue(last: Date?, signalPending: Bool, now: Date) -> Bool {
        if signalPending { return true }
        return last.map { now.timeIntervalSince($0) >= readbackInterval } ?? true
    }
}

// MARK: - 三臂退让计划（照 CalibrationCoexistence.SuppressionPlan 逐臂消费形态；
// daemon 消费点钉单，新增执法臂必须对照）

extension MaintenanceFullCharge {
    /// 退让计划判定（输入 = 退让态；非退让态两臂全 false = 既有链零变化锚）。
    public static func suppressionPlan(active: Bool) -> Plan {
        Plan(suspendEnforcementArms: active, violationTicksReset: active)
    }
}
