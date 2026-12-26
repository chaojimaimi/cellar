// CellarCoreCheck —— WP5 doctor 检查 9–11 + 检查 3/6 扩展场景域（方案 §2.1/§2.2）
// + v0.19.8 macOS 27 感知附注两臂（用例 119，方案 §3.3：osMajorVersion=27 附注 /
// =26 既有 detail 逐字零变化）
//
// 兼容性约束（评审 P0-3）：新输入字段全缺省值 + 条件渲染——用例 65（count==7）/
// 69（count==8）已由 MainEntry.swift 既有断言钉死，本域只覆盖新字段非缺省形态。
// BTM 解析 fixture 用今日真实输出（2026-09-02 实测；含托管标识行已剔除——与
// 解析无关且非白名单字段）。

import CellarCore
import Foundation

/// doctor 扩展场景域入口（Main.main 调用）。
func runDoctorExtendedDomainScenarios() {
    let snapshot = try? BatterySnapshotParser.parse(batteryProps(), timestamp: Date())

    // ---- 检查 9：守护进程注册态解析（纯函数；launchctl print 同域可见两路线）----

    /// spawn failed 样本（2026-09-02 今日实测摘录；「更新 App 后 BTM 缓存失效」
    /// 事故同形态：job state = spawn failed + last exit code 78）。
    let spawnFailedSample = """
    system/com.cellar.daemon = {
        active count = 0
        path = (submitted by smd.332)
        type = Submitted
        managed_by = com.apple.xpc.ServiceManagement
        state = spawn scheduled

        program identifier = Contents/Library/LaunchDaemons/cellar-daemon (mode: 2)
        parent bundle identifier = com.cellar.app
        parent bundle version = 2

        domain = system
        minimum runtime = 10
        exit timeout = 10
        runs = 54
        last exit code = 78: EX_CONFIG

        semaphores = {
            successful exit => 0
        }

        endpoints = {
            "com.cellar.daemon" = {
                port = 0x14e143
                active = 0
                managed = 1
            }
        }
        job state = spawn failed
    }
    """

    /// 运行中样本（2026-09-02 同日实测形态重构：state 行转 running、exit code 归零
    /// ——恢复后真实样貌；字段布局与实测输出一致）。
    let runningSample = """
    system/com.cellar.daemon = {
        active count = 1
        type = Submitted
        managed_by = com.apple.xpc.ServiceManagement
        state = running

        program identifier = Contents/Library/LaunchDaemons/cellar-daemon (mode: 2)
        parent bundle identifier = com.cellar.app

        domain = system
        minimum runtime = 10
        exit timeout = 10
        runs = 55
        last exit code = 0
    }
    """

    check(BTMState.parseLaunchctlPrint(spawnFailedSample) == .spawnFailed,
          "BTM-1", "今日实测 spawn failed 样本 → .spawnFailed（job state + exit 78 特征）")
    check(BTMState.parseLaunchctlPrint(runningSample) == .running,
          "BTM-1", "运行中样本（state = running + program identifier）→ .running")

    check(BTMState.parseLaunchctlPrint("") == .unregistered,
          "BTM-2", "空输出（print 非零退出且无输出头）→ .unregistered")
    check(BTMState.parseLaunchctlPrint("Could not find service \"com.cellar.daemon\" in domain for system") == .unregistered,
          "BTM-2", "Could not find service → .unregistered")

    check(BTMState.parseLaunchctlPrint("random garbage output without any marker") == nil,
          "BTM-3", "有输出但无任何特征行 → nil（解析失败 = info，不误报）")

    // 宽松性：缺字段不崩（无程序行/无运行计数等已删节形态）。
    check(BTMState.parseLaunchctlPrint("state = running") == .running,
          "BTM-4", "缺字段宽松：仅 state 行 → running")
    check(BTMState.parseLaunchctlPrint("program identifier = Contents/Library/LaunchDaemons/cellar-daemon (mode: 2)") == .running,
          "BTM-4", "缺字段宽松：仅 program identifier（无失败特征）→ running")

    // 启动失败特征行族（launchd 初始化失败各形态）。
    check(BTMState.parseLaunchctlPrint("Could not find and/or execute program specified by service") == .spawnFailed,
          "BTM-5", "程序缺失特征行 → .spawnFailed")
    check(BTMState.parseLaunchctlPrint("Service could not initialize: copy_bundle_path") == .spawnFailed,
          "BTM-5", "copy_bundle_path 特征 → .spawnFailed")
    check(BTMState.parseLaunchctlPrint("exited due to exit(78)") == .spawnFailed,
          "BTM-5", "exited due to exit(78) → .spawnFailed")

    // 运行中优先于残留失败特征（本次运行正常但保留上次崩溃 exit code 不误报）。
    check(BTMState.parseLaunchctlPrint("state = running\nlast exit code = 78: EX_CONFIG") == .running,
          "BTM-6", "running 优先：残留 exit 78 不误报 spawnFailed")

    // ---- 0.23.22 §1.1：parentBundleVersion(fromPrintOutput:) 解析器（4 检共用
    // 一标签——FailureCounter 按标签去重，场景总数 +1）----

    // BTM-7：事故实测形态（2026-11-11 launchctl print 原文四行）→ 2318；同域
    // fixture spawnFailedSample 复用（:31 已含 `parent bundle version = 2` 行，
    // 形态同源）→ 2。
    let stalePinIncidentSample = """
    \tprogram identifier = Contents/Library/LaunchDaemons/cellar-daemon (mode: 2)
    \tparent bundle identifier = com.cellar.app
    \tparent bundle version = 2318
    \tBTM uuid = EF433935-8E91-427B-8F20-C0D1594611DD
    """
    check(BTMState.parentBundleVersion(fromPrintOutput: stalePinIncidentSample) == 2318
              && BTMState.parentBundleVersion(fromPrintOutput: spawnFailedSample) == 2,
          "BTM-7", "事故实测四行原文（tab 缩进 trim 后匹配）→ 2318 + 既有 spawnFailedSample fixture 同源复用 → 2")

    // BTM-7：行缺失（print 输出无该行——2026-09-02 老格式实测形态）→ nil。
    check(BTMState.parentBundleVersion(fromPrintOutput: runningSample) == nil
              && BTMState.parentBundleVersion(fromPrintOutput: "Could not find service \"com.cellar.daemon\" in domain for system") == nil,
          "BTM-7", "行缺失（老格式 runningSample / 未注册输出）→ nil（降级不误报）")

    // BTM-7：行值非数字 → nil（解析降级）。
    check(BTMState.parentBundleVersion(fromPrintOutput: "parent bundle version = abc") == nil,
          "BTM-7", "行值非数字（parent bundle version = abc）→ nil")

    // BTM-7：空输出 → nil。
    check(BTMState.parentBundleVersion(fromPrintOutput: "") == nil,
          "BTM-7", "空输出 → nil")

    // ---- 检查 3 键世代标注 + 检查 6 进程命中（并入既有检查）----

    func healthy() -> DoctorInputs {
        DoctorInputs(
            isRoot: true, smcConnected: true,
            probe: .detected(name: "tahoe", keyNames: ["CHTE"]),
            chargingEnabled: false, chargingError: nil,
            snapshot: snapshot, snapshotError: nil,
            conflict: ConflictScanResult(exact: [], generic: [])
        )
    }

    // 医生-1：检查 3 世代标注（keyPresence 非缺省时附加；不改 status；缺省零变化）。
    do {
        let report = DoctorReportGenerator.generate(DoctorInputs(
            isRoot: true, smcConnected: true,
            probe: .detected(name: "tahoe", keyNames: ["CHTE"]),
            chargingEnabled: false, chargingError: nil,
            snapshot: snapshot, snapshotError: nil,
            conflict: ConflictScanResult(exact: [], generic: []),
            keyPresence: KeyPresence(chte: true, chie: true, ch0b: false)
        ))
        check(report.checks[2].status == .pass
                && report.checks[2].detail.contains("CHTE 世代")
                && report.checks[2].detail.contains("CHIE 在位"),
              "医生-1", "tahoe + CHTE/CHIE 在位 → detail 附世代标注（status 仍 pass）")
    }
    do {
        let report = DoctorReportGenerator.generate(DoctorInputs(
            isRoot: true, smcConnected: true,
            probe: .detected(name: "legacy", keyNames: ["CH0B", "CH0C"]),
            chargingEnabled: false, chargingError: nil,
            snapshot: snapshot, snapshotError: nil,
            conflict: ConflictScanResult(exact: [], generic: []),
            keyPresence: KeyPresence(chte: false, chie: false, ch0b: true)
        ))
        check(report.checks[2].detail.contains("CH0B 世代"), "医生-1", "legacy + CH0B → CH0B 世代标注")
    }
    do {
        let report = DoctorReportGenerator.generate(healthy())
        check(!report.checks[2].detail.contains("世代") && report.checks[2].detail.contains("控制键：CHTE"),
              "医生-1", "keyPresence 缺省 → 无标注（既有 detail 零变化）")
    }

    // 医生-2：检查 6 进程命中并入（分列来源标注；warn 语义同目录命中）。
    do {
        let report = DoctorReportGenerator.generate(DoctorInputs(
            isRoot: true, smcConnected: true,
            probe: .detected(name: "tahoe", keyNames: ["CHTE"]),
            chargingEnabled: false, chargingError: nil,
            snapshot: snapshot, snapshotError: nil,
            conflict: ConflictScanResult(exact: ["batt.daemon"], generic: []),
            processHits: ["bclm[4421]", "aldente-pro[220]"]
        ))
        let check6 = report.checks[5]
        check(check6.status == .warn
                && check6.detail.contains("batt.daemon")
                && check6.detail.contains("进程命中：bclm[4421]、aldente-pro[220]"),
              "医生-2", "进程命中并入检查 6 detail（分列来源标注；warn 同目录语义）")
    }
    do {
        let report = DoctorReportGenerator.generate(DoctorInputs(
            isRoot: true, smcConnected: true,
            probe: .detected(name: "tahoe", keyNames: ["CHTE"]),
            chargingEnabled: false, chargingError: nil,
            snapshot: snapshot, snapshotError: nil,
            conflict: ConflictScanResult(exact: [], generic: []),
            processHits: []
        ))
        check(report.checks[5].status == .pass && report.checks[5].detail.contains("未检测到"),
              "医生-2", "进程扫描零命中 → 检查 6 保持 pass（processHits=[] 不抬升）")
    }

    // ---- 检查 9/10/11 渲染与条件 ---- 

    func btmInputs(state: BTMState?, attempted: Bool = true) -> DoctorInputs {
        DoctorInputs(
            isRoot: true, smcConnected: true,
            probe: .detected(name: "tahoe", keyNames: ["CHTE"]),
            chargingEnabled: false, chargingError: nil,
            snapshot: snapshot, snapshotError: nil,
            conflict: ConflictScanResult(exact: [], generic: []),
            daemonStatus: DaemonStatus(version: "0.3.1-alpha", mode: "active", upperLimit: 80, hysteresis: 2),
            daemonProbeAttempted: true,
            btmState: state,
            btmProbeAttempted: attempted
        )
    }

    // 医生-3：检查 9 四态 + 条件不渲染。
    func btmCheck(_ inputs: DoctorInputs) -> DoctorCheck {
        DoctorReportGenerator.generate(inputs).checks.first { $0.name == "守护进程注册" }!
    }
    check(btmCheck(btmInputs(state: .running)).status == .pass, "医生-3", "BTM running → PASS")
    check(btmCheck(btmInputs(state: .spawnFailed)).status == .fail
            && btmCheck(btmInputs(state: .spawnFailed)).detail.contains("sudo cellar install"),
          "医生-3", "BTM spawnFailed → FAIL（附 README「更新 App」节恢复指引）")
    let unregistered = btmCheck(btmInputs(state: .unregistered))
    check(unregistered.status == .info && unregistered.detail.contains("手工路线")
            && unregistered.detail.contains("托管路线"),
          "医生-3", "BTM unregistered → INFO（双路线文案）")
    check(btmCheck(btmInputs(state: nil)).status == .info,
          "医生-3", "BTM 解析失败（nil + attempted）→ INFO（不误报）")
    check(DoctorReportGenerator.generate(btmInputs(state: .running, attempted: false)).checks.count == 8,
          "医生-3", "BTM 未探测 → 不渲染（兼容形态 count==8）")

    // 医生-4：检查 10 版本矩阵判定表。
    func versionInputs(daemon: String?, app: String?) -> DoctorInputs {
        let daemonStatus = daemon.map {
            DaemonStatus(version: $0, mode: "active", upperLimit: 80, hysteresis: 2)
        }
        return DoctorInputs(
            isRoot: true, smcConnected: true,
            probe: .detected(name: "tahoe", keyNames: ["CHTE"]),
            chargingEnabled: false, chargingError: nil,
            snapshot: snapshot, snapshotError: nil,
            conflict: ConflictScanResult(exact: [], generic: []),
            daemonStatus: daemonStatus,
            daemonProbeAttempted: true,
            versionMatrix: VersionMatrix(
                cliVersion: "0.3.1-alpha", daemonVersion: daemon, appVersion: app
            )
        )
    }
    func versionCheck(_ inputs: DoctorInputs) -> DoctorCheck {
        DoctorReportGenerator.generate(inputs).checks.first { $0.name == "版本矩阵" }!
    }
    let aligned = versionCheck(versionInputs(daemon: "0.3.1-alpha", app: "0.3.1-alpha"))
    check(aligned.status == .pass && aligned.detail.contains("三方一致"), "医生-4", "三方一致 → PASS")
    let staleDaemon = versionCheck(versionInputs(daemon: "0.3.0-alpha", app: "0.3.1-alpha"))
    check(staleDaemon.status == .fail && staleDaemon.detail.contains("sudo cellar install"),
          "医生-4", "daemon ≠ CLI → FAIL（stale 既有语义）")
    check(versionCheck(versionInputs(daemon: "0.3.1-alpha", app: "0.3.0-alpha")).status == .warn,
          "医生-4", "App ≠ 其他 → WARN（今日实证滞后样本形态）")
    let noApp = versionCheck(versionInputs(daemon: "0.3.1-alpha", app: nil))
    check(noApp.status == .info && noApp.detail.contains("未安装"), "医生-4", "App 缺席 → INFO")
    check(versionCheck(versionInputs(daemon: nil, app: "0.3.1-alpha")).status == .info,
          "医生-4", "daemon 未运行 → INFO（无从比对）")
    check(DoctorReportGenerator.generate(DoctorInputs(
        isRoot: true, smcConnected: true,
        probe: .detected(name: "tahoe", keyNames: ["CHTE"]),
        chargingEnabled: false, chargingError: nil,
        snapshot: snapshot, snapshotError: nil,
        conflict: ConflictScanResult(exact: [], generic: []),
        daemonStatus: DaemonStatus(version: "0.3.1-alpha", mode: "active", upperLimit: 80, hysteresis: 2),
        daemonProbeAttempted: true
    )).checks.count == 8, "医生-4", "versionMatrix 缺省 → 检查 10 不渲染（7 基础 + daemon）")

    // ---- 检查 11 判定表（方案 §2.1 逐字）----

    func dischargeInputs(
        supported: Bool, chieState: Bool?, readFailed: Bool = false,
        action: OneShotAction? = nil
    ) -> DoctorInputs {
        DoctorInputs(
            isRoot: true, smcConnected: true,
            probe: .detected(name: "tahoe", keyNames: ["CHTE"]),
            chargingEnabled: false, chargingError: nil,
            snapshot: snapshot, snapshotError: nil,
            conflict: ConflictScanResult(exact: [], generic: []),
            daemonStatus: DaemonStatus(
                version: "0.3.1-alpha", mode: "active", upperLimit: 80, hysteresis: 2,
                action: action
            ),
            daemonProbeAttempted: true,
            dischargeProbe: DischargeProbe(supported: supported, chieState: chieState, readFailed: readFailed)
        )
    }
    func dischargeCheck(_ inputs: DoctorInputs) -> DoctorCheck {
        DoctorReportGenerator.generate(inputs).checks.first { $0.name == "放电能力" }!
    }
    let dischargeAction = OneShotAction(
        kind: Discharge.dischargeToLimitKind,
        startedAt: Date(timeIntervalSince1970: 0),
        deadline: Date(timeIntervalSince1970: 3600)
    )

    check(dischargeCheck(dischargeInputs(supported: false, chieState: nil)).status == .info
            && dischargeCheck(dischargeInputs(supported: false, chieState: nil)).name == "放电能力",
          "医生-5", "不支持放电 → INFO")
    check(dischargeCheck(dischargeInputs(supported: true, chieState: false, action: dischargeAction)).status == .pass,
          "医生-5", "动作活跃（dischargeToLimit）∧ CHIE 禁用 0x08 → PASS（预期态）")
    check(dischargeCheck(dischargeInputs(supported: true, chieState: true, action: dischargeAction)).status == .warn,
          "医生-5", "动作活跃但 CHIE 回读异常 → WARN")
    check(dischargeCheck(dischargeInputs(supported: true, chieState: true)).status == .pass,
          "医生-5", "无动作 + CHIE 使能 0x00 → PASS")
    let residual = dischargeCheck(dischargeInputs(supported: true, chieState: false))
    check(residual.status == .fail && residual.detail.contains("残留"), "医生-5", "无动作 + CHIE 残留禁用 0x08 → FAIL（附恢复指引）")
    check(dischargeCheck(dischargeInputs(supported: true, chieState: nil, readFailed: true)).status == .info,
          "医生-5", "CHIE 读取失败（非 root 键不可见）→ INFO（与检查 3 同降级）")
    check(DoctorReportGenerator.generate(DoctorInputs(
        isRoot: true, smcConnected: true,
        probe: .detected(name: "tahoe", keyNames: ["CHTE"]),
        chargingEnabled: false, chargingError: nil,
        snapshot: snapshot, snapshotError: nil,
        conflict: ConflictScanResult(exact: [], generic: []),
        daemonStatus: DaemonStatus(
            version: "0.3.1-alpha", mode: "active", upperLimit: 80, hysteresis: 2
        ),
        daemonProbeAttempted: true
    )).checks.count == 8, "医生-5", "dischargeProbe 缺省 → 检查 11 不渲染")

    // 医生-6：CLI 全探测路径输入形态 → 十二项全渲染（编号/顺序钉死）。
    do {
        let full = DoctorInputs(
            isRoot: true, smcConnected: true,
            probe: .detected(name: "tahoe", keyNames: ["CHTE"]),
            chargingEnabled: false, chargingError: nil,
            snapshot: snapshot, snapshotError: nil,
            conflict: ConflictScanResult(exact: [], generic: []),
            daemonStatus: DaemonStatus(
                version: "0.5.0-alpha", mode: "active", upperLimit: 80, hysteresis: 2
            ),
            daemonProbeAttempted: true,
            keyPresence: KeyPresence(chte: true, chie: true, ch0b: false),
            processHits: [],
            btmState: .running, btmProbeAttempted: true,
            versionMatrix: VersionMatrix(
                cliVersion: "0.5.0-alpha", daemonVersion: "0.5.0-alpha", appVersion: "0.5.0-alpha"
            ),
            dischargeProbe: DischargeProbe(supported: true, chieState: true, readFailed: false),
            fanProbe: FanDoctorProbe(
                keysPresent: ["F0Tg", "F0Md", "F0Ac", "F0Mn", "F0Mx"],
                mdValue: 0, tgRPM: 1350, config: nil
            )
        )
        let report = DoctorReportGenerator.generate(full)
        check(report.checks.count == 12, "医生-6", "全探测输入 → 12 项（7 基础 + daemon + BTM + 版本 + 放电 + 风扇）")
        check(report.checks[8].name == "守护进程注册" && report.checks[9].name == "版本矩阵"
                && report.checks[10].name == "放电能力" && report.checks[11].name == "风扇控制",
              "医生-6", "新增四项追加在既有 8 项之后（编号 9/10/11/12）")
        check(report.checks[10].status == .pass, "医生-6", "放电能力：无动作 + CHIE 使能 → PASS（全绿样本）")
        check(report.checks[11].status == .pass, "医生-6", "风扇控制：键在位 + F0Md=0 → PASS（全绿样本）")
        check(report.worstStatus == .pass && report.exitCode == 0, "医生-6", "全绿样本不抬升退出码")
    }

    // ---- Phase 5 v1.8 检查 16：MagSafe 指示灯（方案 §3.3 分支矩阵）----

    /// LED wire 便捷构造（daemon 侧 wireStatus 直通形态；函数内嵌套——快照复用
    /// 本函数既有的 `snapshot` 局部量）。
    func ledInputs(
        _ led: MagSafeLEDStatus?, attempted: Bool = true,
        daemonStatus: DaemonStatus? = nil
    ) -> DoctorInputs {
        DoctorInputs(
            isRoot: true, smcConnected: true,
            probe: .detected(name: "tahoe", keyNames: ["CHTE"]),
            chargingEnabled: false, chargingError: nil,
            snapshot: snapshot, snapshotError: nil,
            conflict: ConflictScanResult(exact: [], generic: []),
            daemonStatus: daemonStatus, daemonProbeAttempted: true,
            magSafeLed: led, magSafeLedProbeAttempted: attempted
        )
    }

    // 医生-7：attempted 缺省 → 检查 16 不渲染（缺省零渲染纪律，count 断言）。
    check(DoctorReportGenerator.generate(ledInputs(nil, attempted: false)).checks.count == 8,
          "医生-7", "magSafeLedProbeAttempted 缺省 → 检查 16 不渲染（7 基础 + daemon）")

    // 医生-8：旧 daemon（daemonStatus 无 magSafeLed 字段值 → wire nil）→ INFO。
    check(DoctorReportGenerator.generate(ledInputs(nil)).checks[8].status == .info
              && DoctorReportGenerator.generate(ledInputs(nil)).checks[8].name == "MagSafe 指示灯",
          "医生-8", "旧 daemon 缺席 → INFO 升级提示（渲染但不计失败）")

    // 医生-9：unsupported → INFO（机型常态）。
    check(DoctorReportGenerator.generate(ledInputs(
        MagSafeLED.wireStatus(mode: nil, supportState: .unsupported, readbackRaw: nil)
    )).checks[8].status == .info, "医生-9", "unsupported → INFO（通用页隐藏同语义）")

    // 医生-10：跟随系统 + 色值回读（寄存器常态）→ PASS（system 态合法四值=一致）。
    do {
        let report = DoctorReportGenerator.generate(ledInputs(
            MagSafeLED.wireStatus(mode: nil, supportState: .supported, readbackRaw: 0x04)
        ))
        check(report.checks[8].status == .pass
                  && report.checks[8].detail.contains("跟随系统"),
              "医生-10", "跟随系统 + 琥珀回读 → PASS（系统自管理域不误报他写）")
    }

    // 医生-11：常灭 + 回读一致 → PASS。
    check(DoctorReportGenerator.generate(ledInputs(
        MagSafeLED.wireStatus(mode: .off, supportState: .supported, readbackRaw: 0x01)
    )).checks[8].status == .pass, "医生-11", "常灭 + 回读一致 → PASS")

    // 医生-12：冲突锁存 → WARN 点名 MagHue。
    do {
        var led = MagSafeLED.wireStatus(mode: .green, supportState: .supported, readbackRaw: 0x04)
        led.conflict = true
        let ledCheck = DoctorReportGenerator.generate(ledInputs(led)).checks[8]
        check(ledCheck.status == .warn && ledCheck.detail.contains("MagHue"),
              "医生-12", "冲突锁存 → WARN 点名 MagHue（二选一指引）")
    }

    // 医生-13：回读不符（非冲突态）→ WARN（自动纠偏注记）。
    do {
        let ledCheck = DoctorReportGenerator.generate(ledInputs(
            MagSafeLED.wireStatus(mode: .green, supportState: .supported, readbackRaw: 0x04)
        )).checks[8]
        check(ledCheck.status == .warn && ledCheck.detail.contains("自动纠偏"),
              "医生-13", "回读不符 → WARN（非冲突态走纠偏通道）")
    }

    // 医生-14：全探测输入 → 十六项全渲染（编号 16 追加在检查 15 之后）。
    do {
        var daemon = DaemonStatus(
            version: "0.14.0-alpha", mode: "active", upperLimit: 80, hysteresis: 2
        )
        daemon.magSafeLed = MagSafeLED.wireStatus(
            mode: .system, supportState: .supported, readbackRaw: 0x04
        )
        let report = DoctorReportGenerator.generate(DoctorInputs(
            isRoot: true, smcConnected: true,
            probe: .detected(name: "tahoe", keyNames: ["CHTE"]),
            chargingEnabled: false, chargingError: nil,
            snapshot: snapshot, snapshotError: nil,
            conflict: ConflictScanResult(exact: [], generic: []),
            daemonStatus: daemon, daemonProbeAttempted: true,
            magSafeLed: daemon.magSafeLed, magSafeLedProbeAttempted: true
        ))
        check(report.checks.count == 9, "医生-14", "本域输入形态 → 9 项（7 基础 + daemon + LED；15/16 类检查需各自探测输入）")
        check(report.checks[8].name == "MagSafe 指示灯", "医生-14", "检查 16 渲染在位")
    }

    // ---- 检查 3/4 macOS 27 感知附注（v0.19.8 G5，方案 §3.3；osMajorVersion 注入
    // 两臂，B4——不直读 ProcessInfo，保纯函数可测性）----

    /// 用例 119 fixture：macOS 27 现实形态（CHTE 系被移除 → 探测 noneAvailable →
    /// chargingEnabled/chargingError 双 nil → 控制键走「输入域外」FAIL 臂）。
    func readOnlyInputs(osMajorVersion: Int) -> DoctorInputs {
        DoctorInputs(
            isRoot: true, smcConnected: true,
            probe: .noneAvailable,
            chargingEnabled: nil, chargingError: nil,
            snapshot: snapshot, snapshotError: nil,
            conflict: ConflictScanResult(exact: [], generic: []),
            osMajorVersion: osMajorVersion
        )
    }

    // 用例 119 臂一：osMajorVersion=27 → 后端 noneAvailable detail 与控制键 FAIL
    // detail 均附附注（status 不变：info / fail）。
    do {
        let report = DoctorReportGenerator.generate(readOnlyInputs(osMajorVersion: 27))
        let backend = report.checks[2]
        check(backend.status == .info
                && backend.detail.contains("macOS 27 移除了 CHTE 系 SMC 控制键")
                && backend.detail.contains("监控功能不受影响"),
              "用例119", "27：后端 noneAvailable detail 附 macOS 27 附注（status 仍 info）")
        let charging = report.checks[3]
        check(charging.status == .fail
                && charging.detail.contains("macOS 27 移除了 CHTE 系 SMC 控制键"),
              "用例119", "27：控制键 FAIL detail 附 macOS 27 附注")
    }
    // 用例 119 臂二：osMajorVersion=26 → 既有 detail 零变化（逐字断言，既有断言
    // 语义可测化）；缺省构造（约 40 处既有构造点形态）同样零附注。
    // 0.20.1 §4 文案诚实化：noneAvailable 限定语按运行身份分流（root 探测 = 确定
    // 性事实）——本 fixture isRoot: true，逐字断言同步为 root 措辞（非 root 原文
    // 由 RobustnessDomain 热修-医生-6 钉死）。
    do {
        let report = DoctorReportGenerator.generate(readOnlyInputs(osMajorVersion: 26))
        check(report.checks[2].detail == "只读模式：未探测到可用控制后端（root 身份探测，结论确定）",
              "用例119", "26：后端 noneAvailable detail 逐字不变（0.20.1 §4 root 措辞）")
        check(report.checks[3].detail == "控制键状态未知（读取异常）",
              "用例119", "26：控制键 FAIL detail 逐字不变")
        // 缺省臂（R 复审 P3-1 加固）：与 readOnlyInputs 同形态（noneAvailable +
        // chargingEnabled/chargingError 双 nil——附注的两个渲染臂）但省略
        // osMajorVersion，逐字断言钉死 init 默认值 26（若有人改默认 27 此断言即红）。
        let defaulted = DoctorReportGenerator.generate(DoctorInputs(
            isRoot: true, smcConnected: true,
            probe: .noneAvailable, chargingEnabled: nil, chargingError: nil,
            snapshot: snapshot, snapshotError: nil,
            conflict: ConflictScanResult(exact: [], generic: [])
        ))
        check(defaulted.checks[2].detail == "只读模式：未探测到可用控制后端（root 身份探测，结论确定）"
                && !defaulted.checks[2].detail.contains("macOS 27"),
              "用例119", "osMajorVersion 缺省（默认 26）→ noneAvailable detail 逐字零附注（既有构造点零改动）")
    }

    // ---- 0.20 M1a：检查 4 的 27 控制面分支（§2.3 工单第 7 项）+ 检查 11 控制面臂
    //      + 检查 18 topoff 域（root 只读展示）----

    /// 27 控制面 fixture：noneAvailable + dischargeProbe（controlPlane 注入）。
    func planeInputs(
        _ plane: RuntimeProbe.DischargeControlPlane?, chieState: Bool? = nil,
        osMajorVersion: Int = 27
    ) -> DoctorInputs {
        DoctorInputs(
            isRoot: true, smcConnected: true,
            probe: .noneAvailable,
            chargingEnabled: nil, chargingError: nil,
            snapshot: snapshot, snapshotError: nil,
            conflict: ConflictScanResult(exact: [], generic: []),
            dischargeProbe: DischargeProbe(
                supported: false, chieState: chieState, readFailed: false, controlPlane: plane
            ),
            osMajorVersion: osMajorVersion
        )
    }

    // 医生-18：检查 4 三臂——CHIE 可写 → info「放电控制面可用（CHIE）」；非 root
    // 可写性未知 → info；探针失败 → fail「放电控制面不可用」。
    do {
        let writable = DoctorReportGenerator.generate(planeInputs(.writable)).checks[3]
        check(writable.status == .info
                && writable.detail.contains("放电控制面可用（CHIE）")
                && writable.detail.contains("编排/topoff 通道"),
              "医生-18", "27 ∧ CHIE 可写 → 检查 4 info（充电执法经编排/topoff 通道——诚实化，不再一刀切 FAIL）")
        let unknown = DoctorReportGenerator.generate(planeInputs(.writabilityUnknown)).checks[3]
        check(unknown.status == .info && unknown.detail.contains("可写性未知")
                && unknown.detail.contains("只读契约"),
              "医生-18", "27 ∧ 可写性未探测（doctor 只读契约）→ 检查 4 info（如实上报，不误报）")
        let unavailable = DoctorReportGenerator.generate(planeInputs(.unavailable)).checks[3]
        check(unavailable.status == .fail && unavailable.detail.contains("放电控制面不可用"),
              "医生-18", "27 ∧ CHIE 探针失败 → 检查 4 fail（放电控制面不可用）")
        // 26 同形态（controlPlane 非 nil 但 osMajor 26）→ 既有 FAIL 臂（平台门语义）。
        let on26 = DoctorReportGenerator.generate(planeInputs(.writable, osMajorVersion: 26)).checks[3]
        check(on26.status == .fail && on26.detail == "控制键状态未知（读取异常）",
              "医生-18", "26 不走 27 分支 → 既有 FAIL detail 逐字不变（26 行为零变化）")
    }

    // 医生-19：检查 11 控制面臂——27 writable 与 supported 等效可用；unavailable
    // 专属文案；writabilityUnknown 走「放电不可用」既有文案。
    do {
        let available = dischargeCheck(DoctorInputs(
            isRoot: true, smcConnected: true,
            probe: .noneAvailable, chargingEnabled: nil, chargingError: nil,
            snapshot: snapshot, snapshotError: nil,
            conflict: ConflictScanResult(exact: [], generic: []),
            dischargeProbe: DischargeProbe(
                supported: false, chieState: true, readFailed: false,
                controlPlane: .writable
            )
        ))
        check(available.status == .pass && available.detail.contains("适配器已使能"),
              "医生-19", "27 ∧ CHIE 控制面可写 ∧ 无动作 ∧ CHIE=0x00 → PASS（与 supported 等效判定表）")
        let unavailable = dischargeCheck(DoctorInputs(
            isRoot: true, smcConnected: true,
            probe: .noneAvailable, chargingEnabled: nil, chargingError: nil,
            snapshot: snapshot, snapshotError: nil,
            conflict: ConflictScanResult(exact: [], generic: []),
            dischargeProbe: DischargeProbe(
                supported: false, chieState: nil, readFailed: false,
                controlPlane: .unavailable
            )
        ))
        check(unavailable.status == .info && unavailable.detail.contains("放电控制面不可用"),
              "医生-19", "27 ∧ CHIE 探针失败 → INFO「放电控制面不可用」（平台事实，非机器故障）")
        let unknown = dischargeCheck(DoctorInputs(
            isRoot: true, smcConnected: true,
            probe: .noneAvailable, chargingEnabled: nil, chargingError: nil,
            snapshot: snapshot, snapshotError: nil,
            conflict: ConflictScanResult(exact: [], generic: []),
            dischargeProbe: DischargeProbe(
                supported: false, chieState: nil, readFailed: false,
                controlPlane: .writabilityUnknown
            )
        ))
        check(unknown.status == .info && unknown.detail.contains("CHIE 在位但可写性未知")
                && unknown.detail.contains("只读契约"),
              "医生-19", "27 ∧ 可写性未探测（doctor 只读契约 writeProbe: false）→ INFO（与检查 4「在位」口径一致，检查间不打架）")
    }

    // 医生-20：检查 18 topoff 域（采集纯函数 + 渲染条件三态）。
    do {
        // parseInt：整数串 → Int；文本/空 → nil。
        check(TopoffDomainDoctorProbe.parseInt(" 90 \n") == 90, "医生-20", "defaults read 整数输出解析（trim）")
        check(TopoffDomainDoctorProbe.parseInt("abc") == nil && TopoffDomainDoctorProbe.parseInt("") == nil,
              "医生-20", "非整数输出 → nil（键缺席/异常形态）")
        // 非 root → 受限形态（诚实标注，不误报）。
        let nonRoot = TopoffDomainDoctorProbe.collect(isRoot: false) { _, _ in ("", 0) }
        check(nonRoot.domainPresent == false && nonRoot.readDetail?.contains("非 root") == true,
              "医生-20", "非 root → 受限形态（sudo 复核指引）")
        // 域缺席（干净机器）：defaults read 非零退出 → 未创建展示。
        let absent = TopoffDomainDoctorProbe.collect(isRoot: true) { _, args in
            args.count == 3 ? ("The domain/default pair does not exist", 1) : ("", 1)
        }
        check(absent.domainPresent == false && absent.readDetail?.contains("域未创建") == true,
              "医生-20", "域缺席 → 「干净形态」展示（R2-P2：存在性仅诊断展示用）")
        // 域在位：两键解析（MCLFeatureState=1 / mclLimitValue=90——SMC-NOTES §11.5 E0 原值）。
        let present = TopoffDomainDoctorProbe.collect(isRoot: true) { _, args in
            if args.count == 2 { return ("MCLFeatureState = 1\nmclLimitValue = 90", 0) }
            if args.last == "MCLFeatureState" { return ("1", 0) }
            if args.last == "mclLimitValue" { return ("90", 0) }
            return ("", 1)
        }
        check(present.domainPresent == true && present.featureState == 1 && present.mclLimit == 90
                && present.readDetail == nil,
              "医生-20", "域在位 → 两键解析（0.19.20 实验期残留形态如实展示）")
        // 渲染：attempted 缺省零渲染；非 root / 在位两臂 info（恒不抬退出码）。
        check(!DoctorReportGenerator.generate(DoctorInputs(
            isRoot: true, smcConnected: true,
            probe: .noneAvailable, chargingEnabled: nil, chargingError: nil,
            snapshot: snapshot, snapshotError: nil,
            conflict: ConflictScanResult(exact: [], generic: [])
        )).checks.contains { $0.name == "topoff 域" },
              "医生-20", "attempted 缺省 → 检查 18 零渲染（既有 count 断言零回归）")
        let rendered = DoctorReportGenerator.generate(DoctorInputs(
            isRoot: false, smcConnected: true,
            probe: .noneAvailable, chargingEnabled: nil, chargingError: nil,
            snapshot: snapshot, snapshotError: nil,
            conflict: ConflictScanResult(exact: [], generic: []),
            topoffDomain: nonRoot, topoffDomainProbeAttempted: true
        ))
        let topoffCheck = rendered.checks.last
        check(topoffCheck?.name == "topoff 域" && topoffCheck?.status == .info,
              "医生-20", "检查 18 渲染 info（不抬退出码——展示/残留诊断定位）")
    }

    // ---- 0.23.17 §2.5：检查 10 方向修正（VersionOrder 四分支改型）----

    // 医生-21：VersionOrder 落后/相等（数值三元组序；后缀不参与序——形态同即等，
    // 不引入 pre-release 语义）。
    check(VersionOrder.compare("0.3.0-alpha", "0.3.1-alpha") == .lower,
          "医生-21", "落后（minor 位）")
    check(VersionOrder.compare("0.23.16-alpha", "0.23.17-alpha") == .lower,
          "医生-21", "落后（patch 位）")
    check(VersionOrder.compare("0.23.16", "0.23.16-alpha") == .equal
              && VersionOrder.compare("0.23.16-alpha", "0.23.16-beta") == .equal,
          "医生-21", "后缀不参与序（无后缀/异后缀同三元组皆 equal）")
    check(VersionOrder.compare("1.2.3-alpha", "1.2.3-alpha") == .equal,
          "医生-21", "全等")

    // 医生-22：VersionOrder 超前（App-only 批常态形态——App 0.23.17 对协议 0.23.16）。
    check(VersionOrder.compare("0.23.17-alpha", "0.23.16-alpha") == .higher,
          "医生-22", "超前（patch 位）")
    check(VersionOrder.compare("1.0.0-alpha", "0.99.99-alpha") == .higher,
          "医生-22", "超前（major 位跨档）")
    check(VersionOrder.compare("0.3.10-alpha", "0.3.9-alpha") == .higher,
          "医生-22", "数值序非字典序（10 > 9）")

    // 医生-23：VersionOrder 形态非法（unparseable 如实降级，不误报）。
    check(VersionOrder.compare("", "0.3.1-alpha") == .unparseable, "医生-23", "空串")
    check(VersionOrder.compare("abc", "0.3.1-alpha") == .unparseable, "医生-23", "非整数段")
    check(VersionOrder.compare("1.2", "0.3.1-alpha") == .unparseable, "医生-23", "两段")
    check(VersionOrder.compare("01.2.3", "0.3.1-alpha") == .unparseable, "医生-23", "前导零拒绝（形态严格性）")
    check(VersionOrder.compare("0.3.1-alpha", "garbage") == .unparseable,
          "医生-23", "rhs 非法同样 unparseable（对称）")
    check(VersionOrder.compare("1.2.3-rc.1", "1.2.3") == .equal,
          "医生-23", "多段后缀剥除（首个 - 起不参与序）")

    // 医生-24：检查 10 四分支——App < CLI → WARN（滞后指引原语义保留）。
    do {
        let lagging = versionCheck(versionInputs(daemon: "0.3.1-alpha", app: "0.3.0-alpha"))
        check(lagging.status == .warn && lagging.detail.contains("App 版本滞后")
                  && lagging.detail.contains("替换 /Applications/Cellar.app"),
              "医生-24", "App < CLI → WARN（滞后原语义——文案逐字保留）")
    }

    // 医生-25：App > CLI → PASS 新文案（App-only 批常态——daemon == CLI 同协议
    // 版本、App marketing 版本超前；升级免重装验收形态）。
    do {
        let aheadInputs = DoctorInputs(
            isRoot: true, smcConnected: true,
            probe: .detected(name: "tahoe", keyNames: ["CHTE"]),
            chargingEnabled: false, chargingError: nil,
            snapshot: snapshot, snapshotError: nil,
            conflict: ConflictScanResult(exact: [], generic: []),
            daemonStatus: DaemonStatus(version: "0.23.16-alpha", mode: "active", upperLimit: 80, hysteresis: 2),
            daemonProbeAttempted: true,
            versionMatrix: VersionMatrix(
                cliVersion: "0.23.16-alpha", daemonVersion: "0.23.16-alpha", appVersion: "0.23.17-alpha"
            )
        )
        let ahead = versionCheck(aheadInputs)
        check(ahead.status == .pass
                  && ahead.detail.contains("daemon 协议 0.23.16-alpha · App 0.23.17-alpha")
                  && ahead.detail.contains("App 超前——App-only 批常态，无需重装守护进程"),
              "医生-25", "App > CLI → PASS（App 超前新文案——§2.5 逐字）")
    }

    // 医生-26：相等 → PASS 原文案 + 形态非法 → INFO。
    do {
        let aligned = versionCheck(versionInputs(daemon: "0.3.1-alpha", app: "0.3.1-alpha"))
        check(aligned.status == .pass && aligned.detail.contains("三方一致"),
              "医生-26", "相等 → PASS（三方一致原文案）")
        let malformed = versionCheck(versionInputs(daemon: "0.3.1-alpha", app: "future"))
        check(malformed.status == .info && malformed.detail.contains("App 版本形态无法比对（future）"),
              "医生-26", "形态非法 → INFO（不误报——文案逐字）")
    }

    // 医生-源钉-1：daemonVersion 常量字面量反钉（本批 App-only 红线——防顺手
    // bump；打包脚本 DAEMON_VERSION 行锚提取唯一匹配的同源前提）+ CLI 字面量 ==
    // daemonVersion 同步钉 + 纪律段/0.23.16 条目纠错/CLI 注释纠偏在位（§2.6）。
    do {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // Sources/CellarCoreCheck
            .deletingLastPathComponent()   // Sources
            .deletingLastPathComponent()   // 仓库根
        func source(_ relativePath: String) -> String {
            let url = repoRoot.appendingPathComponent(relativePath)
            guard let data = try? Data(contentsOf: url),
                  let text = String(data: data, encoding: .utf8) else {
                check(false, "医生-源钉-1", "源文件读取失败：\(relativePath)（结构钉面依赖仓库布局）")
                return ""
            }
            return text
        }
        let daemonXPCSrc = source("Sources/CellarCore/Daemon/DaemonXPC.swift")
        let cliSrc = source("Sources/CellarCLI/Cellar.swift")
        let constantLines = daemonXPCSrc.split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.hasPrefix("public static let daemonVersion = ") }
        check(constantLines.count == 1 && constantLines[0].contains("\"0.23.28-alpha\""),
              "医生-源钉-1", "daemonVersion 常量唯一且为 0.23.28-alpha（0.23.28 深审第二批睡眠钩子放行安全 + 风扇 Md=3 判读批——daemon 行为变更 bump，B2）")
        check(cliSrc.contains("version: \"0.23.28-alpha\","),
              "医生-源钉-1", "CLI version 字面量 == daemonVersion（同为协议版本口径——0.23.28 双锚同步）")
        check(daemonXPCSrc.contains("0.23.17 起显式化") && daemonXPCSrc.contains("App-only 批不再 bump 常量"),
              "医生-源钉-1", "版本史纪律段 + 0.23.16 条目纠错在位（§2.6 原文照落）")
        check(!cliSrc.contains("随发版必更") && cliSrc.contains("仅 daemon 行为/协议变更时 bump"),
              "医生-源钉-1", "CLI 注释纠偏在位（「随发版必更」退役——随 daemonVersion 同步新语义，字面量本体不动）")
    }
}
