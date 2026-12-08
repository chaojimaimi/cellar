// CellarCoreCheck —— 0.23.26 维护充满感知修正（2026-12-07）维护充满回放与配额场景域
//（真机轨迹回放 + 退让进入配额 + daemon 接线源钉）
//
// 覆盖清单：
// ① 12-07 真机轨迹回放（daemon.log L3828-4340 共 450 拍 RLE 压缩逐拍回放——一次
//    进入 + 一次退出、AC 口抖动不误退、exitConfirmTicks = 2 最小实证）
// ② 退让进入配额（entryBudget = 3 / episodeBudgetWindow = 24 h——通知与指纹两通道
//    共用、配额簿记跨回合保留、耗尽 entrySuppressed、窗滚动重开）
// ③ daemon 接线源钉（域由他人掌权并入 mode 非 active 惰性 + 推进拍清醒时钟 +
//    maintenanceLastReadbackAt 对称复位处数）
//
// 全部纯函数面 + 仓库源码读取，不触碰真实 SMC/IOKit/daemon。

import CellarCore
import Foundation

/// 0.23.26 维护充满感知修正（2026-12-07）维护充满回放/配额场景域入口（MainEntry 调用）。
func runMaintenanceFullChargeReplayDomainScenarios() {
    let t0 = Date(timeIntervalSince1970: 5_000_000)
    func tick(_ n: Int) -> Date { t0.addingTimeInterval(Double(n) * 30) }   // 30s 心跳
    let repoRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()   // Sources/CellarCoreCheck
        .deletingLastPathComponent()   // Sources
        .deletingLastPathComponent()   // 仓库根
    func source(_ relativePath: String) -> String {
        let url = repoRoot.appendingPathComponent(relativePath)
        guard let data = try? Data(contentsOf: url),
              let text = String(data: data, encoding: .utf8) else {
            check(false, "维护充满-26", "源文件读取失败：\(relativePath)（结构钉面依赖仓库布局）")
            return ""
        }
        return text
    }

    // 维护充满-24：2026-12-07 真机事件逐拍轨迹回放（/Library/Logs/Cellar/daemon.log
    // L3828-4340 共 450 拍 = 30s 心跳 × 450 ≈ 3.75 h；按 percent/charging/ext 连续段
    // RLE 压成 44 段）。域签名全程一致（真机读回 80 = 写入 80）、target 80、无通知。
    // 预期：第 25 拍（0 基 24，86%）指纹满窗进入；0 基 37/38 拍 AC 口抖动（ext=false
    // 一拍 → 外接 ∧ 未充电 ∧ 90 ≥ target 一拍 clear）不退出；0 基 159 拍（100% 未
    // 充电连续第 2 拍）确认退出；此后插电态电量自然漂回 81，全程不重入。
    // 旧判据（读回 == 100）在同一轨迹命中 0 拍；退出确认若为 1 拍，同一轨迹会在
    // 0 基 38 拍误退、48 拍重进——exitConfirmTicks = 2 的最小实证。
    do {
        let trajectory: [(percent: Int, charging: Bool, ext: Bool, count: Int)] = [
            (80, true, true, 9),
            (81, true, true, 3),
            (82, true, true, 3),
            (83, true, true, 2),
            (84, true, true, 3),
            (85, true, true, 3),
            (86, true, true, 3),
            (87, true, true, 3),
            (88, true, true, 3),
            (89, true, true, 3),
            (90, true, true, 2),
            (90, false, false, 1),
            (90, false, true, 1),
            (90, true, true, 2),
            (91, true, true, 2),
            (92, true, true, 3),
            (93, true, true, 4),
            (94, true, true, 3),
            (95, true, true, 4),
            (96, true, true, 4),
            (97, true, true, 5),
            (98, true, true, 5),
            (99, true, true, 56),
            (100, true, true, 31),
            (100, false, true, 94),
            (99, false, true, 5),
            (98, false, true, 4),
            (97, false, true, 6),
            (96, false, true, 7),
            (95, false, true, 6),
            (94, false, true, 4),
            (93, false, true, 5),
            (92, false, true, 5),
            (91, false, true, 4),
            (90, false, true, 7),
            (89, false, true, 7),
            (88, false, true, 8),
            (87, false, true, 7),
            (86, false, true, 9),
            (85, false, true, 9),
            (84, false, true, 33),
            (83, false, true, 32),
            (82, false, true, 32),
            (81, false, true, 8),
        ]
        var state = MaintenanceFullCharge.State.empty
        var edges: [(edge: String, tick: Int, percent: Int)] = []
        var tickIndex = 0
        var timeoutExit = false
        var windowExit = false
        var suppressed = false
        for segment in trajectory {
            for _ in 0..<segment.count {
                let outcome = MaintenanceFullCharge.tick(
                    state: state, signalPending: false, domainConsistent: true,
                    percent: segment.percent, externalConnected: segment.ext,
                    isCharging: segment.charging, target: 80,
                    now: tick(tickIndex + 1))
                state = outcome.state
                if outcome.risingEdge { edges.append(("enter", tickIndex, segment.percent)) }
                if outcome.fallingEdge { edges.append(("exit", tickIndex, segment.percent)) }
                timeoutExit = timeoutExit || outcome.timeoutExit
                windowExit = windowExit || outcome.windowExit
                suppressed = suppressed || outcome.entrySuppressed
                tickIndex += 1
            }
        }
        expectEqual(tickIndex, 450, "维护充满-24", "轨迹总拍数 450（daemon.log 逐拍重建，RLE 44 段计数和）")
        check(edges.count == 2,
              "维护充满-24", "全程恰两次边沿（一次进入 + 一次退出——无进出循环、无重入、无配额拦截）")
        check(edges.first?.edge == "enter" && edges.first?.tick == 24 && edges.first?.percent == 86,
              "维护充满-24", "0 基第 24 拍（86%）指纹满窗进入——首个越限拍（0 基 15，83%）起第 10 拍")
        check(edges.last?.edge == "exit" && edges.last?.tick == 159 && edges.last?.percent == 100,
              "维护充满-24", "0 基第 159 拍（100% 未充电连续第 2 拍）确认退出")
        check(!timeoutExit && !windowExit && !suppressed && !state.active,
              "维护充满-24", "非超时/非掌权/非配额拦截退出；退出后非退让态")
        check(MaintenanceFullCharge.exitEvidence(
                  domainConsistent: true, percent: 90, externalConnected: true,
                  isCharging: false, target: 80) == .clear
              && MaintenanceFullCharge.exitEvidence(
                  domainConsistent: true, percent: 90, externalConnected: false,
                  isCharging: false, target: 80) == .absent,
              "维护充满-24", "AC 口抖动 = 1 拍 clear（外接 ∧ 未充电 ∧ 90）夹在非 clear 拍之间——退出确认 2 拍的最小实证（1 拍即误退）")
    }

    // 维护充满-25：退让进入配额（通知与指纹共用，3 次 / 24 h）——Darwin 通知无按名
    // ACL 可伪造（2026-12-08 本机实证），不共用则伪造通知可绕过配额让三臂持续冻结。
    // 每回合 = 10 个指纹拍进入 + 2 个 clear 拍退出；拍号连续递增（30s 步长）。
    // 指纹拍助手（域一致 ∧ 外接 ∧ 充电 ∧ 94 ∧ target 80）。
    func fp(_ state: MaintenanceFullCharge.State, _ n: Int) -> MaintenanceFullCharge.TickOutcome {
        MaintenanceFullCharge.tick(
            state: state, signalPending: false, domainConsistent: true,
            percent: 94, externalConnected: true, isCharging: true,
            target: 80, now: tick(n))
    }
    // clear 证据拍助手（域一致 ∧ 外接 ∧ 未充电 ∧ 100——系统按上限停充/充满完成形态）。
    func cleared(_ state: MaintenanceFullCharge.State, _ n: Int) -> MaintenanceFullCharge.TickOutcome {
        MaintenanceFullCharge.tick(
            state: state, signalPending: false, domainConsistent: true,
            percent: 100, externalConnected: true, isCharging: false,
            target: 80, now: tick(n))
    }
    // 通知边沿拍助手（电池态、采样缺席——拔电评估时刻的真实形态）。
    func signal(_ state: MaintenanceFullCharge.State, _ n: Int) -> MaintenanceFullCharge.TickOutcome {
        MaintenanceFullCharge.tick(
            state: state, signalPending: true, domainConsistent: nil,
            percent: nil, externalConnected: nil, isCharging: nil,
            target: 80, now: tick(n))
    }
    // 外接停充 clear 拍助手（域一致 ∧ 外接 ∧ 未充电 ∧ 80——稳态在上限形态）。
    func holding(_ state: MaintenanceFullCharge.State, _ n: Int) -> MaintenanceFullCharge.TickOutcome {
        MaintenanceFullCharge.tick(
            state: state, signalPending: false, domainConsistent: true,
            percent: 80, externalConnected: true, isCharging: false,
            target: 80, now: tick(n))
    }
    do {
        var state = MaintenanceFullCharge.State.empty
        // 回合 1：指纹拍 n=1...10 → 恰第 10 拍进入（配额簿记起窗）。
        var entry1: MaintenanceFullCharge.TickOutcome?
        for n in 1...10 {
            let outcome = fp(state, n)
            state = outcome.state
            if outcome.risingEdge { entry1 = outcome }
        }
        check(entry1?.risingEdge == true && state.active
                  && state.entries == 1 && state.budgetWindowStart == tick(10),
              "维护充满-25", "第 1 回合第 10 拍进入：risingEdge ∧ entries=1 ∧ 窗起点=进入拍 tick(10)")
        // clear 拍 n=11,12 → 第 2 拍退出；配额簿记跨回合保留（退出不清）。
        var exit1: MaintenanceFullCharge.TickOutcome?
        for n in 11...12 {
            let outcome = cleared(state, n)
            state = outcome.state
            if outcome.fallingEdge { exit1 = outcome }
        }
        check(exit1?.fallingEdge == true && !state.active
                  && state.entries == 1 && state.budgetWindowStart == tick(10),
              "维护充满-25", "退出后簿记保留：entries=1 ∧ 窗起点不变 ∧ 非退让态（配额簿记跨回合）")
        // 回合 2、3：均正常进入（entries 递增到 3；窗起点不因后续进入重开）。
        var entryBeats: [Int] = []
        var thirdEntry: MaintenanceFullCharge.TickOutcome?
        var beat = 12
        for _ in 2...3 {
            for _ in 0..<10 {
                beat += 1
                let outcome = fp(state, beat)
                state = outcome.state
                if outcome.risingEdge {
                    entryBeats.append(beat)
                    thirdEntry = outcome
                }
            }
            for _ in 0..<2 {
                beat += 1
                state = cleared(state, beat).state
            }
        }
        expectEqual(entryBeats, [22, 34], "维护充满-25", "第 2、3 回合均正常进入（第 22/34 拍——配额未耗尽前指纹照常）")
        check(thirdEntry?.state.entries == 3
                  && thirdEntry?.state.budgetWindowStart == tick(10)
                  && state.entries == 3 && state.budgetWindowStart == tick(10)
                  && !state.active,
              "维护充满-25", "第 3 回合进入后 entries=3 ∧ 窗起点仍 tick(10)（窗不重开）；回合 3 退出后簿记保留、非退让态")
        let exhausted = state
        // 配额耗尽：每个指纹命中拍逐拍上报 entrySuppressed 且指纹计数保持清零
        //（配额门在命中拍恒生效——daemon 上升沿闩锁整段持续形态内保持置位，
        // 只告警一次；不再有「每 10 个命中拍重复告警」的中间 9 拍盲区）。
        var everyBeatSuppressed = 0
        for n in 37...56 {
            let outcome = fp(state, n)
            state = outcome.state
            if outcome.entrySuppressed && !outcome.risingEdge
                  && !state.active && state.fingerprintTicks == 0 {
                everyBeatSuppressed += 1
            }
        }
        expectEqual(everyBeatSuppressed, 20,
                    "维护充满-25", "配额耗尽后连续 20 个指纹拍：每拍 entrySuppressed ∧ 不进入 ∧ 指纹计数清零（daemon 上升沿闩锁保持置位——整段只告警一次）")
        check(state.entries == 3 && state.budgetWindowStart == tick(10)
                  && !state.active,
              "维护充满-25", "20 拍耗尽后簿记不变：entries 仍 3 ∧ 窗起点仍 tick(10) ∧ 非退让态（交还既有 strike/降级链）")
        // 通知共用配额：耗尽态通知边沿拍同样被拒（同门——通知可伪造，见 `entryBudget`）。
        let signalSuppressed = signal(state, 57)
        state = signalSuppressed.state
        check(signalSuppressed.entrySuppressed && !signalSuppressed.risingEdge
                  && !state.active && state.entries == 3,
              "维护充满-25", "通知共用配额：耗尽态 signal 拍 → entrySuppressed ∧ 不进入 ∧ entries 仍 3")
        // 通知进入计次：空态通知边沿拍进入且计次（共用配额起窗；电池态进入锚空）。
        var signalState = MaintenanceFullCharge.State.empty
        let signalEntry = signal(signalState, 1)
        signalState = signalEntry.state
        check(signalEntry.risingEdge && signalState.entries == 1
                  && signalState.budgetWindowStart == tick(1) && signalState.extAnchor == nil,
              "维护充满-25", "通知进入计次：空态 signal 拍 → risingEdge ∧ entries=1 ∧ 窗起点=该拍 now ∧ extAnchor=nil（电池态锚空）")
        // 纯通知通道耗尽：3 回合（signal 进入 + holding clear ×2 退出）后第 4 个 signal 被拒。
        var notifState = MaintenanceFullCharge.State.empty
        var notifBeat = 0
        for _ in 1...3 {
            notifBeat += 1
            notifState = signal(notifState, notifBeat).state
            notifBeat += 1
            notifState = holding(notifState, notifBeat).state
            notifBeat += 1
            notifState = holding(notifState, notifBeat).state
        }
        check(!notifState.active && notifState.entries == 3,
              "维护充满-25", "纯通知通道 3 回合后 entries=3（通知进入计次——每回合 1 进入 + 2 拍 clear 退出）")
        let notifExhausted = signal(notifState, notifBeat + 1)
        check(notifExhausted.entrySuppressed && !notifExhausted.risingEdge
                  && !notifExhausted.state.active && notifExhausted.state.entries == 3,
              "维护充满-25", "纯通知通道耗尽：第 4 个 signal 拍 → entrySuppressed ∧ 不进入 ∧ entries 仍 3")
        // 窗滚动：以指纹耗尽态起，窗龄超窗 → 该拍关窗（簿记清零）且指纹从 1 重计。
        var rolled = exhausted
        let rollNow = tick(10).addingTimeInterval(MaintenanceFullCharge.episodeBudgetWindow + 1)
        let rollBeat = MaintenanceFullCharge.tick(
            state: rolled, signalPending: false, domainConsistent: true,
            percent: 94, externalConnected: true, isCharging: true,
            target: 80, now: rollNow)
        rolled = rollBeat.state
        check(rolled.budgetWindowStart == nil && rolled.entries == 0
                  && rolled.fingerprintTicks == 1 && !rollBeat.risingEdge,
              "维护充满-25", "窗龄超窗拍：窗关闭（起点 nil ∧ entries=0）且指纹从 1 重计（未满窗不进入）")
        // 重开窗后 9 个指纹拍（各 +30s）→ 第 10 拍进入，新窗起点 = 该进入拍 now。
        var newWindowEntry: MaintenanceFullCharge.TickOutcome?
        for offset in 1...9 {
            let outcome = MaintenanceFullCharge.tick(
                state: rolled, signalPending: false, domainConsistent: true,
                percent: 94, externalConnected: true, isCharging: true,
                target: 80,
                now: rollNow.addingTimeInterval(Double(offset) * 30))
            rolled = outcome.state
            if outcome.risingEdge { newWindowEntry = outcome }
        }
        let newWindowStart = rollNow.addingTimeInterval(Double(9 * 30))
        check(newWindowEntry?.risingEdge == true && rolled.entries == 1
                  && rolled.budgetWindowStart == newWindowStart,
              "维护充满-25", "重开窗后 9 拍满窗进入：entries=1 ∧ 新窗起点 = 该进入拍 now")
        // 常量钉。
        expectEqual(MaintenanceFullCharge.entryBudget, 3,
                    "维护充满-25", "退让进入配额 = 3 次/窗（通知与指纹共用——余量容忍同事件多次中断重入、超时强退循环与重启后指纹重识别）")
        expectEqual(MaintenanceFullCharge.episodeBudgetWindow, 24 * 3600,
                    "维护充满-25", "配额滚动窗长 24 h（按 tick 注入时基计——daemon 传清醒时钟，睡眠不计时）")
    }

    // 维护充满-26：daemon 接线源钉——域由他人掌权并入 mode 非 active（惰性拍，
    // 评审 P2：关断后读回臂不可达、锁存停在关断前的 true，不惰性会每 10 拍虚假
    // 「进入」一次）。
    let topoffSrc = source("Sources/cellar-daemon/DaemonCore+Topoff.swift")
    check(topoffSrc.contains("|| actionTrack.isActive || policy.mode != \"active\"")
              && topoffSrc.contains("domainOwnedElsewhere: maintenanceDomainOwnedElsewhere"),
          "维护充满-26", "域由他人掌权 = 完全放开窗 ∨ 动作活跃 ∨ mode 非 active（惰性拍接线在位）∧ 并入推进拍 domainOwnedElsewhere 传参")

    // 维护充满-27：daemon 接线源钉——推进拍清醒时钟恰 1 处 + 读回簿记对称复位
    //（Topoff 文件内恰 2 处：mode 关断守卫 + 退出边沿；OneShot fullOnce 窗清 1 处）。
    check(topoffSrc.components(separatedBy: "now: HeartbeatWatchdog.awakeNow())").count - 1 == 1,
          "维护充满-27", "推进拍 now 恰取清醒时钟 1 处（与看门狗同时基——超时/配额窗不计睡眠；其余 now 为墙钟不动）")
    let oneshotSrc = source("Sources/cellar-daemon/DaemonCore+OneShot.swift")
    check(topoffSrc.components(separatedBy: "maintenanceLastReadbackAt = nil").count - 1 == 2
              && oneshotSrc.contains("maintenanceLastReadbackAt = nil"),
          "维护充满-27", "读回节奏簿记对称复位：Topoff 文件内恰 2 处（mode 关断守卫 + 退出边沿）∧ OneShot fullOnce 窗清 1 处——三处对称")

    // 维护充满-28：daemon 接线源钉——校准识别让位（0.23.26 维护充满感知修正）：
    // ① 维护充满推进拍先于校准识别 tick（让位判定消费本拍退让结论）；② 让位条件 =
    // 退让中 ∨ 进入配额耗尽，并入校准 tick 的惰性拍输入；③ 让位拍校准识别态清零
    //（非空才清——写法照 fullOnce 窗清先例，Topoff 文件内恰 1 处）。
    let maintenanceTickAt = topoffSrc.range(of: "let maintenanceTick = MaintenanceFullCharge.tick(")
    let calibrationTickAt = topoffSrc.range(of: "let calibrationTick = CalibrationCoexistence.tick(")
    check(maintenanceTickAt != nil && calibrationTickAt != nil
              && maintenanceTickAt!.lowerBound < calibrationTickAt!.lowerBound,
          "维护充满-28", "维护充满推进拍先于校准识别 tick（让位判定消费本拍退让结论——次序即契约）")
    check(topoffSrc.contains("let calibrationYield = maintenanceFullChargeState.active")
              && topoffSrc.contains("|| maintenanceTick.entrySuppressed")
              && topoffSrc.contains("fullOpenWindow: fullOpenWindowActive || calibrationYield"),
          "维护充满-28", "校准识别让位条件 = 退让中 ∨ 进入配额耗尽，并入校准 tick 惰性拍输入（状态原样、不推进不进出）")
    check(topoffSrc.contains("if calibrationYield,")
              && topoffSrc.contains("calibrationCoexistenceState != CalibrationCoexistence.State.empty")
              && topoffSrc.components(separatedBy: "calibrationCoexistenceState = CalibrationCoexistence.State.empty").count - 1 == 1,
          "维护充满-28", "让位拍校准识别态清零恰 1 处（非空才清——半截识别窗不跨回合保留，防退出后顶充几拍误报校准）")
}
