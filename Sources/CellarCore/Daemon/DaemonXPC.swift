import Foundation

#if canImport(XPC)
import XPC
#endif

// MARK: - 编排 wire 类型（0.23.1「编排退役批」自 NativeOrchestration.swift 迁入——R6：
// 三类型为 wire 兼容面保留照填，决策族已随批退役；文件删除后本处是单一真相）

/// 编排 wire 键与输入面常量（照 ChargeScheduleWireKeys 先例：XPCServer 臂 /
/// DaemonXPCClient / validateRequest 三处同源）。0.23.1：setOrchestration/
/// reportOrchestration 命令族**保留**（wire 零 schema 变化——旧 App 混装窗可发不报错；
/// daemon 侧语义收敛为冻结偏好照写 / token 幂等日志 no-op）。
public enum OrchestrationWireKeys {
    /// setOrchestration 命令字面量（编排开关写入通道——R1 P0-2：原本没有任何
    /// 写入通道）。
    public static let command = "setOrchestration"
    /// reportOrchestration 命令字面量（App 执行回报——确认链）。
    public static let reportCommand = "reportOrchestration"
    /// setOrchestration 单键（UINT64 0/1——R2 P3：统一既有开关键型，照 auto/
    /// magSafeLedMode 先例，不引入新键型）。
    public static let enabled = "orchestrationEnabled"
    /// reportOrchestration token 键（STRING ≤64——幂等消费键，daemon 签发 UUID）。
    public static let token = "orchestrationToken"
    /// reportOrchestration ok 键（UINT64 0/1）。
    public static let ok = "orchestrationOk"
    /// reportOrchestration detail 键（STRING ≤8192——上限照 scheduleJson 先例；
    /// 可选：ok=true 时缺席）。
    public static let detail = "orchestrationDetail"
    /// token 字节长度上限。
    public static let maxTokenLength = 64
    /// detail 字节长度上限（与 validateRequest 白名单 / XPCServer 臂同源）。
    public static let maxDetailLength = 8192

    /// 开关值域（0/1 白名单——与 Discharge.validAutoFlag 同尺）。
    public static func validEnabled(_ raw: UInt64) -> Bool { raw <= 1 }

    /// token 校验（非空 + ≤64 字节；字节口径与 xpc_string_get_length 一致）。
    public static func validToken(_ token: String) -> Bool {
        !token.isEmpty && token.utf8.count <= maxTokenLength
    }

    /// detail 校验（≤8192 字节；空串合法 = 无详情）。
    public static func validDetail(_ detail: String) -> Bool {
        detail.utf8.count <= maxDetailLength
    }
}

/// reportOrchestration 请求载荷（三键缺席保持 nil——类型混淆已在 validateRequest
/// 整包拒绝，值域由 XPCServer 臂复核）。
public struct OrchestrationReportWire: Equatable, Sendable {
    public var token: String?
    public var ok: UInt64?
    public var detail: String?

    public init(token: String? = nil, ok: UInt64? = nil, detail: String? = nil) {
        self.token = token
        self.ok = ok
        self.detail = detail
    }
}

/// 编排状态载荷（DaemonStatus.orchestration 可选字段——buildStatusLocked **恒填**
/// 照 magSafeLed 先例：内存组装零读盘，UD-7 防 ingest 整体覆盖触发「旧 daemon」
/// 闪断；合成 Codable decodeIfPresent——旧 daemon 回包缺席 → nil 天然兼容）。
/// **0.23.1 编排退役**：`enabled` 数据源改 daemon 侧硬编码 false（冻结偏好镜像——
/// wire schema 不动，pending 五键旧 daemon 形态照容）；决策消费面 = 0（App 侧
/// OrchestrationSectionView 随批删除）。
public struct OrchestrationStatus: Codable, Equatable, Sendable {
    /// 编排开关（0.23.1 起恒 false——冻结偏好镜像照填）。
    public var enabled: Bool
    /// 待执行断言 token（nil = 无待执行）。**0.23.1 起 daemon 恒 nil**（断言链
    /// 随批退役；字段保留 = wire 零 schema 变化——旧 daemon 回包非 nil 值 App 照容）。
    public var pendingToken: String?
    /// 待执行目标百分比（与 pendingToken 同拍签发——0.23.1 起 daemon 恒 nil）。
    public var pendingTarget: Int?
    /// 最近一次确认生效的目标（ok 回报写入——0.23.1 起 daemon 恒 nil）。
    public var lastApplied: Int?
    /// 最近一次失败回报详情（ok=false 回报写入——0.23.1 起 daemon 恒 nil）。
    public var lastError: String?

    public init(
        enabled: Bool, pendingToken: String? = nil, pendingTarget: Int? = nil,
        lastApplied: Int? = nil, lastError: String? = nil
    ) {
        self.enabled = enabled
        self.pendingToken = pendingToken
        self.pendingTarget = pendingTarget
        self.lastApplied = lastApplied
        self.lastError = lastError
    }
}

/// daemon 状态快照（XPC 回包 / CLI 渲染 / doctor 检查共用；Codable JSON 通讯载荷）。
///
/// lastAction 为最近一次策略/事件动作的人类可读描述（如 "enforce:disableCharging"、
/// "sleep:noop"、"disable"），可选字段随采样状态填充，未采样过为 nil。
public struct DaemonStatus: Codable, Equatable, Sendable {
    /// daemon 版本（install 后核对：防 CLI 对 stale daemon，评审 F-3）。
    public var version: String
    /// "active" | "disabled"。
    public var mode: String
    public var upperLimit: Int
    public var hysteresis: Int
    public var lastAction: String?
    public var lastPercent: Int?
    public var lastExternalConnected: Bool?
    public var lastChargingEnabled: Bool?
    /// 活跃的一次性动作（WP2「充满一次」；nil = 无动作）。可选字段 + 合成 Codable 的
    /// decodeIfPresent——旧 daemon 回包/旧客户端解码天然兼容（缺席 → nil）。
    public var action: OneShotAction?
    /// daemon 能力清单（WP2' 能力发现，§2.1）：启动探测通过时置 `["discharge"]`；
    /// nil = 旧 daemon 未上报（App 提示升级）；[] = 已上报但不含 discharge（机型不支持）。
    /// 合成 Codable decodeIfPresent——旧 daemon 回包缺席 → nil 天然兼容（评审 P2-5）。
    public var capabilities: [String]?
    /// WP2' 自动放电开关（daemon 每次 buildStatusLocked 从 policy 填充）；
    /// 可选字段 + 合成 Codable——旧 daemon 回包缺席 → nil 天然兼容。
    public var autoDischargeEnabled: Bool?
    /// Phase 5 v1.1 风扇状态载荷（daemon 每次 buildStatusLocked 从风扇运行时
    /// 状态组装；可选字段 + 合成 Codable decodeIfPresent——旧 daemon 回包缺席
    /// → nil，App 提示升级，照 autoDischargeEnabled 先例，方案 §8）。
    public var fan: FanStatus?
    /// Phase 5 v1.4 校准调度配置回读（buildStatusLocked **恒填**——未配置用户填
    /// .default，照 fanStatusLocked 先例，UD-7；可选字段 decodeIfPresent——旧
    /// daemon 回包缺席 → nil，App 据此整卡升级提示）。
    public var calSchedEnabled: Bool?
    public var calSchedIntervalDays: Int?
    public var calSchedStartHour: Int?
    /// Phase 5 v1.4 上次校准记录（epoch 秒 + 归一词，state 内存缓存读取，UD-5；
    /// 无记录 → lastCal 三键缺席表达）。
    public var lastCalStart: Int?
    public var lastCalEnd: Int?
    public var lastCalOutcome: String?
    /// Phase 5 v1.5 热暂停配置回读（buildStatusLocked **恒填** `policy.thermal ??
    /// .default` 展开，UD-7——照 calSched 三键先例，防默认配置用户被误判旧 daemon；
    /// 合成 Codable decodeIfPresent——旧 daemon 回包缺席 / 旧客户端解码 → nil 兼容）。
    public var thermPauseCentiC: Int?
    public var thermHysteresisCentiC: Int?
    /// Phase 5 v1.6 充电日程配置回读（buildStatusLocked **恒填**——未配置用户填
    /// 空配置 JSON，照 calSched 先例 UD-7，防默认配置用户被误判旧 daemon；
    /// 合成 Codable decodeIfPresent——旧 daemon 回包缺席 / 旧客户端解码 → nil 兼容，
    /// App 据此整卡升级提示）。
    public var scheduleJson: String?
    /// 当前命中窗口条目 id（state 内存缓存读；nil = 无在窗应用/旧 daemon）。
    public var scheduleActiveId: String?
    /// Phase 5 v1.7 原生限充注册态（daemon 在 getStatus 快照时 load() 每请求填充，
    /// 方案 §3.2——不进 enforce tick；三态形态由 NativeChargeLimit.wireStatus 钉死）。
    /// 可选字段 + 合成 Codable decodeIfPresent——旧 daemon 回包缺席 → nil 天然兼容
    /// （App 提示升级），照 fan/autoDischargeEnabled 先例。
    public var nativeLimit: NativeLimitStatus?
    /// Phase 5 v1.8 MagSafe LED 状态载荷（buildStatusLocked **恒填**——内存缓存
    /// 组装零读盘，v1.7 P1 教训：全回包携带；可选字段 + 合成 Codable
    /// decodeIfPresent——旧 daemon 回包缺席 → nil，App 提示升级，照 fan 先例）。
    public var magSafeLed: MagSafeLEDStatus?
    /// v0.19.20 编排状态载荷（buildStatusLocked **恒填**——内存组装零读盘，照
    /// magSafeLed 先例，UD-7：全回包携带防 ingest 覆盖触发「旧 daemon」闪断；
    /// 合成 Codable decodeIfPresent——旧 daemon 回包缺席 → nil 天然兼容）。
    /// **0.23.1 编排退役**：daemon 侧数据源硬编码 false（enabled）+ 恒 nil（pending
    /// 四键）——wire schema 零变化，消费面仅存旧 App 混装兼容。
    public var orchestration: OrchestrationStatus?
    /// 0.20 M1a 合盖状态（§2.2 合盖拒绝闸；追加式可选字段——合成 Codable
    /// decodeIfPresent，旧 daemon 回包缺席 / 旧客户端解码 → nil 兼容，wire 零破坏）。
    /// true = 合盖（放电启动拒绝/运行中止判据）；nil = 读取失败或未探测（诚实缺席，
    /// 弱检查局限见 docs/DEVICES.md 键世代表）。
    public var clamshellClosed: Bool?
    /// 0.20 M1b sub80 通道态（WP2 §3.2 降级态传播；追加式可选字段——decodeIfPresent
    /// 先例）。三态：active（topoff 承载）/ degraded（重申×3 降级，编排钳 80）/
    /// off（关断清理后）；**26/无 sub80 能力机器不填**（缺席 = 无此特性，R3-P3）。
    public var sub80State: Sub80State?
    /// 0.21.0 §2.2 CHIE 迟滞执法挂载态（**独立可选字段——不改 Sub80State Codable 枚举**，
    /// decodeIfPresent 先例，防旧 App 整包解码失败）。true = 迟滞备用通道执法中（面板
    /// 横幅「实验性备用通道执法中（约 1 循环/天）」数据源）；**仅 sub80 能力机恒填**，
    /// 26/无能力机器不填（缺席 = 无此特性——与 sub80State 同纪律）。
    public var sub80Hysteresis: Bool?
    /// 0.21.0 §2.4 开关回读（policy.chHysteresisEnabled **恒填**——照 orchestration.
    /// enabled 单一真相先例，App 开关绑定源；可选字段 decodeIfPresent——旧 daemon 回包
    /// 缺席 → nil 天然兼容，App 按 nil = 关处理）。26 平台照填（UI 侧 capabilities
    /// 门控不渲染——wire 恒填与渲染门控分层）。
    public var chHysteresisEnabled: Bool?
    /// 0.21.0 §3.2 校准抑制态（模式指纹识别——「系统校准中（限充暂缓——校准结束
    /// 自动恢复）」面板横幅/status/doctor 行数据源）。**27 观测段识别
    ///（orchestrationTerminal 门内恒填）**；26/旧 daemon 缺席 = 无此特性
    ///（decodeIfPresent wire 兼容先例）。诚实边界：模式识别有误报/漏报可能
    ///（方案 §3.2 登记）。
    public var calibrationSuspected: Bool?
    /// 0.21.0 §5 GUI sub80 明细——自愈探针进度两键（观察窗进行中 + 拍计数；
    /// **仅 sub80 能力机恒填**，26/旧 daemon 缺席 = 无此特性）。验证窗总长 =
    /// `Topoff.verificationTicks`（CellarCore 常量，UI 侧同源引用不重复编码）。
    public var sub80HealProbeActive: Bool?
    public var sub80HealProbeTicks: Int?
    /// 0.21.1 §2.2 域生效值（topoffprotection mclLimitValue 最近成功写入值——agent
    /// 实际跟随值；**仅 sub80 能力机填充**，26/旧 daemon 缺席 = 无此特性，
    /// decodeIfPresent wire 兼容先例）。App 读回行失配提示数据源：MCL 读回（系统
    /// 设置现值）≠ 域生效值 → 「系统设置 X% 已被 Cellar 目标 Y% 覆盖」提示——
    /// 域随写覆盖全区间后系统 MCL 被统一覆盖的显性化（方案 §0.3/§2.2）。
    /// fresh 重启首拍写前缺席（nil = 无提示——诚实缺席，幂等重写后填充）。
    public var sub80WrittenLimit: Int?
    /// 0.21.1 §1.1 门 c 振荡熔断抑制态（App 横幅「自动放电已暂停：检测到频繁
    /// 放电循环」数据源；decodeIfPresent wire 兼容先例）。true = 2h 滑窗内 ≥2 次
    /// autostart 放电完成 → 后续自动放电静默（手动放电不受影响）；解除 = 重启
    ///（内存态）或用户重新 opt-in。恒填（daemon 每回包从锁内运行态组装）。
    public var autoDischargeSuspended: Bool?
    /// 0.21.3 §1.3 UI-100 机制关闭检测（G3）：topoff 域连续 ≥2 拍覆写签名命中
    ///（suppressionConsecutive ≥ Topoff.suppressionThreshold——锁存）。true =
    /// 系统设置把充电上限设为 100% 关闭了原生限充机制，Cellar 正在自动恢复——
    /// App 通用页警示行 + doctor 检查 20 FAIL 臂数据源。**仅 sub80 能力机恒填**
    ///（26/旧 daemon 缺席 = 无此特性，decodeIfPresent wire 兼容先例）；解除 =
    /// 域读回一致清零（锁存期 daemon 对非违规 owned 拍也补采样读回——覆写源
    /// 停止后下一拍即解除，随轮询自然消失〔review P1 半死态根治〕）。
    public var sub80MechanismSuppressed: Bool?
    /// 0.21.3 §2.1 MCL 对账期望派生的两窗输入（shutdownExpectation 行 1/2）：
    /// fullOnce 临时放开窗是否在位（**0.23.1 起 daemon 核心态 `fullOnceWindowActive`**
    /// ——原 OrchestrationState 五字段随编排退役删除，窗位独立最小态迁出）。
    /// **modernBackendTerminal 门内恒填**（27 观测段；26/旧 daemon 缺席 = 无此
    /// 特性——App 对账循环 platformModern 门内天然不消费，decodeIfPresent
    /// wire 兼容先例）。
    public var fullOnceWindowActive: Bool?
    /// 同上——chargingDisabled 日程窗是否在位（scheduleState.lastAppliedEntryId
    /// 派生的显式字段——单一真相，勿由 App 侧再派生）。modernBackendTerminal
    /// 门内恒填。
    public var chargingDisabledWindowActive: Bool?
    /// 0.23.25 §2.3 charge-to-full 系统维护充满退让态（27 观测段识别——
    /// modernBackendTerminal 门内恒填）。true = 维护充满退让中（面板横幅 +
    /// App SuppressionRecovery 恢复门〔§2.4——退让期恢复写 max(target,80) 会
    /// 对抗维护充满，不派发〕数据源）；26/旧 daemon 缺席 = 无此特性
    ///（decodeIfPresent wire 兼容先例）。
    public var maintenanceFullChargeActive: Bool?
    /// 快照时刻（最近一次成功采样；未采样过为状态组装时刻）。
    public var timestamp: Date

    public init(
        version: String,
        mode: String,
        upperLimit: Int,
        hysteresis: Int,
        lastAction: String? = nil,
        lastPercent: Int? = nil,
        lastExternalConnected: Bool? = nil,
        lastChargingEnabled: Bool? = nil,
        action: OneShotAction? = nil,
        capabilities: [String]? = nil,
        autoDischargeEnabled: Bool? = nil,
        fan: FanStatus? = nil,
        calSchedEnabled: Bool? = nil,
        calSchedIntervalDays: Int? = nil,
        calSchedStartHour: Int? = nil,
        lastCalStart: Int? = nil,
        lastCalEnd: Int? = nil,
        lastCalOutcome: String? = nil,
        thermPauseCentiC: Int? = nil,
        thermHysteresisCentiC: Int? = nil,
        scheduleJson: String? = nil,
        scheduleActiveId: String? = nil,
        nativeLimit: NativeLimitStatus? = nil,
        orchestration: OrchestrationStatus? = nil,
        clamshellClosed: Bool? = nil,
        sub80State: Sub80State? = nil,
        sub80Hysteresis: Bool? = nil,
        chHysteresisEnabled: Bool? = nil,
        calibrationSuspected: Bool? = nil,
        sub80HealProbeActive: Bool? = nil,
        sub80HealProbeTicks: Int? = nil,
        sub80WrittenLimit: Int? = nil,
        autoDischargeSuspended: Bool? = nil,
        sub80MechanismSuppressed: Bool? = nil,
        fullOnceWindowActive: Bool? = nil,
        chargingDisabledWindowActive: Bool? = nil,
        maintenanceFullChargeActive: Bool? = nil,
        timestamp: Date = Date()
    ) {
        self.version = version
        self.mode = mode
        self.upperLimit = upperLimit
        self.hysteresis = hysteresis
        self.lastAction = lastAction
        self.lastPercent = lastPercent
        self.lastExternalConnected = lastExternalConnected
        self.lastChargingEnabled = lastChargingEnabled
        self.action = action
        self.capabilities = capabilities
        self.autoDischargeEnabled = autoDischargeEnabled
        self.fan = fan
        self.calSchedEnabled = calSchedEnabled
        self.calSchedIntervalDays = calSchedIntervalDays
        self.calSchedStartHour = calSchedStartHour
        self.lastCalStart = lastCalStart
        self.lastCalEnd = lastCalEnd
        self.lastCalOutcome = lastCalOutcome
        self.thermPauseCentiC = thermPauseCentiC
        self.thermHysteresisCentiC = thermHysteresisCentiC
        self.scheduleJson = scheduleJson
        self.scheduleActiveId = scheduleActiveId
        self.nativeLimit = nativeLimit
        self.orchestration = orchestration
        self.clamshellClosed = clamshellClosed
        self.sub80State = sub80State
        self.sub80Hysteresis = sub80Hysteresis
        self.chHysteresisEnabled = chHysteresisEnabled
        self.calibrationSuspected = calibrationSuspected
        self.sub80HealProbeActive = sub80HealProbeActive
        self.sub80HealProbeTicks = sub80HealProbeTicks
        self.sub80WrittenLimit = sub80WrittenLimit
        self.autoDischargeSuspended = autoDischargeSuspended
        self.sub80MechanismSuppressed = sub80MechanismSuppressed
        self.fullOnceWindowActive = fullOnceWindowActive
        self.chargingDisabledWindowActive = chargingDisabledWindowActive
        self.maintenanceFullChargeActive = maintenanceFullChargeActive
        self.timestamp = timestamp
    }
}

/// Phase 5 v1.7 原生限充状态载荷（DaemonStatus.nativeLimit 可选字段；旧 daemon
/// 回包缺席 → nil，App 提示升级，照 fan: FanStatus? 先例，方案 §3.2）。
///
/// 三态钉死（wire 形态被场景 原生-16/17 与 M2 原生-23..24 钉死，映射纯函数
/// `NativeChargeLimit.wireStatus`）：
/// - 字段缺席（DaemonStatus.nativeLimit == nil）= 旧 daemon（App 弹升级提示）；
/// - known=false = 检测器未知态 ⇒ 恒 active=false 且双 socLimit=nil；
/// - known=true ∧ active=false（无阻断策略）⇒ 恒双 socLimit=nil——App 无需猜测。
public struct NativeLimitStatus: Codable, Sendable, Equatable {
    /// false = 检测器故障（读取/解析失败，未知态）；与新 daemon「恒填」约定并存：
    /// 字段缺席 = 旧 daemon；字段在 + known=false = 检测器未知。
    public var known: Bool
    /// 原生限充激活（守卫口径 blockingPolicies 非空——不限 reason，物理执法事实）。
    public var active: Bool
    /// blockingPolicies 最小 soclimit（active=true 时填充——最先触发者；
    /// active=false 恒 nil）。
    public var socLimit: Int?
    /// 手动策略过滤口径（reason == "manualChargeLimit" 最小值，R2 P1——注记行/
    /// 冲突横幅消费；无手动策略或 active=false 恒 nil）。
    public var manualSocLimit: Int?

    public init(known: Bool, active: Bool, socLimit: Int?, manualSocLimit: Int?) {
        self.known = known
        self.active = active
        self.socLimit = socLimit
        self.manualSocLimit = manualSocLimit
    }
}

/// CLI 侧 XPC 调用失败矩阵（评审 E-3）：timeout/connectionFailed → "daemon 未安装或未运行"；
/// daemonError → 原文透传。
public enum DaemonClientError: Error, Equatable, Sendable {
    /// 5 秒无回包。
    case timeout
    /// 连接建立失败 / 对端连接无效（daemon 未运行即为此态）。
    case connectionFailed
    /// daemon 回包 ok=false（含 euid 鉴权拒绝与参数错误），原文随包带回。
    case daemonError(String)
}

/// raw XPC 协议（规格 §2）：请求键 cmd/upper/hysteresis；回包键 ok/status|error。
/// 不用 NSXPCConnection——euid 校验可直接用 `xpc_connection_get_euid`，
/// 同步回传对 CLI 天然友好（评审 E-4：reply_sync 无超时参数，客户端自行信号量限时）。
public enum DaemonXPC {
    public static let machServiceName = "com.cellar.daemon"
    // 版本史纪律段（0.23.17 起显式化——此前 App-only 批随版本矩阵同步 bump 的
    // 隐式惯例由此反转为明文规则）：daemonVersion 常量只在 **daemon 行为/协议变更**
    // 时 bump；App-only 批只 bump App marketing 版本（Info.plist CFBundle* / 打包
    // 脚本 VERSION），常量不动 → stale 门（version ≠ 常量即拦）保持绿，升级免重装。
    // doctor 检查 10 同步方向修正（App 超前 = PASS）。CLI 侧 Cellar.swift 版本
    // 字面量随 daemonVersion 同步（同为协议版本口径），App-only 批同样不动。
    // install 后与 getStatus 的 version 核对（评审 F-3）；与 App/CLI 版本串一致
    // ——daemon 行为有变更必须 bump（WP2' 扩 dischargeToLimit 协议 + ActionState
    // 扩展 + capabilities 字段，行为变更第三次破例）：0.3.0 已发布于 WP2 面板卸载
    // 重装验证，本包为 0.3.1（发布归宿 0.3.1-alpha，防版本回退）。
    // WP1（0.4.0-alpha）：常规执法路径介入充电侧温度守卫 + 放电恢复路径传温，
    // 行为变更第四次破例 bump（doctor 版本矩阵三方一致）。
    // Phase 5 v1.1（0.5.0-alpha）：新增 setFan 命令 + DaemonStatus.fan 字段
    // （风扇智能降温，行为变更第五次破例 bump——install 后 getStatus 版本核对
    // 同置，防 CLI 对 stale daemon）。
    // 0.5.1-alpha（2026-09-04 热修）：风扇键写后回读锁存延迟（≤100ms 量级）导致
    // 能力误判——verifyFanKey 改锁存重试阶梯（行为修复，第六次破例 bump）。
    // 0.6.0-alpha（2026-09-04）：纯 App/UI 层打磨批（页脚 + 设置窗高度），协议
    // 零变更——随版本矩阵同步 bump（doctor 三方一致纪律）。
    // 0.6.1-alpha（2026-09-04）：设置窗分节视觉打磨，协议零变更（同上纪律）。
    // 0.7.0-alpha（2026-09-04）：实时仪表板主窗口（App 层新增，协议零变更——
    // 随版本矩阵同步 bump，doctor 三方一致纪律）。
    // 0.8.0-alpha（2026-09-05）：统计面板（App 侧 SQLite 本地采样，协议零变更——
    // 同上纪律）。
    // 0.9.0-alpha（2026-09-04）：校准调度批——新增 setCalibrationSchedule 命令 +
    // DaemonStatus calSched 三键（恒填）与 lastCal 三键（上次校准记录回读），
    // 行为变更第七次破例 bump（install 后 getStatus 版本核对，防 CLI/App 对
    // stale daemon，UD-9）。
    // 0.10.0-alpha（2026-09-05）：Phase 5 v1.5 热保护完整化——新增 setThermal 命令
    // + DaemonStatus thermPauseCentiC/thermHysteresisCentiC 两键（恒填），行为变更
    // 第八次破例 bump（install 后 getStatus 版本核对，防 CLI/App 对 stale daemon，
    // UD-9；M4 发布批补 Info.plist/package-release.sh 两方）。
    // 0.11.0-alpha（2026-09-05）：Phase 5 v1.6 自动化批 M2（daemon 日程引擎）——
    // 新增 setChargeSchedule 命令 + **首个字符串键** scheduleJson（UD-6，数组配置
    // 不可 UINT64 表达；validateRequest 白名单 STRING 类型 + ≤8192 字节）+
    // DaemonStatus scheduleJson/scheduleActiveId 两键（前者恒填——新 daemon 恒非
    // nil，nil = 旧 daemon 门控），行为变更第九次破例 bump（install 后 getStatus
    // 版本核对，防 CLI/App 对 stale daemon，UD-9；M4 发布批补 Info.plist/
    // package-release.sh 两方）。
    // 0.23.1-alpha（2026-10-06）：编排退役批——编排链决策族/断言链/pending 消费面
    // 全批退役（daemon 域承载单通道收敛，模型 v2 实证）；wire 零 schema 变化
    //（orchestration 载荷照填 enabled=false、setOrchestration/reportOrchestration
    // 命令族与键保留、capabilityOrchestration 照报作 27 平台判别标记）——协议
    // 零变更，随版本矩阵同步 bump（doctor 三方一致纪律）。
    // 0.23.2-alpha（2026-10-07）：充满自动恢复与校准 27 适配批——fullOnce 窗自动
    // 恢复（充到 100 ~1.5min 自动回落 + 4h 超时兜底）+ 校准 27 能力解禁（CHIE 可写
    // 臂追加 calibration——守卫随批平台判别绕过）；wire 零 schema 变化（能力串追加
    // 为上报值变化非键变化）。
    // 0.23.3-alpha（2026-10-07）：Sparkle 更新批——App 更新链迁 Sparkle 2（EdDSA
    // 验包）+ suppression 恢复臂校准守卫（shouldAttempt 增 calibrationActive）+
    // 校准 chargeFull stay 域读回保活（回读门）；wire 零 schema 变化（daemon 侧
    // 仅回读保活硬化，协议键组零增删）。
    // 0.23.4-alpha（2026-10-09）：容量卡横轴分档步长（0.18.1 写死 1 天步长随数据积累标签溢出致重叠；Charts 显式 stride 无自动取舍——实证 docs/plans/phase7-0.23.4 §0）。
    // 0.23.5-alpha（2026-10-14）：CHIE 残留巡检横幅生命周期修复三件套（巡检命中 selfheal 终态锁存 + 27 观测段 lastAction 每拍重构拆透传冻结 + 通知/绿色轻提示语义分级——docs/plans/phase7-0.23.5 §0）；wire 零 schema 变化（lastAction 新字面量 = 上报值变化非键变化）。
    // 0.23.6-alpha（2026-11-08）：B1 收口批——27 校准终态观察镜像臂（lastCal 补写路径修复）+ 主窗 AlertBanner 两挂点 + 通知接线自标定迁移/NotificationService 单例化 + SECURITY.md 写面改如实；wire 零 schema 变化（lastCal 三键既有可选字段恒填，无新键无新字面量）。
    // 0.23.7-alpha（2026-11-08）：B2 UX 反馈闭环批——卸载/日程删除两步确认 + runControl 单槽排队 + staleDaemon 文案指位 + 数字一致性 + 横幅挂点扩挂/位置统一（**零 daemon 改动**——升级 App 无需重装守护进程）；wire 零 schema 变化（XPC 协议零触及）。
    // 0.23.8-alpha（2026-11-08）：B3 性能批——统计页 hover 下沉 + CellarTheme 手写 Equatable/resolve 缓存 + 面板小屏滚动 + NumberFormatter 缓存 + R6 四门钉注释（**零 daemon 逻辑改动**——升级 App 无需重装守护进程）；wire 零 schema 变化（XPC 协议零触及）。
    // 0.23.9-alpha（2026-11-08）：面板塌缩真机回归修复——onGeometryChange 实测内容自然高（MenuBarExtra .window 开窗按理想尺寸，ScrollView 不报告理想高致 0.23.8 塌缩成细条）；**零 daemon 逻辑改动**；wire 零 schema 变化。
    // 0.23.10-alpha（2026-11-08）：B4 核心逻辑补强——校准 hold→discharge 推进失败收口（advance 判定短路 deadline 兜底不可达 → advanceFailures ≥3 abort，字面量复用 calibration:timeout）+ 巡检 selfheal 锁存判空（单槽互踩收口）；**daemon 逻辑变更——升级需重装守护进程**；wire 零 schema 变化（lastAction 零新字面量）。
    // 0.23.11-alpha（2026-11-09）：B5 安全纵深——固定名临时文件 O_EXCL 纵深加固（root 域五 store）+ XPC 鉴权失败限流全局化（可见性，对外行为零变化）+ getStatus nativeLimit TTL 缓存（1Hz 读盘消除）+ daemon.log 自写统一 root:admin 0640（双路线对齐 + world-readable 收敛）+ CLI install 源路径去 CWD 化（sudo cellar install 提权面修复）；**daemon + CLI 逻辑变更——升级需重装守护进程**；wire 零 schema 变化。
    // 0.23.12-alpha（2026-11-09）：B5-5 热修——仓库根推导 walk-up 找 Package.swift 标记（三级硬编码上溯对 SwiftPM 新布局 .build/out/Products 少算层级，真机实证）；daemon 本体逻辑零变化（helperSourceRoot 仅 CLI 消费），但 0.23.11 的 B5 daemon 变更随本次重装一并落地（0.23.11 安装被本 bug 挡下）→ **升级仍需重装守护进程**；wire 零 schema 变化。
    // 0.23.13-alpha（2026-11-09）：B6 XPC 客户端身份钉扎——变更命令门升级「euid==0 ∨（admin 组 ∧ 代码身份钉扎命中）」（App-route 下 daemon 从自身可执行路径自锚 App bundle + 消息绑定 SecCode 取证：路径精确相等承重墙 + 标识符 + 有效签名；CLI-route 无锚诚实降级维持 admin 门）+ App hardened runtime（堵注入钉扎宿主）+ getStatus 鉴权面零触及；**daemon + CLI 逻辑变更——升级需重装守护进程**；wire 零 schema 变化（钉扎为连接/鉴权层，命令集零新增）。
    // 0.23.14-alpha（2026-11-09）：0.23.13 真机回归热修——0.23.13 启用的 App hardened runtime 的库验证对「ad-hoc 主程序 + SPM 引入的 Sparkle.framework（官方签名不同 Team ID）」在 dyld 加载期直接拒绝（SIGABRT 秒死，崩溃报告 DYLD "different Team IDs" 实证）→ 回退 pbxproj 两行（R3 既定回滚路径）；钉扎-18 场景反转为缺席断言防再引入；daemon 本体逻辑零变化，但 ≤0.23.12 升级路径仍随本次重装首次落地 B5/B6 daemon 变更 → **升级需重装守护进程**；wire 零 schema 变化。
    // 0.23.16-alpha（2026-11-09）：B8 菜单栏图标快捷预设批——MenuBarExtra `.window` 场景整体退役 → AppKit NSStatusItem + NSPopover 迁移（图标右键快捷预设菜单 60/70/75/80/90/100 + 打开面板 + 退出；NSStatusItem 强引用单例宿主 + 左右键分流 + LimitPolicy 预检 → applyLimits 全链）+ StatusController 单例化 + B8-2 percent 补遗（PowerFlowDiagramNodes batteryPercentText 手拼残留收口）；**零 daemon 变更（App-only 批）；但本批随版本矩阵 bump 了 daemonVersion 常量 → stale 门因此要求升级后重装守护进程方可下发控制指令（真机实证 0.23.16 App 对 0.23.15 daemon 变更命令被拦）——0.23.17 起纪律修正：App-only 批不再 bump 常量**；wire 零 schema 变化。
    // 0.23.15-alpha（2026-11-09）：B7 打磨无障碍批——a11y 标签全缺口收口（删除钮/滑杆九根/Stepper 两根标签 + 选中态 trait 三处 + 四曲线卡 a11y 值）+ WCAG AA 对比度钉表（tertiaryText 四主题实色化 + amberLight secondaryText + 警示横幅字色双口径）+ 字面量/单位格式统一（百分号 NumberFormatter 通路/单位 dashboard.unit.* key/°C 带空格统一/「--」占位换 common.nodata）+ 钉扎行落盘（resolveClientAnchor 三分支 persistLog + .notice——B6 冒烟缺憾闭环）+ 两登记警告清理（Theme.swift cacheLock nonisolated(unsafe) / FullChargeAutoRestoreDomain startAt）；**daemon 逻辑变更（B7-4 锚点解析落盘）——升级需重装守护进程**；wire 零 schema 变化。
    // 0.23.25-alpha（2026-11-16）：charge-to-full 系统维护充满感知与退让批——macOS 27 powerd 维护充满（电池约 21 天未充满 ∧ 插电 → Charge To Full override → SOC limit 政策被系统有意挂起 → 物理充满 100%，缠斗赢不了）改为配合让位：Darwin 通知 chargingtofulloverride 快路径（全库首个 CFNotificationCenter 先例）+ 行为指纹保底（读回 100 ∧ 充电 ∧ 超限 3 拍 ≤90s）→ 三臂退让（strike/轻量重申/域随写暂停）+ 退出边沿显式重申写 target（B6）；wire **追加可选字段 maintenanceFullChargeActive**（decodeIfPresent 兼容——B3 仅追加）；App SuppressionRecovery.shouldAttempt 增 maintenanceActive 守卫（退让期恢复写 80 对抗维护充满——§2.4）；校准调度 default 30→14 天（维护充满防复发——§2.5）；**daemon 逻辑变更——升级需重装守护进程**。
    // 0.23.26-alpha（2026-12-08）：维护充满感知修正批——0.23.25 感知首次真机事件验收未过：域不被覆写（读回 == 写入）、通知仅 0→1 上升沿 post 一次且 DarkWake 内回调未触发，指纹首条件「读回 == 100」对真实事件不可达，实际由 ≥95% 才进的校准识别兜底（横幅语义错位）→ 判定按 12-07 真机轨迹重写：行为指纹主路径（域签名一致 ∧ 外接 ∧ 充电 ∧ 电量 > max(target, 80) + 2 连续 10 拍）+ 通知快路径（两通道共用进入配额 3 次/24 h——Darwin 通知无按名 ACL、任何本地进程可伪造）；退让态逐拍证据三态、连续 2 拍 clear 退出（AC 口 1 拍抖动不误退）+ 外接超时 2h 强退（只计外接时长，清醒时钟）；校准识别让位（两横幅不再并存）；心跳看门狗改清醒时钟（合盖睡眠不再误判停摆自杀重启）；daemon.log 行首时间戳；wire **零 schema 变化**（maintenanceFullChargeActive 字段语义修正：系统维护充满在位）；**daemon 逻辑变更——升级需重装守护进程**。
    // 0.23.27-alpha（2026-12-26）：深审第一批静默失效修复批——P1-1 policy.json 风扇三字段（温度源/cpuSkin 阈值/滞回）持久化回流漏传实参（daemon 重启/SIGHUP 静默退回电池温控并回写落盘）+ P2-5 policy.json 载入四态分流（文件在却载不进 error 级 + daemon.log 落盘，不再与「首次运行缺失」共用 info）+ P2-6 非有限转速（NaN/±Inf）在解码器收口（消费点运行时 trap 根治）+ P2-7 CPU 表面温度探测三态化（传输类故障不下结论、有界重试 ≤3；false 结论随 SMC 客户端换代复核一次）+ P2-8 能力不可用的扇不再每 10s 重探 facts（零 SMC 流量、零重复报错）+ P2-9 策略持久化失败落 daemon.log 并明示「重启回落旧值」后果 + P2-11 CellarCoreCheck 场景总数地板（防域 runner 静默丢失仍 exit 0）；**daemon 逻辑变更——升级需重装守护进程**；wire 零 schema 变化。
    // 0.23.28-alpha（2026-12-26）：深审第二批——P1-3 睡眠通知确认超时修复（电源通知独占线程，不再与 tick 共用主 RunLoop；sleepNow 转串行队列，回调有界等待 1 s 后必放行恰一次——放行前不取主锁、不做 SMC I/O；唤醒拍同队列派发；daemon.log 新增注册自检 / 睡眠通知 / 睡眠工作完成 / 唤醒通知 / 跨睡眠观测诊断行）+ 新发现 Md=3 缺陷（GA 固件风扇停转态 FnMd=3 被当崩溃残留：残留判读收窄为仅 daemon 写入的 0x01，0x03 停转态与未知值不写；doctor 停转态 PASS「系统停转态——低温静息」，未知值不再承诺「重启可清理」）；**daemon 逻辑变更——升级需重装守护进程**；wire 零 schema 变化。
    // 0.23.29-alpha（2026-12-27）：电源通知钩子初始化顺序修复——main.swift 是顶层代码文件，声明在 CFRunLoopRun() 之后的 7 个全局永不初始化（消息类型常量为 0，电源回调忽略一切消息；维护充满通知名为空），现全部上移到第一条顶层语句之前；新增启动自检 runStartupWiringSelfCheck；**daemon 行为变更——升级需重装守护进程；wire 零 schema 变化**。
    // 0.23.30-alpha（2026-12-28）：深审第三批——P1-2 macOS 27 充电热保护接线批（限充域通道「热钳」：电池到达暂停阈值 ∧ 外接 ∧ 电量低于目标时把域上限钳到当前电量、冷却到恢复点以下恢复目标；此前 27 上 ThermalGuard 三处调用点因无控制后端全不可达、限充域通道无温度输入——充电热暂停在 27 上从未生效；覆盖常规限充 / 充满一次窗 / 校准充电相 / 放电与校准终态回充 / 通道降级期；系统维护充满 / 校准让位期与 chargingDisabled 窗不介入；App 对账补偿臂在热暂停期间静默（否则 30 s 内顶掉钳值）；27 睡眠「无控制后端」日志 error → info；isTempPauseAction 为既有字段派生，无新键无新字面量）；**daemon + App 逻辑变更——升级需重装守护进程**；wire 零 schema 变化。
    public static let daemonVersion = "0.23.30-alpha"
    /// discharge 能力字面量（App/daemon 同源引用，§2.1）：daemon 启动探测通过
    /// （backend == "tahoe" ∧ CHIE getKeyInfo 在位，评审 P1-1 fail-closed）时置于
    /// `DaemonStatus.capabilities`。App 两态文案：nil = 需升级守护进程（面板卸载
    /// 重装）；[] = 当前机型不支持放电。
    public static let capabilityDischarge = "discharge"
    /// WP2' 自动放电能力字面量（与 discharge 同批上报——自动放电是策略能力非硬件
    /// 能力；App 按三态显隐开关：nil = 需升级 / 缺席 = 不支持 / 含 = 可用）。
    public static let capabilityAutoDischarge = "autoDischarge"
    /// WP3 校准能力字面量（与 discharge 同批上报——校准为纯软件能力，强度依赖
    /// 放电能力探测（tahoe ∧ CHIE 在位）；App 按能力显隐校准区，XPC 侧纵深防御）。
    public static let capabilityCalibration = "calibration"
    /// v0.19.20 编排能力字面量（0.19.10 WP-A 的 27 终态上报从 [] 扩展而来——
    /// noBackendTerminalDisposition 置值）：编排是 27 唯一执法路径；App 按能力
    /// 显隐通用页编排节 + fullOnce 按钮连带禁用（WP-5）。
    public static let capabilityOrchestration = "orchestration"
    /// 0.20 M1a sub80 能力字面量（WP2 <80% 限充通道；方案 §2.1 矩阵——27 终态即报
    /// 无条件，域存在性不作上报条件（R2-P2：防干净机器域未创建的假阴性隐藏功能）；
    /// 26 及更早平台不上报）。App 消费：滑杆下放 60–100 + 实验性徽章显隐；真实
    /// 可用性由 M1b 行为验证/降级兜底。
    public static let capabilitySub80 = "sub80"

    // MARK: - 线格式键与常量

    public static let cmdKey = "cmd"
    public static let upperKey = "upper"
    public static let hysteresisKey = "hysteresis"
    /// WP2' 自动放电键（UINT64，0/1；缺席 = 保持现值——旧 daemon/CLI 天然兼容）。
    public static let autoKey = "auto"
    /// Phase 5 v1.8 MagSafe LED 模式键（UINT64，0/1/3/4 白名单；缺席仅限非
    /// setMagSafeLed 命令——值域校验由 XPCServer 臂负责，照 auto 同纪律）。
    public static let magSafeLedModeKey = "magSafeLedMode"
    public static let okKey = "ok"
    public static let statusKey = "status"
    public static let errorKey = "error"

    /// cmd 最大长度（字节；命令集为 ASCII，字节数即字符数）。
    public static let maxCommandLength = 32
    /// 客户端回包等待上限（秒）。
    public static let replyTimeoutSeconds: TimeInterval = 5

    #if canImport(XPC)
    // MARK: - 请求/回包构造与校验（服务端与客户端共用）

    /// 构造请求字典（⚠️ Swift 的 ARC 自动管理 xpc 对象引用计数——调用方不得手动
    /// xpc_retain/xpc_release，否则双重释放崩溃）。auto/fan/calSched/thermal/schedule
    /// 缺省 = 不发键（daemon 缺席保持语义，照 auto 键先例；Wire 内 nil 字段亦不发键）。
    /// Phase 5 v1.6：schedule 为**首个字符串键**（xpc_dictionary_set_string，UD-6
    /// ——数组配置不可 UINT64 表达）。
    public static func makeMessage(
        cmd: String, upper: UInt64, hysteresis: UInt64, auto: UInt64? = nil,
        fan: FanWire? = nil, calSched: CalibrationScheduleWire? = nil,
        thermal: ThermalWire? = nil, schedule: ChargeScheduleWire? = nil,
        magSafeLedMode: UInt64? = nil, orchestrationEnabled: UInt64? = nil,
        orchestrationReport: OrchestrationReportWire? = nil,
        chHysteresisEnabled: UInt64? = nil
    ) -> xpc_object_t {
        let message = xpc_dictionary_create(nil, nil, 0)
        xpc_dictionary_set_string(message, cmdKey, cmd)
        xpc_dictionary_set_uint64(message, upperKey, upper)
        xpc_dictionary_set_uint64(message, hysteresisKey, hysteresis)
        if let auto {
            xpc_dictionary_set_uint64(message, autoKey, auto)
        }
        if let magSafeLedMode {
            xpc_dictionary_set_uint64(message, magSafeLedModeKey, magSafeLedMode)
        }
        if let fan {
            if let enabled = fan.enabled { xpc_dictionary_set_uint64(message, FanWireKeys.enabled, enabled) }
            if let strategy = fan.strategy { xpc_dictionary_set_uint64(message, FanWireKeys.strategy, strategy) }
            if let threshold = fan.threshold { xpc_dictionary_set_uint64(message, FanWireKeys.threshold, threshold) }
            if let hysteresis = fan.hysteresis { xpc_dictionary_set_uint64(message, FanWireKeys.hysteresis, hysteresis) }
            if let speed = fan.speed { xpc_dictionary_set_uint64(message, FanWireKeys.speed, speed) }
            if let stage2 = fan.stage2 { xpc_dictionary_set_uint64(message, FanWireKeys.stage2, stage2) }
            if let stage2Rise = fan.stage2Rise { xpc_dictionary_set_uint64(message, FanWireKeys.stage2Rise, stage2Rise) }
            // v1.11 T3 温度源三键（全 UINT64——fanSource 数值映射 0=battery/1=cpuSkin）。
            if let source = fan.source { xpc_dictionary_set_uint64(message, FanWireKeys.source, source) }
            if let cpuThreshold = fan.cpuThreshold { xpc_dictionary_set_uint64(message, FanWireKeys.cpuThreshold, cpuThreshold) }
            if let cpuHysteresis = fan.cpuHysteresis { xpc_dictionary_set_uint64(message, FanWireKeys.cpuHysteresis, cpuHysteresis) }
        }
        if let calSched {
            if let enabled = calSched.enabled { xpc_dictionary_set_uint64(message, CalibrationScheduleWireKeys.enabled, enabled) }
            if let intervalDays = calSched.intervalDays { xpc_dictionary_set_uint64(message, CalibrationScheduleWireKeys.intervalDays, intervalDays) }
            if let startHour = calSched.startHour { xpc_dictionary_set_uint64(message, CalibrationScheduleWireKeys.startHour, startHour) }
        }
        if let thermal {
            if let pause = thermal.pause { xpc_dictionary_set_uint64(message, ThermalWireKeys.pause, pause) }
            if let hysteresis = thermal.hysteresis { xpc_dictionary_set_uint64(message, ThermalWireKeys.hysteresis, hysteresis) }
        }
        if let json = schedule?.scheduleJson {
            xpc_dictionary_set_string(message, ChargeScheduleWireKeys.scheduleJson, json)
        }
        // v0.19.20 编排键组：开关单 UINT64 键 + 回报三键（detail 仅非 nil 时发——
        // ok=true 缺席即「无详情」语义）。
        if let orchestrationEnabled {
            xpc_dictionary_set_uint64(message, OrchestrationWireKeys.enabled, orchestrationEnabled)
        }
        if let report = orchestrationReport {
            if let token = report.token {
                xpc_dictionary_set_string(message, OrchestrationWireKeys.token, token)
            }
            if let ok = report.ok {
                xpc_dictionary_set_uint64(message, OrchestrationWireKeys.ok, ok)
            }
            if let detail = report.detail {
                xpc_dictionary_set_string(message, OrchestrationWireKeys.detail, detail)
            }
        }
        // 0.21.0 §2.4 迟滞开关单键（UINT64 0/1——照编排开关同键型同纪律）。
        if let chHysteresisEnabled {
            xpc_dictionary_set_uint64(message, CHHysteresisWireKeys.enabled, chHysteresisEnabled)
        }
        return message
    }

    /// 请求结构校验（评审 A-4/P0）：xpc_get_type 白名单——cmd 必须为 STRING 且 ≤32 字节、
    /// upper/hysteresis 若出现必须为 UINT64；缺 cmd / 类型混淆 / 超长 → nil
    /// （调用方回错误包，不崩溃）。upper/hysteresis 缺席按 0 处理；auto 缺席 → nil
    /// （值域校验（0/1）由 XPCServer 臂负责——与 upper/hysteresis 同纪律）。
    /// Phase 5 v1.1：setFan 七键（fanEnabled/fanStrategy/fanThreshold/fanHysteresis/
    /// fanSpeed/fanStage2/fanStage2Rise）+ v1.11 T3 三键（fanSource/fanCpuThreshold/
    /// fanCpuHysteresis）全 UINT64 白名单——任一出现但类型混淆
    /// → 整包拒绝；全部缺席 → fan == nil（非 setFan 命令天然兼容）。值域校验
    /// （validFan*）由 XPCServer 臂负责（与 auto 同纪律）。
    /// Phase 5 v1.4：setCalibrationSchedule 三键（calSchedEnabled/calSchedIntervalDays/
    /// calSchedStartHour）同款 UINT64 白名单 + anyKeyPresent 判定；值域校验（valid*）
    /// 由 XPCServer 臂负责。
    /// Phase 5 v1.5：setThermal 两键（thermPauseCentiC/thermHysteresisCentiC）同款
    /// UINT64 白名单 + anyThermalKeyPresent 判定；值域校验（validTherm*）由
    /// XPCServer 臂负责。
    /// Phase 5 v1.6：setChargeSchedule 单字符串键（scheduleJson）白名单——出现即
    /// 必须 STRING（UINT64/BOOL 混入 → 整包拒绝）∧ 字节长度 ≤8192（R-3 输入面
    /// 收口，与 XPCServer 臂/setChargeScheduleConfig 同源）；
    /// anyScheduleKeyPresent 判定；JSON/validated 两级校验由 core.setChargeScheduleConfig
    /// 负责（三级 = 长度/JSON/validated，无第四级 UTF-8——R1 P2-1）。
    public static func validateRequest(
        _ msg: xpc_object_t
    ) -> (cmd: String, upper: UInt64, hysteresis: UInt64, auto: UInt64?, fan: FanWire?,
          calSched: CalibrationScheduleWire?, thermal: ThermalWire?,
          schedule: ChargeScheduleWire?, magSafeLedMode: UInt64?,
          orchestrationEnabled: UInt64?, orchestrationReport: OrchestrationReportWire?,
          chHysteresisEnabled: UInt64?)? {
        // Swift 导入下 xpc_object_t 为非可选；nil 不可能传入，仅需类型判定。
        guard xpc_get_type(msg) == XPC_TYPE_DICTIONARY else { return nil }

        guard let cmdValue = xpc_dictionary_get_value(msg, cmdKey) else { return nil }
        guard xpc_get_type(cmdValue) == XPC_TYPE_STRING else { return nil }
        let cmdLength = xpc_string_get_length(cmdValue)
        guard cmdLength > 0, cmdLength <= maxCommandLength else { return nil }
        guard let cmdPointer = xpc_dictionary_get_string(msg, cmdKey) else { return nil }

        var upper: UInt64 = 0
        var hysteresis: UInt64 = 0
        if let value = xpc_dictionary_get_value(msg, upperKey) {
            guard xpc_get_type(value) == XPC_TYPE_UINT64 else { return nil }
            upper = xpc_dictionary_get_uint64(msg, upperKey)
        }
        if let value = xpc_dictionary_get_value(msg, hysteresisKey) {
            guard xpc_get_type(value) == XPC_TYPE_UINT64 else { return nil }
            hysteresis = xpc_dictionary_get_uint64(msg, hysteresisKey)
        }
        var auto: UInt64?
        if let value = xpc_dictionary_get_value(msg, autoKey) {
            guard xpc_get_type(value) == XPC_TYPE_UINT64 else { return nil }
            auto = xpc_dictionary_get_uint64(msg, autoKey)
        }
        // 风扇十键（v1.11 T3 +3：fanSource/fanCpuThreshold/fanCpuHysteresis）：出现
        // 即必须 UINT64（STRING/BOOL 混入 → 整包拒绝）；缺席保持 nil。
        var fan = FanWire()
        for (key, kind) in [
            (FanWireKeys.enabled, \FanWire.enabled),
            (FanWireKeys.strategy, \FanWire.strategy),
            (FanWireKeys.threshold, \FanWire.threshold),
            (FanWireKeys.hysteresis, \FanWire.hysteresis),
            (FanWireKeys.speed, \FanWire.speed),
            (FanWireKeys.stage2, \FanWire.stage2),
            (FanWireKeys.stage2Rise, \FanWire.stage2Rise),
            (FanWireKeys.source, \FanWire.source),
            (FanWireKeys.cpuThreshold, \FanWire.cpuThreshold),
            (FanWireKeys.cpuHysteresis, \FanWire.cpuHysteresis),
        ] {
            if let value = xpc_dictionary_get_value(msg, key) {
                guard xpc_get_type(value) == XPC_TYPE_UINT64 else { return nil }
                fan[keyPath: kind] = xpc_dictionary_get_uint64(msg, key)
            }
        }
        let anyFanKeyPresent = fan.enabled != nil || fan.strategy != nil || fan.threshold != nil
            || fan.hysteresis != nil || fan.speed != nil || fan.stage2 != nil || fan.stage2Rise != nil
            || fan.source != nil || fan.cpuThreshold != nil || fan.cpuHysteresis != nil
        // 校准调度三键：出现即必须 UINT64（类型混淆 → 整包拒绝）；缺席保持 nil。
        var calSched = CalibrationScheduleWire()
        for (key, kind) in [
            (CalibrationScheduleWireKeys.enabled, \CalibrationScheduleWire.enabled),
            (CalibrationScheduleWireKeys.intervalDays, \CalibrationScheduleWire.intervalDays),
            (CalibrationScheduleWireKeys.startHour, \CalibrationScheduleWire.startHour),
        ] {
            if let value = xpc_dictionary_get_value(msg, key) {
                guard xpc_get_type(value) == XPC_TYPE_UINT64 else { return nil }
                calSched[keyPath: kind] = xpc_dictionary_get_uint64(msg, key)
            }
        }
        let anyCalSchedKeyPresent = calSched.enabled != nil
            || calSched.intervalDays != nil || calSched.startHour != nil
        // 热暂停两键：出现即必须 UINT64（类型混淆 → 整包拒绝）；缺席保持 nil。
        var thermal = ThermalWire()
        for (key, kind) in [
            (ThermalWireKeys.pause, \ThermalWire.pause),
            (ThermalWireKeys.hysteresis, \ThermalWire.hysteresis),
        ] {
            if let value = xpc_dictionary_get_value(msg, key) {
                guard xpc_get_type(value) == XPC_TYPE_UINT64 else { return nil }
                thermal[keyPath: kind] = xpc_dictionary_get_uint64(msg, key)
            }
        }
        let anyThermalKeyPresent = thermal.pause != nil || thermal.hysteresis != nil
        // 充电日程字符串键：出现即必须 STRING ∧ ≤8192 字节（类型混淆/超长 → 整包
        // 拒绝）；缺席保持 nil（既有命令天然兼容）。
        var scheduleJson: String?
        if let value = xpc_dictionary_get_value(msg, ChargeScheduleWireKeys.scheduleJson) {
            guard xpc_get_type(value) == XPC_TYPE_STRING else { return nil }
            guard xpc_string_get_length(value) <= ChargeScheduleWireKeys.maxJsonLength else { return nil }
            guard let pointer = xpc_dictionary_get_string(msg, ChargeScheduleWireKeys.scheduleJson) else { return nil }
            scheduleJson = String(cString: pointer)
        }
        let anyScheduleKeyPresent = scheduleJson != nil
        // Phase 5 v1.8 MagSafe LED 模式键：出现即必须 UINT64（类型混淆 → 整包拒绝）；
        // 值域校验（0/1/3/4 白名单）由 XPCServer 臂负责（照 auto 同纪律）。
        var magSafeLedMode: UInt64?
        if let value = xpc_dictionary_get_value(msg, magSafeLedModeKey) {
            guard xpc_get_type(value) == XPC_TYPE_UINT64 else { return nil }
            magSafeLedMode = xpc_dictionary_get_uint64(msg, magSafeLedModeKey)
        }
        // v0.19.20 编排开关单键：出现即必须 UINT64（值域 0/1 白名单由 XPCServer
        // 臂复核——照 auto 同纪律）。
        var orchestrationEnabled: UInt64?
        if let value = xpc_dictionary_get_value(msg, OrchestrationWireKeys.enabled) {
            guard xpc_get_type(value) == XPC_TYPE_UINT64 else { return nil }
            orchestrationEnabled = xpc_dictionary_get_uint64(msg, OrchestrationWireKeys.enabled)
        }
        // v0.19.20 回报三键：token/detail 出现即必须 STRING 且 ≤64/≤8192 字节、
        // ok 出现即必须 UINT64（类型混淆/超长 → 整包拒绝，照 scheduleJson 同纪律）；
        // 全部缺席 → nil（既有命令天然兼容）。
        var report = OrchestrationReportWire()
        if let value = xpc_dictionary_get_value(msg, OrchestrationWireKeys.token) {
            guard xpc_get_type(value) == XPC_TYPE_STRING else { return nil }
            guard xpc_string_get_length(value) <= OrchestrationWireKeys.maxTokenLength else { return nil }
            guard let pointer = xpc_dictionary_get_string(msg, OrchestrationWireKeys.token) else { return nil }
            report.token = String(cString: pointer)
        }
        if let value = xpc_dictionary_get_value(msg, OrchestrationWireKeys.ok) {
            guard xpc_get_type(value) == XPC_TYPE_UINT64 else { return nil }
            report.ok = xpc_dictionary_get_uint64(msg, OrchestrationWireKeys.ok)
        }
        if let value = xpc_dictionary_get_value(msg, OrchestrationWireKeys.detail) {
            guard xpc_get_type(value) == XPC_TYPE_STRING else { return nil }
            guard xpc_string_get_length(value) <= OrchestrationWireKeys.maxDetailLength else { return nil }
            guard let pointer = xpc_dictionary_get_string(msg, OrchestrationWireKeys.detail) else { return nil }
            report.detail = String(cString: pointer)
        }
        let anyOrchestrationKeyPresent = report.token != nil || report.ok != nil || report.detail != nil
        // 0.21.0 §2.4 迟滞开关键：出现即必须 UINT64（类型混淆 → 整包拒绝）；值域
        // 0/1 白名单由 XPCServer 臂复核（照编排开关同纪律）。
        var chHysteresisEnabled: UInt64?
        if let value = xpc_dictionary_get_value(msg, CHHysteresisWireKeys.enabled) {
            guard xpc_get_type(value) == XPC_TYPE_UINT64 else { return nil }
            chHysteresisEnabled = xpc_dictionary_get_uint64(msg, CHHysteresisWireKeys.enabled)
        }
        return (cmd: String(cString: cmdPointer), upper: upper, hysteresis: hysteresis,
                auto: auto, fan: anyFanKeyPresent ? fan : nil,
                calSched: anyCalSchedKeyPresent ? calSched : nil,
                thermal: anyThermalKeyPresent ? thermal : nil,
                schedule: anyScheduleKeyPresent ? ChargeScheduleWire(scheduleJson: scheduleJson) : nil,
                magSafeLedMode: magSafeLedMode,
                orchestrationEnabled: orchestrationEnabled,
                orchestrationReport: anyOrchestrationKeyPresent ? report : nil,
                chHysteresisEnabled: chHysteresisEnabled)
    }

    /// 成功回包：{"ok": true, "status": <statusJSON>}（ARC 管理生命周期，勿手动 release）。
    public static func okReply(_ statusJSON: String) -> xpc_object_t {
        let reply = xpc_dictionary_create(nil, nil, 0)
        xpc_dictionary_set_bool(reply, okKey, true)
        xpc_dictionary_set_string(reply, statusKey, statusJSON)
        return reply
    }

    /// 错误回包：{"ok": false, "error": <message>}（ARC 管理生命周期，勿手动 release）。
    public static func errorReply(_ message: String) -> xpc_object_t {
        let reply = xpc_dictionary_create(nil, nil, 0)
        xpc_dictionary_set_bool(reply, okKey, false)
        xpc_dictionary_set_string(reply, errorKey, message)
        return reply
    }

    /// 状态 → JSON 串（encode 失败（不可达）→ nil）。
    public static func encodeStatus(_ status: DaemonStatus) -> String? {
        guard let data = try? JSONEncoder().encode(status) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// JSON 串 → 状态（解码失败原样上抛；仅 daemon/CLI 配对使用，失败按 daemonError 呈现）。
    public static func decodeStatus(_ json: String) throws -> DaemonStatus {
        let data = Data(json.utf8)
        return try JSONDecoder().decode(DaemonStatus.self, from: data)
    }
    #endif
}

