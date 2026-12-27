// CellarCoreCheck —— 0.23.30-alpha 热钳源钉场景域（热钳-18…45、48）：路由接线 / 评估点
// 收口 / 校准与放电 27 分支 / doctor 附注 / App 对账豁免的源码钉面 + 审核修订 A 钉面
//（热钳-41…45：实效标志接线 / isEffective 判据 / doctor 版本门）+ A3 钉面（热钳-48：
// 实效判据带降级基线实参）。切片钉照
// SleepHookDomain 形态（边界缺失即红）；位置钉取切片内出现次序；纯函数判定面在
// TopoffThermalGuardDomain.swift（同域拆分——双注册场景总数相加）。

import CellarCore
import Foundation

// MARK: - 切片 / 位置 / 计数助手（私有——仅本域消费；边界任一缺失 → 断言失败）

private func sliceBetween(_ text: String, _ start: String, _ end: String, scenario: String) -> String? {
    guard let startRange = text.range(of: start),
          let endRange = text.range(of: end, range: startRange.upperBound..<text.endIndex) else {
        check(false, scenario, "切片边界未找到：\(start) → \(end)（结构漂移——钉面失效即红）")
        return nil
    }
    return String(text[startRange.lowerBound..<endRange.lowerBound])
}

private func lastPosition(_ text: String, _ needle: String) -> String.Index? {
    text.range(of: needle, options: .backwards)?.lowerBound
}

private func appearsBefore(_ text: String, _ first: String, _ second: String) -> Bool {
    guard let firstPosition = lastPosition(text, first), let secondPosition = lastPosition(text, second) else {
        return false
    }
    return firstPosition < secondPosition
}

private func occurrences(_ text: String, _ needle: String) -> Int {
    var count = 0
    var lower = text.startIndex
    while lower < text.endIndex, let found = text.range(of: needle, range: lower..<text.endIndex) {
        count += 1
        lower = found.upperBound
    }
    return count
}

/// 0.23.30 热钳源钉域入口（MainEntry 调用）。
func runTopoffThermalGuardPinsScenarios() throws {
    let repoRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()   // Sources/CellarCoreCheck
        .deletingLastPathComponent()   // Sources
        .deletingLastPathComponent()   // 仓库根
    func source(_ relativePath: String) -> String {
        let url = repoRoot.appendingPathComponent(relativePath)
        guard let data = try? Data(contentsOf: url),
              let text = String(data: data, encoding: .utf8) else {
            check(false, "热钳-18", "源文件读取失败：\(relativePath)（结构钉面依赖仓库布局）")
            return ""
        }
        return text
    }
    let topoffSrc = source("Sources/CellarCore/Daemon/Topoff.swift")
    let guardSrc = source("Sources/CellarCore/Daemon/TopoffThermalGuard.swift")
    let topoffExt = source("Sources/cellar-daemon/DaemonCore+Topoff.swift")
    let thermalExt = source("Sources/cellar-daemon/DaemonCore+Thermal.swift")
    let orchExt = source("Sources/cellar-daemon/DaemonCore+Orchestration.swift")
    let calibrationExt = source("Sources/cellar-daemon/DaemonCore+Calibration.swift")
    let oneShotExt = source("Sources/cellar-daemon/DaemonCore+OneShot.swift")
    let dischargeExt = source("Sources/cellar-daemon/DaemonCore+Discharge.swift")
    let daemonCoreSrc = source("Sources/cellar-daemon/DaemonCore.swift")
    let doctorSrc = source("Sources/CellarCore/Diagnostics/DoctorReport.swift")
    let appLimitExt = source("App/CellarApp/StatusController+LimitExecution.swift")

    // 热钳-18：`Topoff.swift` 全文不含 `Thermal`（纯函数本体零改动的文本面——
    // 热钳决策全部在独立新文件 TopoffThermalGuard.swift，通道状态机不感知热钳）。
    check(!topoffSrc.contains("Thermal"),
          "热钳-18", "Topoff.swift 全文零 Thermal（纯函数本体零改动——方案 §3.9 / §1 非目标）")

    // 热钳-19：路由 mode 关臂清锁存，且先于 topoffShutdownCleanupLocked（Cellar
    // 停用写 100 掌权、不做热暂停；锁存滞留会让重启用后按旧钳值钳）。
    if let modeOff = sliceBetween(topoffExt, "guard let convergenceTarget = route.convergenceTarget else {",
                                  "topoffShutdownCleanupLocked(now: now, events: &events)", scenario: "热钳-19") {
        check(modeOff.contains("thermalClamp = TopoffThermalGuard.State()"),
              "热钳-19", "mode 关臂清热钳锁存（初始态复位），且位于关断清理之前")
    }

    // 热钳-20：承载分支内的评估位于 `if route.topoffOwned {` 之后、violationPredicted
    // 之前；维护充满臂与校准抑制臂的 return 都在它之前（让位期不评估不推进锁存）。
    if let ownedAt = topoffExt.range(of: "if route.topoffOwned {"),
       let thermalAt = topoffExt.range(of: "let thermal = topoffThermalAdvanceLocked("),
       let violationAt = topoffExt.range(of: "let violationPredicted = Topoff.isViolationTick(") {
        check(ownedAt.lowerBound < thermalAt.lowerBound && thermalAt.lowerBound < violationAt.lowerBound,
              "热钳-20", "评估位于 owned 分支内、violationPredicted 之前（有效目标先于违规预判）")
        check(appearsBefore(topoffExt, "if suppression.suspendTopoffArms {", "let thermal = topoffThermalAdvanceLocked(")
                  && appearsBefore(topoffExt, "return   // 三臂早退（suspendEnforcementArms 消费点）",
                                   "let thermal = topoffThermalAdvanceLocked("),
              "热钳-20", "校准抑制臂与维护充满臂的早退都在评估之前（让位期锁存原样保留）")
    }

    // 热钳-21：承载分支 channelTick( / healTick( 的 target: 实参为 effectiveTarget；
    // adjust( 恰 1 次且先于 topoffState = plan.state。
    if let ownedSlice = sliceBetween(topoffExt, "if route.topoffOwned {",
                                     "// 动作活跃（放电/校准）→ 域写一并静默", scenario: "热钳-21") {
        check(occurrences(ownedSlice, "target: effectiveTarget") == 3,
              "热钳-21", "healTick / channelTick / violationPredicted 的 target 实参均为 effectiveTarget（恰 3 处）")
        check(occurrences(ownedSlice, "TopoffThermalGuard.adjust(") == 1,
              "热钳-21", "adjust( 恰 1 次（计划修正单点）")
        check(appearsBefore(ownedSlice, "TopoffThermalGuard.adjust(", "topoffState = plan.state"),
              "热钳-21", "adjust 先于 topoffState = plan.state（落状态前完成修正——其后 writeLimit 消费不变）")
    }

    // 热钳-22：降级稳态（degraded ∧ !healProbeActive）对账写——钳在位 ∧ 簿记 ≠ 有效
    // 目标 → topoffWriteThermalAwareLocked；退出边沿 → 写 degradedWriteValue(for:
    // convergenceTarget) 并同步 activeTarget（不只看边沿：B6 重申写等任何写入方都
    // 可能在本拍之前把域值顶离钳值）。
    if let ownedSlice = sliceBetween(topoffExt, "if route.topoffOwned {",
                                     "// 动作活跃（放电/校准）→ 域写一并静默", scenario: "热钳-22") {
        check(ownedSlice.contains("if topoffState.degraded, !topoffState.healProbeActive {")
                  && ownedSlice.contains("if thermalClamp.active {")
                  && ownedSlice.contains("if topoffState.lastWrittenLimit != effectiveTarget {")
                  && ownedSlice.contains("_ = topoffWriteThermalAwareLocked(limit: effectiveTarget, now: now, events: &events)"),
              "热钳-22", "降级稳态对账形态：钳在位 ∧ lastWrittenLimit ≠ 有效目标 → 热钳感知写")
        check(ownedSlice.contains("else if case .exit = thermal.edge {")
                  && ownedSlice.contains("let steady = Topoff.degradedWriteValue(for: convergenceTarget)")
                  && ownedSlice.contains("topoffState.activeTarget = steady")
                  && ownedSlice.contains("_ = topoffExecuteWriteLocked(limit: steady, now: now, events: &events)"),
              "热钳-22", "退出边沿 → 显式写 degradedWriteValue(for: 目标) 并同步 activeTarget（下拍状态机不对同值二次写）")
    }

    // 热钳-23：violationPredicted 用 effectiveTarget（热钳在位时违规预判对钳值——
    // 代理未跟随钳值也计违规证据，再由 adjust 清零）。
    if let ownedSlice = sliceBetween(topoffExt, "if route.topoffOwned {",
                                     "// 动作活跃（放电/校准）→ 域写一并静默", scenario: "热钳-23") {
        check(ownedSlice.contains("let violationPredicted = Topoff.isViolationTick(\n                percent: snapshot.percent, target: effectiveTarget,"),
              "热钳-23", "violationPredicted 的 target = effectiveTarget")
    }

    // 热钳-24：卫生分支只有 fullOnce 窗评估并置标志；chargingDisabled 窗不评估、
    // 不置标志（窗内充到 100 是显式意图）；比较与写入用 effectiveTarget。
    if let hygieneSlice = sliceBetween(topoffExt, "guard !actionTrack.isActive else { return }",
                                       "// MARK: - 0.23.25 §2.2 charge-to-full 维护充满", scenario: "热钳-24") {
        check(hygieneSlice.contains("let thermal = fullOnceWindowActive\n            ? topoffThermalAdvanceLocked(")
                  && hygieneSlice.contains("(limit: convergenceTarget, edge: nil, reassert: false)"),
              "热钳-24", "卫生分支评估挂 fullOnceWindowActive 门（else 臂带标签元组——不评估）")
        check(hygieneSlice.contains("if fullOnceWindowActive {\n            thermalClampEvaluatedThisTick = true\n            thermalClampEffective = TopoffThermalGuard.isEffective(state: thermalClamp, target: convergenceTarget, degraded: topoffState.degraded)\n        }"),
              "热钳-24", "置标志与实效标志（0.23.30 审核修订 A + A3 降级基线实参）同挂 fullOnceWindowActive 门（chargingDisabled 窗不评估不置）")
        check(!hygieneSlice.contains("chargingDisabledWindow"),
              "热钳-24", "卫生分支零 chargingDisabled 判定（日程窗不评估不置标志——注释提及不算判定）")
        check(hygieneSlice.contains("if topoffState.lastWrittenLimit != effectiveTarget {")
                  && hygieneSlice.contains("_ = topoffExecuteWriteLocked(limit: effectiveTarget, now: now, events: &events)"),
              "热钳-24", "比较与写入均用 effectiveTarget")
    }

    // 热钳-25：每拍轨迹行含 thermal=（wedge 取证纪律——本行在任何子进程之前落盘）。
    check(topoffExt.contains("fp=\\(maintenanceFullChargeState.fingerprintTicks) thermal=\\(thermalClamp.active ? String(thermalClamp.clampPercent) : \"-\")"),
          "热钳-25", "topoff tick 轨迹行尾含 thermal=<锁存钳值或 ->")

    // 热钳-26：topoffThermalAdvanceLocked 的 policy 实参为 policy.thermal ?? .default
    //（与 26 守卫同一来源）；两个边沿都有 persistLog 与 LogEvent（验收 grep 面）。
    if let advanceSlice = sliceBetween(thermalExt, "func topoffThermalAdvanceLocked(",
                                       "func topoffWriteThermalAwareLocked(", scenario: "热钳-26") {
        check(advanceSlice.contains("policy: policy.thermal ?? .default)"),
              "热钳-26", "policy 实参 = policy.thermal ?? .default（未配置走 40/37，与 26 守卫同源）")
        check(advanceSlice.contains("case .enter(let clamp):") && advanceSlice.contains("case .exit:")
                  && appearsBefore(advanceSlice, "case .exit:", "Self.persistLog(message)")
                  && occurrences(advanceSlice, "events.append(LogEvent(") == 1,
              "热钳-26", "两个边沿（enter / exit）共用 persistLog + LogEvent 各恰一次（边沿留痕）")
        check(advanceSlice.contains("热钳进入（27）：") && advanceSlice.contains("热钳退出（27）："),
              "热钳-26", "进入/退出行前缀「热钳进入（27）：」「热钳退出（27）：」在位（daemon.log 验收 grep 面）")
    }

    // 热钳-27：topoffWriteThermalAwareLocked——钳在位 → 清 violationTicks、同步
    // activeTarget，再 topoffExecuteWriteLocked（同步幂等簿记，防同拍/下拍二次写）。
    check(thermalExt.contains("if thermalClamp.active {")
              && appearsBefore(thermalExt, "topoffState.violationTicks = 0", "topoffState.activeTarget = limit")
              && appearsBefore(thermalExt, "topoffState.activeTarget = limit",
                               "return topoffExecuteWriteLocked(limit: limit, now: now, events: &events)"),
          "热钳-27", "钳在位 → 清 violationTicks + activeTarget = limit，再经 topoffExecuteWriteLocked 写")

    // 热钳-28：observationTickLocked 的 lastAction 写入位于路由调用之后，带
    // thermalClampEvaluatedThisTick ∧ thermalClampEffective（0.23.30 审核修订 A：
    // 实际生效判据——钳值低于目标，限充本身停充时不标，26 case 1 对偶）与
    // !actionTrack.isActive 门，经 effectiveLastAction。
    if let afterRoute = sliceBetween(orchExt, "topoffConvergenceRouteLocked(now: now, snapshot: snapshot, events: &events)",
                                     "// MARK: - setOrchestration XPC", scenario: "热钳-28") {
        check(afterRoute.contains("if thermalClampEvaluatedThisTick, thermalClampEffective, !actionTrack.isActive {")
                  && afterRoute.contains("lastStatus?.lastAction = actionTrack.effectiveLastAction(\"enforce:tempPause\")"),
              "热钳-28", "lastAction 写入在路由之后：评估过 ∧ 热钳实际生效 ∧ 无在轨动作三重门，经 effectiveLastAction（26 同款字面量）")
    }

    // 热钳-29：校准 chargeFull 保活——chargeFullReadbackMismatch(…expectedLimit:、
    // 边沿显式写、重写目标为热钳 limit。
    if let keepAliveSlice = sliceBetween(calibrationExt, "func calibrationChargeFullReadbackKeepAliveLocked(",
                                         "/// 相位推进副作用", scenario: "热钳-29") {
        check(keepAliveSlice.contains("if thermal.edge != nil {")
                  && keepAliveSlice.contains("_ = topoffWriteThermalAwareLocked(limit: thermal.limit, now: now, events: &events)"),
              "热钳-29", "边沿拍显式写（进入→钳值；退出→{100,1}）")
        check(keepAliveSlice.contains("expectedLimit: thermal.limit")
                  && keepAliveSlice.contains("calibrationChargeFullReadbackTicks += 1")
                  && appearsBefore(keepAliveSlice, "if thermal.edge != nil {", "calibrationChargeFullReadbackTicks += 1"),
              "热钳-29", "失配判定带 expectedLimit: thermal.limit；边沿拍显式写 + return 先于节流计数（本拍已写，读回让位）")
        check(appearsBefore(keepAliveSlice, "let thermal = topoffThermalAdvanceLocked(", "calibrationChargeFullReadbackTicks += 1"),
              "热钳-29", "热钳推进先于节流计数（snapshot 穿透——充电相同入热守卫）")
    }

    // 热钳-30：校准恢复 / 中止 / 取消三臂——base: policy.upperLimit 经热钳推进、
    // 外接按 true（CHIE 回读已确认先例）、写经 topoffWriteThermalAwareLocked。
    if let restoreSlice = sliceBetween(calibrationExt, "restoreCalibrationCHIELocked(terminal: \"完成\", events: &events)",
                                       "let literal = actionTrack.terminateCalibration(CalibrationLiteral.done())", scenario: "热钳-30") {
        check(restoreSlice.contains("topoffThermalAdvanceLocked(\n                    base: policy.upperLimit")
                  && restoreSlice.contains("externalConnected: true,")
                  && restoreSlice.contains("topoffWriteThermalAwareLocked(limit: thermal.limit"),
              "热钳-30", "恢复臂：热钳推进（base: policy.upperLimit、外接按 true）→ 热钳感知写")
    }
    if let abortSlice = sliceBetween(calibrationExt, "if phase == .discharge {\n                restoreCalibrationCHIELocked(terminal: \"中止",
                                     "let literal: String", scenario: "热钳-30") {
        check(abortSlice.contains("topoffThermalAdvanceLocked(\n                    base: policy.upperLimit")
                  && abortSlice.contains("externalConnected: true,")
                  && abortSlice.contains("topoffWriteThermalAwareLocked(limit: thermal.limit"),
              "热钳-30", "中止臂：热钳推进（外接按 true）→ 热钳感知写")
    }
    if let cancelSlice = sliceBetween(oneShotExt, "} else if modernBackendTerminalLocked {",
                                      "recordCalibrationOutcomeLocked(", scenario: "热钳-30") {
        check(cancelSlice.contains("if let cancelSnapshot = try? monitor.snapshot() {")
                  && cancelSlice.contains("base: policy.upperLimit, percent: cancelSnapshot.percent,")
                  && cancelSlice.contains("externalConnected: true,")
                  && cancelSlice.contains("topoffWriteThermalAwareLocked(limit: thermal.limit"),
              "热钳-30", "取消臂（27）：快照 try? monitor.snapshot() + 外接按 true → 热钳推进 → 热钳感知写")
        check(appearsBefore(cancelSlice, "if let cancelSnapshot = try? monitor.snapshot() {", "topoffExecuteWriteLocked("),
              "热钳-30", "快照失败兜底臂保留现行直接写 policy.upperLimit（下拍路由兜底）")
    }

    // 热钳-31：enforceLimitChargingLocked nil 臂——锁存推进、modernBackendTerminalLocked
    // 与 mode active 双门、臂内不出现 topoffExecuteWriteLocked（域写由汇聚点统一执行防双写）。
    if let nilArm = sliceBetween(dischargeExt, "func enforceLimitChargingLocked",
                                 "guard let percent = lastStatus?.lastPercent else {", scenario: "热钳-31") {
        check(nilArm.contains("if modernBackendTerminalLocked, policy.mode == \"active\",")
                  && nilArm.contains("let percent = lastStatus?.lastPercent, let temperatureC {")
                  && nilArm.contains("topoffThermalAdvanceLocked("),
              "热钳-31", "nil 臂：27 平台终态 ∧ mode active 双门内推进热钳锁存（外接按 true——CHIE 回读先例）")
        check(!nilArm.contains("topoffExecuteWriteLocked"),
              "热钳-31", "臂内零域写（域写由汇聚点统一执行——防双写；同拍路由按本锁存写钳值）")
    }

    // 热钳-32：sleepNow 无后端臂——modernBackendTerminalLocked 为真 → .info + 27
    // 文案；否则保留 .error + 原文案一字不改（26 瞬态后端缺席显式化）。
    if let sleepSlice = sliceBetween(daemonCoreSrc, "func sleepNow() {",
                                     "// MARK: - XPC 命令入口", scenario: "热钳-32") {
        check(sleepSlice.contains("level: .info,\n                    message: \"睡眠策略未执行：无控制后端（27 平台终态——睡前停充无从执行，属预期）\""),
              "热钳-32", "27 平台终态 → info + 27 文案（0.23.29 起每次睡眠必经——error 刷屏降级）")
        check(sleepSlice.contains("if modernBackendTerminalLocked {")
                  && sleepSlice.contains("level: .error,\n                    message: \"睡眠策略未执行：无控制后端\""),
              "热钳-32", "平台分流守卫在位；else 臂保留 .error + 原文案（26 瞬态——异常现象须显式化）")
    }

    // 热钳-33：DaemonCore.swift 存在存储属性 thermalClamp 与 thermalClampEvaluatedThisTick
    //（扩展不能加存储属性——编译面事实钉，照 校回-13 先例）。
    check(daemonCoreSrc.contains("var thermalClamp = TopoffThermalGuard.State()")
              && daemonCoreSrc.contains("var thermalClampEvaluatedThisTick = false"),
          "热钳-33", "存储属性落 daemon 核心态（内存态、不持久化；26 上恒初始态/false）")

    // 热钳-34：承载分支与卫生分支都消费 reassert——承载分支带 plan.writeLimit == nil
    // 门（防同拍双写）；卫生分支在「簿记等于目标」的 else 臂。
    if let ownedSlice = sliceBetween(topoffExt, "if route.topoffOwned {",
                                     "// 动作活跃（放电/校准）→ 域写一并静默", scenario: "热钳-34") {
        check(ownedSlice.contains("if thermal.reassert, plan.writeLimit == nil {\n                _ = topoffExecuteWriteLocked(limit: effectiveTarget, now: now, events: &events)"),
              "热钳-34", "承载分支重申带 writeLimit == nil 门（状态机本拍没写才补写——防同拍双写）")
    }
    if let hygieneSlice = sliceBetween(topoffExt, "guard !actionTrack.isActive else { return }",
                                       "// MARK: - 0.23.25 §2.2 charge-to-full 维护充满", scenario: "热钳-34") {
        check(hygieneSlice.contains("if topoffState.lastWrittenLimit != effectiveTarget {\n            _ = topoffExecuteWriteLocked(limit: effectiveTarget, now: now, events: &events)\n        } else if thermal.reassert {"),
              "热钳-34", "卫生分支重申在「簿记等于目标」的 else 臂（值已对仍补写一次）")
    }

    // 热钳-35：App 调用点的 compensationSilenced( 带 thermalPauseActive:
    // status.isTempPauseAction，且位于 guard platformModern 与读回 / 补偿写之前。
    check(appLimitExt.contains("thermalPauseActive: status.isTempPauseAction"),
          "热钳-35", "静默门实参带 thermalPauseActive: status.isTempPauseAction（同一份新鲜 status 同源）")
    check(appearsBefore(appLimitExt, "guard platformModern else { return }", "thermalPauseActive: status.isTempPauseAction"),
          "热钳-35", "调用位于 27 现代后端门之后（26 平台恒 no-op——App 侧零触及）")
    check(appearsBefore(appLimitExt, "thermalPauseActive: status.isTempPauseAction", "client.readLimit()"),
          "热钳-35", "静默门先于读回 / 补偿写（静默拍不做无谓 MCL 读）")

    // 热钳-36：thermalClampEvaluatedThisTick——路由函数首行清零；+Topoff.swift 全文件
    // 置 true 恰两处（承载分支评估点、fullOnce 卫生评估点）。0.23.30 审核修订 A：
    // 首行两个标志（评估过 / 实际生效）一并清零，且都先于 let sub80Capable =。
    check(occurrences(topoffExt, "thermalClampEvaluatedThisTick = true") == 2,
          "热钳-36", "置 true 恰两处（承载分支评估点 + fullOnce 卫生评估点）")
    check(occurrences(topoffExt, "thermalClampEvaluatedThisTick = false") == 1
              && occurrences(topoffExt, "thermalClampEffective = false") == 1
              && appearsBefore(topoffExt, "thermalClampEvaluatedThisTick = false", "thermalClampEffective = false")
              && appearsBefore(topoffExt, "thermalClampEffective = false", "let sub80Capable ="),
          "热钳-36", "路由函数首行两个标志一并清零（评估标志 → 实效标志，各恰 1 处），且都先于原首行 sub80Capable 判定")

    // MARK: - 审核修订 A/B 钉面（热钳-41…45）

    // 热钳-41（修订 A + A3）：实效标志赋值（isEffective，带降级基线实参）在
    // +Topoff.swift 恰 2 处——承载分支评估点 + fullOnce 卫生评估点；每一处都紧随
    // thermalClampEvaluatedThisTick = true（同点成对置位：不评估的路径两个标志都
    // 不置——滞留锁存既不评估也不显示）。
    let effectiveAssignment = "thermalClampEffective = TopoffThermalGuard.isEffective(state: thermalClamp, target: convergenceTarget, degraded: topoffState.degraded)"
    check(occurrences(topoffExt, effectiveAssignment) == 2,
          "热钳-41", "实效标志赋值恰 2 处（评估点收口——方案 §2.4：评估点只有两处；A3 实参带降级标志）")
    check(occurrences(topoffExt, "thermalClampEvaluatedThisTick = true\n            " + effectiveAssignment) == 2,
          "热钳-41", "每一处实效赋值都紧随评估标志置位（同点成对——两处缩进同为 12 空格）")
    // 热钳-42（修订 A）：DaemonCore.swift 有存储属性 var thermalClampEffective = false
    //（扩展不能加存储属性——编译面事实钉，照 热钳-33 先例）。
    check(daemonCoreSrc.contains("var thermalClampEffective = false"),
          "热钳-42", "实效标志落 daemon 核心态存储属性（内存态、不持久化；26 上恒 false）")
    // 热钳-43（修订 A）：观察段显示门里不再出现 thermalClamp.active（防回退——门
    // 判据是 isEffective 派生的实效标志；锁存本身保留，路由对账写 / 热感知写里的
    // thermalClamp.active 属行为面，不在本切片）。
    if let afterRoute = sliceBetween(orchExt, "topoffConvergenceRouteLocked(now: now, snapshot: snapshot, events: &events)",
                                     "// MARK: - setOrchestration XPC", scenario: "热钳-43") {
        check(!afterRoute.contains("thermalClamp.active"),
              "热钳-43", "观察段显示门零 thermalClamp.active（防改回锁存判据——钳值 ≥ 目标时不得标「暂停中」）")
    }
    // 热钳-44（修订 A + A3 定稿）：isEffective 实现钉基线比较的两行——持有值
    // min(目标, 钳值) 严格小于无热钳基线（非降级 = 目标；降级 = max(目标, 80)）。
    // 钉 `<` 防 `<=`（持有值 == 基线即无实效）。
    check(guardSrc.contains("let baseline = degraded ? Topoff.degradedWriteValue(for: target) : target")
              && guardSrc.contains("return held < baseline"),
          "热钳-44", "isEffective 判据 = 持有值 < 无热钳基线（降级基线 degradedWriteValue——严格小于，等于即无实效）")
    // 热钳-45（修订 B）：doctor 第 13 项的 27 附注 if 条件同时含 sub80 能力字面量
    // 与守护进程版本门（防混装窗误陈——sub80 字面量 0.23.2 起的旧守护进程同样上报，
    // 热钳 0.23.30 才有）；版本常量恰 1 处（单一事实源）。
    check(doctorSrc.contains("inputs.daemonStatus?.capabilities?.contains(DaemonXPC.capabilitySub80) == true")
              && doctorSrc.contains("daemonSupportsTopoffThermalClamp(inputs.daemonStatus?.version)"),
          "热钳-45", "27 附注 if 条件 = 能力字面量 ∧ 版本门（混装窗防误陈——code-reviewer P3-1）")
    check(occurrences(doctorSrc, "topoffThermalClampSinceVersion = \"0.23.30-alpha\"") == 1,
          "热钳-45", "热钳起始版本常量恰 1 处（单一事实源）")

    // MARK: - 审核修订 A3 钉面（热钳-48）：实效判据带降级基线实参

    // 热钳-48（A3）：isEffective 调用零「不带 degraded: 实参」的两参形态——缺省值
    // 不存在，此处防的是回退成两参定义并漏传降级标志。判据：调用前缀（不含收尾
    // 括号）恰 2 处，且「target: convergenceTarget)」两参收尾形态 0 处（三参完整
    // 字面量恰 2 处另由热钳-41 钉住）。
    check(occurrences(topoffExt, "isEffective(state: thermalClamp, target: convergenceTarget") == 2
              && occurrences(topoffExt, "target: convergenceTarget)") == 0,
          "热钳-48", "isEffective 调用零两参形态（两个调用点都显式传 degraded: topoffState.degraded——降级基线不缺省）")
}
