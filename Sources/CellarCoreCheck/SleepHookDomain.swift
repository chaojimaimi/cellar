// CellarCoreCheck —— 0.23.28-alpha 第二批睡眠钩子放行安全 + 风扇模式值 Md=3 判读场景域：
// P1-3 放行纪律常量 / 跨睡眠观测纯函数直测 + main.swift（powerCallback / registerPower
// Notifications）/ DaemonCore.swift（sleepNow 体不变 / 观测接线）/ DaemonCore+Fan.swift
//（残留判读收窄）/ DoctorReport.swift（Md=3 停转态）源钉——切片钉照 WatchdogClockDomain
// 形态（边界缺失即红）；位置钉取切片内最后一次出现（代码注释亦提及标识符）；
// FanModeValue 判读矩阵直测（照 SilentFailureFixDomain 骨架）。

import CellarCore
import Foundation

// MARK: - 切片 / 位置 / 计数助手（私有——仅本域消费；边界任一缺失 → 断言失败）

/// `text` 内 `start` 首次出现到其后再现 `end` 首次出现之间的文本（结构漂移即红）。
private func sliceBetween(_ text: String, _ start: String, _ end: String, scenario: String) -> String? {
    guard let startRange = text.range(of: start),
          let endRange = text.range(of: end, range: startRange.upperBound..<text.endIndex) else {
        check(false, scenario, "切片边界未找到：\(start) → \(end)（结构漂移——钉面失效即红）")
        return nil
    }
    return String(text[startRange.lowerBound..<endRange.lowerBound])
}

/// `text` 内 `needle` 最后一次出现的位置（缺席 → nil）。
private func lastPosition(_ text: String, _ needle: String) -> String.Index? {
    text.range(of: needle, options: .backwards)?.lowerBound
}

/// `first`（最后一次出现）是否先于 `second`（最后一次出现）；任一缺席 → false（缺席即红）。
private func appearsBefore(_ text: String, _ first: String, _ second: String) -> Bool {
    guard let firstPosition = lastPosition(text, first), let secondPosition = lastPosition(text, second) else {
        return false
    }
    return firstPosition < secondPosition
}

/// `needle` 在 `text` 内的出现次数。
private func occurrences(_ text: String, _ needle: String) -> Int {
    var count = 0
    var lower = text.startIndex
    while lower < text.endIndex, let found = text.range(of: needle, range: lower..<text.endIndex) {
        count += 1
        lower = found.upperBound
    }
    return count
}

/// 0.23.28 第二批睡眠钩子 + 风扇模式值域入口（MainEntry 调用）。
func runSleepHookDomainScenarios() throws {
    let repoRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()   // Sources/CellarCoreCheck
        .deletingLastPathComponent()   // Sources
        .deletingLastPathComponent()   // 仓库根
    func source(_ relativePath: String) -> String {
        let url = repoRoot.appendingPathComponent(relativePath)
        guard let data = try? Data(contentsOf: url),
              let text = String(data: data, encoding: .utf8) else {
            check(false, "睡眠钩子-1", "源文件读取失败：\(relativePath)（结构钉面依赖仓库布局）")
            return ""
        }
        return text
    }
    let mainSrc = source("Sources/cellar-daemon/main.swift")
    let daemonCoreSrc = source("Sources/cellar-daemon/DaemonCore.swift")
    let fanSrc = source("Sources/cellar-daemon/DaemonCore+Fan.swift")
    let doctorSrc = source("Sources/CellarCore/Diagnostics/DoctorReport.swift")

    // 睡眠钩子-1（P1-3）：放行预算常量 = 1.0，(0, 30) 开区间——预算只决定「回调等多久
    // 再放行」，远小于内核 30 s 确认期限。
    check(PowerEventPolicy.sleepWorkBudget == 1.0
              && PowerEventPolicy.sleepWorkBudget > 0
              && PowerEventPolicy.sleepWorkBudget < 30,
          "睡眠钩子-1", "sleepWorkBudget == 1.0 且 0 < 预算 < 30（内核确认期限 30 s）")

    // 睡眠钩子-2（P1-3）：sleptSeconds 纯函数六组真值——严格大于阈值才认定睡眠（60,0 → nil）。
    check(PowerEventPolicy.sleptSeconds(wallGap: 100, awakeGap: 100) == nil,
          "睡眠钩子-2", "(100, 100) → nil（墙钟 = 清醒——无睡眠）")
    check(PowerEventPolicy.sleptSeconds(wallGap: 3600, awakeGap: 3) == 3597,
          "睡眠钩子-2", "(3600, 3) → 3597（差值即睡眠秒数）")
    check(PowerEventPolicy.sleptSeconds(wallGap: 3600, awakeGap: 3599) == nil,
          "睡眠钩子-2", "(3600, 3599) → nil（差 1 < 阈值 60——不认定睡眠）")
    check(PowerEventPolicy.sleptSeconds(wallGap: 61, awakeGap: 0) == 61,
          "睡眠钩子-2", "(61, 0) → 61（严格大于 60 阈值）")
    check(PowerEventPolicy.sleptSeconds(wallGap: 60, awakeGap: 0) == nil,
          "睡眠钩子-2", "(60, 0) → nil（恰等于阈值——严格大于语义）")
    check(PowerEventPolicy.sleptSeconds(wallGap: 0, awakeGap: 0) == nil,
          "睡眠钩子-2", "(0, 0) → nil（零间隙）")

    // 睡眠钩子-3（B2/B3 放行纪律源钉）：WillSleep 切片——放行恰一次；登记 / 派发 / 有界
    // 等待皆先于放行；sleepNow（最后一次出现——注释亦提及该标识符）在派发之后（不在电源
    // 线程同步执行）；切片零取主锁（放行前不得取主锁）。
    if let willSleep = sliceBetween(mainSrc, "case kIOMessageSystemWillSleep:",
                                    "case kIOMessageSystemHasPoweredOn:", scenario: "睡眠钩子-3") {
        check(occurrences(willSleep, "IOAllowPowerChange(") == 1,
              "睡眠钩子-3", "IOAllowPowerChange( 恰 1 次（评审 D-1：确认调用恰一次）")
        check(appearsBefore(willSleep, "core.notePowerNotice(.willSleep)", "IOAllowPowerChange("),
              "睡眠钩子-3", "notePowerNotice(.willSleep) 在放行之前登记（放行前留下持久痕迹）")
        check(appearsBefore(willSleep, "sleepWorkQueue.async", "IOAllowPowerChange("),
              "睡眠钩子-3", "sleepWorkQueue.async 在放行之前（工作转后台——回调线程零 SMC）")
        check(appearsBefore(willSleep, "sleepWorkQueue.async", "core.sleepNow()"),
              "睡眠钩子-3", "core.sleepNow()（最后一次出现）位于派发之后（不在电源线程同步执行）")
        check(willSleep.contains(".wait(timeout: .now() + PowerEventPolicy.sleepWorkBudget)")
                  && appearsBefore(willSleep, ".wait(timeout: .now() + PowerEventPolicy.sleepWorkBudget)",
                                   "IOAllowPowerChange("),
              "睡眠钩子-3", "有界等待（预算 = sleepWorkBudget）在放行之前（确认不被工作拖过 30 s 期限）")
        check(!willSleep.contains("lock.lock()"),
              "睡眠钩子-3", "切片零 lock.lock()（B3——放行前不得取主锁）")
    }

    // 睡眠钩子-4（B2）：CanSystemSleep 切片——立即放行恰一次且零 core. 工作（永不 veto，行为不变）。
    if let canSleep = sliceBetween(mainSrc, "case kIOMessageCanSystemSleep:",
                                   "case kIOMessageSystemWillSleep:", scenario: "睡眠钩子-4") {
        check(occurrences(canSleep, "IOAllowPowerChange(") == 1 && !canSleep.contains("core."),
              "睡眠钩子-4", "空闲睡眠分支立即放行恰一次且零 core. 工作（kIOMessageCanSystemSleep 行为不变）")
    }

    // 睡眠钩子-5（§2.3 注册源钉）：独立线程装配齐全（线程名 / source 挂本线程 RunLoop /
    // defaultMode 自检 / 已注册持久行）；持久日志恰 3 处（注册失败 / source 失败 / 成功自检）。
    if let register = sliceBetween(mainSrc, "private func registerPowerNotifications",
                                   "// MARK: - IOPS 插拔即时执法", scenario: "睡眠钩子-5") {
        check(register.contains("thread.name = \"com.cellar.daemon.power\"")
                  && register.contains("CFRunLoopAddSource(runLoop, runLoopSource, .commonModes)")
                  && register.contains("CFRunLoopContainsSource(runLoop, runLoopSource, .defaultMode)")
                  && register.contains("电源通知：已注册"),
              "睡眠钩子-5", "独占线程装配齐全（com.cellar.daemon.power / source 挂本线程 RunLoop / 注册自检行）")
        check(occurrences(register, "DaemonCore.persistLog(") == 3,
              "睡眠钩子-5", "注册路径 DaemonCore.persistLog( 恰 3 处（两个失败臂 + 成功自检臂）")
    }

    // 睡眠钩子-6（主循环解耦源钉）：全文零「source 挂主 RunLoop」旧形态；
    // IONotificationPortGetRunLoopSource( 恰 1 次且在注册切片内；睡眠工作队列为串行。
    check(!mainSrc.contains("CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource"),
          "睡眠钩子-6", "电源 source 不再挂主 RunLoop（旧装配形态零残留——消息投递不受长 tick 拖延）")
    if let registerForSix = sliceBetween(mainSrc, "private func registerPowerNotifications",
                                         "// MARK: - IOPS 插拔即时执法", scenario: "睡眠钩子-6") {
        check(occurrences(mainSrc, "IONotificationPortGetRunLoopSource(") == 1
                  && registerForSix.contains("IONotificationPortGetRunLoopSource("),
              "睡眠钩子-6", "IONotificationPortGetRunLoopSource( 恰 1 次且位于注册切片内")
    }
    let queueLine = mainSrc.split(separator: "\n")
        .first { $0.contains("DispatchQueue(label: \"com.cellar.daemon.sleepwork\"") }
    check(queueLine != nil && !queueLine!.contains(".concurrent"),
          "睡眠钩子-6", "睡眠工作队列声明在位且为串行（无 .concurrent——相邻睡眠通知工作按序）")

    // 睡眠钩子-7（B4 sleepNow 体不变源钉）：体 = 风扇释放先于 backend 守卫，零派发 /
    // 零 RunLoop——「谁在等它」变了（后台串行队列），函数体逐字不动。
    if let sleepNow = sliceBetween(daemonCoreSrc, "func sleepNow() {",
                                   "// MARK: - XPC 命令入口", scenario: "睡眠钩子-7") {
        check(appearsBefore(sleepNow, "releaseFanLocked(events: &events)", "guard let backend else {"),
              "睡眠钩子-7", "sleepNow 体：风扇释放先于 backend 守卫（≤26 睡前停充语义保留）")
        check(!sleepNow.contains("DispatchQueue") && !sleepNow.contains("async")
                  && !sleepNow.contains("CFRunLoop"),
              "睡眠钩子-7", "sleepNow 体零 DispatchQueue / async / CFRunLoop（体零改动——纯调用方变化）")
    }

    // 睡眠钩子-8（§2.4 观测接线源钉）：observeSleepGap() 先于 performTick 的 lock.lock()
    // （观测在主锁外）；锁内 performTickLocked 切片零观测调用（不进主锁）。
    if let performTick = sliceBetween(daemonCoreSrc, "private func performTick() {",
                                      "func lastTickAtSnapshot()", scenario: "睡眠钩子-8") {
        check(appearsBefore(performTick, "observeSleepGap()", "lock.lock()"),
              "睡眠钩子-8", "observeSleepGap() 先于 lock.lock()（跨睡眠观测置于 tick 前、主锁外）")
    }
    if let locked = sliceBetween(daemonCoreSrc, "func performTickLocked(",
                                 "lastClamshellClosed =", scenario: "睡眠钩子-8") {
        check(!locked.contains("observeSleepGap"),
              "睡眠钩子-8", "performTickLocked 切片零观测调用（观测不取主锁——照 tickClockLock 纪律）")
    }

    // 睡眠钩子-9（唤醒分支源钉）：两锚点均在切片内取最后一次出现、任一缺席即红——登记 +
    // 派发先于 wakeUp（唤醒拍不在电源线程同步执行）；切片无睡眠工作的同步计时形态；
    // 含「唤醒通知：」持久日志行。
    if let poweredOn = sliceBetween(mainSrc, "case kIOMessageSystemHasPoweredOn:",
                                    "default:", scenario: "睡眠钩子-9") {
        check(appearsBefore(poweredOn, "core.notePowerNotice(.didWake)", "core.wakeUp()")
                  && appearsBefore(poweredOn, "sleepWorkQueue.async", "core.wakeUp()"),
              "睡眠钩子-9", "notePowerNotice(.didWake) 与 sleepWorkQueue.async 均先于 core.wakeUp()（唤醒拍派发到串行队列）")
        check(!poweredOn.contains("elapsedMs(since: startedAt)") && poweredOn.contains("唤醒通知："),
              "睡眠钩子-9", "唤醒分支无同步计时（elapsedMs(since: startedAt) 形态零出现）且含「唤醒通知：」持久行")
    }

    // 睡眠钩子-10（既有钉不变式）：看门狗装配段（→ 电源通知 MARK）零 Date()（与看门狗-时钟-7
    // 同向——防本批新增代码把墙钟读数挪进看门狗段）；钉扎-15 锚点字面量在位。
    if let watchdogSlice = sliceBetween(mainSrc, "private func scheduleHeartbeatWatchdog",
                                        "// MARK: - 电源通知", scenario: "睡眠钩子-10") {
        check(!watchdogSlice.contains("Date()"),
              "睡眠钩子-10", "watchdog 装配段零 Date()（看门狗-时钟-7 同向——清醒时钟口径不被本批破坏）")
    }
    check(mainSrc.contains("resolveClientAnchor(executablePath: Bundle.main.executableURL?.path)"),
          "睡眠钩子-10", "钉扎-15 客户端锚点字面量在位（既有源钉不动）")

    // 风扇模式-1（Md=3 判读矩阵）：0 → 系统自动；1 → daemon 写入的解锁值；3 → GA 固件停转态。
    check(FanModeValue.verdict(md: 0) == .systemAuto
              && FanModeValue.verdict(md: 1) == .forcedByPolicy
              && FanModeValue.verdict(md: 3) == .systemRest,
          "风扇模式-1", "verdict：0 → systemAuto；1 → forcedByPolicy；3 → systemRest（SMC-NOTES §11.3）")

    // 风扇模式-2（未知值直传）：2 / 4 / 0xFF → .unknown(同值)——其余值非本 daemon 写入，不处理。
    check(FanModeValue.verdict(md: 2) == .unknown(2)
              && FanModeValue.verdict(md: 4) == .unknown(4)
              && FanModeValue.verdict(md: 0xFF) == .unknown(0xFF),
          "风扇模式-2", "verdict：2 / 4 / 0xFF → .unknown(同值)（携带原值——info 可见）")

    // 风扇模式-3（残留判据收窄）：需还原 ⟺ 0x01；0x00 / 0x03 / 其它值一律不写。
    check(FanModeValue.residueNeedsRestore(md: 1) == true
              && FanModeValue.residueNeedsRestore(md: 0) == false
              && FanModeValue.residueNeedsRestore(md: 2) == false
              && FanModeValue.residueNeedsRestore(md: 3) == false
              && FanModeValue.residueNeedsRestore(md: 0xFF) == false,
          "风扇模式-3", "residueNeedsRestore：仅 1 → true（0 / 2 / 3 / 0xFF → false——不对抗系统态）")

    // 风扇模式-4（常量不变式）：三常量两两不等；全 UInt8 遍历落入 unknown 恰 253 个
    //（256 − 0x00 / 0x01 / 0x03——判读分支穷尽封闭）。
    let modeConstants = [FanModeValue.auto, FanModeValue.forced, FanModeValue.systemRest]
    let unknownCount = (UInt8.min...UInt8.max).filter { value in
        if case .unknown = FanModeValue.verdict(md: value) { return true }
        return false
    }.count
    check(Set(modeConstants).count == 3 && unknownCount == 253,
          "风扇模式-4", "auto / forced / systemRest 两两不等；全 UInt8 遍历 unknown 恰 253 个（256 − 3 已知值）")

    // 风扇模式-5（残留检查源钉）：releaseFanLocked 切片 = verdict 判读接线；旧「md != 0
    // 一律当残留」守卫零残留；写 0 收进 forcedByPolicy 臂（最后一次出现位置钉）。
    if let release = sliceBetween(fanSrc, "func releaseFanLocked",
                                  "private func releaseSlotLocked", scenario: "风扇模式-5") {
        check(release.contains("FanModeValue.verdict(md:") && !release.contains("guard md != [0x00]"),
              "风扇模式-5", "残留检查 = FanModeValue.verdict 判读；旧 guard md != [0x00] 形态零残留")
        check(appearsBefore(release, "case .forcedByPolicy:", "try client.write(FanKey.md(i), bytes: [0x00])"),
              "风扇模式-5", "写 0 位于 forcedByPolicy 臂之后（0x00 / 0x03 / 未知值臂不写——系统态零扰动）")
    }

    // 风扇模式-6（doctor 源钉）：F0 / F1 停转态文案各恰 1 次（判读分支就位）。
    check(occurrences(doctorSrc, "F0Md=3（系统停转态——低温静息）") == 1
              && occurrences(doctorSrc, "F1Md=3（系统停转态——低温静息）") == 1,
          "风扇模式-6", "doctor F0 / F1 停转态文案各恰 1 次（Md=3 → PASS，与风扇配置开关无关）")
}
