// CellarCoreCheck —— 0.23.25 §2.2 → 0.23.26 维护充满感知修正（2026-12-07）
// charge-to-full 系统维护充满场景域（退让态退出面）
//
// 自主文件 MaintenanceFullChargeDomain.swift 拆出（各 ≤400 行纪律——注册行见
// MainEntry 既有 maintenance 注册旁）。覆盖清单（退出四臂 + 逐拍证据三态——
// **不再依赖域读回变化**，域从头到尾不变）：
// ①exitEvidence 三态矩阵（observed / absent 四形态 / clear 三形态——判定次序即
//   契约：域签名不一致先于充电门；上限内充电不构成清除）
// ②电池态保持（未外接 30 拍仍退让——请求闩锁跨睡眠保持，插电后续充）
// ③1 拍 clear 抖动不退出（clearTicks 归零重窗——12-07 21:00 插电口 flap 实证）
// ④连续 2 拍 clear 退出（fallingEdge / timeoutExit false / windowExit false /
//   退出后回合域字段全空〔锁存与配额簿记保留〕/ 退出拍 plan 双臂 false）
// ⑤域签名不一致清除（锁存 false ∧ 外接 ∧ 充电 → 连续 2 拍退出）
// ⑥充满完成退出（100 ∧ 未充电 → 2 拍退出）
// ⑦惰性拍（域由他人掌权：非退让态不进不计数〔显式放开充到 100 是意图〕；退让态
//   立即退出 windowExit true——窗/动作序列接管域写）
// ⑧外接超时强退（只计外接时长：外接边界 2h − 1s 不退 / 整 2h 退；电池间隙清锚
//   重计；指纹路径同锚）
// 真机轨迹回放/退让进入配额/daemon 接线源钉拆 MaintenanceFullChargeReplayDomain.swift
//（0.23.26 维护充满感知修正（2026-12-07）同批新增域）。
//
// 全部纯函数面，不触碰真实 SMC/IOKit/daemon。

import CellarCore
import Foundation

/// charge-to-full 维护充满退出面场景域入口（Main.main 调用）。
func runMaintenanceFullChargeExitDomainScenarios() {
    let t0 = Date(timeIntervalSince1970: 5_000_000)
    func tick(_ n: Int) -> Date { t0.addingTimeInterval(Double(n) * 30) }   // 30s 心跳
    /// 通知边沿进入助手（快路径——无指纹门；target 80 = 12-07 真机形态）。
    func entered(_ n: Int, target: Int = 80) -> MaintenanceFullCharge.State {
        MaintenanceFullCharge.tick(
            state: .empty, signalPending: true, domainConsistent: nil,
            percent: nil, externalConnected: nil, isCharging: nil,
            target: target, now: tick(n)).state
    }
    /// 退让态逐拍推进助手（域签名锁存/电量/外接/充电/惰性可调；signalPending
    /// 恒 false——已在推进拍消费）。
    func advance(_ state: MaintenanceFullCharge.State, n: Int,
                 domainConsistent: Bool? = nil, percent: Int? = nil,
                 externalConnected: Bool = true, isCharging: Bool = true,
                 target: Int = 80, domainOwnedElsewhere: Bool = false)
        -> MaintenanceFullCharge.TickOutcome {
        MaintenanceFullCharge.tick(
            state: state, signalPending: false, domainConsistent: domainConsistent,
            percent: percent, externalConnected: externalConnected,
            isCharging: isCharging, target: target,
            domainOwnedElsewhere: domainOwnedElsewhere, now: tick(n))
    }

    // ---- ① exitEvidence 三态矩阵 ----

    // 维护充满-15：判定次序即契约（域签名不一致先于充电门；上限内充电/回落下限内
    // 均不构成清除）。
    expectEqual(MaintenanceFullCharge.exitEvidence(
        domainConsistent: true, percent: 94, externalConnected: true,
        isCharging: true, target: 80), .overrideObserved,
        "维护充满-15", "外接 ∧ 充电 ∧ 94 越限 → overrideObserved（override 在位——维持退让）")
    expectEqual(MaintenanceFullCharge.exitEvidence(
        domainConsistent: true, percent: nil, externalConnected: true,
        isCharging: true, target: 80), .absent,
        "维护充满-15", "采样缺席（percent nil）→ absent（维持——证据不足不清除）")
    expectEqual(MaintenanceFullCharge.exitEvidence(
        domainConsistent: true, percent: 50, externalConnected: false,
        isCharging: false, target: 80), .absent,
        "维护充满-15", "未外接（电池态）→ absent（请求闩锁跨睡眠保持——插电后续充）")
    expectEqual(MaintenanceFullCharge.exitEvidence(
        domainConsistent: true, percent: 81, externalConnected: true,
        isCharging: true, target: 80), .absent,
        "维护充满-15", "外接 ∧ 充电 ∧ 81（≤ 阈值 82 上限内充电）→ absent（系统守上限的前兆——不构成清除）")
    expectEqual(MaintenanceFullCharge.exitEvidence(
        domainConsistent: true, percent: 79, externalConnected: true,
        isCharging: false, target: 80), .absent,
        "维护充满-15", "外接 ∧ 未充电 ∧ 79 < target（回落下限内）→ absent")
    expectEqual(MaintenanceFullCharge.exitEvidence(
        domainConsistent: true, percent: 80, externalConnected: true,
        isCharging: false, target: 80), .clear,
        "维护充满-15", "外接 ∧ 未充电 ∧ 80 ≥ target → clear（系统已按上限停充）")
    expectEqual(MaintenanceFullCharge.exitEvidence(
        domainConsistent: true, percent: 100, externalConnected: true,
        isCharging: false, target: 80), .clear,
        "维护充满-15", "外接 ∧ 未充电 ∧ 100 → clear（充满完成）")
    expectEqual(MaintenanceFullCharge.exitEvidence(
        domainConsistent: false, percent: 94, externalConnected: true,
        isCharging: true, target: 80), .clear,
        "维护充满-15", "域签名 false ∧ 外接 ∧ 充电 ∧ 94 → clear（域被外部改写——既有覆写自愈链必须接管；判定次序先于充电门）")

    // ---- ② 电池态保持 ----

    // 维护充满-16：通知进入后未外接 30 拍（15 min）→ 仍 active 无退出（电池态无
    // 证据；15 min 内不超时——超时 2h 远未及）。
    do {
        var state = entered(1)
        var fell = false
        for n in 2...31 {
            let outcome = advance(state, n: n, percent: 50,
                                  externalConnected: false, isCharging: false)
            state = outcome.state
            if outcome.fallingEdge { fell = true }
            check(state.active, "维护充满-16", "第 \(n) 拍未外接仍退让（absent 维持）")
        }
        check(!fell && state.active,
              "维护充满-16", "未外接 30 拍 → 无退出仍 active（请求闩锁跨睡眠保持——不因电池态误清）")
    }

    // ---- ③ 1 拍 clear 抖动 ----

    // 维护充满-17：observed → clear → observed → 仍 active（clearTicks 归零——
    // 12-07 21:00 插电口 flap 实证的 1 拍 charging=false 抖动不退出）。
    do {
        let observed = advance(entered(1), n: 2, domainConsistent: true, percent: 94)
        check(observed.state.active && !observed.fallingEdge,
              "维护充满-17", "observed 拍维持（前置态）")
        let jitter = advance(observed.state, n: 3, domainConsistent: true,
                             percent: 80, isCharging: false)
        check(jitter.state.active && !jitter.fallingEdge && jitter.state.clearTicks == 1,
              "维护充满-17", "1 拍 clear（未充电 ∧ 80 ≥ target）→ 计 clear 1 拍未退")
        let resumed = advance(jitter.state, n: 4, domainConsistent: true, percent: 94)
        check(resumed.state.active && !resumed.fallingEdge && resumed.state.clearTicks == 0,
              "维护充满-17", "observed 回归 → clearTicks 归零重窗（抖动不退出）")
    }

    // ---- ④ 连续 2 拍 clear 退出 ----

    // 维护充满-18：observed → clear ×2 → 第 2 拍退出（fallingEdge / 非超时 /
    // 非掌权；退出后回合域字段全空（锁存与配额簿记保留）；退出拍 plan 双臂
    // false——既有链恢复锚）。
    do {
        let observed = advance(entered(1), n: 2, domainConsistent: true, percent: 94)
        let firstClear = advance(observed.state, n: 3, domainConsistent: true,
                                 percent: 80, isCharging: false)
        check(firstClear.state.active && firstClear.state.clearTicks == 1
                  && !firstClear.fallingEdge,
              "维护充满-18", "clear 第 1 拍：未满确认窗不退（clearTicks=1）")
        let secondClear = advance(firstClear.state, n: 4, domainConsistent: true,
                                  percent: 80, isCharging: false)
        check(secondClear.fallingEdge && !secondClear.state.active
                  && !secondClear.timeoutExit && !secondClear.windowExit,
              "维护充满-18", "clear 第 2 拍：fallingEdge 退出（非超时/非掌权）")
        check(secondClear.state == MaintenanceFullCharge.State(
            active: false, extAnchor: nil, lastDomainConsistent: true,
            fingerprintTicks: 0, clearTicks: 0,
            budgetWindowStart: tick(1), entries: 1),
            "维护充满-18", "退出后回合域字段全空（外接锚/指纹与 clear 计数）；域签名锁存与配额簿记跨回合保留——通知进入同样计次（entries=1、窗起点=进入拍）")
        check(!secondClear.plan.suspendEnforcementArms && !secondClear.plan.violationTicksReset,
              "维护充满-18", "退出拍 plan 双臂全 false（既有链恢复锚——B6 重申写由 daemon 消费）")
    }

    // ---- ⑤ 域签名不一致清除 ----

    // 维护充满-19：锁存 false ∧ 外接 ∧ 充电 ∧ 94 → clear ×2 → 退出（域被外部
    // 改写——既有覆写自愈链必须接管）。
    do {
        let first = advance(entered(1), n: 2, domainConsistent: false, percent: 94)
        check(first.state.active && first.state.clearTicks == 1 && !first.fallingEdge,
              "维护充满-19", "域签名不一致拍 1：clearTicks=1 未退（override 已不在位——证据开始累积）")
        let second = advance(first.state, n: 3, domainConsistent: false, percent: 94)
        check(second.fallingEdge && !second.state.active && !second.timeoutExit,
              "维护充满-19", "域签名不一致拍 2：退出（连续 2 拍确认）")
    }

    // ---- ⑥ 充满完成退出 ----

    // 维护充满-20：100 ∧ 未充电 → 2 拍退出（系统充满完成自动撤销 override）。
    do {
        let first = advance(entered(1), n: 2, domainConsistent: true,
                            percent: 100, isCharging: false)
        check(first.state.active && first.state.clearTicks == 1 && !first.fallingEdge,
              "维护充满-20", "充满完成拍 1：clearTicks=1 未退")
        let second = advance(first.state, n: 3, domainConsistent: true,
                             percent: 100, isCharging: false)
        check(second.fallingEdge && !second.state.active,
              "维护充满-20", "充满完成拍 2：退出（既有链恢复执法）")
    }

    // ---- ⑦ 惰性拍（域由他人掌权）----

    // 维护充满-21：非退让态 + domainOwnedElsewhere（完全放开窗 ∨ 动作活跃——指纹
    // 各条件都满足）→ 指纹不计数、signalPending 也不进入；退让态 + 掌权拍 →
    // 立即退出且 windowExit true。
    do {
        let lazyFingerprint = MaintenanceFullCharge.tick(
            state: .empty, signalPending: false, domainConsistent: true,
            percent: 94, externalConnected: true, isCharging: true,
            target: 80, domainOwnedElsewhere: true, now: tick(1))
        check(!lazyFingerprint.state.active && lazyFingerprint.state.fingerprintTicks == 0
                  && !lazyFingerprint.risingEdge,
              "维护充满-21", "掌权拍指纹不计数（窗内充到 100 是显式意图——防窗形态误报）")
        let lazySignal = MaintenanceFullCharge.tick(
            state: .empty, signalPending: true, domainConsistent: true,
            percent: 94, externalConnected: true, isCharging: true,
            target: 80, domainOwnedElsewhere: true, now: tick(1))
        check(!lazySignal.state.active && !lazySignal.risingEdge,
              "维护充满-21", "掌权拍通知不进入（惰性——显式放开不是 override）")
        let exit = advance(entered(1), n: 2, domainConsistent: true, percent: 94,
                           domainOwnedElsewhere: true)
        check(exit.fallingEdge && exit.windowExit && !exit.timeoutExit
                  && !exit.state.active,
              "维护充满-21", "退让态掌权拍 → 立即退出 windowExit true（窗/动作序列掌权域写）")
    }

    // ---- ⑧ 外接超时强退（只计外接时长）----

    // 维护充满-22(a)：外接超时边界——通知进入（电池态，锚 nil）后首个外接拍起锚；
    // 外接维持下 2h − 1s 不退 / 整 2h 强退 + timeoutExit true（兜底系统 hang，
    // daemon warn 面）。
    do {
        let entry = entered(1)
        let firstExt = MaintenanceFullCharge.tick(
            state: entry, signalPending: false, domainConsistent: true,
            percent: 94, externalConnected: true, isCharging: true, target: 80,
            now: tick(2))
        check(firstExt.state.active && firstExt.state.extAnchor == tick(2),
              "维护充满-22", "首个外接拍 → 起锚（extAnchor == tick(2)）且仍 active")
        let boundary = MaintenanceFullCharge.tick(
            state: firstExt.state, signalPending: false, domainConsistent: true,
            percent: 94, externalConnected: true, isCharging: true, target: 80,
            now: tick(2).addingTimeInterval(MaintenanceFullCharge.timeout - 1))
        check(boundary.state.active && !boundary.fallingEdge,
              "维护充满-22", "外接 2h − 1s（observed 维持）→ 不退（严格下界）")
        let expired = MaintenanceFullCharge.tick(
            state: firstExt.state, signalPending: false, domainConsistent: true,
            percent: 94, externalConnected: true, isCharging: true, target: 80,
            now: tick(2).addingTimeInterval(MaintenanceFullCharge.timeout))
        check(expired.fallingEdge && expired.timeoutExit && !expired.windowExit
                  && !expired.state.active,
              "维护充满-22", "外接整 2h → 强退（timeoutExit 标记——缠斗回既有链，warn 可溯源）")
    }

    // 维护充满-22(b)：电池间隙重置计时——外接 3 h 后插入电池拍清锚（进入已 3 h
    // 仍不超时——电池时间不计入）；随后外接拍重起锚 = 该拍 now。
    do {
        let entry = entered(1)
        let firstExt = MaintenanceFullCharge.tick(
            state: entry, signalPending: false, domainConsistent: true,
            percent: 94, externalConnected: true, isCharging: true, target: 80,
            now: tick(2))
        let batteryBeat = MaintenanceFullCharge.tick(
            state: firstExt.state, signalPending: false, domainConsistent: true,
            percent: 50, externalConnected: false, isCharging: false, target: 80,
            now: tick(2).addingTimeInterval(3 * 3600))
        check(batteryBeat.state.active && batteryBeat.state.extAnchor == nil
                  && !batteryBeat.fallingEdge,
              "维护充满-22", "外接 3 h 后电池拍 → 仍 active ∧ 清锚 ∧ 无 fallingEdge（进入已 3 h 仍不超时——电池时间不计入）")
        let resumed = MaintenanceFullCharge.tick(
            state: batteryBeat.state, signalPending: false, domainConsistent: true,
            percent: 94, externalConnected: true, isCharging: true, target: 80,
            now: tick(2).addingTimeInterval(3 * 3600 + 30))
        check(resumed.state.active
                  && resumed.state.extAnchor == tick(2).addingTimeInterval(3 * 3600 + 30),
              "维护充满-22", "随后外接拍 → 重起锚 = 该拍 now（计时重置）且仍 active")
    }

    // 维护充满-22(c)：指纹路径超时——域一致 ∧ 外接 ∧ 充电 ∧ 94 连续 10 拍进入
    //（锚 = 进入拍 tick(10)），外接整 2h → 强退（同锚语义）。
    do {
        var state = MaintenanceFullCharge.State.empty
        for n in 1...10 {
            state = MaintenanceFullCharge.tick(
                state: state, signalPending: false, domainConsistent: true,
                percent: 94, externalConnected: true, isCharging: true, target: 80,
                now: tick(n)).state
        }
        let expired = MaintenanceFullCharge.tick(
            state: state, signalPending: false, domainConsistent: true,
            percent: 94, externalConnected: true, isCharging: true, target: 80,
            now: tick(10).addingTimeInterval(MaintenanceFullCharge.timeout))
        check(expired.fallingEdge && expired.timeoutExit && !expired.state.active,
              "维护充满-22", "指纹路径外接整 2h → 强退（同锚语义——fallingEdge ∧ timeoutExit）")
    }
}
