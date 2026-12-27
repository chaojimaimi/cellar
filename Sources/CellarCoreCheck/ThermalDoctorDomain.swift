// CellarCoreCheck —— Phase 5 v1.5 doctor 热暂停配置检查项场景域（方案 §2.2 doctor
// 检查 13 / §2.4 组装项；与 ThermalPolicyDomain.swift 同域拆分——FanDoctorDomain
// 先例，使各文件保持在 400 行内）

import CellarCore
import Foundation

/// doctor 检查 13 fixture（照 FanDoctorDomain 基准输入形态）。
private func thermalDoctorInputs(
    thermal: ThermalStatus?, daemonStatus: DaemonStatus? = nil, attempted: Bool = true
) -> DoctorInputs {
    DoctorInputs(
        isRoot: true, smcConnected: true,
        probe: .detected(name: "tahoe", keyNames: ["CHTE"]),
        chargingEnabled: false, chargingError: nil,
        snapshot: nil, snapshotError: nil,
        conflict: ConflictScanResult(exact: [], generic: []),
        daemonStatus: daemonStatus,
        thermal: thermal,
        thermalProbeAttempted: attempted
    )
}

// MARK: - doctor thermalConfig 组装（方案 §2.4；5 场景）
/// doctor 热配置场景域入口（Main.main 调用；断言经 MainEntry.swift 的 internal 助手）。
func runThermalDoctorDomainScenarios() throws {
    // 医生热-1：thermalProbeAttempted=false → 检查不渲染（既有十二项断言零回归）。
    do {
        let report = DoctorReportGenerator.generate(
            thermalDoctorInputs(thermal: nil, attempted: false)
        )
        check(!report.checks.contains { $0.name == "热暂停配置" },
              "医生热-1", "未探测 → 不渲染（条件渲染兼容，照检查 9-12 先例）")
    }
    // 医生热-2：默认配置 → PASS「≥40.0°C 暂停 / 滞回 3.0°C（默认…）」。
    do {
        let report = DoctorReportGenerator.generate(thermalDoctorInputs(thermal: ThermalStatus()))
        let item = report.checks.first { $0.name == "热暂停配置" }
        check(item?.status == .pass && item?.detail.contains("≥40.0°C 暂停 / 滞回 3.0°C") == true
                && item?.detail.contains("（默认") == true,
              "医生热-2", "默认配置 → PASS + 默认标注（验收判据字面）")
        check(item?.detail.contains("与风扇阈值相互独立") == true,
              "医生热-2", "文案明示两套配置独立（UD-6）")
    }
    // 医生热-3：自定义配置 →「（自定义」标注（38.0/5.0）。
    do {
        let report = DoctorReportGenerator.generate(
            thermalDoctorInputs(thermal: ThermalStatus(pauseCentiC: 3800, hysteresisCentiC: 500))
        )
        let item = report.checks.first { $0.name == "热暂停配置" }
        check(item?.status == .pass && item?.detail.contains("≥38.0°C 暂停 / 滞回 5.0°C") == true
                && item?.detail.contains("（自定义") == true,
              "医生热-3", "自定义配置 → PASS + 自定义标注（阈值平移可见化）")
    }
    // 医生热-4：daemon 未运行（thermal nil ∧ daemonStatus nil）→ INFO。
    do {
        let report = DoctorReportGenerator.generate(thermalDoctorInputs(thermal: nil))
        let item = report.checks.first { $0.name == "热暂停配置" }
        check(item?.status == .info && item?.detail.contains("未运行，无法读取热配置") == true,
              "医生热-4", "daemon 缺席 → INFO「未运行，无法读取热配置」（info 不抬退出码——该性质由既有用例 66 钉死）")
    }
    // 医生热-5：在线但未上报两键 = 旧 daemon（R-4）→ INFO 升级提示。
    do {
        let oldDaemon = DaemonStatus(version: "0.9.0-alpha", mode: "active", upperLimit: 80, hysteresis: 2)
        let report = DoctorReportGenerator.generate(thermalDoctorInputs(thermal: nil, daemonStatus: oldDaemon))
        let item = report.checks.first { $0.name == "热暂停配置" }
        check(item?.status == .info && item?.detail.contains("旧版本 daemon") == true,
              "医生热-5", "旧 daemon 在线 → INFO 升级提示（与「未运行」措辞区分）")
    }

    // MARK: - 0.23.30 macOS 27 限充域通道热钳附注（§3.8；PASS 臂追加，状态仍 PASS）

    // 医生热-6：daemonStatus 的 capabilities 含 sub80 ∧ 默认配置 → PASS，detail 含
    // 「macOS 27 经限充域通道执行」（27 执行通道附注——判别与守护进程热钳门同源）。
    do {
        let daemon27 = DaemonStatus(
            version: "0.23.30-alpha", mode: "active", upperLimit: 80, hysteresis: 2,
            capabilities: ["orchestration", "sub80"])
        let report = DoctorReportGenerator.generate(
            thermalDoctorInputs(thermal: ThermalStatus(), daemonStatus: daemon27))
        let item = report.checks.first { $0.name == "热暂停配置" }
        check(item?.status == .pass
                && item?.detail.contains("macOS 27 经限充域通道执行（过热时把充电上限钳到当前电量、冷却后恢复目标，生效有分钟级延迟）") == true,
              "医生热-6", "sub80 能力 ∧ 默认配置 → PASS + 27 执行通道附注（状态仍 PASS）")
        check(item?.detail.contains("与风扇阈值相互独立") == true,
              "医生热-6", "附注追加在既有 detail 之后（既有文案保留）")
    }
    // 医生热-7：同上 ∧ daemonStatus.lastAction == "enforce:tempPause" → detail 含
    // 「当前热暂停在位」（isTempPauseAction 与 lastAction 同一判别源——让位期不误附注）。
    do {
        let paused27 = DaemonStatus(
            version: "0.23.30-alpha", mode: "active", upperLimit: 80, hysteresis: 2,
            lastAction: "enforce:tempPause",
            capabilities: ["orchestration", "sub80"])
        let report = DoctorReportGenerator.generate(
            thermalDoctorInputs(thermal: ThermalStatus(), daemonStatus: paused27))
        let item = report.checks.first { $0.name == "热暂停配置" }
        check(item?.status == .pass && item?.detail.contains("当前热暂停在位") == true,
              "医生热-7", "热暂停在位 → 追加「；当前热暂停在位」（27 上该字面量现可产生——热钳接线）")
        // 非热暂停字面量 → 不附注（判别源单一）。
        let idle27 = DaemonStatus(
            version: "0.23.30-alpha", mode: "active", upperLimit: 80, hysteresis: 2,
            lastAction: "enforce:noop",
            capabilities: ["orchestration", "sub80"])
        let idleReport = DoctorReportGenerator.generate(
            thermalDoctorInputs(thermal: ThermalStatus(), daemonStatus: idle27))
        let idleItem = idleReport.checks.first { $0.name == "热暂停配置" }
        check(idleItem?.detail.contains("当前热暂停在位") == false,
              "医生热-7", "lastAction 非热暂停 → 不附注（同一判别源，无误报）")
    }
    // 医生热-8：无 sub80 能力（26 形态：capabilities 缺席 / 不含 sub80）detail 与
    // 现行逐字相等（零回归——附注只在 27 门内追加）。
    do {
        let expectedDetail = "热暂停配置：≥40.0°C 暂停 / 滞回 3.0°C（默认；与风扇阈值相互独立）"
        let daemon26Nil = DaemonStatus(version: "0.9.0-alpha", mode: "active", upperLimit: 80, hysteresis: 2)
        let reportNil = DoctorReportGenerator.generate(
            thermalDoctorInputs(thermal: ThermalStatus(), daemonStatus: daemon26Nil))
        check(reportNil.checks.first { $0.name == "热暂停配置" }?.detail == expectedDetail,
              "医生热-8", "capabilities 缺席（旧 daemon）→ detail 逐字不变")
        let daemon26Other = DaemonStatus(
            version: "0.23.30-alpha", mode: "active", upperLimit: 80, hysteresis: 2,
            capabilities: ["discharge"])
        let reportOther = DoctorReportGenerator.generate(
            thermalDoctorInputs(thermal: ThermalStatus(), daemonStatus: daemon26Other))
        check(reportOther.checks.first { $0.name == "热暂停配置" }?.detail == expectedDetail,
              "医生热-8", "capabilities 不含 sub80（26 后端形态）→ detail 逐字不变")
        // 26 形态即使 lastAction 恰为热暂停字面量也不附注（无 27 执行通道）。
        let daemon26Paused = DaemonStatus(
            version: "0.9.0-alpha", mode: "active", upperLimit: 80, hysteresis: 2,
            lastAction: "enforce:tempPause")
        let reportPaused = DoctorReportGenerator.generate(
            thermalDoctorInputs(thermal: ThermalStatus(), daemonStatus: daemon26Paused))
        check(reportPaused.checks.first { $0.name == "热暂停配置" }?.detail == expectedDetail,
              "医生热-8", "26 形态 ∧ 热暂停字面量 → 附注零出现（26 的 detail 逐字不变）")
    }

    // MARK: - 0.23.30 审核修订 B：守护进程版本门（code-reviewer P3-1——混装窗防误陈）

    // 医生热-9：sub80 能力在位时附注经版本门分派——0.23.29-alpha（热钳前）→ 无附注；
    // daemon 缺席（版本经可选链为 nil——DaemonStatus.version 非 Optional，缺席形态
    // 只能由 daemonStatus 整体缺席表达）→ 无附注；版本不可解析 → 无附注；
    // 0.23.31-alpha（≥ 起始版本）→ 有附注。附注必须以「守护进程确有该行为」为前提：
    // sub80 自 0.23.2 起的 27 终态守护进程就上报，热钳 0.23.30 才有，新 CLI/App +
    // 旧守护进程的混装窗内单凭能力字面量会陈述对方不具备的行为。
    do {
        let noteText = "macOS 27 经限充域通道执行"
        func itemFor(_ daemon: DaemonStatus?) -> DoctorCheck? {
            DoctorReportGenerator.generate(
                thermalDoctorInputs(thermal: ThermalStatus(), daemonStatus: daemon)
            ).checks.first { $0.name == "热暂停配置" }
        }
        let preClamp = itemFor(DaemonStatus(
            version: "0.23.29-alpha", mode: "active", upperLimit: 80, hysteresis: 2,
            capabilities: ["orchestration", "sub80"]))
        check(preClamp?.status == .pass && preClamp?.detail.contains(noteText) == false,
              "医生热-9", "sub80 ∧ 版本 0.23.29-alpha（热钳前）→ PASS 且无 27 附注（版本门拦下混装窗误陈）")
        let absent = itemFor(nil)
        check(absent?.status == .pass && absent?.detail.contains(noteText) == false,
              "医生热-9", "daemon 缺席（版本经可选链为 nil）→ PASS 且无 27 附注")
        let garbage = itemFor(DaemonStatus(
            version: "garbage", mode: "active", upperLimit: 80, hysteresis: 2,
            capabilities: ["orchestration", "sub80"]))
        check(garbage?.detail.contains(noteText) == false,
              "医生热-9", "sub80 ∧ 版本不可解析 → 无 27 附注（不误陈）")
        let newer = itemFor(DaemonStatus(
            version: "0.23.31-alpha", mode: "active", upperLimit: 80, hysteresis: 2,
            capabilities: ["orchestration", "sub80"]))
        check(newer?.status == .pass && newer?.detail.contains(noteText) == true,
              "医生热-9", "sub80 ∧ 版本 0.23.31-alpha ≥ 起始版本 → 有 27 附注（状态仍 PASS）")
    }
    // 医生热-10：daemonSupportsTopoffThermalClamp 直测真值表（缺席 / 低于 / 等于 /
    // 高于 / 不可解析）——缺席与不可解析一律 false（方向 = 不误陈）。
    do {
        check(DoctorReportGenerator.daemonSupportsTopoffThermalClamp(nil) == false,
              "医生热-10", "版本缺席（nil）→ false")
        check(DoctorReportGenerator.daemonSupportsTopoffThermalClamp("0.23.29-alpha") == false,
              "医生热-10", "低于起始版本 0.23.30-alpha → false")
        check(DoctorReportGenerator.daemonSupportsTopoffThermalClamp("0.23.30-alpha") == true,
              "医生热-10", "等于起始版本 → true")
        check(DoctorReportGenerator.daemonSupportsTopoffThermalClamp("0.23.31-alpha") == true,
              "医生热-10", "高于起始版本 → true（后缀不参与序——同形态数值三元组比较）")
        check(DoctorReportGenerator.daemonSupportsTopoffThermalClamp("garbage") == false,
              "医生热-10", "不可解析 → false")
    }
}
