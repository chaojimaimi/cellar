// CellarCoreCheck —— 0.23.30-alpha macOS 27 充电热保护（限充域通道「热钳」）纯函数场景域：
// TopoffThermalGuard.tick 决策表（热钳-1…12、12b：进入三联门 / 滞回退出 / 钳值只下移 /
// min(目标, 钳值) / 自定义阈值 / 异常读数 fail-open / 重申边沿）+ adjust 通道计划修正
//（热钳-13…15）+ 序列咬合（热钳-16…17：与 channelTick / healTick 状态机的纯函数层
// 咬合实证）+ isEffective 实效判据（0.23.30 审核修订 A + A3 定稿，热钳-37…40：
// 真值表〔非降级基线 = 目标 + 降级基线 = max(目标, 80)〕/ 窗毕回低上限序列 /
// 用户下调上限序列 / 反证钉）+ A3 审查序列（热钳-46…47：降级稳态下调上限 /
// 降级窗毕与目标回抬）。源钉面（热钳-18…45、48）拆
// TopoffThermalGuardPinsDomain.swift——同域双注册（场景总数相加不减，拆分静默
// 丢失防线照 ProfileDomain 先例）；纯函数判定面集中落位于本文件，不拆入源钉文件。

import CellarCore
import Foundation

/// 0.23.30 热钳纯函数场景域入口（MainEntry 调用）。
func runTopoffThermalGuardDomainScenarios() {
    // 热钳-1（进入）：未钳 ∧ t ≥ pause ∧ 外接 ∧ 电量 < 目标 → 进入：active、
    // 钳值 = 电量、limit = 电量、edge = .enter（进入拍 reassert = false——12b 另钉）。
    do {
        let d = TopoffThermalGuard.tick(
            state: TopoffThermalGuard.State(), target: 80, percent: 65,
            temperatureC: 40.2, externalConnected: true, policy: .default)
        check(d.state.active && d.state.clampPercent == 65 && d.state.reassertPending,
              "热钳-1", "进入：active、钳值 = 电量 65、下一拍重申位置位")
        expectEqual(d.limit, 65, "热钳-1", "进入拍 limit = 钳值（域上限钳到当前电量）")
        check(d.edge == .enter(65), "热钳-1", "edge = .enter(65)（daemon 边沿显式写钳值的信号）")
    }
    // 热钳-2（26 case 1 对偶）：未钳 ∧ t ≥ pause ∧ 电量 ≥ 目标 → 不进入——目标本身
    // 就让系统停充，无需钳（不标热暂停的同款语义）。
    do {
        let d = TopoffThermalGuard.tick(
            state: TopoffThermalGuard.State(), target: 80, percent: 80,
            temperatureC: 40.2, externalConnected: true, policy: .default)
        check(!d.state.active && d.edge == nil && d.limit == 80 && !d.reassert,
              "热钳-2", "电量 ≥ 目标 → 不进入（limit = 目标 80、零边沿）")
    }
    // 热钳-3（带内）：未钳 ∧ 带内 [resume, pause) → 不进入（低于暂停阈值）。
    do {
        let d = TopoffThermalGuard.tick(
            state: TopoffThermalGuard.State(), target: 80, percent: 65,
            temperatureC: 38.5, externalConnected: true, policy: .default)
        check(!d.state.active && d.edge == nil && d.limit == 80,
              "热钳-3", "38.5°C 带内 → 不进入（滞回带下沿之上不暂停）")
    }
    // 热钳-4：未钳 ∧ t < resume → 不进入。
    do {
        let d = TopoffThermalGuard.tick(
            state: TopoffThermalGuard.State(), target: 80, percent: 65,
            temperatureC: 36.5, externalConnected: true, policy: .default)
        check(!d.state.active && d.edge == nil && d.limit == 80,
              "热钳-4", "36.5°C < 37 恢复点 → 不进入")
    }
    // 热钳-5（保持 + 下移）：已钳 ∧ t ≥ resume → 保持；外接时钳值随电量下移并回写锁存。
    do {
        var s = TopoffThermalGuard.State()
        s.active = true
        s.clampPercent = 70
        let d = TopoffThermalGuard.tick(
            state: s, target: 80, percent: 66, temperatureC: 38.5,
            externalConnected: true, policy: .default)
        check(d.state.active && d.state.clampPercent == 66 && d.edge == nil,
              "热钳-5", "已钳保持；外接 ∧ 电量 66 < 钳值 70 → 钳值下移到 66 并回写锁存")
        expectEqual(d.limit, 66, "热钳-5", "limit = 新钳值 66")
    }
    // 热钳-6（退出）：已钳 ∧ t < resume → 退出：active = false、limit = 目标、edge = .exit。
    do {
        var s = TopoffThermalGuard.State()
        s.active = true
        s.clampPercent = 65
        let d = TopoffThermalGuard.tick(
            state: s, target: 80, percent: 70, temperatureC: 36.8,
            externalConnected: true, policy: .default)
        check(!d.state.active && !d.state.reassertPending && d.edge == .exit && d.limit == 80,
              "热钳-6", "36.8°C < 37 → 退出：锁存清、edge = .exit、limit 恢复目标 80")
    }
    // 热钳-7（不上爬）：已钳 ∧ 电量高于钳值 → limit 仍 = 钳值（写入钳值后代理要
    // 数分钟才跟随，若钳值跟着电量走就永远停不下来）。
    do {
        var s = TopoffThermalGuard.State()
        s.active = true
        s.clampPercent = 65
        let d = TopoffThermalGuard.tick(
            state: s, target: 80, percent: 68, temperatureC: 38.5,
            externalConnected: true, policy: .default)
        check(d.state.clampPercent == 65 && d.limit == 65 && d.edge == nil,
              "热钳-7", "电量 68 > 钳值 65 → 钳值不动、limit = 65（只下移不上爬）")
    }
    // 热钳-8（电池供电不下移）：已钳 ∧ 电池供电 ∧ 电量下移 → 钳值不动（逐 % 下降
    // 跟随会产生逐 % 域写抖动）；回插首拍一次性下移到当前电量。
    do {
        var s = TopoffThermalGuard.State()
        s.active = true
        s.clampPercent = 65
        let onBattery = TopoffThermalGuard.tick(
            state: s, target: 80, percent: 60, temperatureC: 38.5,
            externalConnected: false, policy: .default)
        check(onBattery.state.clampPercent == 65 && onBattery.limit == 65,
              "热钳-8", "电池供电电量 60 < 钳值 65 → 钳值不动（防逐 % 域写抖动）")
        let replug = TopoffThermalGuard.tick(
            state: onBattery.state, target: 80, percent: 58, temperatureC: 38.5,
            externalConnected: true, policy: .default)
        check(replug.state.clampPercent == 58 && replug.limit == 58,
              "热钳-8", "回插首拍 → 钳值一次性下移到当前电量 58")
    }
    // 热钳-9（用户上限更严）：已钳 ∧ 目标下调到钳值以下 → limit = 目标（min(目标,
    // 钳值)——限充语义优先于热钳）。
    do {
        var s = TopoffThermalGuard.State()
        s.active = true
        s.clampPercent = 65
        let d = TopoffThermalGuard.tick(
            state: s, target: 60, percent: 62, temperatureC: 38.5,
            externalConnected: true, policy: .default)
        check(d.state.active && d.limit == 60 && d.edge == nil,
              "热钳-9", "目标 60 < 钳值 → limit = 60（用户上限更严，优先）")
    }
    // 热钳-10（外接门）：未钳 ∧ t ≥ pause ∧ 电池供电 → 不进入（钳的是充电，电池
    // 供电无充电可停；回插后首拍即进入）。
    do {
        let d = TopoffThermalGuard.tick(
            state: TopoffThermalGuard.State(), target: 80, percent: 65,
            temperatureC: 40.2, externalConnected: false, policy: .default)
        check(!d.state.active && d.edge == nil && d.limit == 80,
              "热钳-10", "40.2°C ∧ 电池供电 → 不进入（无意义的域写不产生）")
    }
    // 热钳-11（自定义阈值）：45 / 1 按 policy 派生判定，不读 40 / 37 常量
    //（resume = 45 − 1 = 44）。
    do {
        let policy = ThermalPolicy(pauseCentiC: 4500, hysteresisCentiC: 100)
        let belowPause = TopoffThermalGuard.tick(
            state: TopoffThermalGuard.State(), target: 80, percent: 65,
            temperatureC: 44.9, externalConnected: true, policy: policy)
        check(!belowPause.state.active, "热钳-11", "44.9°C < 45 → 不进入（默认 40 阈值会进入——证明不读常量）")
        let atPause = TopoffThermalGuard.tick(
            state: TopoffThermalGuard.State(), target: 80, percent: 65,
            temperatureC: 45.0, externalConnected: true, policy: policy)
        check(atPause.state.active && atPause.edge == .enter(65), "热钳-11", "45.0°C ≥ 45 → 进入（含入侧）")
        var s = atPause.state
        s.clampPercent = 50
        let holdAtResume = TopoffThermalGuard.tick(
            state: s, target: 80, percent: 50, temperatureC: 44.0,
            externalConnected: true, policy: policy)
        check(holdAtResume.state.active && holdAtResume.edge == nil,
              "热钳-11", "44.0°C ≥ resume 44 → 保持（含入侧滞回）")
        let exitBelowResume = TopoffThermalGuard.tick(
            state: s, target: 80, percent: 50, temperatureC: 43.9,
            externalConnected: true, policy: policy)
        check(!exitBelowResume.state.active && exitBelowResume.edge == .exit,
              "热钳-11", "43.9°C < 44 → 退出（自定义滞回派生）")
    }
    // 热钳-12（异常读数 fail-open）：0 °C、负值——已钳 → 退出；未钳 → 不进入
    //（Pack 层原始值可解析出异常低温落「< resume → 退出」臂，方向与 26 守卫旁路
    // 相同，不会把电池永久钉在低电量）。
    do {
        let coldIdle = TopoffThermalGuard.tick(
            state: TopoffThermalGuard.State(), target: 80, percent: 65,
            temperatureC: 0.0, externalConnected: true, policy: .default)
        check(!coldIdle.state.active && coldIdle.limit == 80, "热钳-12", "0°C 未钳 → 不进入（fail-open）")
        let freezingIdle = TopoffThermalGuard.tick(
            state: TopoffThermalGuard.State(), target: 80, percent: 65,
            temperatureC: -5.0, externalConnected: true, policy: .default)
        check(!freezingIdle.state.active && freezingIdle.limit == 80, "热钳-12", "−5°C 未钳 → 不进入")
        var s = TopoffThermalGuard.State()
        s.active = true
        s.clampPercent = 65
        let coldExit = TopoffThermalGuard.tick(
            state: s, target: 80, percent: 65, temperatureC: 0.0,
            externalConnected: true, policy: .default)
        check(!coldExit.state.active && coldExit.edge == .exit && coldExit.limit == 80,
              "热钳-12", "0°C 已钳 → 退出（异常低温视作冷却——锁存不滞留）")
        let freezingExit = TopoffThermalGuard.tick(
            state: s, target: 80, percent: 65, temperatureC: -5.0,
            externalConnected: true, policy: .default)
        check(!freezingExit.state.active && freezingExit.edge == .exit, "热钳-12", "−5°C 已钳 → 退出")
    }
    // 热钳-12b（重申边沿）：进入拍 reassert = false；下一拍 true（钳在位、目标不变）；
    // 再下一拍 false；进入后下一拍即退出 → false 且锁存清；未钳各拍恒 false。
    do {
        let enter = TopoffThermalGuard.tick(
            state: TopoffThermalGuard.State(), target: 80, percent: 65,
            temperatureC: 40.2, externalConnected: true, policy: .default)
        check(!enter.reassert, "热钳-12b", "进入拍 reassert = false（边沿拍已显式写钳值）")
        let next = TopoffThermalGuard.tick(
            state: enter.state, target: 80, percent: 65, temperatureC: 39.0,
            externalConnected: true, policy: .default)
        check(next.reassert && next.edge == nil, "热钳-12b", "下一拍 reassert = true（无条件重申一次——App 对账交错窄窗压制）")
        let next2 = TopoffThermalGuard.tick(
            state: next.state, target: 80, percent: 65, temperatureC: 39.0,
            externalConnected: true, policy: .default)
        check(!next2.reassert, "热钳-12b", "再下一拍 reassert = false（单拍有效）")
        let enterThenExit = TopoffThermalGuard.tick(
            state: TopoffThermalGuard.State(), target: 80, percent: 65,
            temperatureC: 40.2, externalConnected: true, policy: .default)
        let exit = TopoffThermalGuard.tick(
            state: enterThenExit.state, target: 80, percent: 65, temperatureC: 36.5,
            externalConnected: true, policy: .default)
        check(!exit.reassert && exit.edge == .exit && !exit.state.active
                  && !exit.state.reassertPending,
              "热钳-12b", "进入后下一拍即退出 → reassert = false 且锁存/重申位全清")
        let idle1 = TopoffThermalGuard.tick(
            state: TopoffThermalGuard.State(), target: 80, percent: 65,
            temperatureC: 30.0, externalConnected: true, policy: .default)
        let idle2 = TopoffThermalGuard.tick(
            state: idle1.state, target: 80, percent: 65, temperatureC: 30.0,
            externalConnected: true, policy: .default)
        check(!idle1.reassert && !idle2.reassert, "热钳-12b", "未钳各拍恒 false")
    }

    // MARK: - adjust（热钳-13…15）

    // 热钳-13：钳在位 ∧ writeLimit = 80 ≠ limit → 改写为 limit；state.violationTicks
    // = 0；notifyOnly / strikeFired 透传（三套机制并行独立的簿记不动）。
    do {
        var st = TopoffChannelState()
        st.violationTicks = 5
        let plan = TopoffTickPlan(writeLimit: 80, state: st, notifyOnly: true, strikeFired: true)
        let adjusted = TopoffThermalGuard.adjust(plan: plan, clampActive: true, limit: 65)
        expectEqual(adjusted.writeLimit, 65, "热钳-13", "writeLimit 80 ≠ 钳值 65 → 改写为 65（healTick 失败臂 max(target,80) 被顶回钳值）")
        expectEqual(adjusted.state.violationTicks, 0, "热钳-13", "violationTicks 清零（代理跟随慢非失效证据）")
        check(adjusted.notifyOnly && adjusted.strikeFired, "热钳-13", "notifyOnly / strikeFired 透传（轻量重申照发、边沿信号不丢）")
    }
    // 热钳-14：钳在位 ∧ writeLimit 为 nil 或等于 limit → 写值不变（violationTicks 仍清零）。
    do {
        var st = TopoffChannelState()
        st.violationTicks = 3
        let nilPlan = TopoffThermalGuard.adjust(
            plan: TopoffTickPlan(writeLimit: nil, state: st), clampActive: true, limit: 65)
        check(nilPlan.writeLimit == nil && nilPlan.state.violationTicks == 0,
              "热钳-14", "writeLimit nil → 不变；violationTicks 仍清零")
        let equalPlan = TopoffThermalGuard.adjust(
            plan: TopoffTickPlan(writeLimit: 65, state: TopoffChannelState()),
            clampActive: true, limit: 65)
        expectEqual(equalPlan.writeLimit, 65, "热钳-14", "writeLimit == 钳值 → 不变（同值重写无痕）")
    }
    // 热钳-15：钳不在位 → 返回的计划与入参逐字段相等（TopoffTickPlan Equatable
    // 全字段比对——daemon 侧钳不在位时零行为差）。
    do {
        var st = TopoffChannelState()
        st.violationTicks = 7
        let plan = TopoffTickPlan(writeLimit: 80, state: st, notifyOnly: true, strikeFired: true)
        check(TopoffThermalGuard.adjust(plan: plan, clampActive: false, limit: 65) == plan,
              "热钳-15", "钳不在位 → 计划逐字段透传（Equatable 全等）")
    }

    // MARK: - 序列咬合（热钳-16…17，纯函数层）

    // 热钳-16（channelTick 侧）：目标 80、65% 充电中、40.2°C → 进入钳 65；进入拍
    // channelTick(target: 65) 幂等分支产 writeLimit 65；随后 20 拍代理未跟随（电量
    // 66→70、charging）：每拍 channelTick 的违规计数被 adjust 清零 → violationTicks
    // 恒 0、strikes 恒 0（跟随慢不耗 strike——三次即降级而降级写会顶掉热钳），
    // 5 min 冷却到期拍出现 notifyOnly（催促代理）；36.5°C 退出 → channelTick
    // (target: 80) 产 writeLimit 80（幂等分支按恢复目标重写）。
    do {
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        let enter = TopoffThermalGuard.tick(
            state: TopoffThermalGuard.State(), target: 80, percent: 65,
            temperatureC: 40.2, externalConnected: true, policy: .default)
        check(enter.edge == .enter(65) && enter.limit == 65, "热钳-16", "40.2°C 进入钳 65")
        var channel = TopoffChannelState()
        var plan = Topoff.channelTick(
            state: channel, target: enter.limit, now: t0, percent: 65,
            externalConnected: true, isCharging: true, domainReadback: nil)
        plan = TopoffThermalGuard.adjust(plan: plan, clampActive: enter.state.active, limit: enter.limit)
        expectEqual(plan.writeLimit, 65, "热钳-16", "进入拍幂等分支产 writeLimit 65")
        channel = plan.state
        channel.lastWrittenLimit = 65   // daemon 簿记（topoffExecuteWriteLocked 成功路径同款）
        channel.lastWriteAt = t0
        var thermalState = enter.state
        var notifyOnlyTicks = 0
        for i in 1...20 {
            let now = t0.addingTimeInterval(Double(i) * 30)
            let percent = min(65 + i, 70)
            let thermal = TopoffThermalGuard.tick(
                state: thermalState, target: 80, percent: percent,
                temperatureC: 39.5, externalConnected: true, policy: .default)
            check(thermal.state.active && thermal.limit == 65 && thermal.edge == nil,
                  "热钳-16", "第 \(i) 拍：39.5°C 带内保持钳 65（电量 66→70 不上爬）")
            var tickPlan = Topoff.channelTick(
                state: channel, target: thermal.limit, now: now, percent: percent,
                externalConnected: true, isCharging: true, domainReadback: nil)
            tickPlan = TopoffThermalGuard.adjust(
                plan: tickPlan, clampActive: thermal.state.active, limit: thermal.limit)
            check(tickPlan.state.violationTicks == 0 && tickPlan.state.strikes == 0,
                  "热钳-16", "第 \(i) 拍：adjust 后 violationTicks / strikes 恒 0（percent \(percent) 代理未跟随不耗 strike）")
            if tickPlan.notifyOnly { notifyOnlyTicks += 1 }
            channel = tickPlan.state
            if let written = tickPlan.writeLimit {
                channel.lastWrittenLimit = written
                channel.lastWriteAt = now
            }
            thermalState = thermal.state
        }
        check(notifyOnlyTicks >= 1, "热钳-16", "冷却到期拍出现 notifyOnly（实测 \(notifyOnlyTicks) 次——5 min 冷却节奏）")
        let exit = TopoffThermalGuard.tick(
            state: thermalState, target: 80, percent: 70, temperatureC: 36.5,
            externalConnected: true, policy: .default)
        check(exit.edge == .exit && exit.limit == 80 && !exit.state.active,
              "热钳-16", "36.5°C → 退出，limit 恢复目标 80")
        var exitPlan = Topoff.channelTick(
            state: channel, target: exit.limit, now: t0.addingTimeInterval(630),
            percent: 70, externalConnected: true, isCharging: false, domainReadback: nil)
        exitPlan = TopoffThermalGuard.adjust(
            plan: exitPlan, clampActive: exit.state.active, limit: exit.limit)
        expectEqual(exitPlan.writeLimit, 80, "热钳-16", "退出拍幂等分支按恢复目标产 writeLimit 80（adjust 透传）")
    }
    // 热钳-17（healTick 侧，降级稳态三证）：
    // ① 进入后 healTick(target: 钳值) 稳态臂 writeLimit 为 nil——稳态臂不随目标
    //    重写，无显式对账写则钳值无人维护（承载分支 degraded 对账写的必要性）；
    // ② 探针失败臂产 degradedWriteValue(for: 65) = 80 → adjust 改成钳值 65（adjust
    //    改写写值的必要性——80 会直接顶掉热钳）；
    // ③ 退出后稳态臂仍为 nil（退出显式边沿写的必要性——域值需写回降级稳态值）。
    do {
        let t0 = Date(timeIntervalSince1970: 2_000_000)
        let enter = TopoffThermalGuard.tick(
            state: TopoffThermalGuard.State(), target: 80, percent: 65,
            temperatureC: 40.2, externalConnected: true, policy: .default)
        var steady = TopoffChannelState()
        steady.degraded = true
        steady.lastHealProbeAt = t0   // 播种（P2 修法同款）——整 1h 后才首探
        let steadyPlan = Topoff.healTick(
            state: steady, target: enter.limit, now: t0.addingTimeInterval(30),
            percent: 65, externalConnected: true, isCharging: false, domainReadback: nil)
        check(steadyPlan.writeLimit == nil, "热钳-17", "① 降级稳态臂 writeLimit 为 nil（钳值需显式对账写维护）")
        // ② 探针失败臂：探针中 20 拍违规（percent 70 > 65+2）→ 失败臂写 max(65,80)=80。
        var probe = steady
        probe.healProbeActive = true
        probe.activeTarget = enter.limit
        probe.lastWrittenLimit = enter.limit
        var failPlan = TopoffTickPlan(writeLimit: nil, state: probe)
        var now = t0.addingTimeInterval(60)
        for _ in 1...Topoff.verificationTicks {
            failPlan = Topoff.healTick(
                state: failPlan.state, target: enter.limit, now: now, percent: 70,
                externalConnected: true, isCharging: true, domainReadback: nil)
            now = now.addingTimeInterval(30)
        }
        expectEqual(failPlan.writeLimit, Topoff.degradedWriteValue(for: 65), "热钳-17", "② 探针失败臂产 max(65,80) = 80（会顶掉热钳）")
        let adjustedFail = TopoffThermalGuard.adjust(
            plan: failPlan, clampActive: true, limit: enter.limit)
        expectEqual(adjustedFail.writeLimit, enter.limit, "热钳-17", "② adjust 把 80 改写为钳值 65")
        // ③ 退出后稳态臂仍为 nil——退出必须显式边沿写回降级稳态值。
        let exit = TopoffThermalGuard.tick(
            state: enter.state, target: 80, percent: 65, temperatureC: 36.5,
            externalConnected: true, policy: .default)
        let steadyAfterExit = Topoff.healTick(
            state: steady, target: exit.limit, now: t0.addingTimeInterval(90),
            percent: 65, externalConnected: true, isCharging: false, domainReadback: nil)
        check(exit.edge == .exit && steadyAfterExit.writeLimit == nil,
              "热钳-17", "③ 退出后稳态臂仍为 nil（退出显式写必要——域值不会自愈回 max(target,80)）")
    }

    // MARK: - isEffective 实效判据（0.23.30 审核修订 A + A3 定稿，热钳-37…40、46…47——只动显示门）

    // 热钳-37（真值表）：未激活（任意钳值）→ false；非降级：激活 ∧ 钳值 < 目标 →
    // true，激活 ∧ 钳值 == / > 目标 → false；降级稳态基线 = max(目标, 80)——持有值
    // 低于基线即 true（目标 < 80 时锁存在位即实效）。
    do {
        var inactive = TopoffThermalGuard.State()
        inactive.clampPercent = 65
        check(!TopoffThermalGuard.isEffective(state: inactive, target: 80, degraded: false),
              "热钳-37", "未激活（钳值 65 任意）→ false（锁存不在位即无实效）")
        var activeBelow = TopoffThermalGuard.State()
        activeBelow.active = true
        activeBelow.clampPercent = 65
        check(TopoffThermalGuard.isEffective(state: activeBelow, target: 80, degraded: false),
              "热钳-37", "非降级：激活 ∧ 钳值 65 < 目标 80 → true")
        var activeEqual = TopoffThermalGuard.State()
        activeEqual.active = true
        activeEqual.clampPercent = 80
        check(!TopoffThermalGuard.isEffective(state: activeEqual, target: 80, degraded: false),
              "热钳-37", "非降级：激活 ∧ 钳值 == 目标 → false（持有值 = 基线——26 case 1 对偶）")
        var activeAbove = TopoffThermalGuard.State()
        activeAbove.active = true
        activeAbove.clampPercent = 65
        check(!TopoffThermalGuard.isEffective(state: activeAbove, target: 60, degraded: false),
              "热钳-37", "非降级：激活 ∧ 钳值 65 > 目标 60 → false（窗毕回低上限形态）")
        // A3 降级组（基线 = degradedWriteValue(for: 目标) = max(目标, 80)）：
        var degradedHold = TopoffThermalGuard.State()
        degradedHold.active = true
        degradedHold.clampPercent = 65
        check(TopoffThermalGuard.isEffective(state: degradedHold, target: 60, degraded: true),
              "热钳-37", "降级：激活 ∧ 钳 65、目标 60 → true（持有 60 < 基线 max(60,80)=80——锁存在位即实效）")
        check(TopoffThermalGuard.isEffective(state: degradedHold, target: 80, degraded: true),
              "热钳-37", "降级：激活 ∧ 钳 65、目标 80 → true（持有 65 < 基线 80）")
        var degradedHigh = TopoffThermalGuard.State()
        degradedHigh.active = true
        degradedHigh.clampPercent = 95
        check(!TopoffThermalGuard.isEffective(state: degradedHigh, target: 90, degraded: true),
              "热钳-37", "降级：激活 ∧ 钳 95、目标 90 → false（持有 90 = 基线 max(90,80)=90——钳不约束）")
        check(!TopoffThermalGuard.isEffective(state: TopoffThermalGuard.State(), target: 60, degraded: true),
              "热钳-37", "降级：未激活 → false（锁存不在位即无实效）")
    }
    // 热钳-38（序列一：「充满一次」窗内进入 → 窗毕回低上限）：目标 100、电量 65、
    // 外接、40.5°C 进入（钳 65，isEffective(…100) true）→ 下一拍目标 60 仍热：
    // limit == 60（min(目标, 钳值)——用户上限更严）、isEffective(…60) false（钳值
    // ≥ 目标——停充原因是限充而非热钳）、state.active 仍 true（锁存保留——只动
    // 显示门）→ 目标调回 80 仍热：limit == 65、isEffective(…80) true（上限再调高
    // 热钳继续生效）→ 降到恢复点以下：.exit 边沿、limit == 目标。
    do {
        let enter = TopoffThermalGuard.tick(
            state: TopoffThermalGuard.State(), target: 100, percent: 65,
            temperatureC: 40.5, externalConnected: true, policy: .default)
        check(enter.state.active && enter.state.clampPercent == 65 && enter.limit == 65,
              "热钳-38", "窗内 40.5°C 进入钳 65（目标 100——钳值可高于用户上限）")
        check(TopoffThermalGuard.isEffective(state: enter.state, target: 100, degraded: false),
              "热钳-38", "钳值 65 < 窗目标 100 → isEffective true（热暂停真实在位）")
        let windowEnd = TopoffThermalGuard.tick(
            state: enter.state, target: 60, percent: 65, temperatureC: 39.0,
            externalConnected: true, policy: .default)
        check(windowEnd.state.active && windowEnd.limit == 60 && windowEnd.edge == nil,
              "热钳-38", "窗毕回目标 60 仍热：limit = 60、edge nil、锁存保留（active 仍 true）")
        check(!TopoffThermalGuard.isEffective(state: windowEnd.state, target: 60, degraded: false),
              "热钳-38", "钳值 65 ≥ 目标 60 → isEffective false（实际停充原因是用户上限，不标热暂停）")
        let raised = TopoffThermalGuard.tick(
            state: windowEnd.state, target: 80, percent: 65, temperatureC: 39.0,
            externalConnected: true, policy: .default)
        check(raised.state.active && raised.limit == 65,
              "热钳-38", "目标调回 80 仍热：limit = 65（锁存保留——热钳继续生效）")
        check(TopoffThermalGuard.isEffective(state: raised.state, target: 80, degraded: false),
              "热钳-38", "钳值 65 < 目标 80 → isEffective true（显示门恢复「暂停中」）")
        let exit = TopoffThermalGuard.tick(
            state: raised.state, target: 80, percent: 65, temperatureC: 36.5,
            externalConnected: true, policy: .default)
        check(exit.edge == .exit && exit.limit == 80 && !exit.state.active,
              "热钳-38", "36.5°C < 恢复点 37 → .exit、limit 恢复目标 80")
    }
    // 热钳-39（序列二：用户中途下调上限）：目标 80、电量 65 进入 → 下一拍目标 60
    //（用户在暂停期间把上限调到钳值以下）：limit == 60、isEffective false（钳值
    // ≥ 目标——限充本身停充）、仍 active（锁存保留——上限调回后热钳继续生效）。
    do {
        let enter = TopoffThermalGuard.tick(
            state: TopoffThermalGuard.State(), target: 80, percent: 65,
            temperatureC: 40.2, externalConnected: true, policy: .default)
        check(enter.state.active && enter.state.clampPercent == 65,
              "热钳-39", "40.2°C 进入钳 65（目标 80）")
        let lowered = TopoffThermalGuard.tick(
            state: enter.state, target: 60, percent: 65, temperatureC: 39.0,
            externalConnected: true, policy: .default)
        check(lowered.state.active && lowered.limit == 60 && lowered.edge == nil,
              "热钳-39", "目标下调到 60（< 钳值 65）仍热：limit = 60、锁存保留")
        check(!TopoffThermalGuard.isEffective(state: lowered.state, target: 60, degraded: false),
              "热钳-39", "钳值 65 ≥ 目标 60 → isEffective false（停充原因是用户上限，不标热暂停）")
    }
    // 热钳-40（反证钉：把「用电量代替钳值」的错法钉死）：已钳（钳 65、目标 80）、
    // 外接、电量涨到 82、仍热 → limit == 65（钳值只下移不上爬）、isEffective true
    //（钳值 < 目标——显示门不得按电量翻转）、仍 active（电量 ≥ 目标但钳值有效，
    // 锁存不得退出——代理跟随慢的几分钟里电量可暂时高于目标，若按电量退出锁存
    // 会把域值写回目标、热态续充）。
    do {
        var s = TopoffThermalGuard.State()
        s.active = true
        s.clampPercent = 65
        let d = TopoffThermalGuard.tick(
            state: s, target: 80, percent: 82, temperatureC: 39.0,
            externalConnected: true, policy: .default)
        check(d.state.active && d.state.clampPercent == 65 && d.limit == 65 && d.edge == nil,
              "热钳-40", "电量 82 ≥ 目标 80 但钳值有效：limit = 65、锁存不退出（不得用电量代替钳值）")
        check(TopoffThermalGuard.isEffective(state: d.state, target: 80, degraded: false),
              "热钳-40", "钳值 65 < 目标 80 → isEffective true（判据是持有值低于无热钳基线，非电量 ≥ 目标）")
    }
    // 热钳-46（A3 审查序列——降级稳态下用户中途下调上限）：目标 80、电量 65、
    // 外接、40.2°C 进入钳 65 → 下一拍目标 60、仍热：limit == 60；降级口径
    // isEffective(…, target: 60, degraded: true) == true（持有 60 < 基线
    // max(60, 80)=80——App 对账静默承重，热钳不被补偿写抹掉）；非降级口径对照
    // isEffective(…, degraded: false) == false（持有值 = 目标基线，停充原因是限充）。
    do {
        let enter = TopoffThermalGuard.tick(
            state: TopoffThermalGuard.State(), target: 80, percent: 65,
            temperatureC: 40.2, externalConnected: true, policy: .default)
        check(enter.state.active && enter.state.clampPercent == 65,
              "热钳-46", "40.2°C 进入钳 65（目标 80）")
        let lowered = TopoffThermalGuard.tick(
            state: enter.state, target: 60, percent: 65, temperatureC: 39.0,
            externalConnected: true, policy: .default)
        check(lowered.state.active && lowered.limit == 60 && lowered.edge == nil,
              "热钳-46", "目标下调到 60 仍热：limit = 60、锁存保留（active 仍 true）")
        check(TopoffThermalGuard.isEffective(state: lowered.state, target: 60, degraded: true),
              "热钳-46", "降级口径：持有 60 < 基线 max(60,80)=80 → 实效（App 静默承重——热钳不被补偿写抹掉）")
        check(!TopoffThermalGuard.isEffective(state: lowered.state, target: 60, degraded: false),
              "热钳-46", "非降级口径对照：持有 60 = 基线 60 → 不实效（停充原因是限充）")
    }
    // 热钳-47（A3 审查序列——降级稳态、fullOnce 窗毕 + 目标回抬）：窗目标 100
    // 进入钳 65 → 下一拍窗毕目标 60、仍热：limit == 60、降级口径实效（60 < 80）
    // → 再下一拍目标调回 90（钳 65 < 90）：limit == 65、降级口径实效（65 < 90）；
    // 对照手工构造 State(active, 钳 95) 对目标 90：false（持有 90 = 基线 90）。
    do {
        let enter = TopoffThermalGuard.tick(
            state: TopoffThermalGuard.State(), target: 100, percent: 65,
            temperatureC: 40.5, externalConnected: true, policy: .default)
        check(enter.state.active && enter.state.clampPercent == 65,
              "热钳-47", "窗内 40.5°C 进入钳 65（目标 100）")
        let windowEnd = TopoffThermalGuard.tick(
            state: enter.state, target: 60, percent: 65, temperatureC: 39.0,
            externalConnected: true, policy: .default)
        check(windowEnd.state.active && windowEnd.limit == 60,
              "热钳-47", "窗毕回目标 60 仍热：limit = 60（用户上限更严）")
        check(TopoffThermalGuard.isEffective(state: windowEnd.state, target: 60, degraded: true),
              "热钳-47", "降级口径：持有 60 < 基线 max(60,80)=80 → 实效")
        let raised = TopoffThermalGuard.tick(
            state: windowEnd.state, target: 90, percent: 65, temperatureC: 39.0,
            externalConnected: true, policy: .default)
        check(raised.state.active && raised.limit == 65,
              "热钳-47", "目标调回 90 仍热：limit = min(90, 65) = 65（锁存保留）")
        check(TopoffThermalGuard.isEffective(state: raised.state, target: 90, degraded: true),
              "热钳-47", "降级口径：持有 65 < 基线 max(90,80)=90 → 实效")
        var high = TopoffThermalGuard.State()
        high.active = true
        high.clampPercent = 95
        check(!TopoffThermalGuard.isEffective(state: high, target: 90, degraded: true),
              "热钳-47", "对照：钳 95、目标 90 → 持有 90 = 基线 90 → false（钳不约束域值）")
    }
}
