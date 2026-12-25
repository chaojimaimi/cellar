import Foundation
import os

#if canImport(Darwin)
import Darwin
#endif

/// daemon 持久化策略（policy.json 的 Codable 形态）。
///
/// ⚠️ 安全面（评审 A-2/P0）：本类型是 60% 硬地板持久化回流的唯一入口——
/// 一切解码/载入路径必须经 `validated` 强校验，禁止绕过它直接构造。
public struct DaemonPolicy: Codable, Equatable, Sendable {
    /// 模式："active"（限充管理中）/ "disabled"（已停用：daemon 运行但不再执行策略，
    /// 控制键已恢复使能态）。语义校验在 `validated`，类型保持 String（JSON 原样承载）。
    public var mode: String
    /// 充电上限（60...100，复用 LimitPolicy 硬地板）。
    public var upperLimit: Int
    /// 滞回幅度（1...20）；恢复阈值 = upperLimit - hysteresis。
    public var hysteresis: Int
    /// WP2' 自动放电开关（nil = 未设置，视为 false；daemon 构造点必须显式携带
    /// 当前值——防「改上限/启停用把开关静默重置」）。合成 Codable 的
    /// decodeIfPresent/encodeIfPresent——旧 policy.json 无本键 → nil 兼容。
    public var autoDischargeEnabled: Bool?
    /// Phase 5 v1.1 风扇策略（nil = 未配置，视为全默认关）。⚠️ **F-1 全构造点
    /// 透传强制条款（R1 P0-2 扩面）**：不止 PolicyStore.load()——daemon 内存重建
    /// 三处（setLimits/disable/enable 的显式构造）都必须携带当前值，走 init 默认
    /// nil 会把用户已配置的风扇设置静默清空并落盘（与 0.4.1 F-1 同型事故）。
    /// 合成 Codable decodeIfPresent——旧 policy.json 无本键 → nil 兼容。
    public var fan: FanPolicy?
    /// Phase 5 v1.4 校准调度策略（nil = 未配置，视为全默认关）。⚠️ **F-1 全构造点
    /// 透传强制条款（v1.4 扩面，与 fan 同守）**：setLimits/disable/enable 三处
    /// 显式构造都必须携带当前值，走 init 默认 nil 会把用户已配置的调度静默清空
    /// 并落盘。合成 Codable decodeIfPresent——旧 policy.json 无本键 → nil 兼容。
    /// 值域非法仅丢字段（PolicyStore.load 校验块）——与 fan 整包 nil 分层不同：
    /// 调度为非关键 opt-in 配置，不连累 mode/限值（CalibrationSchedulePolicy.validated
    /// 注记）。
    public var calibrationSchedule: CalibrationSchedulePolicy?
    /// Phase 5 v1.5 充电热暂停策略（nil = 未配置，视为 .default 40/37）。⚠️ **F-1
    /// 全构造点透传强制条款（v1.5 扩面，与 fan/calibrationSchedule 同守）**：
    /// setLimits/disable/enable 三处显式构造都必须携带当前值，走 init 默认 nil 会
    /// 把用户已配置的热暂停静默清空并落盘（与 0.4.1 F-1 同型事故）。
    /// 合成 Codable decodeIfPresent——旧 policy.json 无本键 → nil 兼容。
    /// 值域非法仅丢字段（PolicyStore.load 校验块）——照 calibrationSchedule 仅丢
    /// 字段分层（UD-3：热暂停为保护配置但 default 40/37 保护仍在，不连累
    /// mode/限值/风扇；勿照 fan 整包 nil）。
    public var thermal: ThermalPolicy?
    /// Phase 5 v1.6 充电日程配置（nil = 未配置，视为 enabled=false 空表）。⚠️ **F-1
    /// 全构造点透传强制条款（v1.6 扩面，与 fan/calibrationSchedule/thermal 同守）**：
    /// setLimits/disable/enable 三处显式构造都必须携带当前值，走 init 默认 nil 会
    /// 把用户已配置的日程静默清空并落盘（与 0.4.1 F-1 同型事故）。
    /// 合成 Codable decodeIfPresent——旧 policy.json 无本键 → nil 兼容。
    /// 结构非法仅丢字段（PolicyStore.load 校验块，照 thermal 块）——日程为非关键
    /// opt-in 配置，不连累 mode/限值；类型错乱整包 nil（合成 Codable 行为）。
    public var schedule: ChargeScheduleConfig?
    /// Phase 5 v1.8 MagSafe LED 模式（SMC ACLC 字节原值；nil = 未设置 = 跟随 system
    /// 的 opt-in 默认，零行为变化，方案 §0-D1）。⚠️ 类型保持 UInt8 原值（照 `mode`
    /// String「JSON 原样承载、语义校验在载入块」先例）——若用 MagSafeLEDMode 枚举
    /// 直存，合成 Codable 对越界值抛 dataCorrupted 会让整包 nil，违背「仅丢字段
    /// 回落 system」分层（照 thermal 块）；白名单 0/1/3/4 校验在 PolicyStore.load
    /// 校验块（MagSafeLED.validating）。⚠️ **F-1 全构造点透传强制条款（v1.8 扩面，
    /// 与 fan/calibrationSchedule/thermal/schedule 同守）**：setLimits/disable/enable
    /// 三处显式构造都必须携带当前值，走 init 默认 nil 会把用户已配置的 LED 模式
    /// 静默清空并落盘（与 0.4.1 F-1 同型事故）——M2 接线时逐一透传（本批 M1 仅
    /// 扩参默认值，既有调用点零改动）。合成 Codable decodeIfPresent——旧 policy.json
    /// 无本键 → nil 兼容。
    public var magSafeLedMode: UInt8?
    /// v0.19.20 充电编排开关（nil = 未设置 = 关；R1 P0-2——开关原本没有任何写入
    /// 通道，setOrchestration XPC 写入本字段）。⚠️ **F-1 全构造点透传强制条款
    /// （v0.19.20 扩面，与 fan/calibrationSchedule/thermal/schedule/magSafeLedMode
    /// 同守）**：setLimits/disable/enable 三处显式构造（含 daemon 侧
    /// applySchedulePolicyLocked 转移落地段）都必须携带当前值，走 init 默认 nil 会
    /// 把用户已开启的编排静默清空并落盘（与 0.4.1 F-1 同型事故）——CellarCoreCheck
    /// 场景钉死三处透传。合成 Codable decodeIfPresent——旧 policy.json 无本键 →
    /// nil 兼容。
    public var orchestrationEnabled: Bool?
    /// 0.21.0 §2.4 CHIE 迟滞备用通道开关（nil = 未设置 = 关；开关默认关——§2.3）。
    /// ⚠️ **F-1 全构造点透传强制条款（0.21.0 扩面，与 orchestrationEnabled 同守）**：
    /// setLimits/disable/enable 三处显式构造（含 daemon 侧 applySchedulePolicyLocked
    /// 转移落地段）都必须携带当前值，走 init 默认 nil 会把用户已开启的迟滞开关静默
    /// 清空并落盘（与 0.4.1 F-1 同型事故）——CellarCoreCheck 场景钉死透传。合成
    /// Codable decodeIfPresent——旧 policy.json 无本键 → nil 兼容。
    public var chHysteresisEnabled: Bool?

    public init(
        mode: String, upperLimit: Int, hysteresis: Int,
        autoDischargeEnabled: Bool? = nil, fan: FanPolicy? = nil,
        calibrationSchedule: CalibrationSchedulePolicy? = nil,
        thermal: ThermalPolicy? = nil, schedule: ChargeScheduleConfig? = nil,
        magSafeLedMode: UInt8? = nil, orchestrationEnabled: Bool? = nil,
        chHysteresisEnabled: Bool? = nil
    ) {
        self.mode = mode
        self.upperLimit = upperLimit
        self.hysteresis = hysteresis
        self.autoDischargeEnabled = autoDischargeEnabled
        self.fan = fan
        self.calibrationSchedule = calibrationSchedule
        self.thermal = thermal
        self.schedule = schedule
        self.magSafeLedMode = magSafeLedMode
        self.orchestrationEnabled = orchestrationEnabled
        self.chHysteresisEnabled = chHysteresisEnabled
    }

    public static let `default` = DaemonPolicy(mode: "active", upperLimit: 80, hysteresis: 2)

    /// 校验：mode ∈ {active, disabled}；`try LimitPolicy(upperLimit:hysteresis:)` 成功。
    /// 任何非法（含 upperLimit=30 这类可绕过 60 地板的持久化回流）→ nil（评审 A-2/P0）。
    /// fan 一律透传（F-1：fan 的语义合法由 FanPolicy 自身保证——DaemonPolicy
    /// 不额外校验，nil 与非 nil 都原样携带）。magSafeLedMode 同 fan 透传——
    /// 值域白名单（0/1/3/4）由 PolicyStore.load 校验块经 MagSafeLED.validating
    /// 仅丢字段保证（照 thermal 分层，v1.8）。
    public static func validated(
        mode: String, upperLimit: Int, hysteresis: Int,
        autoDischargeEnabled: Bool? = nil, fan: FanPolicy? = nil,
        calibrationSchedule: CalibrationSchedulePolicy? = nil,
        thermal: ThermalPolicy? = nil, schedule: ChargeScheduleConfig? = nil,
        magSafeLedMode: UInt8? = nil, orchestrationEnabled: Bool? = nil,
        chHysteresisEnabled: Bool? = nil
    ) -> DaemonPolicy? {
        guard mode == "active" || mode == "disabled" else { return nil }
        guard (try? LimitPolicy(upperLimit: upperLimit, hysteresis: hysteresis)) != nil else {
            return nil
        }
        return DaemonPolicy(
            mode: mode, upperLimit: upperLimit, hysteresis: hysteresis,
            autoDischargeEnabled: autoDischargeEnabled, fan: fan,
            calibrationSchedule: calibrationSchedule, thermal: thermal, schedule: schedule,
            magSafeLedMode: magSafeLedMode, orchestrationEnabled: orchestrationEnabled,
            chHysteresisEnabled: chHysteresisEnabled
        )
    }
}

/// 策略载入诊断结论（0.23.27 第一批 P2-5）。load() 的 nil 把三种形态压成一个值，
/// 调用方无法区分「首次运行」与「用户配置丢失」——四态承载形态，回落值语义不变。
public enum PolicyLoadOutcome: Equatable, Sendable {
    /// 载入成功（已过 validated 强校验）。
    case loaded(DaemonPolicy)
    /// 文件不存在：首次运行 / 尚未配置——落默认策略属预期。
    case missing
    /// 文件在但读不出（权限 / IO / 路径不是普通文件）。
    case unreadable(detail: String)
    /// 可读但不可用：JSON 解码失败，或字段值域非法（强校验拒整包）。
    case invalid(detail: String)
}

/// 策略持久化（policy.json 原子写 + 校验式读）。
///
/// - 读：文件缺失 / 非 JSON / 解码成功但 `validated == nil` → nil（调用方落默认策略）。
///   0.23.27 第一批 P2-5：需区分「缺失 / 读不出 / 非法」三形态时用 `loadOutcome()`
///  （本类型 `load()` 为其薄包装，既有调用点零改动）。
/// - 写：同目录临时文件（0644）+ rename（原子替换）；父目录由安装器保证 root:wheel 0755。
public struct PolicyStore: Sendable {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    /// `/Library/Application Support/Cellar/policy.json`（安装器创建父目录）。
    public static var defaultURL: URL {
        URL(fileURLWithPath: "/Library/Application Support/Cellar/policy.json")
    }

    /// 原子读 + 强校验（评审 A-2）：任何非法形态 → nil，绝不回落"半合法"策略。
    /// ⚠️ 0.4.1 安全审计 F-1：autoDischargeEnabled 必须透传 validated——缺失会让
    /// daemon 重启/SIGHUP 后自动放电开关静默复位（持久化回流完整性）。
    /// ⚠️ Phase 5 v1.1 F-1 扩面：`fan` 语义非法（阈值越界等）→ **整包 nil**——
    /// 绝不回落半合法风扇配置（FanGuard 决策建立在越界语义上），与 A-2 同纪律。
    /// 0.23.27 第一批 P2-5：本函数为 `loadOutcome()` 的薄包装（签名与返回语义
    /// 不变——SIGHUP `reloadPolicy` 等既有调用点零改动）。
    public func load() -> DaemonPolicy? {
        if case .loaded(let policy) = loadOutcome() { return policy }
        return nil
    }

    /// 诊断式载入（0.23.27 第一批 P2-5）：四态区分「文件不存在（missing——首次
    /// 运行属预期）」「读不出（unreadable——权限/IO）」「可读但不可用（invalid——
    /// JSON 损坏或值域越界，强校验拒整包）」与成功。回落值语义不变（仍由调用方
    /// 落 `DaemonPolicy.default`）——只提升可见性，调用方按形态分级可见化。
    public func loadOutcome() -> PolicyLoadOutcome {
        guard FileManager.default.fileExists(atPath: url.path) else { return .missing }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            return .unreadable(detail: error.localizedDescription)
        }
        guard let decoded = try? JSONDecoder().decode(DaemonPolicy.self, from: data) else {
            return .invalid(detail: "JSON 解码失败（文件损坏或字段类型错乱）")
        }
        guard let policy = Self.decodeValidated(decoded) else {
            return .invalid(detail: "字段值域非法（强校验拒绝整包）")
        }
        return .loaded(policy)
    }

    /// 解码后校验：原 load() 校验体**原样迁入**（0.23.27 第一批 P2-5 拆分只为
    /// 载入形态可见化——校验纪律、日志文案逐字保留，零语义改动）。
    private static func decodeValidated(_ decoded: DaemonPolicy) -> DaemonPolicy? {
        let fan: FanPolicy?
        if let decodedFan = decoded.fan {
            // 0.23.27 第一批 P1-1：此前漏传三实参，默认参 = battery/5500/400，
            // daemon 重启静默退回电池温控并回写落盘（持久化回流路径必须传全 10 参）。
            guard let validatedFan = FanPolicy.validated(
                enabled: decodedFan.enabled,
                strategy: decodedFan.strategy,
                thresholdCentiC: decodedFan.thresholdCentiC,
                releaseHysteresisCentiC: decodedFan.releaseHysteresisCentiC,
                speedPercent: decodedFan.speedPercent,
                stage2Percent: decodedFan.stage2Percent,
                stage2RiseCentiC: decodedFan.stage2RiseCentiC,
                temperatureSource: decodedFan.temperatureSource,
                cpuSkinThresholdCentiC: decodedFan.cpuSkinThresholdCentiC,
                cpuSkinHysteresisCentiC: decodedFan.cpuSkinHysteresisCentiC
            ) else { return nil }
            fan = validatedFan
        } else {
            fan = nil
        }
        // Phase 5 v1.4：校准调度字段校验——**值域非法仅丢该字段**（R1 P1-2 定版，
        // 与 fan 整包 nil 分层不同：调度为非关键 opt-in 配置，不连累 mode/限值/
        // 风扇；Logger error 可见化）。类型错乱（整包 JSONDecoder 解码失败）走上方
        // decoded == nil → 整包 nil 落默认策略（合成 Codable 行为，与 fan 同形）。
        var calibrationSchedule: CalibrationSchedulePolicy?
        if let decodedSchedule = decoded.calibrationSchedule {
            if let validatedSchedule = CalibrationSchedulePolicy.validated(
                enabled: decodedSchedule.enabled,
                intervalDays: decodedSchedule.intervalDays,
                startHour: decodedSchedule.startHour
            ) {
                calibrationSchedule = validatedSchedule
            } else {
                Self.log.error(
                    "policy.json 校准调度字段值域非法（intervalDays 应 1-180 / startHour 应 0-23），仅丢弃该字段（mode/限值/风扇不受连累）"
                )
                calibrationSchedule = nil
            }
        }
        // Phase 5 v1.5：热暂停字段校验——**值域非法仅丢该字段**（UD-3 定版，照
        // calibrationSchedule 仅丢字段分层：回落 default 40/37 保护仍在，不连累
        // mode/限值/风扇；勿照 fan 整包 nil；Logger error 可见化）。类型错乱
        //（整包 JSONDecoder 解码失败）走上方 decoded == nil → 整包 nil 落默认
        // 策略（合成 Codable 行为，与 fan/calibrationSchedule 同形）。
        var thermal: ThermalPolicy?
        if let decodedThermal = decoded.thermal {
            if let validatedThermal = ThermalPolicy.validated(
                pauseCentiC: decodedThermal.pauseCentiC,
                hysteresisCentiC: decodedThermal.hysteresisCentiC
            ) {
                thermal = validatedThermal
            } else {
                Self.log.error(
                    "policy.json 热暂停字段值域非法（pause 应 3500-4500 / hysteresis 应 100-800 厘摄氏度），仅丢弃该字段（mode/限值/风扇不受连累，回落默认 40/37 保护仍在）"
                )
                thermal = nil
            }
        }
        // Phase 5 v1.6：充电日程字段校验——**结构非法仅丢该字段**（UD-1/R-9 定版，
        // 照 thermal 块仅丢字段分层——勿照 fan 整包 nil：日程为非关键 opt-in 配置，
        // 无日程 = 无害回落，不连累 mode/限值；Logger error 可见化）。类型错乱
        //（整包 JSONDecoder 解码失败）走上方 decoded == nil → 整包 nil 落默认
        // 策略（合成 Codable 行为，与 fan/thermal 同形）。
        var schedule: ChargeScheduleConfig?
        if let decodedSchedule = decoded.schedule {
            if let validatedSchedule = ChargeScheduleConfig.validated(
                enabled: decodedSchedule.enabled,
                entries: decodedSchedule.entries
            ) {
                schedule = validatedSchedule
            } else {
                Self.log.error(
                    "policy.json 充电日程字段结构非法（条目应 ≤8、weekdays 1-7 去重升序、时段 0-1440 分钟（结束可为次日零点 1440，起止相等=全天）、上限 60-100、动作字段至少一项、条目 id 唯一），仅丢弃该字段（mode/限值不受连累）"
                )
                schedule = nil
            }
        }
        // Phase 5 v1.8：MagSafe LED 模式校验——**值域非法仅丢该字段**（照 thermal
        // 块仅丢字段分层：回落 nil = 跟随 system 的 opt-in 默认，零行为变化，不连累
        // mode/限值/风扇/日程；Logger error 可见化）。类型错乱（整包 JSONDecoder
        // 解码失败）走上方 decoded == nil → 整包 nil 落默认策略（合成 Codable 行为，
        // 与 fan/thermal/schedule 同形）。
        var magSafeLedMode: UInt8?
        if let raw = decoded.magSafeLedMode {
            if MagSafeLED.validating(raw) != nil {
                magSafeLedMode = raw
            } else {
                Self.log.error(
                    "policy.json MagSafe LED 字段值域非法（应 0/1/3/4），仅丢弃该字段（回落跟随 system，mode/限值/风扇不受连累）"
                )
                magSafeLedMode = nil
            }
        }
        return DaemonPolicy.validated(
            mode: decoded.mode,
            upperLimit: decoded.upperLimit,
            hysteresis: decoded.hysteresis,
            autoDischargeEnabled: decoded.autoDischargeEnabled,
            fan: fan,
            calibrationSchedule: calibrationSchedule,
            thermal: thermal,
            schedule: schedule,
            magSafeLedMode: magSafeLedMode,
            // v0.19.20：编排开关透传（照 autoDischargeEnabled——纯 Bool 无值域
            // 校验块，F-1 持久化回流完整性）。
            orchestrationEnabled: decoded.orchestrationEnabled,
            // 0.21.0 §2.4：迟滞开关透传（照编排开关——纯 Bool 无值域校验块）。
            chHysteresisEnabled: decoded.chHysteresisEnabled
        )
    }

    /// 原子写（同目录临时文件 + rename），文件权限 0644。
    /// 父目录缺失等错误原样上抛（安装器保证目录存在；daemon 侧持久化失败仅记日志不阻断）。
    public func save(_ policy: DaemonPolicy) throws {
        try Self.write(policy, to: url)
    }

    /// 实现：编码 → 写临时文件 → chmod 0644 → POSIX rename（原子替换既有文件）。
    /// 临时文件与目标同目录，保证 rename 不跨文件系统。
    private static func write(_ policy: DaemonPolicy, to url: URL) throws {
        let data = try JSONEncoder().encode(policy)
        let directory = url.deletingLastPathComponent()
        let temporaryURL = directory.appendingPathComponent(".policy.json.tmp")
        // 清理：任何失败路径都尽力移除临时文件（不覆盖原错误）。
        defer { try? FileManager.default.removeItem(at: temporaryURL) }

        // 0.23.11 B5-1：O_EXCL 写（CWE-59/61 写操作级纵深——目录权限防线
        // verifyRootOwnedDirectory 为启动/安装时刻一次性判定，此后目录被变更时
        // 本防线独立成立）。O_EXCL|O_CREAT 对已存在路径（含指向不存在目标的
        // symlink）恒 EEXIST——预置符号链接不可跟随；EEXIST = 疑似竞态残留或
        // 上次崩溃残留（普通崩溃残留由 lstat 守卫清除；symlink 残留本次拒写、
        // defer removeItem 清除后下次重写），fail-closed 拒写不跟随。
        // 既有 tmp 仅普通文件（上次崩溃残留）可清——symlink/其他形态不消费，
        // 交给 O_EXCL open 拒写（方案场景：预置 symlink → save throw 且目标
        // 文件未跟随；removeItem 无条件消费 symlink 会洗白竞态现场）。
        var tmpStatus = stat()
        if lstat(temporaryURL.path, &tmpStatus) == 0,
           (tmpStatus.st_mode & S_IFMT) == S_IFREG {
            try? FileManager.default.removeItem(at: temporaryURL)
        }
        let fd = open(temporaryURL.path, O_CREAT | O_EXCL | O_WRONLY, 0o644)
        guard fd >= 0 else {
            throw CocoaError(.fileWriteNoPermission)   // EEXIST/其他——不区分，统一拒写
        }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        do {
            try handle.write(contentsOf: data)
        } catch {
            throw error   // closeOnDealloc 兜底关闭；defer removeItem 清理
        }
        // 显式 chmod（open mode 受 umask 影响——保既有 0644 语义）
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o644],
            ofItemAtPath: temporaryURL.path
        )
        #if canImport(Darwin)
        guard rename(temporaryURL.path, url.path) == 0 else {
            throw CocoaError(.fileWriteUnknown)
        }
        #else
        // 非 Darwin 兜底（本包仅 macOS，此路径仅保持可编译性）：非原子替换。
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
        try FileManager.default.moveItem(at: temporaryURL, to: url)
        #endif
    }

    /// 日志（struct 静态成员非隔离；Logger Sendable，跨隔离界安全——ActionStore 同款）。
    private nonisolated static let log = Logger(subsystem: "com.cellar", category: "policy-store")
}