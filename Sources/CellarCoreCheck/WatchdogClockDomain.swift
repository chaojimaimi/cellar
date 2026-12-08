// CellarCoreCheck —— 0.23.26 维护充满感知修正（2026-12-07）看门狗清醒时钟场景域：
// awakeNow() 时钟域直测（单调性 / 非墙钟 / 睡眠间隙形态 / 真停摆检出）+ tick 时钟
// 写入与装配接线源钉（照 ProfileDomain+Pins 源码读取先例；零渲染、零进程）。

import CellarCore
import Foundation

/// 0.23.26 维护充满感知修正（2026-12-07）看门狗时钟域入口（MainEntry 调用）。
func runWatchdogClockDomainScenarios() {
    let repoRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()   // Sources/CellarCoreCheck
        .deletingLastPathComponent()   // Sources
        .deletingLastPathComponent()   // 仓库根
    func source(_ relativePath: String) -> String {
        let url = repoRoot.appendingPathComponent(relativePath)
        guard let data = try? Data(contentsOf: url),
              let text = String(data: data, encoding: .utf8) else {
            check(false, "看门狗-时钟-0", "源文件读取失败：\(relativePath)（结构钉面依赖仓库布局）")
            return ""
        }
        return text
    }

    // 看门狗-时钟-1：单调性——连续 32 次读数不减（CLOCK_UPTIME_RAW 单调，睡眠不走表）。
    var previous = HeartbeatWatchdog.awakeNow()
    var monotonic = true
    for _ in 0..<32 {
        let current = HeartbeatWatchdog.awakeNow()
        if current < previous { monotonic = false }
        previous = current
    }
    check(monotonic, "看门狗-时钟-1", "awakeNow() 连续 32 次读数单调不减（清醒时钟）")

    // 看门狗-时钟-2：非墙钟——与 systemUptime 同源（差 <5s；systemUptime 同为不含
    // 睡眠的开机时长）∧ 距墙钟 >10 年（墙钟 epoch − 清醒读数 = 开机时刻 epoch；
    // 若误用 Date() 差值≈0，<10 年即红）。
    let awake = HeartbeatWatchdog.awakeNow()
    let uptimeDelta = abs(awake.timeIntervalSince1970 - ProcessInfo.processInfo.systemUptime)
    let wallDelta = Date().timeIntervalSince1970 - awake.timeIntervalSince1970
    check(uptimeDelta < 5 && wallDelta > 10 * 365 * 86400,
          "看门狗-时钟-2", "awakeNow() 与 systemUptime 同源（差 <5s）且距墙钟 >10 年——清醒时钟非墙钟")

    // 看门狗-时钟-3：睡眠间隙形态（12-07 20:30 实例：墙钟跨 6669s 睡眠）——三输入
    // 全取清醒时钟，睡眠时长不计入：lastTick / 装配时刻 / 检查拍同源作差，跨睡眠
    // 墙钟跳变不再误杀。
    let base = HeartbeatWatchdog.awakeNow()
    check(!HeartbeatWatchdog.shouldSelfTerminate(
        lastTickAt: base, watchdogStart: base, now: base.addingTimeInterval(30)),
        "看门狗-时钟-3", "三输入清醒时钟 +30s → 不自杀（12-07 实例等价形态：墙钟睡 6669s 后醒来，清醒时长仍只有 30s）")
    check(!HeartbeatWatchdog.shouldSelfTerminate(
        lastTickAt: nil, watchdogStart: base, now: base.addingTimeInterval(149.9)),
        "看门狗-时钟-3", "lastTick 缺席 +149.9s → 不自杀（等价于墙钟睡 6669s 后醒来，清醒时长仍只有 30s——阈值内）")

    // 看门狗-时钟-4：真停摆仍检出——清醒态 >150s 无 tick 自杀（阈值判定不变）。
    check(HeartbeatWatchdog.shouldSelfTerminate(
        lastTickAt: base, watchdogStart: base, now: base.addingTimeInterval(150.1)),
        "看门狗-时钟-4", "lastTick +150.1s → 自杀（清醒态 >150s 钉死）")
    check(HeartbeatWatchdog.shouldSelfTerminate(
        lastTickAt: nil, watchdogStart: base, now: base.addingTimeInterval(150.1)),
        "看门狗-时钟-4", "lastTick 缺席 +150.1s → 自杀（以装配时刻为参照——主 RunLoop 冻结形态照常检出）")

    // 看门狗-时钟-5：源钉——tick 时钟写入改 awakeNow()，旧墙钟形态零残留。
    let daemonCoreSrc = source("Sources/cellar-daemon/DaemonCore.swift")
    check(daemonCoreSrc.contains("lastTickAt = HeartbeatWatchdog.awakeNow()")
              && !daemonCoreSrc.contains("lastTickAt = Date()"),
          "看门狗-时钟-5", "performTickLocked 入口 tick 时钟 = awakeNow()（lastTickAt = Date() 零残留）")

    // 看门狗-时钟-6：源钉——装配时刻改 awakeNow()，旧墙钟形态零残留。
    let mainSrc = source("Sources/cellar-daemon/main.swift")
    check(mainSrc.contains("scheduleHeartbeatWatchdog(core: core, startedAt: HeartbeatWatchdog.awakeNow())")
              && !mainSrc.contains("scheduleHeartbeatWatchdog(core: core, startedAt: Date())"),
          "看门狗-时钟-6", "watchdog 装配时刻 = awakeNow()（startedAt: Date() 零残留）")

    // 看门狗-时钟-7：源钉——handler 检查拍 now 子串钉（装配函数到电源通知 MARK 之间
    // 零 Date() 残留——两处边界任一缺失即红，防结构漂移静默漏钉）。
    guard let handlerRange = mainSrc.range(of: "private func scheduleHeartbeatWatchdog"),
          let markRange = mainSrc.range(of: "// MARK: - 电源通知") else {
        check(false, "看门狗-时钟-7", "main.swift 子串边界未找到（装配函数 / 电源通知 MARK 结构破坏）")
        return
    }
    let handlerSrc = String(mainSrc[handlerRange.lowerBound..<markRange.lowerBound])
    check(handlerSrc.contains("let now = HeartbeatWatchdog.awakeNow()")
              && !handlerSrc.contains("Date()"),
          "看门狗-时钟-7", "watchdog handler 检查拍 now = awakeNow()（子串内零 Date() 残留）")
}
