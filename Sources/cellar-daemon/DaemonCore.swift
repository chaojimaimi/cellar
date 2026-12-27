import Foundation
import os
import CellarCore

/// daemon 单一属主（WP4 §0.1 硬约束，评审 C-1）：LimitController/backend/policy/lastStatus
/// 在本类型内是唯一归属——XPC 串行队列、主 RunLoop 定时器、电源通知、信号处理全部经
/// 本类型的加锁方法操作状态；值语义下若多处持 controller 副本，策略更新会静默丢失。
///
/// 锁纪律（规格 §0.3）：**os_log 一律在锁外调用**——方法在锁内完成状态组装并把日志事件
/// 收集到数组，解锁后统一发出（防 logd 压力放大锁持有时间）。
///
/// tick 失败纪律（评审 C-2）：采样/控制键读取/enforce 抛错 → 记日志（verifyFailed=warn、
/// 传输类=error）+ 保留上次状态 + 下 tick 继续，daemon 绝不因 tick 异常退出。
///
/// 自愈（评审 C-3）：控制路径连续失败 ≥3 次 → 重建 SMCClient（IOKit 连接可能失效）后重试。
final class DaemonCore: @unchecked Sendable {
    /// 日志事件（锁内收集、锁外发出）。OSLogType 无 warn 级，自定义三档
    /// （warn 映射 Logger.warning，统一日志中为 error 级，语义等价规格的 warn）。
    /// ⚠️ 可见性：WP2 起放宽为 internal——一次性动作实现（DaemonCore+OneShot.swift
    /// 扩展文件）需要本类型；cellar-daemon 为 executable target，internal 即模块私有，
    /// 单一属主/锁纪律不变量不受影响。
    enum LogCategory { case lifecycle, control }

    enum LogLevel {
        case info, warn, error
    }

    struct LogEvent {
        let category: LogCategory
        let level: LogLevel
        let message: String
    }

    // MARK: - 锁内状态

    /// ⚠️ 可见性：WP2 起部分成员为 internal——一次性动作实现在
    /// DaemonCore+OneShot.swift 扩展文件（DaemonCore.swift 触及 800 行硬上限拆分）；
    /// cellar-daemon 为 executable target，internal 符号模块外不可达，单一属主
    /// 不变量（锁内唯一归属）不受影响。
    let lock = NSLock()
    private let policyStore: PolicyStore
    let monitor: BatteryMonitor
    /// 锁内统一写、锁外统一发（category lifecycle/control 各一）。
    private let lifecycleLogger: os.Logger
    private let controlLogger: os.Logger

    /// 当前策略（经 `applyPolicyLocked` 写入——validated 已保证语义合法）。
    var policy: DaemonPolicy = .default
    var controller = LimitController(policy: try! LimitPolicy(upperLimit: 80, hysteresis: 2))
    /// IOKit 传输持有方（重建 SMCClient 即换新 transport）。⚠️ 可见性：Phase 5
    /// v1.1 起 internal——风扇状态机需经它读写 F0 键（executable internal 模块外不可达）。
    var smcClient: SMCClient?
    /// Phase 5 v1.1 风扇运行时状态（结构体定义在 DaemonCore+Fan.swift——扩展不能加存储属性）。
    var fanState = FanRuntimeState()
    /// Phase 5 v1.8 MagSafe LED 运行时状态（结构体定义在 DaemonCore+MagSafeLED.swift
    /// ——扩展不能加存储属性；能力/回读/纠偏动作回路/冲突锁存）。
    var magSafeLedState = MagSafeLedRuntimeState()
    /// 探测得到的后端；nil = 尚未探测成功（心跳驱动重试/自愈）。
    var backend: (any ChargingBackend)?
    /// 后端平台终态（0.19.10 WP-A）：noBackendAvailable 是稳定结论（27 键族删除），
    /// 进程内 sticky——不再每 tick 重探（消除 makeDefault+日志+clientGeneration 抖动
    /// 循环）。进程重启是唯一清除路径（键族恢复伴随系统更新/重装，必然重启 daemon）。
    private var backendUnavailableTerminal = false
    /// CHIE 放电控制面探测结论（0.20 M1a §2.1）：仅 establishBackendLocked 的
    /// noBackendAvailable 终态臂置值（探测序第三级——CHTE/CH0B 落空后的 27 放电
    /// 面）；26 成功路径不触及（backend 路径优先，本属性保持 unavailable 初值）。
    /// 探测点 = 终态臂内单次（sticky 吞掉重试，防 CHIE 写探针每 tick 抖动）。
    private(set) var chieControlPlane: RuntimeProbe.DischargeControlPlane = .unavailable
    /// 合盖状态缓存（0.20 M1a 合盖拒绝闸；每 tick 只读探测一次——DaemonStatus.
    /// clamshellClosed 数据源 + 运行中止判定输入）。nil = 读取失败（诚实缺席，
    /// 弱检查局限见 docs/DEVICES.md 键世代表）。
    private(set) var lastClamshellClosed: Bool?
    /// 27 终态平台判别（0.19.10 WP-A / **0.23.1 更名 modernBackendTerminalLocked**
    /// ——R7 27 终态判别语义名，**行为零变化**）：仅平台终态驱动——sticky（本进程
    /// 内不再重探）或 capabilities 已含 orchestration（27 红线能力串照报，RuntimeProbe
    /// 不动——本判别与 App 侧 platformModern 消费面依赖它作平台标记）。26 瞬态
    /// 后端缺席窗口恒 false（观测段保持 sample+publish 原样——落地 limit 转移 =
    /// 26 行为增量，违反 §8 不做清单）。
    /// 0.23.1 编排退役注记：本判别已非「编排链门控」——编排链随批退役后，剩余
    /// 消费面 = 观测 tick 挂点（observationTickLocked）、observationRoute 入参、
    /// Schedule 断电簿记臂、wire 两窗三键恒填门（全部 27-only 面）。
    var modernBackendTerminalLocked: Bool {
        backendUnavailableTerminal
            || capabilities?.contains(DaemonXPC.capabilityOrchestration) == true
    }
    /// daemon 能力清单（WP2' §2.1）：启动探测通过（tahoe ∧ CHIE 在位，评审 P1-1
    /// fail-closed）→ ["discharge"]；否则 []。置值挂 establishBackendLocked 成功
    /// 路径（含自愈重建——评审轮 2 注记 1）；自愈重建后能力随探测结果刷新。
    /// 0.19.10 WP-A：noBackendAvailable 平台终态同样置值（[] 非 nil）——App 侧
    /// 三态消费面（nil=未上报瞬态 / []=无能力 / 含值=可用）自动降「不支持」。
    private(set) var capabilities: [String]?
    /// CHIE 放电控制面可写判据（0.20 M1a §2.2 #1 启动守卫的运行时门；锁内消费）：
    /// **原 backend 路径优先**——26 tahoe 后端在位（adapterControlSupported）恒
    /// 可写（CHTE 在位时行为不变）；backend 缺席（27 终态）→ CHIE 探测结论
    /// `.writable` 才可写（非 root「在位但可写性未知」fail-closed → false）。
    var dischargeControlWritableLocked: Bool {
        if let backend, backend.adapterControlSupported { return true }
        return chieControlPlane == .writable
    }
    /// 合盖闸生效门（0.20 P1 评审修法 (a)：**仅 27 终态生效**——backendUnavailable
    /// Terminal 同源判别式；26 及更早恒 false → 启动放行/运行续行零变化，clamshell-
    /// mode 手动放电照旧）。每 tick 的 ClamshellProbe 只读探测保留（无害——
    /// DaemonStatus.clamshellClosed 数据源），但拒绝/中止决策仅本门为 true 时生效。
    var clamshellGateActiveLocked: Bool { backendUnavailableTerminal }
    /// CHIE 控制面 client（锁内）：可写判据通过 ∧ smcClient 在位 → 返回 client
    /// （26 上即 backend 所持同一连接——字节不变；27 上为终态保留的直挂连接）。
    /// nil = 控制面不可用（调用方走既有「恢复不可执行」告警臂）。
    var dischargeControlClientLocked: SMCClient? {
        guard dischargeControlWritableLocked else { return nil }
        return smcClient
    }
    /// 最近一次成功采样的状态快照（tick 失败保留上次）。
    var lastStatus: DaemonStatus?
    /// 上次成功采样的电量（百分点变化事件判定，评审 A-1）。
    private var lastPercent: Int?
    /// 控制路径连续失败计数（≥3 重建 SMCClient，评审 C-3）。
    private var consecutiveControlFailures = 0
    /// 一次性动作轨道（WP2 §1.1 六路径门控；activeAction/终态锁存/去抖计数单一事实源）。
    var actionTrack = OneShotTrack()
    /// 动作持久化（action.json；独立于 policy.json，格式红线不动）。
    let actionStore: ActionStore
    /// Phase 5 v1.4 校准运行时状态（**锁内内存缓存 + 写透**——buildStatusLocked 读
    /// 缓存不读盘，daemon 单属主惯例；store 仅 IO，启动时载入一次）。
    var calibrationState = CalibrationState()
    /// 校准状态持久化（calibration-state.json；路径注入缝照 ActionStore 先例——可测）。
    let calibrationStateStore: CalibrationStateStore
    /// Phase 5 v1.6 充电日程运行时状态（**锁内内存缓存 + 写透**——照 calibrationState
    /// 先例；buildStatusLocked 读缓存不读盘；存储属性必须在主体声明——扩展不能加
    /// 存储属性，日程执行逻辑全在 DaemonCore+Schedule.swift）。
    var scheduleState = ScheduleState()
    /// 充电日程状态持久化（schedule-state.json；路径注入缝照 calibrationStateStore 先例）。
    let scheduleStateStore: ScheduleStateStore
    /// **0.23.0 自动放电自动机退役**：冷却态（lastAutoDischargeCompletedAt）/适配器
    /// 翻转门（adapterCycleSinceAutoCompletion/adapterCycleArmed）/意图降限观察器
    ///（lastObservedAutoDischargeLimit）/振荡熔断（oscillationState）/在轨发起方
    /// 标记（activeDischargeWasAutoStart）/strike 边沿锁存（strikeEdgeLatch）及其
    /// 时基（tickSequence）全部随批删除——手动放电 + CHIE 迟滞（opt-in）兜底承接
    /// 「agent 全盲态自动介入」原价值面（方案 §0 定谳：该形态历史未现）。
    /// 0.21.0 §1.3 fullOnce 27 临时放开窗（**0.23.1 编排退役迁出**——原宿主
    /// OrchestrationState 五字段随编排退役删除，窗位独立最小态落 daemon 核心态；
    /// R 常规P3-2：chargingDisabled 窗谓词本就是 scheduleState+policy 派生，不迁）：
    /// 窗内汇聚目标强制 100（等价「完全放开」——域随写 100 防 agent 层对抗）。
    /// **内存态不持久化**（照原纪律）——daemon 重启窗位丢失 → desired 回 policy 值
    /// → 域随写回落（「重启自然收敛」）。置位点：fullOnce 27 置窗臂；清除点：
    /// 恢复臂 / setLimits / cancelAction / disable / SIGHUP-disabled。
    /// ⚠️ 锁内读写（调用方持主锁）。
    var fullOnceWindowActive = false
    /// 0.23.2 ② fullOnce 自动恢复：窗口起始时刻（内存态不持久化——照窗位纪律，
    /// daemon 重启窗亡 → startedAt 丢失 → 窗位亦亡，域随写回落既有收敛语义）。
    /// 置位点：fullOnce 27 置窗臂；清除点：clearFullOnceWindowStateLocked（共用
    /// helper——含手动五点与自动恢复/超时两臂）。⚠️ 锁内读写。
    var fullOnceWindowStartedAt: Date?
    /// 0.23.2 ② 充满检测去抖计数（连续 `FullChargeDetection.debounceTicks` 拍命中
    /// → 自动恢复；计数器归 daemon 核心态——方案 §2）。**复位钉两处**：检测挂点
    /// 「窗口非活跃拍」单一谓词点（红 R6——五处清窗点免疫跨窗泄漏）+ 清窗 helper。
    /// ⚠️ 锁内读写。
    var fullOnceFullTicks = 0
    /// 0.23.3 §4 校准 chargeFull stay 拍域读回保活节流计数（**27 专属**——26 走
    /// CHTE 保活既有路径零触及）。chargeFull stay 拍递增，每
    /// `Calibration.chargeFullReadbackStride` 拍触发一次域读回（失配才重写）；
    /// **内存态不持久化**（照 fullOnceFullTicks 先例），置零点 = startCalibrationLocked
    /// 启动序列。⚠️ 锁内读写。
    var calibrationChargeFullReadbackTicks = 0
    /// 0.20 M1b topoff 通道运行时状态（结构体定义在 CellarCore Topoff.swift；决策
    /// 全在 Topoff 纯函数，副作用在 DaemonCore+Topoff.swift）。0.20.2 §2 起**诚实性
    /// 五字段**（degraded/strikes/off/lastViolationAt/lastHealProbeAt）经
    /// topoffStateStore 跨重启持久化（写入点钉在 sub80 门内、触发源仅 strike/降级
    /// 跳变/off 关断）；瞬态字段**内存态不持久化**——重启即重探，
    /// lastWritten 丢失 → 首 tick 幂等重写一次（停机期间域实况漂移的最便宜对账）。
    var topoffState = TopoffChannelState()
    /// 0.21.0 §2 CHIE 迟滞备用通道运行时态（结构体定义在 CellarCore CHHysteresis.swift；
    /// 决策全在 CHHysteresis 纯函数，副作用在 DaemonCore+Topoff.swift）。**不持久化**
    ///（§2.4 钉死——迟滞运行态不入 TopoffPersistedState；重启后 tick 首拍按开关 +
    /// CHIE 可写性重估；重启窗内 CHIE 残留由 §2.4 巡检兜底——mounted=false 即恢复
    /// 巡检执法）。lastWrittenAdapterEnabled/flipCount 由 daemon 写成功后回填
    ///（照 topoffState.lastWrittenLimit 先例——纯函数出意图，daemon 簿记）。
    var hysteresisState = CHHysteresis.State()
    /// 0.21.0 §3 校准共存识别态（结构体定义在 CellarCore CalibrationCoexistence.swift；
    /// 决策全在纯函数，副作用在 DaemonCore+Topoff.swift 的 topoffConvergenceRouteLocked
    /// 消费段）。**不持久化**（照 daemon 内存态先例——重启即清，重走 10 tick
    /// 识别窗；strike 有 20 tick 窗 + ×3 封顶兜底，识别空窗不构成执法回归，零新增
    /// 落盘面）。
    var calibrationCoexistenceState = CalibrationCoexistence.State()
    /// 0.23.25 §2.2 → **0.23.26 维护充满感知修正（2026-12-07）**：charge-to-full
    /// 系统维护充满退让态（结构体定义在 CellarCore MaintenanceFullCharge.swift；
    /// 决策全在纯函数，副作用在 DaemonCore+Topoff.swift 的
    /// topoffConvergenceRouteLocked 推进/早退臂消费段——27 观测段封闭，B1）。
    /// **不持久化**（B8——照 calibrationCoexistenceState 先例：退让中 daemon 重启
    /// → 指纹窗内重识别（空窗 ≈ 指纹窗 + 1~2 拍 ≈ 6 min），期间回既有缠斗
    ///（良性），零新增落盘面）。
    var maintenanceFullChargeState = MaintenanceFullCharge.State()
    /// 0.23.25 §2.1 Darwin 通知边沿旗标（main.swift CFNotificationCenter 回调经
    /// noteMaintenanceFullChargeSignal 锁内置位；topoffConvergenceRouteLocked 推进
    /// 拍读清）。**内存态不持久化**（0.23.26 实证：通知仅 0→1 上升沿 post 一次且
    /// DarkWake 内可能不触发——快路径不可依赖，行为指纹〔10 拍 = 5 min〕是主路径；
    /// 重启即清无语义损失）。
    var maintenanceSignalPending = false
    /// 0.23.25 §2.2 maintenance-scoped 读回节奏簿记（周期 10 min + 信号边沿拍立即
    /// 一次；**读尝试即推进**——失败不加速重试，失败周期 10 min 盲区有界，照
    /// topoffState.lastPeriodicReadbackAt 评审 P2-2 先例）。**内存态不持久化**。
    var maintenanceLastReadbackAt: Date?
    /// 0.23.26 维护充满感知修正：指纹进入配额耗尽的一次性告警闩锁
    /// （`MaintenanceFullCharge.TickOutcome.entrySuppressed` 上升沿 warn 一次；内存态
    /// 不持久化——重启最多多一条告警）。
    var maintenanceEntrySuppressedAnnounced = false
    /// 0.20.2 §2 topoff 诚实性状态持久化（topoff-state.json；路径注入缝照
    /// calibrationStateStore 先例——可测。写入纪律：主锁内 tmp+rename 直写，
    /// 26 平台不生成状态文件）。
    let topoffStateStore: TopoffStateStore
    /// 0.20 M1b P3-1：topoff 域写连续失败计数（日志降频——首条 error、后续合并
    /// 计数 warn；写成功即清零）。锁内内存态（纯日志面，不持久化）。⚠️ internal：
    /// DaemonCore+Topoff.swift 跨文件访问——executable internal 模块外不可达。
    var topoffWriteFailureStreak = 0
    /// 0.23.30 macOS 27 充电热钳锁存（结构体定义在 CellarCore TopoffThermalGuard.
    /// swift；决策全在纯函数，副作用在 DaemonCore+Thermal.swift 助手与
    /// DaemonCore+Topoff.swift 汇聚路由消费段——扩展不能加存储属性，落核心态）。
    /// **内存态、不持久化**（照 maintenanceFullChargeState 先例——重启丢失锁存，
    /// 首拍按当时温度重新判定，仍在暂停阈值以上则重新进入并写钳值）。
    /// ⚠️ 26 红线（方案 §3.9）：全部读写点位于 `guard sub80Capable`（路由）、
    /// `modernBackendTerminalLocked`（nil 臂、校准 27 分支）之内——26 上恒为
    /// 初始态，行为零变化。
    var thermalClamp = TopoffThermalGuard.State()
    /// 0.23.30：本拍是否评估过热钳（路由函数首行清零、两个评估点置位）——
    /// lastAction「暂停中」注词与 doctor 附注的显示门：让位期 / chargingDisabled
    /// 窗里滞留的锁存不显示（方案 §2.4）。**内存态**；26 上恒 false（评估点全在
    /// 27 门内）。
    var thermalClampEvaluatedThisTick = false
    /// 0.23.30 审核修订 A（code-reviewer P3-2）+ A3 定稿口径：本拍评估点上热钳是否
    /// **实际生效** = 把守护进程持有的域值压到「无热钳基线」之下——非降级基线 = 目标
    ///（钳值 ≥ 目标时停充原因是限充而非热钳，不标「暂停中」，26 `ThermalGuard`
    /// case 1 对偶）；降级稳态基线 = `Topoff.degradedWriteValue(for: 目标)` =
    /// max(目标, 80)——目标 < 80 时锁存在位即实效（降级稳态本就不执行低于 80 的
    /// 上限，持有 min(目标, 钳值) 仍是热钳的约束）。消费点 = 观察段 lastAction
    /// 「暂停中」注词门，App 对账静默经 `isTempPauseAction` 与之同源（降级稳态下
    /// 静默在本门承重）。只动显示面，锁存与行为面一律不动。**内存态**；26 上恒
    /// false（评估点全在 27 门内）。
    var thermalClampEffective = false
    /// 0.20.1 §2.2 心跳 watchdog 的 tick 活性时间戳（**独立小锁**保护——与主状态
    /// 锁无嵌套、无锁序倒置；watchdog 线程只取本锁，主线程持主锁楔死时照常可读）。
    /// 更新点钉在 performTickLocked 入口首行（R2-P1：尾部在 27 观测路径不可达）。
    private var lastTickAt: Date?
    private let tickClockLock = NSLock()
    /// 0.23.28 第二批 P1-3：电源通知计数 + 跨睡眠观测时钟（对象自带小锁；定义见 DaemonCore+PowerHooks.swift）。
    let powerObservation = PowerObservation()

    // MARK: - 生命周期

    init(
        policyStore: PolicyStore, log: os.Logger,
        actionStore: ActionStore = ActionStore(url: ActionStore.defaultURL),
        calibrationStateStore: CalibrationStateStore = CalibrationStateStore(url: CalibrationStateStore.defaultURL),
        scheduleStateStore: ScheduleStateStore = ScheduleStateStore(url: ScheduleStateStore.defaultURL),
        topoffStateStore: TopoffStateStore = TopoffStateStore(url: TopoffStateStore.defaultURL)
    ) {
        self.policyStore = policyStore
        self.actionStore = actionStore
        self.calibrationStateStore = calibrationStateStore
        self.scheduleStateStore = scheduleStateStore
        self.topoffStateStore = topoffStateStore
        self.monitor = BatteryMonitor.makeDefault()
        self.lifecycleLogger = log
        self.controlLogger = Logger(subsystem: "com.cellar.daemon", category: "control")
    }

    /// 启动即校对（整理 C-3 定版）：载入（校验式）策略 → 探测 backend（成功即建
    /// SMCClient/经 probe 建后端）→ active 则 enforce。任何失败只记日志，不退出。
    func startup() {
        var events: [LogEvent] = []

        lock.lock()
        // 0.23.27 第一批 P2-5：载入形态四态分流——「文件在却载不进」= 用户配置
        // 丢失（回落 80 可能高于用户原上限），error 级 + daemon.log 落盘；不再与
        // 「首次运行缺失」共用一条 info（对照：SIGHUP 重载路径同为 error 级）。
        switch policyStore.loadOutcome() {
        case .loaded(let loaded):
            applyPolicyLocked(loaded, events: &events)
            events.append(LogEvent(
                category: .lifecycle, level: .info,
                message: "已载入策略：mode=\(loaded.mode) upper=\(loaded.upperLimit) hys=\(loaded.hysteresis)"
            ))
        case .missing:
            // 首次运行 / 尚未配置：默认策略属预期（info 级不变）。
            events.append(LogEvent(
                category: .lifecycle, level: .info,
                message: "policy.json 不存在（首次运行或尚未配置），使用默认策略（active 80/2）"
            ))
        case .unreadable(let detail), .invalid(let detail):
            // 0.23.27 第一批 P2-5：error + daemon.log 落盘（锁内直写，照崩溃恢复
            // 先例 :335）。回落值语义不变（B6：仍是默认策略 active 80/2）。
            let line = "policy.json 存在但无法载入（\(detail)）——已回落默认策略 active 80/2；"
                + "若原上限低于 80 请重新设置上限"
            events.append(LogEvent(
                category: .lifecycle, level: .error,
                message: line
            ))
            Self.persistLog(line)
        }

        // Phase 5 v1.4：校准运行时状态载入（缺失/损坏 → 空状态容错；此后全部经
        // 内存缓存 + 写透，读路径不再触盘）。
        calibrationState = calibrationStateStore.load()

        // Phase 5 v1.6：充电日程运行时状态载入（照 calibrationState 先例——缺失/
        // 损坏 → 空状态容错；在窗中断由首个 tick 日程臂无侧重算补判，UD-3）。
        scheduleState = scheduleStateStore.load()

        // 0.20.2 §2：topoff 诚实性状态载入（**policy 装载后、startup() 内**——
        // 24h 复位窗/自愈节奏判定依赖 policy 语境，R1-P3）。缺失/损坏/值域越界 →
        // fail-open fresh（域写幂等兜底，Topoff.restoredState）；26 平台无状态文件
        // （写入点钉在 sub80 门内）→ 恒 fresh 零行为。degraded=true 跨重启 → 首
        // tick 走 healTick 降级稳态（域值 80 物理持久不重写——「稳态下不重写」
        // 不变量保持，healTick 探针照跑）；off=true → 关断清理幂等守卫兼容；
        // strikes 跨重启累计（×3 降级防线不因重启弱化）。
        let persistedTopoff = topoffStateStore.load()
        topoffState = Topoff.restoredState(persisted: persistedTopoff)
        if let persistedTopoff {
            events.append(LogEvent(
                category: .lifecycle, level: .info,
                message: "topoff 诚实性状态已载入：degraded=\(persistedTopoff.degraded) strikes=\(persistedTopoff.strikes) off=\(persistedTopoff.off)（降级稳态 healTick 照跑；瞬态字段 fresh——首拍幂等重写对账停机漂移）"
            ))
        }

        do {
            let detected = try establishBackendLocked(events: &events)
            events.append(LogEvent(
                category: .lifecycle, level: .info,
                message: "后端探测成功：\(detected.name)（控制键 \(detected.keyNames.joined(separator: ", "))）"
            ))
        } catch {
            events.append(LogEvent(
                category: .lifecycle, level: .error,
                message: "后端探测失败：\(error)（重试由心跳驱动）"
            ))
        }
        // WP2 崩溃恢复（规格 §1.1 startup 行；P0-2）：发现 action.json → 一律 cancelled、
        // 不恢复执行、删文件 → 终态字面量锁存（App 首查必见）→ 后续按当前策略 enforce
        // （KeepAlive 崩溃即重拉，此路径只有一次机会写对）。
        // WP2'（硬事实 6）：pending 为放电动作 → **最高优先**写 CHIE=0x0（重试阶梯 +
        // 告警），残留禁用 = 电池耗尽；enforce CHTE 由启动后常规 tick 完成（startup
        // 无采样数据，首个 tick 全量重估等价）。
        if let pending = actionStore.load() {
            try? actionStore.delete()
            if pending.kind == Discharge.dischargeToLimitKind {
                // 统一完成记录（五落点之五）：崩溃恢复终止即记冷却——顺带给 daemon
                // 重启后 30min 冷却 + 翻转门关闭（叠加 §3.7 良性分析）。
                noteDischargeTerminatedLocked()
                // 0.20 M1a §2.2 #9（DaemonCore.swift:188-189 处置）：恢复写经控制面
                // ——26 tahoe 路径行为不变（同一 client）；27 经 CHIE 探测直挂写
                // 0x00（终止必须真实还原，防适配器禁用泄漏）。
                var restoreOutcome = "无控制后端，CHIE 恢复不可执行"
                if let client = dischargeControlClientLocked {
                    let restoreError = DischargeAdapterControl.restoreEnabled(
                        client: client, attempts: Discharge.terminalRestoreAttempts
                    )
                    if let restoreError {
                        restoreOutcome = "CHIE 恢复失败（残留禁用交 §2.4 巡检兜底）"
                        events.append(LogEvent(
                            category: .control, level: .error,
                            message: "崩溃恢复：放电动作残留，CHIE 恢复失败（\(restoreError)）——残留禁用交 §2.4 残留不变量巡检兜底"
                        ))
                    } else {
                        restoreOutcome = "已恢复 CHIE=0x00"
                        events.append(LogEvent(
                            category: .control, level: .warn,
                            message: "崩溃恢复：放电动作残留，已恢复 CHIE=0x00（限制充电由启动后常规 enforce/编排收敛）"
                        ))
                    }
                } else {
                    events.append(LogEvent(
                        category: .control, level: .error,
                        message: "崩溃恢复：放电动作残留但无控制后端——CHIE 恢复不可执行（残留交 §2.4 不变量）"
                    ))
                }
                // 0.20.1 §2.1 事件落盘（挂钩表第六行）：启动崩溃恢复——LogEvent 环
                // 随前进程消失，持久轨迹直写 stderr 才可溯源（同 topoff 惯例，锁内调用）。
                Self.persistLog(DischargePersistEvent.crashRecovery(
                    detail: "kind=\(pending.kind) 残留已取消，\(restoreOutcome)"
                ).message)
            }
            if pending.kind == Calibration.kind {
                // WP3：校准残留按相位恢复 CHIE（discharge 在场/相位缺失未知 → 无条件
                // 恢复 fail-closed；chargeFull/hold 无需）。通知经 crash-recovery 锁存补发。
                restoreCalibrationAfterCrashLocked(pending, events: &events)
                // Phase 5 v1.4 终态补写（UD-5）：crash-recovery 路径写 cancel(crash-
                // recovery) 归一记录——startedAt 取在手 pending（state 丢失时仍有源
                // 可取，R2 P3）；去重见 recordCalibrationOutcomeLocked。
                recordCalibrationOutcomeLocked(
                    outcome: .crashRecovery, startedAt: pending.startedAt, events: &events
                )
            }
            _ = actionTrack.adoptForCrashRecovery(pending)
            events.append(LogEvent(
                category: .lifecycle, level: .info,
                message: "崩溃恢复：取消未完成的动作（kind=\(pending.kind)），按当前策略恢复限充"
            ))
        } else if actionStore.fileExists {
            // 损坏 / 动作类型未知：删文件 + 无动作启动（字面量无从构造，不设锁存）。
            try? actionStore.delete()
            events.append(LogEvent(
                category: .lifecycle, level: .error,
                message: "崩溃恢复：action.json 损坏或动作类型未知，已删除并无动作启动"
            ))
        }
        // Phase 5 v1.1：风扇启动恢复（残留 ⟺ daemon 写入的解锁值 0x01 → 写 0 + warn；
        // 0x03 停转态等系统值不处理——0.23.28 第二批按 FanModeValue 判读。崩溃残留
        // 窗口收口，方案 §6.5；逻辑在 DaemonCore+Fan.swift 的 releaseFanLocked 内）。
        releaseFanLocked(events: &events)
        // Phase 5 v1.8：MagSafe LED 能力探测（**不设启动残留检查**——寄存器常态
        // 是色值，启动写 0 会踩掉系统语义与第三方写入，方案 §0-D3；probe 只建
        // 能力态，写灯由 tick 纠偏按 policy 重申）。
        probeMagSafeLedLocked(events: &events)
        let shouldEnforce = policy.mode == "active"
        lock.unlock()
        emit(events)

        if shouldEnforce {
            sampleAndEnforce()
        }
    }

    // MARK: - 心跳与事件驱动（PowerEvent 词表内触发，规格 §0.5）

    /// 心跳：snapshot → context → active 模式 enforce → 更新 lastStatus。
    /// 30 秒 CFRunLoopTimer 调用；幂等、失败不退出。
    func sampleAndEnforce() {
        performTick()
    }

    /// 唤醒：全量重评估（与心跳同路径；DarkWake 频繁触发可接受，全量 enforce 成本低）。
    func wakeUp() {
        performTick()
    }

    /// 睡眠（kIOMessageSystemWillSleep）：PowerEventPolicy.sleepAction
    /// （外接且当前允许充电 → 停充）→ controller.perform（写后回读校验，评审 B-2）。
    /// 经电源线程的后台串行队列调用（0.23.28 第二批 P1-3）；调用方有界等待后放行，
    /// 失败仅 error 日志（不得静默）。
    func sleepNow() {
        var events: [LogEvent] = []
        lock.lock()
        defer {
            lock.unlock()
            emit(events)
        }

        // Phase 5 v1.1：睡眠前释放风扇（睡眠中系统管热，boost 值滞留无意义——
        // 方案 §6.4 路口④；逻辑在 DaemonCore+Fan.swift）。
        releaseFanLocked(events: &events)

        // WP2 P0-1 门控：动作活跃 → 跳过睡前停充（充电即目标，无上限可守；否则用户
        // 睡前点充满 → 夜间停充 → 超时取消，最高频场景失效）。lastAction 保持动作字面量。
        // WP2'（硬事实 5）：**放电动作 → 睡眠即取消**（恢复 CHIE=0x0——同步路径内
        // 无 sleep 立即重试 1 次，不阻塞 IOAllowPowerChange；终态 + 通知），随后照常
        // 执行睡眠停充判定（恢复限充语义由 enforce 收敛）。
        if actionTrack.isActive {
            if actionTrack.action?.kind == Discharge.dischargeToLimitKind {
                cancelDischargeForSleepLocked(events: &events)
            } else {
                // WP3：校准同跳过睡前停充且不取消——睡眠中 SMC 继续充电（充电相），
                // 睡眠掉电即校准进程（放电相），唤醒全量 tick 推进相位；lastAction 直写
                // 当前相位字面量（nil/未知回退 calibration:chargeFull——不产出
                // calibration:start，R1 P2-2）。
                let constructed = actionTrack.action?.kind == Calibration.kind
                    ? CalibrationLiteral.phase(actionTrack.action?.phase.flatMap(Calibration.Phase.init(rawValue:)) ?? .chargeFull)
                    : OneShotLiteral.start(kind: actionTrack.action?.kind ?? OneShot.fullOnceKind)
                events.append(LogEvent(
                    category: .control, level: .info,
                    message: "睡眠策略跳过停充：一次性动作进行中（充电即目标，规格 P0-1）"
                ))
                lastStatus = DaemonStatus(
                    version: DaemonXPC.daemonVersion,
                    mode: policy.mode,
                    upperLimit: policy.upperLimit,
                    hysteresis: policy.hysteresis,
                    lastAction: actionTrack.effectiveLastAction(constructed),
                    lastPercent: lastStatus?.lastPercent,
                    lastExternalConnected: lastStatus?.lastExternalConnected,
                    lastChargingEnabled: lastStatus?.lastChargingEnabled,
                    action: actionTrack.action,
                    timestamp: Date()
                )
                return
            }
        }

        guard let backend else {
            // 0.23.30：按平台分流——27 平台终态（CHTE 键族删除，睡前停充无从执行）
            // 属预期，降为 info；26 瞬态后端缺席（启动探测失败窗 / 连续失败重建窗）
            // 保留 error 与原文案一字不改（异常现象须显式化）。0.23.29 起电源回调
            // 首次真机执行，27 每次睡眠都会走到这里——不分流则 error 刷屏。
            if modernBackendTerminalLocked {
                events.append(LogEvent(
                    category: .control, level: .info,
                    message: "睡眠策略未执行：无控制后端（27 平台终态——睡前停充无从执行，属预期）"
                ))
            } else {
                events.append(LogEvent(
                    category: .control, level: .error,
                    message: "睡眠策略未执行：无控制后端"
                ))
            }
            return
        }
        do {
            let enabled = try backend.chargingEnabled()
            // 外接状态：优先新鲜快照；失败回落上次已知值（从未成功采样按电池供电处理，
            // 不无据停充）；再失败则本次睡眠不动作。
            let external: Bool?
            do {
                external = try monitor.snapshot().externalConnected
            } catch {
                events.append(LogEvent(
                    category: .control, level: .warn,
                    message: "睡眠前电池快照失败（\(error)），使用上次已知外接状态"
                ))
                external = lastStatus?.lastExternalConnected
            }
            let action = PowerEventPolicy.sleepAction(
                externalConnected: external ?? false,
                currentChargingEnabled: enabled
            )
            let performed = try controller.perform(action, backend: backend)
            let description: String
            switch performed {
            case .disableCharging:
                description = "sleep:disableCharging"
                events.append(LogEvent(
                    category: .control, level: .info,
                    message: "睡眠策略已停充（外接且允许充电）"
                ))
            case .noop:
                description = "sleep:noop"
            case .enableCharging:
                description = "sleep:enableCharging"
            }
            lastStatus = DaemonStatus(
                version: DaemonXPC.daemonVersion,
                mode: policy.mode,
                upperLimit: policy.upperLimit,
                hysteresis: policy.hysteresis,
                lastAction: description,
                lastPercent: lastStatus?.lastPercent,
                lastExternalConnected: lastStatus?.lastExternalConnected,
                // perform 已含写后回读校验：状态 = 动作后的真实值（回读保证）。
                lastChargingEnabled: performed == .enableCharging
                    ? true
                    : (performed == .disableCharging ? false : enabled),
                action: actionTrack.action,
                timestamp: Date()
            )
        } catch BackendError.verifyFailed(let key, let desired, let actual) {
            events.append(LogEvent(
                category: .control, level: .warn,
                message: "睡眠停充回读校验失败（key=\(key) desired=\(desired) actual=\(actual)）——冲突显式化"
            ))
        } catch {
            events.append(LogEvent(
                category: .control, level: .error,
                message: "睡眠策略执行失败：\(error)"
            ))
        }
    }

    // MARK: - XPC 命令入口（全部经本类型，单一属主）

    /// setLimits：更新上限并切回 active（规格 §0.4）→ 持久化（失败仅记日志）→
    /// policyChanged 全量重评估 → 返回状态。LimitPolicy 构造失败（含 60 地板）原样上抛。
    /// WP2'：auto == nil → 保持内存策略现值（缺席保持——CLI 不带键不重置开关）；
    /// 0/1 → 更新 flag。**0.23.0 自动放电自动机退役**：auto flag 仅作 policy 镜像
    /// 照填（wire 兼容——旧 App/CLI 可发不报错），触发链不消费（原 opt-in 清两门
    /// +振荡重置块随批删除）。
    func setLimits(upper: Int, hys: Int, auto: UInt64? = nil) throws -> DaemonStatus {
        _ = try LimitPolicy(upperLimit: upper, hysteresis: hys)
        var events: [LogEvent] = []
        lock.lock()
        var autoFlag = policy.autoDischargeEnabled
        if let auto {
            autoFlag = auto == 1
        }
        // WP2 门控：动作活跃 → 隐式取消（恢复限充语义）→ 再设新限并立即 enforce。
        // 审查 M3：daemon 发起取消 → 锁存 cancel 字面量（App 轮询必见终态/通知必发）。
        if actionTrack.isActive {
            cancelActionLocked(events: &events, latchCancelled: true, reason: "设置新上限（隐式取消）")
        } else {
            // 用户动作清除终态锁存（P0-2：setLimits/enable/disable/fullOnce 重启）。
            actionTrack.clearUserActionLatch()
        }
        // 0.21.0 §1.3：滑杆改值覆盖临时放开（R2-P2-4 交互语义）——清窗后
        // 域随写按新值收敛（域值 100 ≠ 新 target，observation tick 卫生臂幂等
        // 重写），MCL 读回回落 → App 横幅/按钮态随读回自然消失。
        // 0.23.2：清面走共用 helper（窗三件 + 共存 suspected 清零——红 R4 兼修）。
        if fullOnceWindowActive {
            clearFullOnceWindowStateLocked(
                reason: .manual, detail: "fullOnce 临时放开窗已随 setLimits 清除（新值覆盖临时放开）",
                events: &events
            )
        }
        applyPolicyLocked(
            DaemonPolicy(
                mode: "active", upperLimit: upper, hysteresis: hys,
                autoDischargeEnabled: autoFlag, fan: policy.fan,
                calibrationSchedule: policy.calibrationSchedule, thermal: policy.thermal,
                schedule: policy.schedule, magSafeLedMode: policy.magSafeLedMode,
                orchestrationEnabled: policy.orchestrationEnabled,
                chHysteresisEnabled: policy.chHysteresisEnabled
            ),
            events: &events
        )
        persistPolicyLocked(events: &events)
        performTickLocked(events: &events)
        let status = buildStatusLocked()
        lock.unlock()
        emit(events)
        return status
    }

    /// disable：切 disabled 并恢复默认充电（写使能 00000000）。
    /// 先恢复后切态：恢复写失败 → 仍 active 并上抛（避免"已 disabled 但充电停着"的中间态）。
    func disable() throws -> DaemonStatus {
        var events: [LogEvent] = []
        lock.lock()
        defer {
            lock.unlock()
            emit(events)
        }

        // WP2 门控：动作活跃 → 先走统一 cancel（落终态 + 恢复限充语义）再执行 disable 原义。
        // 审查 M3：daemon 发起取消 → 锁存（同上，disable 通知必发）。
        if actionTrack.isActive {
            cancelActionLocked(events: &events, latchCancelled: true, reason: "停用限充（隐式取消）")
        } else {
            // 用户动作清除终态锁存（P0-2）。
            actionTrack.clearUserActionLatch()
        }

        if let backend {
            do {
                _ = try controller.perform(.enableCharging, backend: backend)
                events.append(LogEvent(
                    category: .control, level: .info,
                    message: "disable：已恢复默认充电（写使能 + 回读校验通过）"
                ))
            } catch {
                events.append(LogEvent(
                    category: .control, level: .error,
                    message: "disable：恢复默认充电失败（\(error)），保持 active"
                ))
                throw error
            }
        } else {
            events.append(LogEvent(
                category: .control, level: .warn,
                message: "disable：无控制后端，仅切换模式（恢复默认充电不可执行）"
            ))
        }
        // 0.21.0 §1.3/§1.5：mode 关 → 临时放开窗清除（关断补偿期望恒 100——R3-P1
        // 第一行；窗位残留会破坏「关断态驱动对账」期望派生）。0.23.2：清面走共用
        // helper（窗三件 + 共存 suspected 清零——红 R4 兼修）。
        if fullOnceWindowActive {
            clearFullOnceWindowStateLocked(
                reason: .manual, detail: "fullOnce 临时放开窗已随 disable 清除",
                events: &events
            )
        }

        applyPolicyLocked(
            DaemonPolicy(
                mode: "disabled", upperLimit: policy.upperLimit, hysteresis: policy.hysteresis,
                autoDischargeEnabled: policy.autoDischargeEnabled, fan: policy.fan,
                calibrationSchedule: policy.calibrationSchedule, thermal: policy.thermal,
                schedule: policy.schedule, magSafeLedMode: policy.magSafeLedMode,
                orchestrationEnabled: policy.orchestrationEnabled,
                chHysteresisEnabled: policy.chHysteresisEnabled
            ),
            events: &events
        )
        // Phase 5 v1.8：disable 恢复路口——LED 交还系统（方案 §0-D3；写失败仅
        // 日志不阻断 disable——残留交系统充放覆写自愈）。
        releaseMagSafeLedLocked(events: &events)
        // 0.20 M1b §3.7 关断清理（第一路径）：mode→disabled → sub80 能力机域随写
        // 100 + off（SIGHUP→disabled 路径由汇聚点 mode nil 臂兜底——幂等）。
        if capabilities?.contains(DaemonXPC.capabilitySub80) == true {
            topoffShutdownCleanupLocked(now: Date(), events: &events)
        }
        persistPolicyLocked(events: &events)
        lastStatus = DaemonStatus(
            version: DaemonXPC.daemonVersion,
            mode: "disabled",
            upperLimit: policy.upperLimit,
            hysteresis: policy.hysteresis,
            lastAction: "disable",
            lastPercent: lastStatus?.lastPercent,
            lastExternalConnected: lastStatus?.lastExternalConnected,
            lastChargingEnabled: true,
            action: actionTrack.action,
            timestamp: Date()
        )
        return buildStatusLocked()
    }

    /// enable：切 active + enforce（评审：enforce 失败走 tick 纪律——记日志不抛出）。
    func enable() throws -> DaemonStatus {
        var events: [LogEvent] = []
        lock.lock()
        // 用户动作清除终态锁存（P0-2：enable 是锁存终止事件之一）。
        actionTrack.clearUserActionLatch()
        applyPolicyLocked(
            DaemonPolicy(
                mode: "active", upperLimit: policy.upperLimit, hysteresis: policy.hysteresis,
                autoDischargeEnabled: policy.autoDischargeEnabled, fan: policy.fan,
                calibrationSchedule: policy.calibrationSchedule, thermal: policy.thermal,
                schedule: policy.schedule, magSafeLedMode: policy.magSafeLedMode,
                orchestrationEnabled: policy.orchestrationEnabled,
                chHysteresisEnabled: policy.chHysteresisEnabled
            ),
            events: &events
        )
        persistPolicyLocked(events: &events)
        performTickLocked(events: &events)
        let status = buildStatusLocked()
        lock.unlock()
        emit(events)
        return status
    }

    /// getStatus：任意身份可调（状态非敏感，规格 §0.2）。
    func status() -> DaemonStatus {
        lock.lock()
        let status = buildStatusLocked()
        lock.unlock()
        return status
    }

    /// SIGTERM/SIGINT：恢复默认充电（写使能）→ exit(0)（红线 2；KeepAlive={SuccessfulExit:false}
    /// 确保恢复动作不被 launchd 重拉撤销）。
    func restoreAndExit() -> Never {
        var events: [LogEvent] = []
        lock.lock()
        // WP2 门控：动作活跃 → 先走统一 cancel（落终态 + 恢复限充语义）再恢复默认充电。
        // 审查 M3：SIGTERM 亦为 daemon 发起取消 → 锁存。
        if actionTrack.isActive {
            cancelActionLocked(events: &events, latchCancelled: true, reason: "退出恢复（SIGTERM/SIGINT 隐式取消）")
        }
        // Phase 5 v1.1：退出恢复风扇（boost 中 → Tg→原值 + Md=0，方案 §6.4 路口①）。
        releaseFanLocked(events: &events)
        // Phase 5 v1.8：退出恢复 MagSafe LED（配置 mode≠system → ACLC=0 交还系统，
        // 方案 §0-D3 路口；写失败仅日志不阻断退出）。
        releaseMagSafeLedLocked(events: &events)
        if let backend {
            do {
                try backend.setChargingEnabled(true)
                events.append(LogEvent(
                    category: .control, level: .info,
                    message: "退出恢复：已写使能（00000000）"
                ))
            } catch {
                events.append(LogEvent(
                    category: .control, level: .error,
                    message: "退出恢复写使能失败：\(error)（仍按契约退出）"
                ))
            }
        } else {
            events.append(LogEvent(
                category: .control, level: .warn,
                message: "退出恢复：无控制后端，跳过写使能"
            ))
        }
        // 0.20 M1b §3.7 关断清理（0.21.1 起为第二路径——编排开关关断清理臂已删）：退出恢复 27 等价路径 → sub80 能力机
        // 域随写 100 + off（agent 每分钟跟随域值——退出后域值 100 = 无残留执法）。
        // 同步执行（进程即将退出，无下拍兜底）。
        if capabilities?.contains(DaemonXPC.capabilitySub80) == true {
            topoffShutdownCleanupLocked(now: Date(), events: &events)
        }
        lock.unlock()
        emit(events)
        exit(0)
    }

    /// SIGHUP：重读 policy 文件（launchd 惯例，不退出）。载入失败保留当前策略。
    /// 模式 active → disabled 时与 disable 语义一致恢复默认充电；切回 active 则全量重评估。
    func reloadPolicy() {
        var events: [LogEvent] = []
        lock.lock()
        defer {
            lock.unlock()
            emit(events)
        }

        guard let loaded = policyStore.load() else {
            events.append(LogEvent(
                category: .lifecycle, level: .error,
                message: "SIGHUP：policy.json 缺失或非法，保留当前策略"
            ))
            return
        }
        let oldMode = policy.mode
        applyPolicyLocked(loaded, events: &events)
        events.append(LogEvent(
            category: .lifecycle, level: .info,
            message: "SIGHUP：已重读策略（mode=\(loaded.mode) upper=\(loaded.upperLimit) hys=\(loaded.hysteresis)）"
        ))

        // 0.21.0 §1.3：SIGHUP 切停用 → 临时放开窗清除（同 disable——R3-P1 期望
        // 派生；置于动作轨门控之前，原链路结构零变化）。0.23.2：清面走共用 helper。
        if loaded.mode == "disabled" && fullOnceWindowActive {
            clearFullOnceWindowStateLocked(
                reason: .manual, detail: "fullOnce 临时放开窗已随 SIGHUP 切停用清除",
                events: &events
            )
        }
        // WP2 门控（规格 §1.1 SIGHUP 行；P1-1）：重载后 mode == "disabled" → 取消动作；
        // 否则动作存活——deadline（start 时绝对 Date）与完成判定不重算（轨道未触碰）。
        if loaded.mode == "disabled" && actionTrack.isActive {
            // 审查 M3：SIGHUP-disabled 为 daemon 发起取消 → 锁存。
            cancelActionLocked(events: &events, latchCancelled: true, reason: "SIGHUP 切停用（隐式取消）")
        } else if loaded.mode == "active" {
            // 动作存活分支：仅记日志（状态照旧），不重算 deadline。
            if actionTrack.isActive {
                events.append(LogEvent(
                    category: .lifecycle, level: .info,
                    message: "SIGHUP：一次性动作存活（deadline 不重算）"
                ))
            }
        }

        if oldMode == "active" && loaded.mode == "disabled" {
            if let backend {
                do {
                    _ = try controller.perform(.enableCharging, backend: backend)
                    events.append(LogEvent(
                        category: .control, level: .info,
                        message: "SIGHUP：模式切为 disabled，已恢复默认充电"
                    ))
                } catch {
                    events.append(LogEvent(
                        category: .control, level: .error,
                        message: "SIGHUP 恢复默认充电失败：\(error)"
                    ))
                }
            }
        } else if loaded.mode == "active" {
            performTickLocked(events: &events)
        }
    }

    // MARK: - 内部：心跳实现

    private func performTick() {
        var events: [LogEvent] = []
        // 0.23.28 第二批 P1-3：跨睡眠观测（纯诊断，置于 tick 前）。
        observeSleepGap()
        lock.lock()
        performTickLocked(events: &events)
        lock.unlock()
        emit(events)
    }

    /// watchdog 专用读口（0.20.1 §2.2）：只取 tick 时钟小锁，**绝不触碰主状态锁**
    /// ——无锁序倒置，主线程持主锁楔死（wedge 形态）时 watchdog 线程照常读到
    /// 停摆时间戳并自杀重拉（main.swift scheduleHeartbeatWatchdog 消费）。
    func lastTickAtSnapshot() -> Date? {
        tickClockLock.lock()
        defer { tickClockLock.unlock() }
        return lastTickAt
    }

    /// 锁内 tick（调用方负责解锁与 emit；WP2 起 internal——DaemonCore+OneShot.swift 的
    /// fullOnce 启动后调用；WP2' 放电维护分支在 DaemonCore+Discharge.swift）：
    /// backend 保证 → 采样 → 控制键读取 → 电量变化事件 → active 模式 enforce → lastStatus。
    /// **0.23.0 自动放电自动机退役**：strike 边沿时基（tickSequence）/适配器翻转
    /// 检测（noteAdapterCycleLocked）/自动触发插桩（执行段 + 观测段）随批删除。
    func performTickLocked(events: inout [LogEvent]) {
        // 0.20.1 §2.2 watchdog tick 时钟：**入口首行钉死**（R2-P1——27 观测路径
        // backend 缺席/采样失败/控制键读取失败臂全部 early-return，钉尾部不可达会
        // 致每 150s 误杀重启循环）。独立小锁与主状态锁无嵌套（HeartbeatWatchdog）。
        tickClockLock.lock()
        // 0.23.26 维护充满感知修正：清醒时钟读数——睡眠时长不计入停摆（混入墙钟即睡眠误杀）。
        lastTickAt = HeartbeatWatchdog.awakeNow()
        tickClockLock.unlock()
        // 0.20 M1a 合盖拒绝闸：合盖状态只读探测（每 tick 一次缓存——DaemonStatus.
        // clamshellClosed 数据源 + 运行中止判定输入；读取失败 → nil 诚实缺席，
        // mini-spike 结论与弱检查局限见 ClamshellProbe/DEVICES.md）。
        lastClamshellClosed = ClamshellProbe().clamshellClosed()
        // 1) 控制后端（探测失败 → 计数自愈；实施注记：同一 ensure 只调一次，
        // guard 解包后执法段继续用同一 backend——不重复调用）。
        let backend = ensureBackendLocked(events: &events)
        guard let backend else {
            // 0.19.10 WP-B：后端缺席（平台终态/瞬态）不再中断监测——采样 + 电量
            // 事件 + lastStatus/wire 供给照走；执法段（步骤 3 起）跳过（只读模式
            // = 监测照走、执法停用，RuntimeProbe.swift 契约）。
            // ⚠️ 时序钉死（M1a R2-P3 采样失败时序用例锚）：**先采样后维护**——
            // 快照缺席拍不推进完成判定（维护路由含 snapshotAvailable 输入）。
            let snapshot = sampleAndPublishLocked(events: &events)
            // 0.20 M1a §2.1/§2.2 #5/#7：观测段路由（纯函数 Discharge.observationRoute
            // ——CellarCoreCheck 场景域钉死真值表，daemon 只消费）。**0.23.0 自动
            // 放电自动机退役**：原 `.patrolResidual` 臂内的自动放电插桩删除。
            // - 27 终态 ∧ 放电活跃 ∧ 控制面可写 ∧ 快照在位 → 维护子分支（豁免
            //   backend 缺席成因的监控缺失计数——R2-P1；快照缺席/控制面缺席 →
            //   照常计数，90s 盲态止损保留）；
            // - **0.23.2 校准 27 适配**：27 终态 ∧ 校准活跃 ∧ 控制面可写 ∧ 快照在位
            //   → 校准维护子分支（豁免与止损语义照放电分支同构——§4.3）；
            // - 27 终态 ∧ 空轨 → 残留巡检兜底；
            // - 26 瞬态窗口 → 既有监控缺失计数（26 行为零变化）。
            switch Discharge.observationRoute(
                modernBackendTerminal: modernBackendTerminalLocked,
                isDischargeAction: actionTrack.action?.kind == Discharge.dischargeToLimitKind,
                isCalibrationAction: actionTrack.action?.kind == Calibration.kind,
                actionActive: actionTrack.isActive,
                controlWritable: dischargeControlWritableLocked,
                snapshotAvailable: snapshot != nil
            ) {
            case .maintainDischarge:
                if let client = smcClient, let snapshot {
                    let actionName = maintainDischargeLocked(
                        now: Date(), snapshot: snapshot, client: client, events: &events
                    )
                    lastStatus?.lastAction = actionTrack.effectiveLastAction(actionName)
                } else {
                    // 防御分支：路由已判可写，client 理论恒在位（chieControlPlane
                    // 置值拍 smcClient 同拍保留）——仅传输故障重建窗可达，照防御
                    // 纪律落监控缺失计数，不静默。
                    noteDischargeMonitoringLossLocked(events: &events, reason: "观测段防御分支：控制面 client 或快照缺席")
                }
            case .maintainCalibration:
                // 0.23.2 §4.3：27 校准维护子分支（backend 恒 nil——CHTE/CH0B 键族
                // 27 缺席；CHIE 经 client 直挂）。防御分支纪律照 .maintainDischarge
                // 同款（路由已判可写，client 理论恒在位——不静默）。
                if let client = smcClient, let snapshot {
                    let actionName = maintainCalibrationLocked(
                        now: Date(), snapshot: snapshot, backend: nil, client: client, events: &events
                    )
                    lastStatus?.lastAction = actionTrack.effectiveLastAction(actionName)
                } else {
                    noteDischargeMonitoringLossLocked(events: &events, reason: "观测段防御分支：控制面 client 或快照缺席（校准）")
                }
            case .patrolResidual:
                // §2.2 #7：27 残留巡检兜底（防崩溃/恢复失败泄漏 CHIE=0x8 致电池
                // 持续耗电）。命中 tick 到此为止（观测 tick 对在轨动作本就静默——
                // 无「恢复 0x00 后同拍又写 0x8」乒乓）。
                // 0.23.5：返回值 `_ =` 消费——persistLog + selfheal 锁存副作用已在
                // 巡检函数内完成。**禁止直写 lastStatus**：直写冻结教训（0.23.5
                // §0.2）——本早退通道尾部无每拍重构，直写一次性字面量被
                // sampleAndPublishLocked 透传冻结为「永久最近动作」，横幅永久驻留
                // 且用户动作不可清除。App 可见性经 buildStatusLocked 的
                // effectiveLastAction 消费锁存达成。
                if let client = smcClient {
                    _ = patrolCHIEResidualLocked(client: client, events: &events)
                }
            case .noteMonitoringLoss:
                noteDischargeMonitoringLossLocked(
                    events: &events,
                    reason: snapshot == nil ? "电池快照缺席" : "CHIE 控制面不可写"
                )
            }
            // 观测段 tick（0.23.1 编排退役：原 orchestrationTickLocked 更名
            // observationTickLocked——前置日程转移 + 汇聚点路由消费（27 执法引擎，
            // 挂点保留），断言签发臂随编排链退役删除；门换平台判别，26 瞬态窗口
            // 保持 sample+publish 原样，不落地 limit 转移）。逻辑全在
            // DaemonCore+Orchestration.swift。
            if modernBackendTerminalLocked, let snapshot {
                observationTickLocked(now: Date(), snapshot: snapshot, events: &events)
            }
            return
        }
        // CHIE 控制面 client（0.20 M1a：backend 在位 ⇒ establishBackendLocked 同拍
        // 置值——本 guard 为类型系统封口；不可达臂照防御分支纪律显式报错不静默）。
        guard let client = smcClient else {
            events.append(LogEvent(
                category: .control, level: .error,
                message: "内部不变量破坏：后端在位但 SMC client 缺席——本拍执法段跳过"
            ))
            return
        }

        // 2) 电池采样。
        let snapshot: BatterySnapshot
        do {
            snapshot = try monitor.snapshot()
        } catch {
            events.append(LogEvent(
                category: .control, level: .error,
                message: "电池采样失败：\(error)（保留上次状态）"
            ))
            noteDischargeMonitoringLossLocked(events: &events, reason: "电池采样失败")
            return
        }

        // 3) 控制键当前状态（enforce 的决策输入，读自 backend——崩溃重启不丢决策上下文）。
        let chargingEnabled: Bool
        do {
            chargingEnabled = try backend.chargingEnabled()
        } catch {
            noteControlFailureLocked(error, events: &events, context: "控制键读取")
            noteDischargeMonitoringLossLocked(events: &events, reason: "控制键读取失败")
            return
        }

        // 4) 电量整数百分点变化事件（评审 A-1：batteryLevelChanged）。
        if lastPercent != snapshot.percent {
            events.append(LogEvent(
                category: .control, level: .info,
                message: "电量变化：\(lastPercent.map(String.init) ?? "未知") → \(snapshot.percent)%"
            ))
            lastPercent = snapshot.percent
        }
        // WP2' 适配器翻转检测（code-review P1 armed 语义）——0.20 M1a 提取为共用
        // 方法（27 观测段承接同款检测；执法段语义零变化）。
        // **0.23.0 自动放电自动机退役**：翻转检测（noteAdapterCycleLocked）唯一
        // 消费者是自动触发重插门——随批退役，本挂点删除。

        // Phase 5 v1.4 终态观察（UD-5 第②点，空闲臂）：无在轨动作 ∧ 锁存字面量 ∈
        // 校准终态族（全等匹配）→ 补写上次校准记录——覆盖 done/timeout/safety 等
        // 锁存型终态（取消路径不锁存，由 cancelActionLocked 即时补写，第①点）。
        // startedAt 去重（第③点）在记录助手内——锁存存活期内逐 tick 不重写。
        // 0.23.6 B1-1：判定改经 calibrationIdleOutcomeObservation 单一谓词源
        // （与 27 观测段镜像臂共用——防两臂判定漂移；行为逐字节等价）。
        if let outcome = calibrationIdleOutcomeObservation(
            actionActive: actionTrack.isActive, latchedLiteral: actionTrack.latchedLiteral
        ) {
            recordCalibrationOutcomeLocked(outcome: outcome, startedAt: nil, events: &events)
        }

        // 5) 策略执行：动作活跃 → 维护分支（规格 §1.1 tick 行——采样/控制键读取/percent
        // 事件（步骤 2/3/4）保留，仅「enforce」替换为完成判定 + 保活）；其余原样。
        let context = ChargingContext(
            percent: snapshot.percent,
            externalConnected: snapshot.externalConnected,
            chargingEnabled: chargingEnabled
        )
        var actionName = "enforce:noop"
        if actionTrack.isActive {
            if actionTrack.action?.kind == Discharge.dischargeToLimitKind {
                // WP2'：放电 → 放电维护分支（本节判定链 + 副作用）。
                actionName = maintainDischargeLocked(
                    now: Date(),
                    snapshot: snapshot,
                    client: client,
                    events: &events
                )
            } else if actionTrack.action?.kind == Calibration.kind {
                // WP3：校准 → 相位状态机维护分支（转移纯函数 + 副作用，方案 §2.2）。
                // 0.23.2：backend/client 双参数化——26 传 backend（语义零变化），
                // client 为 27 维护分支的 CHIE 控制面（26 分支不消费）。
                actionName = maintainCalibrationLocked(
                    now: Date(), snapshot: snapshot, backend: backend, client: client, events: &events
                )
            } else {
                actionName = maintainActionLocked(
                    now: Date(),
                    fullyCharged: snapshot.fullyCharged,
                    isCharging: snapshot.isCharging,
                    percent: snapshot.percent,
                    temperatureC: snapshot.temperatureC,
                    backend: backend,
                    events: &events
                )
            }
        } else if policy.mode == "active" {
            // §2.4 CHIE 残留不变量巡检（无动作期，安全红线）。0.23.5：恢复成功臂
            // 返回 selfheal 字面量（锁存在巡检函数内）→ 命中拍 enforce 延后至下
            // tick（巡检优先级最高）；恢复失败臂返回 nil → 落入 else 同拍照常
            // enforce（enforce 写 CHTE/CH0B 键族不触碰 CHIE，无乒乓面——§8-R6）。
            if let patrolLiteral = patrolCHIEResidualLocked(client: client, events: &events) {
                actionName = patrolLiteral
            } else {
                // **0.23.0 自动放电自动机退役**：原 WP2' 自动触发插桩（巡检命中 >
                // 自动触发 > enforce 优先序中段）删除——空轨 active 拍直达校准调度臂。
                var calibrationStarted = false
                let tickNow = Date()
                // Phase 5 v1.4 调度臂（空闲 active 臂内；原嵌于 !autoStarted 门——
                // 自动放电退役后**校准臂结构语义保留**，门折叠为直接判定）：动作空闲
                //（本分支前提）∧ 调度开启 ∧ 周期就绪 → 锁内自动启动（直调 Locked
                // 版——本处已持锁，NSLock 不可重入，UD-6）。复用本拍 snapshot（免
                // 重复拍电池，R2 P3）。
                if let schedule = policy.calibrationSchedule, schedule.enabled,
                   calibrationAutoStartReady(
                       now: tickNow,
                       lastStartedAt: calibrationAnchorDateLocked(),
                       schedule: schedule
                   ) {
                    do {
                        if try startCalibrationLocked(
                            initiator: .auto, snapshot: snapshot, events: &events
                        ) == .started {
                            // 同拍 maintainCalibrationLocked 接管（R2 P1——使 enforce
                            // 块跳过，防 enforce 按 idle 语境对着 chargeFull 相写
                            // 停充，30s 后才被保活纠正）。0.23.2：双参数化随迁。
                            calibrationStarted = true
                            actionName = maintainCalibrationLocked(
                                now: tickNow, snapshot: snapshot, backend: backend, client: client, events: &events
                            )
                        }
                    } catch let rejection as CalibrationStartRejection
                        where rejection == .persistenceFailed {
                        // persistenceFailed 提级 warn（P3-1）：action.json 写失败 =
                        // 动作未落盘的异常态，非静默顺延；下 tick 幂等重试，残留交
                        // 启动崩溃恢复兜底。
                        events.append(LogEvent(
                            category: .control, level: .warn,
                            message: "自动校准启动失败：\(rejection)（持久化是动作存活的前提）"
                        ))
                    } catch {
                        // 前置拒绝静默顺延（info 级，防窗口内每 30s 刷 error）：
                        // 不写锚点——当日窗口内顺延重试，窗口过后自然跨日（UD-4）。
                        events.append(LogEvent(
                            category: .control, level: .info,
                            message: "自动校准未启动：\(error)（静默顺延，窗口内下 tick 重判）"
                        ))
                    }
                }
                if !calibrationStarted {
                // Phase 5 v1.6 日程臂（空闲 active 臂内、校准调度臂之后——UD-4 次序
                // 钉死；执行体在 DaemonCore+Schedule.swift，本文件仅挂点——零新增
                // 逻辑）：转移为 chargingDisabled 时当拍跳过 enforce（scheduleHandled
                // 门照 calibrationStarted 门结构——该转移即 disable 全路径含手写使能，
                // enforce 不再对着 disabled mode 执法）；restore/limit 转移后同拍
                // enforce 自然按新 policy 值执法。
                var scheduleHandled = false
                applyScheduleTransitionLocked(
                    now: tickNow, actionName: &actionName, handled: &scheduleHandled, events: &events
                )
                if !scheduleHandled {
                do {
                    // WP1：温度守卫介入常规执法——decide → ThermalGuard.guarded →
                    // perform（noop 不触碰 backend；enable/disable 经写后回读校验，
                    // 红线 5 不变）。「充电中升温」（chargingEnabled==true ∧ percent
                    // < 上限）时 decide 恒 noop，守卫直接看充电现态判热停写（方案
                    // §2.2）。actionName 映射：暂停态（case 2/3/4）统一字面量
                    // enforce:tempPause——case 3/4 无写也返回，percent < 恢复阈值
                    // 期间持续可见（滞回带 [resume, upper) 内落 case 6 不标——
                    // 限充滞回语义，方案 §2.1；审查 M3 同构）。
                    let base = controller.decide(context: context)
                    // v1.5（UD-4/R1 P2-3）：守卫阈值来源 = 锁内策略（未配置走
                    // .default 40/37）——函数体内直接读，不参数化。
                    let guarded = ThermalGuard.guarded(
                        base: base,
                        context: context,
                        temperatureC: snapshot.temperatureC,
                        policy: policy.thermal ?? .default
                    )
                    _ = try controller.perform(guarded.action, backend: backend)
                    if guarded.tempPauseActive {
                        actionName = "enforce:tempPause"
                    } else {
                        switch guarded.action {
                        case .enableCharging: actionName = "enforce:enableCharging"
                        case .disableCharging: actionName = "enforce:disableCharging"
                        case .noop: actionName = "enforce:noop"
                        }
                    }
                } catch BackendError.verifyFailed(let key, let desired, let actual) {
                    // 外部写者在写读之间翻转状态 = 冲突显式化（WP4 不得误诊为协议故障）。
                    // 错误臂优先于暂停态显示：热停写被外部/硬件拒绝是红线 5 事件，
                    // 显式化压过状态行注词（方案 §2.2）。
                    actionName = "enforce:verifyFailed"
                    events.append(LogEvent(
                        category: .control, level: .warn,
                        message: "回读校验失败（key=\(key) desired=\(desired) actual=\(actual)）——外部写者冲突显式化"
                    ))
                } catch {
                    actionName = "enforce:error"
                    noteControlFailureLocked(error, events: &events, context: "策略执行")
                }
                }   // if !scheduleHandled（chargingDisabled 转移当拍跳过 enforce）
                }   // if !calibrationStarted（未自动启动校准才落常规 enforce 块）
            }
        } else {
            // disabled 档同样巡检（不变式无条件：CHIE=0x8 仅允许在动作活跃期存在）。
            // 0.23.5：命中返回 selfheal 字面量（锁存在巡检函数内）——尾部重构经
            // effectiveLastAction 消费锁存，selfheal 驻留至下一次用户动作（行为
            // 变化登记 §8-R1）；else 臂 disabled:idle 不变。
            if let patrolLiteral = patrolCHIEResidualLocked(client: client, events: &events) {
                actionName = patrolLiteral
            } else {
                actionName = "disabled:idle"
            }
        }

        // Phase 5 v1.8：MagSafe LED 纠偏（30s 心跳；方案 §3——置于各早退分支之后
        // 的尾部，采样/控制键失败 tick 顺延纠偏可接受；充电执法段零交织）。
        magSafeLedTickLocked(events: &events)

        // 6) 更新快照（保留上次状态 = lastStatus 不被失败 tick 覆盖）。
        // lastAction 经终态锁存生效值（P0-2：fullOnce:* 终态不被常规 tick 覆盖）。
        lastStatus = DaemonStatus(
            version: DaemonXPC.daemonVersion,
            mode: policy.mode,
            upperLimit: policy.upperLimit,
            hysteresis: policy.hysteresis,
            lastAction: actionTrack.effectiveLastAction(actionName),
            lastPercent: snapshot.percent,
            lastExternalConnected: snapshot.externalConnected,
            lastChargingEnabled: chargingEnabled,
            action: actionTrack.action,
            timestamp: snapshot.timestamp
        )
    }

    /// 观测段（0.19.10 WP-B）：后端缺席分支的采样 + 电量变化事件 + lastStatus 供给
    /// ——「只读模式 = 监测照走、执法停用」（RuntimeProbe.swift 契约注释）的 tick
    /// 落点，菜单栏数字/面板 lastPercent 数据链的 daemon 源头（全库唯一写入点之外
    /// 的补充路径，执法段步骤 2/4 保留原实现不动）。
    /// 返回本次成功采样的快照（0.23.1 观测段管道：observationTickLocked 的汇聚点
    /// 路由消费由此供给新鲜快照）；nil = 采样失败（观测 tick 无新鲜输入可评估，
    /// 本拍跳过）。
    /// ⚠️ 刻意**不调 buildStatusLocked**（R2 P2）：它从 lastStatus ?? 兜底起步只读
    /// 旧值、不注入新 percent（兜底构造无 lastPercent）——照下方执法段尾部同款形态
    /// 直接构造 DaemonStatus 才能携带新采样。
    @discardableResult
    private func sampleAndPublishLocked(events: inout [LogEvent]) -> BatterySnapshot? {
        // 采样（失败日志与「保留上次状态」语义照执法段既有路径；监护缺失计数由
        // 调用方在分支入口统一承担——本函数不重复计数，防一 tick 双计缩短终止窗）。
        let snapshot: BatterySnapshot
        do {
            snapshot = try monitor.snapshot()
        } catch {
            events.append(LogEvent(
                category: .control, level: .error,
                message: "电池采样失败：\(error)（保留上次状态）"
            ))
            return nil
        }
        // 电量整数百分点变化事件（评审 A-1：batteryLevelChanged；执法段同款逻辑）。
        if lastPercent != snapshot.percent {
            events.append(LogEvent(
                category: .control, level: .info,
                message: "电量变化：\(lastPercent.map(String.init) ?? "未知") → \(snapshot.percent)%"
            ))
            lastPercent = snapshot.percent
        }
        // lastStatus 供给（lastPercent 注入**新采样**）。lastChargingEnabled 透传
        // ——无后端即无执法态读数，诚实（App 消费面 `== true` 判定不受 nil 影响）。
        // 0.23.5 P3：lastAction 每拍重构（effectiveLastAction(nil) = 锁存 ?? nil）
        // ——拆掉「透传冻结」土壤：一次性字面量不再永续，稳态回归中性空态（27 稳态
        // 由 observationTickLocked 种子 ?? "" 写回折叠为空串——既有形态非本批新增）；
        // 锁存终态经本点继续对 App 可见（P0-2 语义不丢）。直写冻结教训见
        // docs/plans/phase7-0.23.5-patrol-banner-lifecycle §0.2。
        lastStatus = DaemonStatus(
            version: DaemonXPC.daemonVersion,
            mode: policy.mode,
            upperLimit: policy.upperLimit,
            hysteresis: policy.hysteresis,
            lastAction: actionTrack.effectiveLastAction(nil),
            lastPercent: snapshot.percent,
            lastExternalConnected: snapshot.externalConnected,
            lastChargingEnabled: lastStatus?.lastChargingEnabled,
            action: actionTrack.action,
            timestamp: snapshot.timestamp
        )
        return snapshot
    }

    /// 锁内建立/复用控制后端。返回 nil = 探测失败（已计数，≥3 触发重建）。
    private func ensureBackendLocked(events: inout [LogEvent]) -> (any ChargingBackend)? {
        if let backend { return backend }
        if backendUnavailableTerminal {
            // R2 P1：noteControlFailureLocked 重建分支与风扇 tick 传输失败可把
            // smcClient 置 nil——sticky 若无条件短路，client 丢失后将永不重建
            //（观察面永久失明，根因一变体复发）。client 在位才短路；client 丢失
            // → 清 sticky 重新走 establish（重获新 client + capabilities 刷新）。
            if smcClient != nil { return nil }
            backendUnavailableTerminal = false
        }
        // 自愈：连续失败 ≥3 次 → 先重建 SMCClient（IOKit 连接可能失效）再探测。
        // ⚠️ sticky 在位期间（client 恒持有）上方短路使计数冻结在 1，本分支不可达；
        // 「不可达」论证随 R2 P1 收窄为「client 在位期间不可达」。
        if consecutiveControlFailures >= 3 {
            events.append(LogEvent(
                category: .control, level: .warn,
                message: "控制路径连续失败 ≥3 次：重建 SMCClient 后重试（评审 C-3）"
            ))
            smcClient = nil
            backend = nil
        }
        do {
            let detected = try establishBackendLocked(events: &events)
            consecutiveControlFailures = 0
            return detected
        } catch {
            consecutiveControlFailures += 1
            events.append(LogEvent(
                category: .control, level: .error,
                message: "后端探测失败（连续第 \(consecutiveControlFailures) 次）：\(error)"
            ))
            return nil
        }
    }

    /// 锁内探测：新建 SMCClient + RuntimeProbe（成功即持有；失败上抛并记探测日志）。
    /// WP2'：capabilities 置值挂本成功路径（含自愈重建——ensureBackendLocked 的
    /// 重建亦经本方法，能力随探测结果刷新，评审轮 2 注记 1）。
    /// 0.19.10 WP-A：noBackendAvailable 是平台终态（27 删除 CHTE/CH0B 键族，进程内
    /// 重试无意义）——只捕获本错误做终态处置（决策函数 RuntimeProbe.
    /// noBackendTerminalDisposition 钉语义），其余错误（传输类，可能坏连接）原样
    /// 上抛、不保留 client——RuntimeProbe.swift P1-7 纪律，行为与既往一致。
    private func establishBackendLocked(events: inout [LogEvent]) throws -> any ChargingBackend {
        let client = try SMCClient.makeDefault()   // 传输失败 → 上抛重试（原语义不变）
        do {
            let detected = try RuntimeProbe.probe(client: client)
            smcClient = client
            fanState.clientGeneration += 1   // Phase 5 v1.1：SMCClient 重建代际——风扇 facts 缓存失效信号
            backend = detected
            capabilities = RuntimeProbe.supportsDischarge(backend: detected, client: client)
                ? [DaemonXPC.capabilityDischarge, DaemonXPC.capabilityAutoDischarge, DaemonXPC.capabilityCalibration]
                : []
            events.append(LogEvent(
                category: .control, level: .info,
                message: "后端探测成功：\(detected.name)（\(detected.keyNames.joined(separator: ", "))）能力=\(capabilities?.joined(separator: ",") ?? "[]")"
            ))
            return detected
        } catch BackendError.noBackendAvailable {
            // 0.20 M1a §2.1：探测序第三级——CHIE 放电控制面探测（CHTE/CH0B 落空
            // 后的 27 放电面；传输错误原样上抛不折叠，P1-7 纪律同款；写探针失败
            // 折叠为 .unavailable——sticky 吞重试，防 CHIE 写探针每 tick 抖动）。
            // 非 root（daemon 恒 root；CLI 场景可达）→ 在位但可写性未知，fail-closed。
            chieControlPlane = try RuntimeProbe.dischargeControlPlane(client: client)
            // 平台终态处置（决策函数钉语义，daemon 只消费不内联；0.20 capabilities
            // 矩阵经 chieWritable 参数长出真分支）：① client 保留——风扇/LED/Ts
            // 探测等观察面与充电后端无关，不应陪葬；② capabilities 上报非 nil
            // ——27+CHIE=[orchestration, discharge, autoDischarge, sub80] / 27 无
            // CHIE=[orchestration, sub80]（R1-P1/R2-P2）；③ backend 保持 nil +
            // 终态 sticky（进程内不再重探，ensureBackendLocked 头部短路）——限充
            // 只读降级语义不变，仅 reportedCapabilities 扩展（R1-P1 sticky 处置）。
            let disposition = RuntimeProbe.noBackendTerminalDisposition(
                chieWritable: chieControlPlane == .writable
            )
            backendUnavailableTerminal = !disposition.retryWithinProcess
            // client 缺席即换代（新 client → 风扇 facts 缓存失效信号）；sticky
            // 在位期间本 catch 不可达（短路先于 establish），无重复换代抖动。
            if disposition.retainClient, smcClient == nil {
                smcClient = client
                fanState.clientGeneration += 1
            }
            backend = nil
            capabilities = disposition.reportedCapabilities
            events.append(LogEvent(
                category: .control, level: .warn,
                message: "后端不可用：SMC 充电控制键族不存在（平台限制，进程内不再重试）——降级只读；观察面（风扇/LED/温度探测）保留，能力上报 \(capabilities?.joined(separator: ",") ?? "[]")（CHIE 控制面 \(chieControlPlane == .writable ? "可写：放电经 CHIE、充电执法经 topoff 域承载通道" : "不可用/可写性未知")）"
            ))
            throw BackendError.noBackendAvailable   // 上层 ensure 计数一次后由 sticky 短路
        }
    }

    /// 控制路径失败计数（评审 C-3 统一口径：探测失败/控制键读取失败/enforce 传输类失败；
    /// verifyFailed 由调用方单独处理，不计数——冲突显式化，非连接问题）。
    /// 计数达 3 → 丢弃后端，下 tick 重建。WP2 起 internal（保活重写走本计数）。
    func noteControlFailureLocked(_ error: Error, events: inout [LogEvent], context: String) {
        consecutiveControlFailures += 1
        events.append(LogEvent(
            category: .control, level: .error,
            message: "\(context)失败（连续第 \(consecutiveControlFailures) 次）：\(error)"
        ))
        if consecutiveControlFailures >= 3 {
            events.append(LogEvent(
                category: .control, level: .warn,
                message: "控制路径连续失败 ≥3 次：重建 SMCClient（IOKit 连接可能失效，评审 C-3）"
            ))
            smcClient = nil
            backend = nil
            consecutiveControlFailures = 0
        }
    }

    // MARK: - 内部：策略/持久化/状态

    /// 应用策略（validated 保证可构造；防御分支理论上不可达）。⚠️ 可见性：
    /// Phase 5 v1.6 起 internal——DaemonCore+Schedule.swift 的日程转移（applyEntry
    /// limit 段 / restoreBase 段，工单转移执行禁令指定的复用段落）复用本方法
    ///（persistPolicyLocked v1.1 同款放宽先例；executable internal 模块外不可达）。
    /// F-1 纪律（v0.19.6）：upperLimit 禁止字段直写——`policy.<字段> =` 既有直写
    /// 先例的字段名单（schedule/fan/thermal/calibrationSchedule/magSafeLedMode）
    /// 不含它，必须走本函数——**0.23.0**：原「意图降限重武装观察器」挂点随自动
    /// 放电观察器退役删除，upperLimit 经本函数的收敛路径不变。
    func applyPolicyLocked(_ newPolicy: DaemonPolicy, events: inout [LogEvent]) {
        guard let limit = try? LimitPolicy(upperLimit: newPolicy.upperLimit, hysteresis: newPolicy.hysteresis) else {
            events.append(LogEvent(
                category: .lifecycle, level: .error,
                message: "策略非法（validated 已保证，不应发生）：upper=\(newPolicy.upperLimit) hys=\(newPolicy.hysteresis)"
            ))
            return
        }
        policy = newPolicy
        controller.updatePolicy(limit)
    }

    /// 持久化当前策略（失败记日志 + 落 daemon.log——内存策略继续生效；SIGHUP
    /// 重读/守护进程重启会回落磁盘旧值）。
    /// ⚠️ 可见性：Phase 5 v1.1 起 internal——setFanConfig 持久化风扇策略复用本方法。
    func persistPolicyLocked(events: inout [LogEvent]) {
        do {
            try policyStore.save(policy)
            events.append(LogEvent(
                category: .lifecycle, level: .info,
                message: "策略已持久化：mode=\(policy.mode) upper=\(policy.upperLimit) hys=\(policy.hysteresis)"
            ))
        } catch {
            // 0.23.27 第一批 P2-9：此前只进 os_log（emit 不落 daemon.log）且调用方
            // 照常拿到成功回包——用户设置「内存生效、未落盘」，daemon 重启后静默
            // 回到旧值而无迹可循。补文件通道（Self.persistLog 自带锁，锁内调用照
            // 崩溃恢复先例）+ 后果明示。每次失败一行（用户动作驱动，有界，不去重）。
            let line = "策略持久化失败（内存策略继续生效，守护进程重启后将回落到磁盘旧值）：\(error)（path=\(policyStore.url.path)）"
            events.append(LogEvent(
                category: .lifecycle, level: .error,
                message: line
            ))
            Self.persistLog(line)
        }
    }

    /// 组装当前状态快照（模式/策略取当前值；采样字段取 lastStatus，未采样过为 nil）。
    /// lastAction 经终态锁存生效值；action 取轨道当前值（动作活跃但 tick 未成功的
    /// 空窗期仍向 App 呈现动作——轮询不冻结，P1-2）。WP2 起 internal（XPC 动作命令
    /// 经 fullOnce/cancelAction 调用本方法）。
    func buildStatusLocked() -> DaemonStatus {
        var status = lastStatus ?? DaemonStatus(
            version: DaemonXPC.daemonVersion,
            mode: policy.mode,
            upperLimit: policy.upperLimit,
            hysteresis: policy.hysteresis,
            timestamp: Date()
        )
        status.version = DaemonXPC.daemonVersion
        status.mode = policy.mode
        status.upperLimit = policy.upperLimit
        status.hysteresis = policy.hysteresis
        status.autoDischargeEnabled = policy.autoDischargeEnabled
        status.fan = fanStatusLocked()
        // Phase 5 v1.8：MagSafe LED **恒填**（内存缓存组装零读盘——v1.7 P1 教训：
        // 全回包携带，防变更类回包 ingest 覆盖触发「旧 daemon」误判闪断）。
        status.magSafeLed = magSafeLedStatusLocked()
        // Phase 5 v1.4：校准调度三键**恒填**（未配置 → .default，UD-7——照
        // fanStatusLocked `policy.fan ?? .default` 先例，防新装用户被误判旧 daemon）；
        // lastCal 三键读 state 内存缓存（无记录 → 缺席表达，勿读盘）。
        let schedule = policy.calibrationSchedule ?? .default
        status.calSchedEnabled = schedule.enabled
        status.calSchedIntervalDays = schedule.intervalDays
        status.calSchedStartHour = schedule.startHour
        // Phase 5 v1.5：热暂停两键**恒填**（`policy.thermal ?? .default` 展开，UD-7
        // ——照 calSched 先例，防默认配置用户被误判旧 daemon；可选字段
        // decodeIfPresent——旧客户端解码缺席 → nil 兼容）。
        let thermal = policy.thermal ?? .default
        status.thermPauseCentiC = thermal.pauseCentiC
        status.thermHysteresisCentiC = thermal.hysteresisCentiC
        // Phase 5 v1.6：充电日程**恒填**（`policy.schedule ?? .default` encoded——照
        // calSched 先例，UD-7：未配置用户填空配置 JSON，防被误判旧 daemon；nil 仅
        // 旧 daemon 回包出现，App 据此整卡升级提示）+ scheduleActiveId（state 内存
        // 缓存读，勿读盘——daemon 单属主惯例；臂驱动下 lastAppliedEntryId 即当前
        // 命中窗口 id：转移成功才写、退出恢复即清空，UD-3/UD-6）。
        status.scheduleJson = (policy.schedule ?? .default).encoded
        status.scheduleActiveId = scheduleState.lastAppliedEntryId
        if let last = calibrationState.lastCalibration {
            status.lastCalStart = last.startedAt
            status.lastCalEnd = last.endedAt
            status.lastCalOutcome = last.outcome
        }
        // v0.19.20：编排状态**恒填**（内存组装零读盘——照 magSafeLed 先例，UD-7：
        // 全回包携带防 ingest 覆盖触发「旧 daemon」闪断；26- 机器空态照填，UI 侧
        // capabilities 门控不渲染）。**0.23.1 编排退役**：数据源硬编码 false（冻结
        // 偏好镜像——policy 读回路删除，决策消费面 = 0；pending 四键恒 nil）。
        status.orchestration = orchestrationStatusLocked()
        // 0.20 M1a：合盖状态**恒填**（每 tick 只读探测缓存——nil = 读取失败/未探测
        // 诚实缺席；合成 Codable decodeIfPresent，旧客户端解码兼容）。
        status.clamshellClosed = lastClamshellClosed
        // 0.20 M1b：sub80 通道态（§3.2 降级态传播；**仅 sub80 能力机填充**——26/无
        // sub80 能力不填，缺席 = 无此特性，R3-P3；追加式 decodeIfPresent wire 兼容）。
        if capabilities?.contains(DaemonXPC.capabilitySub80) == true {
            status.sub80State = topoffState.off
                ? Sub80State.off
                : (topoffState.degraded ? .degraded : .active)
            // 0.21.0 §2.2：迟滞执法挂载态（**独立可选字段**——不改 Sub80State 枚举；
            // sub80 能力机恒填，26 不填缺席 = 无此特性）。
            status.sub80Hysteresis = hysteresisState.mounted
            // 0.21.0 §5：自愈探针进度两键（GUI sub80 明细「自愈重探中（i/N 拍）」
            // 数据源——观察窗进行中 + 拍计数；sub80 门内恒填，decodeIfPresent 兼容；
            // 窗总长 = Topoff.verificationTicks，UI 侧同源引用）。
            status.sub80HealProbeActive = topoffState.healProbeActive
            status.sub80HealProbeTicks = topoffState.healProbeTicks
            // 0.21.1 §2.2：域生效值 wire（App 读回行失配提示数据源——MCL 读回 =
            // 系统设置现值，域生效值 = 最近成功写入的 mclLimitValue，agent 实际跟随
            // 值）。fresh 重启首拍写前 nil（App 无提示——诚实缺席，幂等重写后填充）。
            status.sub80WrittenLimit = topoffState.lastWrittenLimit
            // 0.21.3 §1.3：UI-100 机制关闭检测（G3）——suppressionConsecutive
            // ≥ Topoff.suppressionThreshold 锁存（内存态不持久化；sub80 门内恒填，
            // 26 不填缺席 = 无此特性）。解除 = 域读回一致清零（随回包自然消失）。
            status.sub80MechanismSuppressed = topoffState.suppressionConsecutive
                >= Topoff.suppressionThreshold
        }
        // 0.21.0 §2.4：迟滞开关回读（policy 单一真相**恒填**——照 orchestration.enabled
        // 先例；26 平台照填、UI 侧 capabilities 门控不渲染，wire 恒填与渲染门控分层）。
        status.chHysteresisEnabled = policy.chHysteresisEnabled == true
        // 0.21.0 §3.2：校准抑制态（27 观测段识别——modernBackendTerminal 门内恒填；
        // 26/旧 daemon 缺席 = 无此特性，wire 兼容）。
        if modernBackendTerminalLocked {
            status.calibrationSuspected = calibrationCoexistenceState.suspected
            // 0.21.3 §2.1：MCL 对账期望派生的两窗输入（shutdownExpectation 四行表
            // 行 1/2——App 对账与 doctor 检查 20 同源消费；显式字段单一真相，勿由
            // App 侧从 scheduleActiveId 再派生）。
            status.fullOnceWindowActive = fullOnceWindowActive
            status.chargingDisabledWindowActive = chargingDisabledWindowActiveLocked
            // 0.23.25 §2.3：charge-to-full 系统维护充满退让态（27 观测段识别——
            // B1；26/旧 daemon 缺席 = 无此特性，decodeIfPresent wire 兼容先例）。
            // App 侧双消费面：MaintenanceBanner 横幅（§2.3）+ SuppressionRecovery
            // 恢复门（§2.4——退让期恢复写 max(target,80) 对抗维护充满，不派发）。
            status.maintenanceFullChargeActive = maintenanceFullChargeState.active
        }
        // 0.21.1 §1.1 门 c → **0.23.0 恒 false**：振荡熔断随自动放电自动机退役，
        // wire 字段保留（零 wire 变化——旧 App 横幅面恒不出现）。
        status.autoDischargeSuspended = false
        status.lastAction = actionTrack.effectiveLastAction(status.lastAction)
        status.action = actionTrack.action
        status.capabilities = capabilities
        return status
    }

    // MARK: - 锁外日志

    /// 锁外统一发出（锁内只组装，规格 §0.3）。WP2 起 internal（扩展方法在 lock 内组装、
    /// 解锁后经本方法发出）。
    func emit(_ events: [LogEvent]) {
        for event in events {
            let logger = event.category == .lifecycle ? lifecycleLogger : controlLogger
            let message = event.message
            switch event.level {
            case .error:
                logger.error("\(message, privacy: .public)")
            case .warn:
                logger.warning("\(message, privacy: .public)")
            case .info:
                logger.info("\(message, privacy: .public)")
            }
        }
    }
}