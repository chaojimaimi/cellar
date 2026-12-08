// CellarCoreCheck —— 0.23.25 §2.2 → 0.23.26 维护充满感知修正（2026-12-07）
// charge-to-full 系统维护充满感知与退让场景域（判定面 + 进入通道 + 常量/wire）
//
// 按域拆独立文件（CalibrationCoexistenceDomain 先例）。0.23.26 按实证重写真值表
//（12-07 真机事件验收未过：域不被覆写——旧指纹「读回 == 100」对真实事件不可达；
// 行为指纹主路径 = 域签名一致 ∧ 外接 ∧ 充电 ∧ 电量 > max(target, 80)+2 连续
// ≥10 拍）。覆盖清单：
// ①越限阈值 overLimitThreshold（原生地板 max(target,80)+margin——地板同源
//   Topoff.degradedLimit、margin 同源 Topoff.violationMarginPercent）
// ②域签名一致性 domainConsistent 矩阵（与既有覆写签名规则否定面同形交叉钉面）
// ③行为指纹矩阵——真实形态（域=上限 80）：电量边界 82/83；target 75/90 三档地板
// ④指纹否定面（域签名 false/nil、未外接、未充电、采样缺席全拒）
// ⑤进入通道：通知边沿拍立即进入（计数清零）∧ 已在退让态不重复进入
// ⑥指纹窗边界（9 拍不进 / 第 10 拍进；第 5 拍中断 → 清零重走满窗）
// ⑦真实事件回放（12-07 形态：域全程=80、电量 83…92 递增 → 恰第 10 拍进入；
//   随后 30 拍充至 100 持续退让无 fallingEdge）
// ⑧suppressionPlan 双臂 + plan 经 tick 透出一致性
// ⑨读回节奏 readbackDue（信号边沿恒 due / nil 首拍即读 / 10 min 边界）
// ⑩常量关系（指纹窗 == 校准识别窗 10；exitConfirmTicks=2；readbackInterval=600；
//   timeout=7200）
// ⑪B8 持久化缺失重启语义（State.empty 全零 + 空态重识别恰指纹窗拍）
// ⑫wire：maintenanceFullChargeActive nil/true/false 三态 round-trip
// 退出面（exitEvidence 三态矩阵 / 连续 clear / 域不一致 / 充满 / 惰性拍 / 超时/
//   电池保持）拆 MaintenanceFullChargeExitDomain.swift（各 ≤400 行纪律）。
// 真机轨迹回放/退让进入配额/daemon 接线源钉拆 MaintenanceFullChargeReplayDomain.swift
//（0.23.26 维护充满感知修正（2026-12-07）同批新增域）。
//
// 全部纯函数面，不触碰真实 SMC/IOKit/daemon。

import CellarCore
import Foundation
import XPC

/// charge-to-full 维护充满场景域入口（Main.main 调用）。
func runMaintenanceFullChargeDomainScenarios() {
    let t0 = Date(timeIntervalSince1970: 5_000_000)
    func tick(_ n: Int) -> Date { t0.addingTimeInterval(Double(n) * 30) }   // 30s 心跳
    /// 真实形态指纹拍助手（域签名一致 ∧ 外接 ∧ 充电——12-07 事件域全程=80）。
    func matched(_ state: MaintenanceFullCharge.State, percent: Int, n: Int,
                 target: Int = 80) -> MaintenanceFullCharge.TickOutcome {
        MaintenanceFullCharge.tick(
            state: state, signalPending: false, domainConsistent: true,
            percent: percent, externalConnected: true, isCharging: true,
            target: target, now: tick(n))
    }
    /// 通知边沿进入助手（快路径——无指纹门）。
    func entered(_ n: Int, target: Int = 80) -> MaintenanceFullCharge.State {
        MaintenanceFullCharge.tick(
            state: .empty, signalPending: true, domainConsistent: nil,
            percent: nil, externalConnected: nil, isCharging: nil,
            target: target, now: tick(n)).state
    }

    // ---- ① 越限阈值（原生地板）----

    // 维护充满-1：overLimitThreshold = max(target, 原生地板 80) + margin 2。
    expectEqual(MaintenanceFullCharge.overLimitThreshold(for: 75), 82,
                "维护充满-1", "target 75 → max(75, 80)+2 = 82（原生地板生效——地板下机器物理停 80，80~82 正常停充顶带不误判）")
    expectEqual(MaintenanceFullCharge.overLimitThreshold(for: 80), 82,
                "维护充满-1", "target 80 → 82（地板同值——12-07 真机形态阈值）")
    expectEqual(MaintenanceFullCharge.overLimitThreshold(for: 90), 92,
                "维护充满-1", "target 90 → 92（target 高于地板时取 target）")
    expectEqual(Topoff.degradedLimit, 80,
                "维护充满-1", "原生地板复用 Topoff.degradedLimit 定值（同一常量单真相——勿另立）")
    expectEqual(Topoff.violationMarginPercent, 2,
                "维护充满-1", "margin 复用 Topoff.violationMarginPercent（与 isViolationTick 同一常量）")

    // ---- ② 域签名一致性矩阵 ----

    // 维护充满-2：domainConsistent = 既有覆写签名规则（limit != written ∨
    // featureState != 1）的否定面；外层 nil = 证据不足。
    expectEqual(MaintenanceFullCharge.domainConsistent(
        readbackLimit: 80, featureState: 1, writtenLimit: 80), true,
        "维护充满-2", "(80,1,80) → 一致（域=写入——真实事件形态全程如此）")
    expectEqual(MaintenanceFullCharge.domainConsistent(
        readbackLimit: 100, featureState: 1, writtenLimit: 80), false,
        "维护充满-2", "(100,1,80) → 不一致（域被外部覆写——归既有覆写自愈链）")
    expectEqual(MaintenanceFullCharge.domainConsistent(
        readbackLimit: 80, featureState: 0, writtenLimit: 80), false,
        "维护充满-2", "(80,0,80) → 不一致（机制被关闭——suppressed 锁存形态）")
    expectEqual(MaintenanceFullCharge.domainConsistent(
        readbackLimit: 80, featureState: 1, writtenLimit: nil), false,
        "维护充满-2", "(80,1,nil) → 不一致（重启后无写入簿记——与既有规则同形；首拍写入后下一读回即转一致）")
    expectEqual(MaintenanceFullCharge.domainConsistent(
        readbackLimit: nil, featureState: 1, writtenLimit: 80), nil,
        "维护充满-2", "读回缺席 → nil（证据不足——指纹不推进、退让态维持）")
    expectEqual(MaintenanceFullCharge.domainConsistent(
        readbackLimit: 80, featureState: nil, writtenLimit: 80), nil,
        "维护充满-2", "键缺席 → nil（证据不足）")
    // 交叉钉面：键非空组合与既有覆写规则否定面逐组合同形。
    for (limit, featureState, written) in
        [(80, 1, 80), (100, 1, 80), (80, 0, 80), (100, 0, 75), (75, 1, 75), (100, 1, 100)] {
        let consistent = MaintenanceFullCharge.domainConsistent(
            readbackLimit: limit, featureState: featureState, writtenLimit: written)
        let negateOverrideRule = !(limit != written || featureState != 1)
        check(consistent == negateOverrideRule,
              "维护充满-2", "(\(limit),\(featureState),\(written))：与既有覆写签名规则（读回臂 limit≠written ∨ featureState≠1）否定面同形——单点单真相")
    }

    // ---- ③ 行为指纹矩阵（真实形态）----

    // 维护充满-3：域=上限 80（签名一致）——电量阈值边界三档。
    check(MaintenanceFullCharge.fingerprintMatches(
        domainConsistent: true, percent: 94, externalConnected: true,
        isCharging: true, target: 80),
        "维护充满-3", "域=上限 80、电量 94% 外接充电中 → 命中（12-07 真机形态——域不被覆写即签名一致）")
    check(!MaintenanceFullCharge.fingerprintMatches(
        domainConsistent: true, percent: 82, externalConnected: true,
        isCharging: true, target: 80),
        "维护充满-3", "target 80 电量 82（== 阈值 82 边界内）→ 不命中（> 严格下界）")
    check(MaintenanceFullCharge.fingerprintMatches(
        domainConsistent: true, percent: 83, externalConnected: true,
        isCharging: true, target: 80),
        "维护充满-3", "target 80 电量 83（> 82）→ 命中")
    check(!MaintenanceFullCharge.fingerprintMatches(
        domainConsistent: true, percent: 82, externalConnected: true,
        isCharging: true, target: 75),
        "维护充满-3", "target 75 电量 82（== max(75,80)+2 边界内）→ 不命中（原生地板）")
    check(MaintenanceFullCharge.fingerprintMatches(
        domainConsistent: true, percent: 83, externalConnected: true,
        isCharging: true, target: 75),
        "维护充满-3", "target 75 电量 83 → 命中（地板下机器停 80 续充即越限形态）")
    check(!MaintenanceFullCharge.fingerprintMatches(
        domainConsistent: true, percent: 92, externalConnected: true,
        isCharging: true, target: 90),
        "维护充满-3", "target 90 电量 92（== 92 边界内）→ 不命中")
    check(MaintenanceFullCharge.fingerprintMatches(
        domainConsistent: true, percent: 93, externalConnected: true,
        isCharging: true, target: 90),
        "维护充满-3", "target 90 电量 93 → 命中")

    // ---- ④ 指纹否定面 ----

    // 维护充满-4：任一条件失效 → false（机制关闭/域改写形态归既有覆写自愈链，
    // 不进退让；采样缺席拍不推进——channelTick 同纪律）。
    check(!MaintenanceFullCharge.fingerprintMatches(
        domainConsistent: false, percent: 94, externalConnected: true,
        isCharging: true, target: 80),
        "维护充满-4", "域签名 false（域被外部改写）→ 不命中（不进退让——覆写自愈链形态）")
    check(!MaintenanceFullCharge.fingerprintMatches(
        domainConsistent: nil, percent: 94, externalConnected: true,
        isCharging: true, target: 80),
        "维护充满-4", "域签名 nil（读回缺席/键缺席）→ 不命中（证据不足）")
    check(!MaintenanceFullCharge.fingerprintMatches(
        domainConsistent: true, percent: 94, externalConnected: false,
        isCharging: true, target: 80),
        "维护充满-4", "未外接（电池态）→ 不命中")
    check(!MaintenanceFullCharge.fingerprintMatches(
        domainConsistent: true, percent: 94, externalConnected: true,
        isCharging: false, target: 80),
        "维护充满-4", "未充电 → 不命中")
    check(!MaintenanceFullCharge.fingerprintMatches(
        domainConsistent: true, percent: nil, externalConnected: true,
        isCharging: true, target: 80),
        "维护充满-4", "percent 缺席 → 不命中")
    check(!MaintenanceFullCharge.fingerprintMatches(
        domainConsistent: true, percent: 94, externalConnected: nil,
        isCharging: true, target: 80),
        "维护充满-4", "ext 缺席 → 不命中")
    check(!MaintenanceFullCharge.fingerprintMatches(
        domainConsistent: true, percent: 94, externalConnected: true,
        isCharging: nil, target: 80),
        "维护充满-4", "isCharging 缺席 → 不命中")

    // ---- ⑤ 进入通道（通知边沿）----

    // 维护充满-5：通知边沿拍立即进入（无指纹门）+ 计数清零。
    do {
        let outcome = MaintenanceFullCharge.tick(
            state: .empty, signalPending: true, domainConsistent: nil,
            percent: nil, externalConnected: nil, isCharging: nil,
            target: 75, now: tick(1))
        check(outcome.risingEdge && outcome.state.active
                  && outcome.state.extAnchor == nil
                  && outcome.state.fingerprintTicks == 0 && outcome.state.clearTicks == 0,
              "维护充满-5", "signalPending 拍（电池态/采样缺席）→ 立即进入（外接计时锚空——电池时间不计入超时 + 指纹/clear 计数清零——边沿证据替代累积证据；误报代价 = 一次退让观察窗，系统按上限停充后 2 拍内自证退出）")
        check(outcome.plan.suspendEnforcementArms && outcome.plan.violationTicksReset,
              "维护充满-5", "进入拍 plan 双臂全 true（三臂早退 + violationTicks 清零证据优先）")
    }

    // 维护充满-6：已在退让态再来信号 → 不重复进入（通知仅 0→1 上升沿 post 一次
    // 且 DarkWake 内可能不触发——post 次数无关，不重起锚、不重复进入）。
    do {
        let again = MaintenanceFullCharge.tick(
            state: entered(1), signalPending: true, domainConsistent: true,
            percent: 94, externalConnected: true, isCharging: true,
            target: 80, now: tick(2))
        check(again.state.active && !again.risingEdge && !again.fallingEdge
                  && again.state.extAnchor == tick(2),
              "维护充满-6", "退让态 ∧ 信号再至 → 维持（无 risingEdge；首个外接拍 tick(2) 起锚）")
    }

    // ---- ⑥ 指纹窗边界 ----

    // 维护充满-7：9 拍不进、第 10 拍进（10 拍 = 5 min——留存日志约 7.5 万拍里
    // 越限充电 run 只有两次真实维护事件超过 8 拍，3 拍太短）。
    do {
        var state = MaintenanceFullCharge.State.empty
        for n in 1...9 {
            let outcome = matched(state, percent: 94, n: n)
            state = outcome.state
            check(!state.active && !outcome.risingEdge && state.fingerprintTicks == n,
                  "维护充满-7", "第 \(n) 拍：窗内不进（计数 \(state.fingerprintTicks)）")
        }
        let tenth = matched(state, percent: 94, n: 10)
        check(tenth.risingEdge && tenth.state.active && tenth.state.fingerprintTicks == 0
                  && tenth.state.extAnchor == tick(10),
              "维护充满-7", "指纹路径外接进入——计时锚 = 进入拍")
    }

    // 维护充满-8：第 5 拍中断 → 清零、重走满窗（指纹失效拍即重窗——照校准识别窗
    // 「中断即重窗」纪律）。
    do {
        var state = MaintenanceFullCharge.State.empty
        for n in 1...5 {
            state = matched(state, percent: 94, n: n).state
        }
        check(state.fingerprintTicks == 5, "维护充满-8", "5 拍累计（前置态）")
        let interrupted = matched(state, percent: 81, n: 6)   // 81 ≤ 82 → 指纹失效
        check(interrupted.state.fingerprintTicks == 0 && !interrupted.state.active,
              "维护充满-8", "第 6 拍电量 81 回落阈值内 → 计数清零重窗")
        var risingBeat = 0
        state = interrupted.state
        for n in 7...16 {
            let outcome = matched(state, percent: 94, n: n)
            state = outcome.state
            if outcome.risingEdge { risingBeat = n }
        }
        check(risingBeat == 16 && state.active,
              "维护充满-8", "中断后重走满窗：恰第 16 拍（6 中断 + 10 拍）重新进入")
    }

    // ---- ⑦ 真实事件回放（12-07 形态）----

    // 维护充满-9：空态起、电量 83…92 递增、外接充电、域全程=80 → 恰第 10 拍进入；
    // 随后 30 拍电量升至 100 持续 active 无 fallingEdge。
    do {
        var state = MaintenanceFullCharge.State.empty
        var risingBeat = 0
        for n in 1...10 {
            let outcome = matched(state, percent: 82 + n, n: n)
            state = outcome.state
            if outcome.risingEdge { risingBeat = n }
        }
        check(risingBeat == 10 && state.active,
              "维护充满-9", "12-07 真机回放：电量 83…92 递增 ∧ 域签名全程一致 → 恰第 10 拍进入（指纹主路径——通知未触发亦检出）")
        var fell = false
        for n in 11...40 {
            let outcome = matched(state, percent: min(100, 82 + n), n: n)
            state = outcome.state
            if outcome.fallingEdge { fell = true }
            check(state.active, "维护充满-9", "第 \(n) 拍仍退让（override 在位——外接 ∧ 充电 ∧ 越限，电量 \(min(100, 82 + n))%）")
        }
        check(!fell && state.active,
              "维护充满-9", "30 拍电量升至 100 充电中 → 无 fallingEdge（充电态 100 不构成清除——清除需未充电证据）")
    }

    // ---- ⑧ 退让计划 ----

    // 维护充满-10：suppressionPlan 双臂钉面 + 非 active 零变化锚 + plan 经 tick
    // 透出一致性（进入拍 true——退出拍 false 由 Exit 域 维护充满-18 钉）。
    check(MaintenanceFullCharge.suppressionPlan(active: true)
              == MaintenanceFullCharge.Plan(
                  suspendEnforcementArms: true, violationTicksReset: true),
          "维护充满-10", "active → 双臂全 true（三臂早退 + violationTicks 清零）")
    check(MaintenanceFullCharge.suppressionPlan(active: false)
              == MaintenanceFullCharge.Plan(
                  suspendEnforcementArms: false, violationTicksReset: false),
          "维护充满-10", "非 active → 双臂全 false（既有链零变化锚）")
    do {
        let entry = MaintenanceFullCharge.tick(
            state: .empty, signalPending: true, domainConsistent: nil,
            percent: nil, externalConnected: nil, isCharging: nil,
            target: 75, now: tick(1))
        check(entry.plan.suspendEnforcementArms,
              "维护充满-10", "进入拍 plan.suspendEnforcementArms true（tick 透出与 suppressionPlan 一致）")
    }

    // ---- ⑨ 读回节奏 ----

    // 维护充满-11：readbackDue——信号边沿恒 due / nil 首拍即读 / 10 min 边界。
    check(MaintenanceFullCharge.readbackDue(
        last: tick(1), signalPending: true, now: tick(2)),
        "维护充满-11", "信号边沿拍 → 恒 due（立即一次——「域被外部改写」证据刷新不等周期）")
    check(MaintenanceFullCharge.readbackDue(
        last: nil, signalPending: false, now: tick(1)),
        "维护充满-11", "last nil → 首拍即读（远古）")
    check(!MaintenanceFullCharge.readbackDue(
        last: tick(1), signalPending: false, now: tick(1).addingTimeInterval(599.9)),
        "维护充满-11", "距上次读回 < 10 min → 不 due（非读回拍零子进程成本）")
    check(MaintenanceFullCharge.readbackDue(
        last: tick(1), signalPending: false,
        now: tick(1).addingTimeInterval(MaintenanceFullCharge.readbackInterval)),
        "维护充满-11", "距上次读回 == 10 min → due（≥ 边界钉面）")

    // ---- ⑩ 常量关系与共存交互 ----

    // 维护充满-12：指纹窗 == 校准识别窗 10（阈值 max(target,80)+2 低于校准门 95，
    // target ≤ 90 时不晚于校准识别进入——关系钉面）+ 关键常量独立语义钉面。
    expectEqual(MaintenanceFullCharge.fingerprintTicksRequired,
                CalibrationCoexistence.detectionTicks,
                "维护充满-12", "指纹窗 == 校准识别窗（同值 10——维护充满先推进并使校准识别让位：两态互斥，见 DaemonCore+Topoff.swift calibrationYield）")
    expectEqual(MaintenanceFullCharge.fingerprintTicksRequired, 10,
                "维护充满-12", "指纹窗 10 拍 = 5 min（留存日志越限 run 只有真实维护事件超过 8 拍——3 拍太短）")
    expectEqual(MaintenanceFullCharge.exitConfirmTicks, 2,
                "维护充满-12", "退出确认 2 拍（1 拍 charging=false 抖动实证存在——12-07 21:00 插电口 flap）")
    expectEqual(MaintenanceFullCharge.readbackInterval, 600,
                "维护充满-12", "maintenance 读回节奏 10 min（与 Topoff.periodicReadbackInterval 同值但语义独立——勿合并常量）")
    expectEqual(MaintenanceFullCharge.timeout, 2 * 3600,
                "维护充满-12", "超时强退 2h（正常 < 1h；兜底系统 hang）")

    // ---- ⑪ B8 持久化缺失重启语义 ----

    // 维护充满-13：State.empty 全零字段（重启即空 = 指纹窗内重识别——不持久化换
    // 零新增落盘面；照 CalibrationCoexistence.State 先例）。
    check(MaintenanceFullCharge.State.empty == MaintenanceFullCharge.State(
        active: false, extAnchor: nil, lastDomainConsistent: nil,
        fingerprintTicks: 0, clearTicks: 0),
        "维护充满-13", "State.empty = 非 active / 无锚 / 域签名锁存空 / 指纹/clear 计数与配额簿记零（B8 重启语义——空窗 ≈ 指纹窗 + 1~2 拍 ≈ 6 min，期间回既有缠斗，良性）")
    do {
        var state = MaintenanceFullCharge.State.empty
        var risingBeat = 0
        for n in 1...MaintenanceFullCharge.fingerprintTicksRequired {
            let outcome = matched(state, percent: 94, n: n)
            state = outcome.state
            if outcome.risingEdge { risingBeat = n }
        }
        check(risingBeat == MaintenanceFullCharge.fingerprintTicksRequired,
              "维护充满-13", "重启空态重识别恰指纹窗拍进入（重启重识别上界 = 窗 + 1~2 拍）")
    }

    // ---- ⑫ wire 三态 round-trip（照 calibrationSuspected 先例位）----

    // 维护充满-14：maintenanceFullChargeActive true / false / nil（缺席兼容）
    // round-trip。
    do {
        let active = DaemonStatus(
            version: DaemonXPC.daemonVersion, mode: "active", upperLimit: 75, hysteresis: 2,
            maintenanceFullChargeActive: true
        )
        let decodedActive = try? DaemonXPC.decodeStatus(DaemonXPC.encodeStatus(active)!)
        check(decodedActive?.maintenanceFullChargeActive == true,
              "维护充满-14", "true round-trip（面板横幅 + App 恢复门数据源——§2.3/§2.4）")
        let inactive = DaemonStatus(
            version: DaemonXPC.daemonVersion, mode: "active", upperLimit: 75, hysteresis: 2,
            maintenanceFullChargeActive: false
        )
        let decodedInactive = try? DaemonXPC.decodeStatus(DaemonXPC.encodeStatus(inactive)!)
        check(decodedInactive?.maintenanceFullChargeActive == false,
              "维护充满-14", "false round-trip（27 在场未退让——恒填态）")
        let absent = DaemonStatus(
            version: DaemonXPC.daemonVersion, mode: "active", upperLimit: 75, hysteresis: 2
        )
        let json = DaemonXPC.encodeStatus(absent)
        let decodedAbsent = json.flatMap { try? DaemonXPC.decodeStatus($0) }
        check(decodedAbsent?.maintenanceFullChargeActive == nil,
              "维护充满-14", "缺席 → nil（26/旧 daemon decodeIfPresent wire 兼容）")
    }

    // ---- ⑬ 电池期不计时（外接锚语义）----

    // 维护充满-23：电池期不计时——通知进入（电池态，锚 nil）后，墙钟已过 6 h+
    // 的电池拍每拍仍 active、extAnchor == nil、无 fallingEdge（电池时间不计入
    // 超时——合盖拔电一晚醒来不得误报超时强退）；随后首个外接拍起锚恰等于该拍
    // now 且仍 active。
    do {
        var state = entered(1)
        var kept = true
        var fell = false
        for n in 2...40 {
            let outcome = MaintenanceFullCharge.tick(
                state: state, signalPending: false, domainConsistent: nil,
                percent: 50, externalConnected: false, isCharging: false,
                target: 80, now: tick(n).addingTimeInterval(6 * 3600))
            state = outcome.state
            if outcome.fallingEdge { fell = true }
            kept = kept && state.active && state.extAnchor == nil
        }
        check(kept && !fell && state.active && state.extAnchor == nil,
              "维护充满-23", "电池拍全保持：n=2...40（墙钟已过 6 h+）每拍仍 active ∧ extAnchor == nil ∧ 无 fallingEdge（电池态拍清锚不计时）")
        let extNow = tick(41).addingTimeInterval(6 * 3600)
        let firstExt = MaintenanceFullCharge.tick(
            state: state, signalPending: false, domainConsistent: true,
            percent: 94, externalConnected: true, isCharging: true,
            target: 80, now: extNow)
        check(firstExt.state.active && firstExt.state.extAnchor == extNow,
              "维护充满-23", "首外接拍起锚：extAnchor 恰等于该拍 now 且仍 active")
    }
}
