/// 诊断报告类型（WP5 规格 §2/§3）：报告生成（纯函数，CellarCore 可测）与渲染
/// （可执行层只渲染）严格分离；exitCode 计算落 CellarCore。
///
/// 严重序：pass < info < warn < fail；info 不参与 worstStatus 与退出码——
/// 健康机器无 sudo 跑 doctor 即 0 分，脚本化可区分"仅非 root"与"真异常"（评审 P1-3）。

/// 检查状态四级。
public enum CheckStatus: String, Equatable, Sendable {
    case pass, info, warn, fail
}

/// 单项检查结果。
public struct DoctorCheck: Equatable, Sendable {
    public let name: String
    public let status: CheckStatus
    public let detail: String

    public init(name: String, status: CheckStatus, detail: String) {
        self.name = name
        self.status = status
        self.detail = detail
    }
}

/// doctor 报告：固定顺序检查（身份 → SMC 服务 → 后端 → 控制键 → 电池 → 共存 → 写权限
/// → 第 8 项 daemon）+ 汇总。第 8 项在调用方已探测（daemonProbeAttempted）时渲染：
/// 运行中 → PASS；已探测但未运行 → INFO；未探测（既有输入形态）→ 不渲染。
public struct DoctorReport: Equatable, Sendable {
    public let checks: [DoctorCheck]

    public init(checks: [DoctorCheck]) {
        self.checks = checks
    }

    /// 最严重状态（fail > warn > pass）；info 不参与（不抬升，评审 P1-3）。
    public var worstStatus: CheckStatus {
        var worst: CheckStatus = .pass
        for check in checks where check.status != .info {
            switch check.status {
            case .fail:
                return .fail
            case .warn:
                worst = .warn
            case .pass, .info:
                break
            }
        }
        return worst
    }

    /// 退出码：fail→2；warn→1；其余→0（评审 P1-4，CellarCore 可测）。
    public var exitCode: Int {
        switch worstStatus {
        case .fail: return 2
        case .warn: return 1
        case .pass, .info: return 0
        }
    }
}

/// 后端探测结果（结构化失败分类，评审 P1-1；失败携带原始错误，非字符串）。
public enum ProbeOutcome: Equatable, Sendable {
    case detected(name: String, keyNames: [String])
    /// `.noBackendAvailable`（预期降级只读，非故障）。
    case noneAvailable
    /// `makeDefault` 失败：serviceNotFound / openFailed。
    case serviceUnavailable
    /// 探测传输故障（结构化，原样保留 SMCError）。
    case failed(SMCError)
}

/// doctor 检查输入（可执行层组装，报告生成纯函数消费）。
public struct DoctorInputs: Sendable {
    /// 检查 1/7：运行是否 root。
    public let isRoot: Bool
    /// 检查 2：AppleSMC 打开成功。
    public let smcConnected: Bool
    /// 检查 3。
    public let probe: ProbeOutcome
    /// 检查 4：控制键状态（读取失败时为 nil，原因见 chargingError）。
    public let chargingEnabled: Bool?
    /// 检查 4 失败原因。
    public let chargingError: SMCError?
    /// 检查 5。
    public let snapshot: BatterySnapshot?
    /// 检查 5 失败原因（结构化）。
    public let snapshotError: BatteryMonitorError?
    /// 检查 6。
    public let conflict: ConflictScanResult
    /// 检查 8：daemon 运行状态（XPC getStatus 结果；未安装/未运行 → nil）。
    public let daemonStatus: DaemonStatus?
    /// 检查 8 是否已探测（区分"未探测"与"已探测但未运行"：后者渲染 INFO 行、
    /// 前者不渲染——既有 DoctorInputs 构造点（用例 65–68）零改动保持 7 项）。
    public let daemonProbeAttempted: Bool
    /// 检查 3 键世代标注（CHTE/CHIE/CH0B 在位矩阵；nil = 未探测，不标注——
    /// 兼容性约束：新字段全缺省值 + 条件渲染，评审 P0-3）。
    public let keyPresence: KeyPresence?
    /// 检查 6 进程层命中（「进程名[PID]」；nil = 未扫描——缺省形态零渲染）。
    public let processHits: [String]?
    /// 检查 9：launchctl print 解析的 daemon 注册态（nil = 解析失败）。
    public let btmState: BTMState?
    /// 检查 9 是否已探测（解析失败亦渲染 INFO——不静默；未探测不渲染）。
    public let btmProbeAttempted: Bool
    /// 检查 9 的安装路线（0.20.1 §3.2：spawnFailed 按路线再分流——App 托管 BTM
    /// 损坏形态指引面板卸载 + resetbtm）。与 btmState 同源（同一份 print 输出）；nil = 未探测。
    public let daemonRoute: DaemonRoute?
    /// 检查 10：版本矩阵（CLI/daemon/App 三方；nil = 未探测不渲染）。
    public let versionMatrix: VersionMatrix?
    /// 检查 11：放电能力探测（nil = 未探测不渲染）。
    public let dischargeProbe: DischargeProbe?
    /// 检查 12（Phase 5 v1.1）：风扇控制只读探测（键在位矩阵 + F0Md/F0Tg 现态 +
    /// daemon 配置现态；nil = 未探测不渲染——异常现态可见化，配合 §6.5 残留窗口）。
    public let fanProbe: FanDoctorProbe?
    /// 检查 13（Phase 5 v1.5）：热暂停配置现态（daemon 回读；nil = 旧 daemon 未
    /// 上报/未运行——`thermalProbeAttempted` 区分「未探测」与「已探测但不可得」，
    /// 后者渲染 INFO 行、前者不渲染——检查 8/9 同款条件渲染兼容约束）。
    public let thermal: ThermalStatus?
    /// 检查 13 是否已探测（DoctorCommand 恒 true——getStatus 总会尝试）。
    public let thermalProbeAttempted: Bool
    /// 检查 14（Phase 5 v1.6）：充电日程配置现态（daemon 回读；nil = 旧 daemon 未
    /// 上报/未运行——`chargeScheduleProbeAttempted` 区分「未探测」与「已探测但不
    /// 可得」，后者渲染 INFO 行、前者不渲染——检查 8/9/13 同款条件渲染兼容约束）。
    public let chargeSchedule: ChargeScheduleDoctorProbe?
    /// 检查 14 是否已探测（DoctorCommand 恒 true——getStatus 总会尝试）。
    public let chargeScheduleProbeAttempted: Bool
    /// 检查 15（Phase 5 v1.7）：原生限充注册态 wire 三态（detectorError → known=false；
    /// nil = 未探测不渲染——`nativeLimitProbeAttempted` 条件渲染兼容约束，检查 13/14
    /// 同款）。数据源 = CLI 侧直接读 /Library powerd 策略 plist（0644 用户态可读，
    /// D4）+ `NativeChargeLimit.wireStatus`（与 daemon getStatus 同源——三方一致口径）。
    public let nativeLimit: NativeLimitStatus?
    /// 检查 15 是否已探测（DoctorCommand 恒 true——plist 读失败亦为 known=false 形态）。
    public let nativeLimitProbeAttempted: Bool
    /// 检查 16：MagSafe LED 状态（daemonStatus.magSafeLed 直通；nil = 未探测或旧 daemon）。
    public let magSafeLed: MagSafeLEDStatus?
    /// 检查 16 是否已探测（DoctorCommand 恒 true——未探测缺省形态零渲染）。
    public let magSafeLedProbeAttempted: Bool
    /// **0.23.0 §② Shortcuts 备用通道退役**：原检查 17 编排探测字段
    ///（orchestrationProbe/orchestrationProbeAttempted——`shortcuts list` 用户会话
    /// 探测）随批删除；检查 17 判定门收敛为 mclProbeAttempted（DoctorOrchestration）。
    /// 检查 18（0.20 M1a）：topoffprotection 域状态（root 只读展示；nil = 未探测
    /// 不渲染——检查 9-17 同款条件渲染兼容约束）。
    public let topoffDomain: TopoffDomainDoctorProbe?
    /// 检查 18 是否已探测（DoctorCommand 恒 true——缺省形态零渲染）。
    public let topoffDomainProbeAttempted: Bool
    /// 检查 19/20 + 检查 17 set 分支（0.21.0 §1.2/§1.3/§1.5）：MCL 读回只读探测
    /// （用户会话 GET——doctor 只读契约，set 面不入 doctor；nil = 未探测不渲染）。
    public let mclProbe: MCLDoctorProbe?
    /// MCL 探测是否已执行（DoctorCommand 恒 true——缺省形态零渲染）。
    public let mclProbeAttempted: Bool
    /// macOS 大版本（v0.19.8 G5，方案 §3.3）：检查 3/4 的 macOS 27 感知附注开关；
    /// v0.19.20 WP-6 扩面——检查 15 的 27「注册残留」语义开关。收集侧注入
    /// （DoctorCommand 读 `ProcessInfo`；CellarCoreCheck 场景注入 26/27
    /// 两臂——不直读 ProcessInfo，保纯函数可测性）。默认 26 = 既有 detail 断言
    /// 语义不变（既有约 40 处构造点零改动，新字段全缺省值纪律同 keyPresence）。
    public let osMajorVersion: Int

    public init(
        isRoot: Bool,
        smcConnected: Bool,
        probe: ProbeOutcome,
        chargingEnabled: Bool?,
        chargingError: SMCError?,
        snapshot: BatterySnapshot?,
        snapshotError: BatteryMonitorError?,
        conflict: ConflictScanResult,
        daemonStatus: DaemonStatus? = nil,
        daemonProbeAttempted: Bool = false,
        keyPresence: KeyPresence? = nil,
        processHits: [String]? = nil,
        btmState: BTMState? = nil,
        btmProbeAttempted: Bool = false,
        daemonRoute: DaemonRoute? = nil,
        versionMatrix: VersionMatrix? = nil,
        dischargeProbe: DischargeProbe? = nil,
        fanProbe: FanDoctorProbe? = nil,
        thermal: ThermalStatus? = nil,
        thermalProbeAttempted: Bool = false,
        chargeSchedule: ChargeScheduleDoctorProbe? = nil,
        chargeScheduleProbeAttempted: Bool = false,
        nativeLimit: NativeLimitStatus? = nil,
        nativeLimitProbeAttempted: Bool = false,
        magSafeLed: MagSafeLEDStatus? = nil,
        magSafeLedProbeAttempted: Bool = false,
        topoffDomain: TopoffDomainDoctorProbe? = nil,
        topoffDomainProbeAttempted: Bool = false,
        mclProbe: MCLDoctorProbe? = nil,
        mclProbeAttempted: Bool = false,
        osMajorVersion: Int = 26
    ) {
        self.isRoot = isRoot
        self.smcConnected = smcConnected
        self.probe = probe
        self.chargingEnabled = chargingEnabled
        self.chargingError = chargingError
        self.snapshot = snapshot
        self.snapshotError = snapshotError
        self.conflict = conflict
        self.daemonStatus = daemonStatus
        self.daemonProbeAttempted = daemonProbeAttempted
        self.keyPresence = keyPresence
        self.processHits = processHits
        self.btmState = btmState
        self.btmProbeAttempted = btmProbeAttempted
        self.daemonRoute = daemonRoute
        self.versionMatrix = versionMatrix
        self.dischargeProbe = dischargeProbe
        self.fanProbe = fanProbe
        self.thermal = thermal
        self.thermalProbeAttempted = thermalProbeAttempted
        self.chargeSchedule = chargeSchedule
        self.chargeScheduleProbeAttempted = chargeScheduleProbeAttempted
        self.nativeLimit = nativeLimit
        self.nativeLimitProbeAttempted = nativeLimitProbeAttempted
        self.magSafeLed = magSafeLed
        self.magSafeLedProbeAttempted = magSafeLedProbeAttempted
        self.topoffDomain = topoffDomain
        self.topoffDomainProbeAttempted = topoffDomainProbeAttempted
        self.mclProbe = mclProbe
        self.mclProbeAttempted = mclProbeAttempted
        self.osMajorVersion = osMajorVersion
    }
}

/// 检查 12 输入：风扇键只读探测（CLI DoctorCommand 组装；只读——不写任何键）。
public struct FanDoctorProbe: Equatable, Sendable {
    /// 在位键列表（F0Tg/F0Md/F0Ac/F0Mn/F0Mx 探测结果；按探测顺序）。
    public let keysPresent: [String]
    /// F0Md 现态（0=系统自动；nil = 读取失败/缺席）。
    public let mdValue: UInt8?
    /// F0Tg 现态 rpm（LE 解码；nil = 读取失败/缺席）。
    public let tgRPM: Float?
    /// daemon 风扇配置现态（FanStatus；nil = 旧 daemon 未上报/未运行）。
    public let config: FanStatus?
    /// v1.12 D6：F1 键族在位列表（nil = 旧 CLI 未探测——渲染面零回归；空数组 =
    /// 单风扇机型事实）。
    public let keys1Present: [String]?
    /// v1.12 D6：F1Md 现态（0=系统自动；nil = 读取失败/缺席/未探测）。
    public let md1Value: UInt8?
    /// v1.12 D6：F1Tg 现态 rpm（LE 解码；nil = 读取失败/缺席/未探测）。
    public let tg1RPM: Float?

    public init(keysPresent: [String], mdValue: UInt8?, tgRPM: Float?, config: FanStatus?,
                keys1Present: [String]? = nil, md1Value: UInt8? = nil, tg1RPM: Float? = nil) {
        self.keysPresent = keysPresent
        self.mdValue = mdValue
        self.tgRPM = tgRPM
        self.config = config
        self.keys1Present = keys1Present
        self.md1Value = md1Value
        self.tg1RPM = tg1RPM
    }
}

/// 检查 14 输入：充电日程配置现态（CLI DoctorCommand 组装；条目摘要以结构化条目
/// 传入——渲染词由检查函数生成，与 fanControl 组装 config 形态一致）。
public struct ChargeScheduleDoctorProbe: Equatable, Sendable {
    /// 日程总开关（daemon 回读配置的 enabled）。
    public let enabled: Bool
    /// 条目数。
    public let entryCount: Int
    /// 当前命中窗口条目（id == DaemonStatus.scheduleActiveId 的条目；nil = 无命中）。
    public let activeEntry: ChargeScheduleEntry?

    public init(enabled: Bool, entryCount: Int, activeEntry: ChargeScheduleEntry?) {
        self.enabled = enabled
        self.entryCount = entryCount
        self.activeEntry = activeEntry
    }
}

/// 检查/报告生成器：纯函数，输入 → 检查报告（顺序与判定规则见规格 §3；第 8 项 daemon
/// 在 daemonProbeAttempted 时追加在末尾——既有 0..6 下标断言不受影响）。
public enum DoctorReportGenerator {
    public static func generate(_ inputs: DoctorInputs) -> DoctorReport {
        var checks = [
            identity(inputs),
            smcService(inputs),
            backendProbe(inputs),
            chargingKey(inputs),
            batteryReading(inputs),
            coexistence(inputs),
            writePermission(inputs),
        ]
        if let daemonCheck = daemon(inputs) {
            checks.append(daemonCheck)
        }
        // WP5 新增 9–11：与检查 8 同款条件渲染（对应探测字段非缺省时追加在末尾；
        // 缺省形态零渲染——用例 65 count==7 / 69 count==8 断言不动，评审 P0-3）。
        if let btmCheck = btmRegistration(inputs) {
            checks.append(btmCheck)
        }
        if let versionCheck = versionMatrixCheck(inputs) {
            checks.append(versionCheck)
        }
        if let dischargeCheck = dischargeCapability(inputs) {
            checks.append(dischargeCheck)
        }
        // Phase 5 v1.1 检查 12：风扇控制（条件渲染同 9-11——fanProbe 缺省零渲染）。
        if let fanCheck = fanControl(inputs) {
            checks.append(fanCheck)
        }
        // Phase 5 v1.5 检查 13：热暂停配置（已探测但 daemon 缺席 → INFO 行，照检查
        // 8/9 先例；未探测缺省形态零渲染——既有 count 断言不受影响）。
        if let thermalCheck = thermalConfig(inputs) {
            checks.append(thermalCheck)
        }
        // Phase 5 v1.6 检查 14：充电日程（条件渲染同 9-13——probe 缺省零渲染）。
        if let scheduleCheck = chargeSchedule(inputs) {
            checks.append(scheduleCheck)
        }
        // Phase 5 v1.7 检查 15：原生限充共存（条件渲染同 9-14——attempted 缺省零渲染）。
        if let nativeCheck = nativeLimitCoexistence(inputs) {
            checks.append(nativeCheck)
        }
        // Phase 5 v1.8 检查 16：MagSafe 指示灯（条件渲染同 9-15——attempted 缺省零渲染）。
        if let ledCheck = magSafeLedControl(inputs) {
            checks.append(ledCheck)
        }
        // v0.19.20 检查 17：编排通道（条件渲染同 9-16——attempted 缺省零渲染）。
        if let orchestrationCheck = orchestrationChannel(inputs) {
            checks.append(orchestrationCheck)
        }
        // 0.20 M1a 检查 18：topoffprotection 域状态（条件渲染同 9-17——attempted
        // 缺省零渲染；info 恒不抬退出码——仅展示/残留诊断）。
        if let topoffCheck = topoffDomain(inputs) {
            checks.append(topoffCheck)
        }
        // 0.21.0 §1.5 检查 20：关断残留（条件渲染同 9-18——mclProbeAttempted 缺省
        // 零渲染；info 恒不抬退出码，suppressed FAIL 臂除外）。
        // **0.23.1 编排退役**：原检查 19（fullOnce 临时放开残留）随批退役——新常态
        // 下读回 100 即域承载稳态，触发面 = 常态必误报；位号 19 留空（编号空洞如实
        // 登记，17/18/20 位次不重排）。
        if let shutdownResidualCheck = shutdownResidual(inputs) {
            checks.append(shutdownResidualCheck)
        }
        return DoctorReport(checks: checks)
    }

    // MARK: - 检查 1：运行身份

    private static func identity(_ inputs: DoctorInputs) -> DoctorCheck {
        if inputs.isRoot {
            return DoctorCheck(name: "运行身份", status: .pass, detail: "具备写入能力")
        }
        return DoctorCheck(name: "运行身份", status: .info, detail: "读取可用；写入需 root（限充控制经 daemon）")
    }

    // MARK: - 检查 2：SMC 服务

    private static func smcService(_ inputs: DoctorInputs) -> DoctorCheck {
        if inputs.smcConnected {
            return DoctorCheck(name: "SMC 服务", status: .pass, detail: "AppleSMC 连接正常")
        }
        return DoctorCheck(name: "SMC 服务", status: .fail, detail: "AppleSMC 连接失败（服务未找到或打开失败）")
    }

    // MARK: - 检查 3/4：macOS 27 感知附注（v0.19.8 G5，方案 §3.3）

    /// `osMajorVersion >= 27` → 附注（M0 spike 实证：macOS 27 移除 CHTE 系 SMC
    /// 控制键，AlDente #1775 同坑生态级事件）：诚实标注执法停摆现状与监控无恙。
    /// 26 及更早 → 空串（既有 detail 零变化，照 keyPresence 缺省无标注条件渲染
    /// 先例）。挂载点 = 后端 noneAvailable 臂与控制键 FAIL 臂——macOS 27 现实
    /// 形态（探测 noBackendAvailable → chargingEnabled/chargingError 双 nil）
    /// 恰好落在两臂；其余臂 detail 语义（含 detected 键矩阵标注）零变化。
    private static func macOS27Note(_ inputs: DoctorInputs) -> String {
        guard inputs.osMajorVersion >= 27 else { return "" }
        return "（macOS 27 移除了 CHTE 系 SMC 控制键——第三方限充生态普遍受影响；"
            + "执法能力恢复进展见项目主页，监控功能不受影响）"
    }

    // MARK: - 检查 3：后端探测

    private static func backendProbe(_ inputs: DoctorInputs) -> DoctorCheck {
        switch inputs.probe {
        case .detected(let name, let keyNames):
            var detail = "探测到 \(name) 后端（控制键：\(keyNames.joined(separator: ", "))）"
            // 键世代 info 标注（检查 3 并入，不改 status）：键在位矩阵非缺省时附加。
            if let matrix = inputs.keyPresence {
                var annotations: [String] = []
                if matrix.chte == true { annotations.append("CHTE 世代") }
                if matrix.ch0b == true { annotations.append("CH0B 世代") }
                if matrix.chie == true { annotations.append("CHIE 在位（支持放电）") }
                if !annotations.isEmpty {
                    detail += "（" + annotations.joined(separator: "；") + "）"
                }
            }
            return DoctorCheck(name: "后端探测", status: .pass, detail: detail)
        case .noneAvailable:
            // 0.20.1 §4 文案诚实化：「非 root 时结论仅供参考」在 root 运行下过时
            // ——按运行身份分流措辞（root 探测 = 确定性事实，不附加限定语）。
            let qualifier = inputs.isRoot ? "root 身份探测，结论确定" : "非 root 时结论仅供参考"
            return DoctorCheck(
                name: "后端探测", status: .info,
                detail: "只读模式：未探测到可用控制后端（\(qualifier)）"
                    + macOS27Note(inputs)
            )
        case .serviceUnavailable:
            return DoctorCheck(
                name: "后端探测", status: .fail,
                detail: "SMC 服务不可用，无法探测控制后端"
            )
        case .failed(let error):
            return DoctorCheck(name: "后端探测", status: .fail, detail: "\(error)")
        }
    }

    // MARK: - 检查 4：控制键状态

    private static func chargingKey(_ inputs: DoctorInputs) -> DoctorCheck {
        if let error = inputs.chargingError {
            return DoctorCheck(name: "控制键状态", status: .fail, detail: "\(error)")
        }
        if let enabled = inputs.chargingEnabled {
            return DoctorCheck(
                name: "控制键状态", status: .pass,
                detail: enabled ? "充电使能" : "已停充"
            )
        }
        // 0.20 M1a §2.3 doctor 27 分支（M1a 工单第 7 项）：CHTE 不可读（错误与值
        // 双 nil = 27 现实形态）+ CHIE 控制面探测结论分流——一刀切 FAIL 在放电可
        // 用机器上不诚实（诚实化纪律）：
        // - CHIE 可写 → 「放电控制面可用（CHIE）；充电执法经编排/topoff 通道」
        //   （info——非故障，不抬退出码；topoff 通道执法 M1b 落地）；
        // - 可写性未知（doctor 只读契约 writeProbe: false——P2 评审修法）→ info
        //   （如实，不误报；可写性裁定归 daemon 启动探测）；
        // - CHIE 探针失败 → fail「放电控制面不可用」。
        if inputs.osMajorVersion >= 27, let plane = inputs.dischargeProbe?.controlPlane {
            switch plane {
            case .writable:
                return DoctorCheck(
                    name: "控制键状态", status: .info,
                    detail: "放电控制面可用（CHIE）；充电执法经编排/topoff 通道"
                )
            case .writabilityUnknown:
                return DoctorCheck(
                    name: "控制键状态", status: .info,
                    detail: "CHIE 在位但可写性未知（doctor 只读契约——写探针仅在 daemon 侧执行）"
                )
            case .unavailable:
                return DoctorCheck(
                    name: "控制键状态", status: .fail,
                    detail: "放电控制面不可用（CHIE 探针未通过）" + macOS27Note(inputs)
                )
            }
        }
        // 输入域外（错误与值皆缺）：按失败呈现，不静默。macOS 27 现实形态
        // （CHTE 系被移除 → 探测 noneAvailable → 错误与值双 nil）落在本臂。
        return DoctorCheck(
            name: "控制键状态", status: .fail,
            detail: "控制键状态未知（读取异常）" + macOS27Note(inputs)
        )
    }

    // MARK: - 检查 5：电池读数（检查 5 定版为 FAIL：电池工具无电池读数即失败，评审 P0-3）

    private static func batteryReading(_ inputs: DoctorInputs) -> DoctorCheck {
        if let snapshot = inputs.snapshot {
            return DoctorCheck(
                name: "电池读数", status: .pass,
                detail: "电量 \(snapshot.percent)%（\(snapshot.isCharging ? "充电中" : "未充电")）"
            )
        }
        if let error = inputs.snapshotError {
            return DoctorCheck(name: "电池读数", status: .fail, detail: "\(error)")
        }
        // 输入域外（快照与错误皆缺）：按失败呈现，不静默。
        return DoctorCheck(name: "电池读数", status: .fail, detail: "无电池读数")
    }

    // MARK: - 检查 6：共存检测

    private static func coexistence(_ inputs: DoctorInputs) -> DoctorCheck {
        var entries: [String] = []
        entries.append(contentsOf: inputs.conflict.exact)
        for name in inputs.conflict.generic {
            // 通用词根兜底命中（尤其 power 词根易误报）在报告 detail 标注"疑似"。
            entries.append(name.lowercased().contains("power") ? "\(name)（疑似）" : name)
        }
        // 进程层命中并入（WP5 §2.2）：与目录命中分列来源标注；warn 语义同目录命中
        // （疑似共存提示，非健康失败）。
        let processHits = inputs.processHits ?? []
        if !processHits.isEmpty {
            entries.append("进程命中：" + processHits.joined(separator: "、"))
        }
        guard !entries.isEmpty else {
            return DoctorCheck(name: "共存检测", status: .pass, detail: "未检测到其他充电管理工具")
        }
        return DoctorCheck(
            name: "共存检测", status: .warn,
            detail: "检测到 \(entries.joined(separator: "、"))：控制操作前请退出其他充电管理工具"
        )
    }

    // MARK: - 检查 7：写权限

    private static func writePermission(_ inputs: DoctorInputs) -> DoctorCheck {
        if inputs.isRoot {
            return DoctorCheck(name: "写权限", status: .pass, detail: "具备")
        }
        return DoctorCheck(
            name: "写权限", status: .info,
            detail: "不具备（写入需 root；安装 daemon 后经 XPC 执行）"
        )
    }

    // MARK: - 检查 8：daemon（WP6 增补）

    /// 运行中（mode ∈ {active, disabled}）→ PASS；已探测但未运行 → INFO；
    /// 未探测 → nil（不渲染）。mode 异常（校验域外）→ FAIL（显式暴露，不静默）。
    private static func daemon(_ inputs: DoctorInputs) -> DoctorCheck? {
        guard inputs.daemonProbeAttempted else { return nil }
        if let status = inputs.daemonStatus {
            guard status.mode == "active" || status.mode == "disabled" else {
                return DoctorCheck(
                    name: "daemon", status: .fail,
                    detail: "daemon 状态异常（mode=\(status.mode)）"
                )
            }
            return DoctorCheck(
                name: "daemon", status: .pass,
                detail: "运行中（\(status.mode)，上限 \(status.upperLimit)%，滞回 \(status.hysteresis)）"
            )
        }
        return DoctorCheck(
            name: "daemon", status: .info,
            detail: "未安装或未运行（sudo cellar install 或从 Cellar 面板安装可启用限充）"
        )
    }

    // MARK: - 检查 12：风扇控制（Phase 5 v1.1 增补；条件渲染同 9-11）

    /// 风扇键只读探测 + F0Md/F0Tg 现态 + daemon 配置现态（键缺属性 = 本机不支持，
    /// INFO 不抬退出码；F0Md=1 = 可能残留禁用，WARN 显式可见化——配合 §6.5
    /// 启动恢复窗口与硬件验收重启项；3 = 停转态 PASS；其它值 WARN 仅显式化）。
    private static func fanControl(_ inputs: DoctorInputs) -> DoctorCheck? {
        guard let probe = inputs.fanProbe else { return nil }
        let present = probe.keysPresent
        guard present.contains("F0Tg") && present.contains("F0Md") else {
            return DoctorCheck(
                name: "风扇控制", status: .info,
                detail: "本机无风扇控制键（在位：\(present.isEmpty ? "无" : present.joined(separator: "、"))）——功能不可用属预期"
            )
        }
        var status: CheckStatus = .pass
        var parts = ["键在位（" + present.joined(separator: "、") + "）"]
        if let md = probe.mdValue {
            // 0.23.28 第二批：Md=3 是 GA 固件的风扇停转态（系统态）——不按非系统自动值判读。
            if FanModeValue.verdict(md: md) == .systemRest {
                parts.append("F0Md=3（系统停转态——低温静息）")
            } else if md != 0 {
                // P3-6：配置开启（enabled）时的 F0Md=1 是合法介入态（boost 两步写
                // 的解锁步行进中）——INFO 措辞，避免硬件验收并发项（§11 项 2/6）
                // 误报；关闭/无配置态 → WARN 残留嫌疑（异常现态可见化，配合 §6.5）。
                let intervening = probe.config?.enabled == true
                status = intervening ? .info : .warn
                if intervening {
                    parts.append("F0Md=\(md)（策略介入中——风扇加速运行）")
                } else if FanModeValue.residueNeedsRestore(md: md) {
                    parts.append("F0Md=\(md)（非系统自动值——疑似残留，daemon 未运行时可重启清理）")
                } else {
                    // 0.23.28 第二批：其它值非本 daemon 写入——残留检查不处理、重启不会清理，
                    // 指引不作清理承诺（修复前 md≠0 一律写 0，该承诺曾成立）。
                    parts.append("F0Md=\(md)（非系统自动值——非守护进程写入，重启不会清理；风扇行为异常时请反馈本输出）")
                }
            } else {
                parts.append("F0Md=0（系统自动）")
            }
        } else {
            parts.append("F0Md 读取失败")
        }
        // 0.23.27 第一批 P2-6：非有限值已被 decodeRPM 收口，Int(exactly:) 为纵深
        // ——万一非有限值到此（潜在面）落「读取失败」占位而非运行时 trap；
        // 有限值路径输出逐字节不变。
        if let tg = probe.tgRPM, let rpm = Int(exactly: tg.rounded()) {
            parts.append("F0Tg≈\(rpm)rpm")
        } else {
            parts.append("F0Tg 读取失败")
        }
        if let config = probe.config {
            parts.append("配置=\(config.enabled ? "开启" : "关闭")（\(config.strategy.rawValue)，阈值 "
                + String(format: "%.1f", Double(config.thresholdCentiC) / 100) + "°C）")
            // v1.11 T3：温度源 + cpuSkin 探测结果 + 当前源温度（新 daemon 恒填；
            // 旧 daemon 回包键缺席 → 三字段 nil 不渲染，行形态零回归——条件渲染
            // 兼容约束同检查 8/9/13。数据经 FanDoctorProbe.config（FanStatus）承载，
            // 不另设 DoctorInputs 字段——单一真相，勿双源）。电池源温度不入线
            // （FanStatus 无电池温度回显字段——cpuSkinTempC 仅 cpuSkin 源采样）。
            if let sourceWire = config.temperatureSource {
                parts.append("温度源=\(sourceWire == 1 ? "CPU 表面" : "电池")")
            }
            if let supported = config.cpuSkinSupported {
                parts.append("CPU 表面探测=\(supported ? "支持" : "不支持")")
            }
            if let tempC = config.cpuSkinTempC {
                parts.append(String(format: "当前源温度 %.1f°C", tempC))
            }
        }
        // v1.12 D6：第二扇 F1 键族探针（keys1Present nil = 旧 CLI 未探测 → 不渲染，
        // 行形态零回归；同款介入/残留分流——双扇接管后 F1Md=1 也是合法介入态）。
        if let keys1 = probe.keys1Present {
            if keys1.contains("F1Tg") && keys1.contains("F1Md") {
                parts.append("F1 键在位（" + keys1.joined(separator: "、") + "）——双扇接管可用")
                if let md1 = probe.md1Value {
                    if FanModeValue.verdict(md: md1) == .systemRest {
                        parts.append("F1Md=3（系统停转态——低温静息）")
                    } else if md1 != 0 {
                        let intervening1 = probe.config?.enabled == true
                        if intervening1 { status = status == .warn ? .warn : .info }
                        else { status = .warn }
                        if intervening1 {
                            parts.append("F1Md=\(md1)（策略介入中——第二扇加速运行）")
                        } else if FanModeValue.residueNeedsRestore(md: md1) {
                            parts.append("F1Md=\(md1)（非系统自动值——疑似残留，daemon 未运行时可重启清理）")
                        } else {
                            parts.append("F1Md=\(md1)（非系统自动值——非守护进程写入，重启不会清理；风扇行为异常时请反馈本输出）")
                        }
                    } else {
                        parts.append("F1Md=0（系统自动）")
                    }
                } else {
                    parts.append("F1Md 读取失败")
                }
                // 0.23.27 第一批 P2-6：Int(exactly:) 纵深（同 F0Tg——非有限值落
                // 读取失败占位，不 trap；有限值输出逐字节不变）。
                if let tg1 = probe.tg1RPM, let rpm = Int(exactly: tg1.rounded()) {
                    parts.append("F1Tg≈\(rpm)rpm")
                } else {
                    parts.append("F1Tg 读取失败")
                }
            } else {
                parts.append("F1 键缺席（单风扇机型——第二扇不介入，属预期）")
            }
        }
        return DoctorCheck(name: "风扇控制", status: status, detail: parts.joined(separator: "；"))
    }

    // MARK: - 检查 13：热暂停配置（Phase 5 v1.5 增补；条件渲染同 9-12）

    /// 热钳（27 充电热保护经限充域通道执行）自该守护进程版本起才具备。
    ///（0.23.30 审核修订 B：混装窗版本门的单一事实源——CellarCoreCheck 直测消费，
    /// 故 public 照 VersionOrder 先例；doctor 检查 13 的 27 附注经它分派。）
    public static let topoffThermalClampSinceVersion = "0.23.30-alpha"

    /// 守护进程是否具备热钳：回包版本 ≥ 0.23.30。sub80 能力字面量旧守护进程
    ///（0.23.2 起）同样上报，单凭能力字面量会在混装窗（新 CLI/App + 旧守护进程）
    /// 陈述对方不具备的行为。版本缺席或不可解析 → false（不误陈）。
    public static func daemonSupportsTopoffThermalClamp(_ version: String?) -> Bool {
        guard let version else { return false }
        switch VersionOrder.compare(version, topoffThermalClampSinceVersion) {
        case .equal, .higher: return true
        case .lower, .unparseable: return false
        }
    }

    /// daemon 回读热暂停配置现态 + 是否默认值（UD-6：文案明示与风扇阈值相互独立；
    /// 恢复点 = 暂停点 − 滞回 派生，不单列）。daemon 未运行 → INFO（沿用检查 8
    /// 的安装提示覆盖，本项显式说明读不到配置）；在线但未上报两键 = 旧 daemon
    ///（R-4）→ INFO 升级提示。
    private static func thermalConfig(_ inputs: DoctorInputs) -> DoctorCheck? {
        guard inputs.thermalProbeAttempted else { return nil }
        guard let thermal = inputs.thermal else {
            if inputs.daemonStatus != nil {
                return DoctorCheck(
                    name: "热暂停配置", status: .info,
                    detail: "守护进程在线但未上报热暂停配置（旧版本 daemon，建议重装升级）"
                )
            }
            return DoctorCheck(
                name: "热暂停配置", status: .info,
                detail: "守护进程未运行，无法读取热配置"
            )
        }
        let isDefault = thermal.pauseCentiC == ThermalPolicy.default.pauseCentiC
            && thermal.hysteresisCentiC == ThermalPolicy.default.hysteresisCentiC
        var detail = "热暂停配置：≥"
            + String(format: "%.1f", Double(thermal.pauseCentiC) / 100)
            + "°C 暂停 / 滞回 "
            + String(format: "%.1f", Double(thermal.hysteresisCentiC) / 100)
            + "°C（" + (isDefault ? "默认" : "自定义") + "；与风扇阈值相互独立）"
        // 0.23.30：27 判别 = daemonStatus.capabilities 含 sub80 ∧ 回包版本 ≥ 热钳
        // 起始版本（0.23.30 审核修订 B）——能力字面量与守护进程热钳的门（路由里的
        // sub80Capable）同源，但 sub80 自 0.23.2 起的 27 终态守护进程就上报，热钳
        // 0.23.30 才有：新 CLI/App + 旧守护进程的混装窗内单凭能力字面量会陈述对方
        // 不具备的行为，版本门把附注限制在确有该行为的守护进程上（缺席/不可解析
        // → 不附注，不误陈）。先例 = 检查 15 的 capabilities 消费。
        // PASS 臂在 27 上追加执行通道附注（状态仍 PASS）；热暂停在位再附注
        //（isTempPauseAction 与 lastAction 同一判别源——lastAction 写入以「本拍
        // 评估过」为门，让位期不会误附注）。26 的 detail 逐字不变（零回归）。
        // daemon 离线时本就落 INFO 臂，无 PASS 附注。
        if inputs.daemonStatus?.capabilities?.contains(DaemonXPC.capabilitySub80) == true,
           daemonSupportsTopoffThermalClamp(inputs.daemonStatus?.version) {
            detail += "；macOS 27 经限充域通道执行（过热时把充电上限钳到当前电量、冷却后恢复目标，生效有分钟级延迟）"
            if inputs.daemonStatus?.isTempPauseAction == true {
                detail += "；当前热暂停在位"
            }
        }
        return DoctorCheck(name: "热暂停配置", status: .pass, detail: detail)
    }

    // MARK: - 检查 14：充电日程（Phase 5 v1.6 增补；条件渲染同 9-13）

    /// daemon 回读日程配置现态（开/关 + 条数 + 当前命中窗口摘要）。daemon 未运行
    /// → INFO；在线但未上报 scheduleJson = 旧 daemon（新 daemon 恒填——UD-7）→
    /// INFO 升级提示（检查 13 同款双 INFO 分支）。
    private static func chargeSchedule(_ inputs: DoctorInputs) -> DoctorCheck? {
        guard inputs.chargeScheduleProbeAttempted else { return nil }
        guard let probe = inputs.chargeSchedule else {
            if inputs.daemonStatus != nil {
                return DoctorCheck(
                    name: "充电日程", status: .info,
                    detail: "守护进程在线但未上报日程配置（旧版本 daemon，建议重装升级）"
                )
            }
            return DoctorCheck(
                name: "充电日程", status: .info,
                detail: "守护进程未运行，无法读取日程配置"
            )
        }
        var parts = ["日程\(probe.enabled ? "开启" : "关闭")（\(probe.entryCount) 个条目）"]
        if let entry = probe.activeEntry {
            parts.append("当前命中：" + entrySummary(entry))
        } else {
            parts.append("当前无命中窗口")
        }
        return DoctorCheck(name: "充电日程", status: .pass, detail: parts.joined(separator: "；"))
    }

    /// 条目摘要（检查 14 渲染词；星期 ISO 周一=1…周日=7，时段钟面 HH:mm）。
    private static func entrySummary(_ entry: ChargeScheduleEntry) -> String {
        let weekdayNames = ["一", "二", "三", "四", "五", "六", "日"]
        let weekdays = entry.weekdays.map { "周\(weekdayNames[$0 - 1])" }.joined(separator: "、")
        let action: String
        if entry.chargingDisabled == true {
            action = "放开充电"
        } else if let limit = entry.upperLimit {
            action = "限充 \(limit)%"
        } else {
            action = "无动作"
        }
        return "\(weekdays) \(clockText(entry.startMinute))-\(clockText(entry.endMinute)) \(action)"
    }

    /// 分钟数 → HH:mm 钟面文本。
    private static func clockText(_ minute: Int) -> String {
        String(format: "%02d:%02d", minute / 60, minute % 60)
    }

    // MARK: - 检查 15：原生限充共存（Phase 5 v1.7 增补；条件渲染同 9-14）

    /// 口径 = 守卫口径 blockingPolicies（物理执法事实，非手动过滤——方案 §3.3）。
    /// 判定分支（文案「请先在系统设置中关闭」只对手动限充成立，R2 P1 双口径）：
    /// - active ∧ 校准进行中（daemon 回读 isCalibrationAction）→ **FAIL**（校准充满
    ///   判据被破坏——优先级最高）；
    /// - active ∧ socLimit > L_c（Cellar 执法上限 = daemon mode=="active" 的
    ///   upperLimit）→ **WARN**（Cellar 执法生效、原生永不触发，提示二选一）；
    /// - active ∧ socLimit ≤ L_c → **INFO**（原生先执法，等效原生值——Cellar 让位）；
    /// - active ∧ daemon 未运行/未执法（L_c nil）→ INFO（等效原生值）；
    /// - known=false（detectorError）→ INFO「未知」（不计失败——守卫已 fail-open）；
    /// - 无阻断策略 → PASS 轻提示（注册态）。
    private static func nativeLimitCoexistence(_ inputs: DoctorInputs) -> DoctorCheck? {
        guard inputs.nativeLimitProbeAttempted else { return nil }
        guard let wire = inputs.nativeLimit else {
            return DoctorCheck(
                name: "原生限充共存", status: .info,
                detail: "原生限充状态不可得（未探测）"
            )
        }
        guard wire.known else {
            return DoctorCheck(
                name: "原生限充共存", status: .info,
                detail: "原生限充：检测未知（策略文件读取或解析失败，不计失败）"
            )
        }
        guard wire.active, let nativeLimit = wire.socLimit else {
            return DoctorCheck(
                name: "原生限充共存", status: .pass,
                detail: "未检测到原生限充策略（注册态）"
            )
        }
        // v0.19.20 WP-6：27 上 plist = 「任务注册残留」非「现行上限」（S4 实证：
        // batteryui 镜像与 powerd plist 都不反映 shortcut 设定值）→ active 判定
        // 失去物理意义，冲突/等效分流（26 语义）不再适用——一律 INFO 展示残留。
        // 校准冲突 FAIL 分支在 27 不可达：27 上残留非物理执法（无冲突事实）——
        // **0.23.2 注释翻新**：原「daemon 侧编排终态已拒绝校准」理由随编排退役 +
        // 校准 27 守卫绕过（startCalibrationLocked 平台判别臂，M1 同论证——域写 100
        // 覆写 MCL）双双失效；27 校准充满相由域承载通道执法（残留语义被域写 100
        // 覆写）。置于其前即 27 单一语义；冲突横幅 27 不触发（26 分支专属）。
        if inputs.osMajorVersion >= 27 {
            // 0.20.2 §1.2 门控：topoff 通道承载中（sub80 capable ∧ sub80State ==
            // .active——仅 27 可达）→ 「现行执法（上限 N%）」（N = daemon 上报
            // upperLimit——0.20.1 enforcingLimit 门同款词汇，App 仪表板同源）；
            // 残留检测原文案降为附注（plist 残留仍是事实）。否则保持残留检测
            // 原文案（采集侧零改动——DoctorInputs 已携带 daemonStatus）。
            if let daemonStatus = inputs.daemonStatus,
               daemonStatus.capabilities?.contains(DaemonXPC.capabilitySub80) == true,
               daemonStatus.sub80State == .active {
                return DoctorCheck(
                    name: "原生限充共存", status: .info,
                    detail: "现行执法（上限 \(daemonStatus.upperLimit)%）——原生限充注册残留 \(nativeLimit)%（非现行上限——macOS 27 执法由 topoff 通道接管，可忽略；如需彻底清理可在系统设置移除后重启）"
                )
            }
            return DoctorCheck(
                name: "原生限充共存", status: .info,
                detail: "原生限充注册残留 \(nativeLimit)%（非现行上限——macOS 27 执法由 Cellar 域承载通道接管，可忽略；如需彻底清理可在系统设置移除后重启）"
            )
        }
        if inputs.daemonStatus?.isCalibrationAction == true {
            let hint = wire.manualSocLimit != nil
                ? "请先在系统设置中关闭充电上限再校准"
                : "请先关闭该系统充电策略再校准"
            return DoctorCheck(
                name: "原生限充共存", status: .fail,
                detail: "原生限充 \(nativeLimit)% 与校准冲突：充满阶段无法到达 100%（校准将按超时中止）——\(hint)"
            )
        }
        // L_c 口径：daemon mode=="active" 的 upperLimit（disabled/未运行 = Cellar
        // 不执法 → 无「Cellar 先执法」前提，按原生等效值提示）。
        if let cellarLimit = inputs.daemonStatus.flatMap({ $0.mode == "active" ? $0.upperLimit : nil }) {
            if nativeLimit > cellarLimit {
                return DoctorCheck(
                    name: "原生限充共存", status: .warn,
                    detail: "原生限充 \(nativeLimit)% 高于 Cellar 上限 \(cellarLimit)%：Cellar 执法生效，"
                        + "原生策略不会触发（等效 \(cellarLimit)%）——建议二选一（关闭原生限充或停用 Cellar）"
                )
            }
            return DoctorCheck(
                name: "原生限充共存", status: .info,
                detail: "原生限充 \(nativeLimit)% 不高于 Cellar 上限 \(cellarLimit)%：原生先执法，等效 \(nativeLimit)%"
            )
        }
        return DoctorCheck(
            name: "原生限充共存", status: .info,
            detail: "原生限充 \(nativeLimit)% 生效中（Cellar daemon 未运行或未启用执法——等效原生值）"
        )
    }

    // MARK: - 检查 16：MagSafe 指示灯（Phase 5 v1.8）

    /// MagSafe LED 共存/执法检查（只读）：冲突锁存 → 警告（点名 MagHue 类工具）；
    /// 回读与设定不符（非冲突态）→ 警告；跟随正常 → PASS；undecided/unsupported
    /// / 旧 daemon 缺席 → INFO 不计失败（三态 wire 形态 supported Bool 合流——
    /// 分流细节在 daemon 探测侧，此处按 wire 展示口径降级）。
    private static func magSafeLedControl(_ inputs: DoctorInputs) -> DoctorCheck? {
        guard inputs.magSafeLedProbeAttempted else { return nil }
        guard let led = inputs.magSafeLed else {
            return DoctorCheck(
                name: "MagSafe 指示灯", status: .info,
                detail: "旧版守护进程未上报 LED 状态（升级后可查看）"
            )
        }
        guard led.supported else {
            return DoctorCheck(
                name: "MagSafe 指示灯", status: .info,
                detail: "本机不支持或检测未决（无 MagSafe 充电口机型常态——通用页 LED 节隐藏）"
            )
        }
        if led.conflict {
            return DoctorCheck(
                name: "MagSafe 指示灯", status: .warn,
                detail: "检测到其他 LED 控制写入者（疑似 MagHue 类工具）：Cellar 已暂停纠偏，灯色以对方为准——二选一"
            )
        }
        let modeText: String
        switch led.mode {
        case .off: modeText = "常灭"
        case .green: modeText = "常绿"
        case .amber: modeText = "常琥珀"
        case .system, .none: modeText = "跟随系统"
        }
        if led.readbackState == .foreign {
            return DoctorCheck(
                name: "MagSafe 指示灯", status: .warn,
                detail: "LED 设定 \(modeText) 但回读与设定不符（疑似外部写入）——下 tick 自动纠偏"
            )
        }
        return DoctorCheck(
            name: "MagSafe 指示灯", status: .pass,
            detail: "LED \(modeText)，回读一致"
        )
    }
}