// CellarCoreCheck —— 0.23.28-alpha 第二批睡眠钩子放行安全 + 风扇模式值 Md=3 判读场景域：
// P1-3 放行纪律常量 / 跨睡眠观测纯函数直测 + main.swift（powerCallback / registerPower
// Notifications）/ DaemonCore.swift（sleepNow 体不变 / 观测接线）/ DaemonCore+Fan.swift
//（残留判读收窄）/ DoctorReport.swift（Md=3 停转态）源钉——切片钉照 WatchdogClockDomain
// 形态（边界缺失即红）；位置钉取切片内最后一次出现（代码注释亦提及标识符）；
// FanModeValue 判读矩阵直测（照 SilentFailureFixDomain 骨架）。
//
// 0.23.29-alpha 追加（电源钩子初始化顺序）：main.swift 顶层代码声明位置扫描
//（睡眠钩子-11 结构 / -12 名单——附录 A 算法：顶层 let / var 不论有无修饰符都是
// 文件作用域全局、按顶层代码顺序初始化；带修饰符的要求先于第一条顶层语句，不带
// 修饰符的要求不得排在主循环〔CFRunLoopRun() / dispatchMain()〕之后，主循环缺席
// 即红；7 个声明行前缀全部先于第一条顶层语句；-11 名下含扫描器自测——属性子句 /
// 修饰符串 / if let / 主循环前后形态回归）+ 启动自检接线源钉
//（睡眠钩子-13：调用点先于常驻 / 函数体 problem 恰一 / fault 留痕 / persistLog×2 /
// 零 exit）+ PowerWiringSelfCheck 纯函数直测（睡眠钩子-14，常量钉向 IOKit 事实）。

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

/// 剥离行首属性子句（0.23.29 审核 A1）：`@` + 标识符，紧跟 `(` 则吃到配对的 `)`
///（可嵌套；双引号字符串内的括号 / 引号不计——如 `@available(iOS 13, *)`）；
/// 剥完跳过空白后行首仍是 `@` 则重复（连写属性）。括号不配对（跨行属性）→ 吃到
/// 行尾、剩余视为空。无属性前缀时原样返回（不 trim——「属性独占一行」的剩余为空）。
private func strippingAttributePrefix(_ line: String) -> String {
    var rest = Substring(line)
    while rest.first == "@" {
        rest = rest[rest.index(after: rest.startIndex)...]  // 吃掉 `@`
        while let first = rest.first, first.isLetter || first.isNumber || first == "_" {
            rest = rest[rest.index(after: rest.startIndex)...]  // 吃掉属性名标识符
        }
        if rest.first == "(" {
            var depth = 0
            var closed = false
            var insideString = false
            for index in rest.indices {
                let char = rest[index]
                if insideString {
                    if char == "\"" { insideString = false }
                } else if char == "\"" {
                    insideString = true
                } else if char == "(" {
                    depth += 1
                } else if char == ")" {
                    depth -= 1
                    if depth == 0 {
                        rest = rest[rest.index(after: index)...]
                        closed = true
                        break
                    }
                }
            }
            guard closed else { return "" }  // 跨行属性——吃尽本行，剩余空 → 调用方按忽略分类
        }
        rest = rest.drop(while: { $0 == " " || $0 == "\t" })  // 属性间空白 → 下一轮连写属性识别
    }
    return String(rest)
}

/// 文件作用域全局「排在初始化时点之后」的种类（0.23.29 第二轮修订）：顶层代码文件里的
/// 顶层 let / var 不论有无访问修饰符都是文件作用域全局、按源码顺序作为顶层代码的一部分初始化。
private enum GlobalOrderViolationKind {
    /// 带访问修饰符的全局排在第一条顶层语句之后（修饰符形态必须全部先于首语句）。
    case modifiedAfterFirstStatement
    /// 不带修饰符的顶层声明排在主循环（CFRunLoopRun() / dispatchMain()，永不返回）之后。
    case unmodifiedAfterRunLoop
}

/// 0.23.29 附录 A 扫描器（第二轮修订）：逐行读 `text`（行号从 1 起，只看列 0 起始的行），
/// 返回（第一条顶层语句行号，主循环行号，违规行列表〔行号 + 行文本 + 种类〕）。
/// 主循环 = 第一条「列 0、归类为顶层语句、且以 `CFRunLoopRun()` 或 `dispatchMain()` 开头」
/// 的行——两者都不返回，其后的声明永不初始化。
/// 带访问修饰符的 let / var：文件作用域全局，要求先于第一条顶层语句——排在之后 =
/// 永不初始化（.modifiedAfterFirstStatement）。不带修饰符的顶层 let / var（如
/// `let core = daemonCore!`，依赖前面的语句）同样按顶层语句参与 firstStatement 判定，
/// 但不得排在主循环之后（.unmodifiedAfterRunLoop）。
/// 行首属性子句（`@` + 标识符 + 可选配对括号参数——`@MainActor` / `@available(iOS 13, *)`）
/// 先剥离再分类——剩余是带修饰符的 let / var 同样算文件作用域全局；属性独占一行 →
/// 忽略（不算顶层语句）。空行 / `//` / `#` / `}` / 其它标点续行忽略；
/// import 与可带修饰符的 func / struct / class / enum / extension / actor / protocol /
/// typealias 是声明（不算顶层语句）；其余一切列 0 的行 = 顶层语句。
private func scanTopLevelGlobals(_ text: String) -> (firstStatement: Int?, runLoopLine: Int?,
                                                     violations: [(line: Int, text: String, kind: GlobalOrderViolationKind)]) {
    // 带访问修饰符的 let / var = 文件作用域全局（顶层代码文件里按顶层代码顺序初始化——
    // 排在第一条顶层语句之后即进程存活期永不初始化）。修饰符串形态：一串修饰符 token
    //（nonisolated(unsafe) / private(set) / public private(set) / nonisolated private / final…）+ let / var。
    let globalRegex = try! NSRegularExpression(pattern:
        "^(?:(?:nonisolated(?:\\(unsafe\\))?|(?:private|fileprivate|internal|public|package|open)(?:\\(set\\))?|final)\\s+)+(let|var)\\s")
    let declarationKeywords: Set<String> =
        ["import", "func", "struct", "class", "enum", "extension", "actor", "protocol", "typealias"]
    let modifiers: Set<String> =
        ["nonisolated(unsafe)", "nonisolated", "private", "fileprivate", "internal", "public", "package", "open", "final"]
    var firstStatement: Int?
    var runLoopLine: Int?
    var violations: [(line: Int, text: String, kind: GlobalOrderViolationKind)] = []
    for (offset, rawLine) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
        let lineNumber = offset + 1
        guard let head = rawLine.first, head != " ", head != "\t" else { continue }  // 只看列 0
        // 预处理：行首属性子句先剥离再分类（属性独占一行 → 剩余空 → 按下方标点行忽略）。
        let line = strippingAttributePrefix(String(rawLine))
        // 忽略：空行 / 标点与续行（首字符非字母数字下划线——覆盖 `//`、`#`、`}`）。
        guard let firstChar = line.first, firstChar.isLetter || firstChar.isNumber || firstChar == "_" else { continue }
        let fullRange = NSRange(line.startIndex..., in: line)
        if globalRegex.firstMatch(in: line, range: fullRange) != nil {
            // 带修饰符的文件作用域全局：firstStatement 之前 = 合法；之后 = 违规（永不初始化）。
            if let firstStatement, lineNumber > firstStatement {
                violations.append((lineNumber, String(rawLine), .modifiedAfterFirstStatement))
            }
            continue
        }
        var tokens = line.split(whereSeparator: { $0.isWhitespace })[...]
        while let first = tokens.first, modifiers.contains(String(first)) { tokens = tokens.dropFirst() }
        if let first = tokens.first, declarationKeywords.contains(String(first)) { continue }  // 声明
        if firstStatement == nil { firstStatement = lineNumber }  // 其余一切列 0 的行 = 顶层语句
        // 主循环识别（结构钉）：CFRunLoopRun() / dispatchMain() 都不返回——其后的声明永不初始化。
        if runLoopLine == nil, line.hasPrefix("CFRunLoopRun()") || line.hasPrefix("dispatchMain()") {
            runLoopLine = lineNumber
        }
        // 不带修饰符的顶层 let / var 也是文件作用域全局（第二轮修订）：仍按顶层语句参与
        // firstStatement 判定，但不得排在主循环之后（主循环前合法——依赖前面的语句是常态）。
        if (line.hasPrefix("let ") || line.hasPrefix("var ")), let runLoopLine, lineNumber > runLoopLine {
            violations.append((lineNumber, String(rawLine), .unmodifiedAfterRunLoop))
        }
    }
    return (firstStatement, runLoopLine, violations)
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

    // MARK: - 0.23.29 电源钩子初始化顺序（声明上移 + 启动自检防回归）

    // 睡眠钩子-11（0.23.29 §2.3 结构扫描，附录 A 算法；第二轮修订扩两类）：顶层代码
    // 文件里的顶层 let / var 不论有无修饰符都是文件作用域全局、按源码顺序作为顶层
    // 代码的一部分初始化——带访问修饰符的（消息类型三常量等）要求先于第一条顶层
    // 语句；不带修饰符的（如 `let core = daemonCore!`，依赖前面的语句）要求不得排在
    // 主循环（CFRunLoopRun() / dispatchMain()，永不返回）之后；主循环行缺席即红
    //（结构钉 fail-closed——结构漂移或换用别的主循环时须同步扫描器）。0.23.29 根因
    // 形态：消息类型常量排在主循环之后 → 值为 0，电源回调忽略一切消息。
    let wiringScan = scanTopLevelGlobals(mainSrc)
    let wiringViolationText = wiringScan.violations.map { violation in
        let why = violation.kind == .modifiedAfterFirstStatement
            ? "带修饰符的全局排在第一条顶层语句之后"
            : "不带修饰符的顶层声明排在主循环之后"
        return "第 \(violation.line) 行「\(violation.text)」（\(why)）"
    }.joined(separator: "、")
    check(wiringScan.firstStatement != nil && wiringScan.runLoopLine != nil && wiringScan.violations.isEmpty,
          "睡眠钩子-11",
          wiringScan.runLoopLine == nil
              ? "找不到顶层 CFRunLoopRun() / dispatchMain()——结构漂移或换用了别的主循环，请同步扫描器（缺席即红）"
              : wiringScan.violations.isEmpty
                  ? "首语句第 \(wiringScan.firstStatement ?? 0) 行 / 主循环第 \(wiringScan.runLoopLine ?? 0) 行：带修饰符的全局零「排在首语句之后」、"
                      + "任何声明零「排在主循环之后」（任一形态 → 红）"
                  : "\(wiringScan.violations.count) 个文件作用域全局排在初始化时点之后（声明排在常驻之后 → 红）：\(wiringViolationText)")

    // 扫描器自测（0.23.29 审核 A2：合成文本直调 scanTopLevelGlobals——属性子句 / 修饰符
    // 串 / if let 形态防回归；同标签 -11 不新增场景，地板不动）。
    let scanAttributeOnly = scanTopLevelGlobals([
        "import Foundation",
        "private let before = 1",
        "@available(iOS 13, *)",
        "private let after = 2",
        "if !before.isEmpty {",
    ].joined(separator: "\n"))
    check(scanAttributeOnly.firstStatement == 5 && scanAttributeOnly.violations.isEmpty,
          "睡眠钩子-11", "扫描器自测：@available(iOS 13, *) 独占一行 → 忽略不算顶层语句（第 5 行才是首语句——其后合法全局零误报）")

    let scanAttributeGlobal = scanTopLevelGlobals([
        "let lead = 0",
        "@available(iOS 13, *) private let x: UInt32 = 1",
    ].joined(separator: "\n"))
    check(scanAttributeGlobal.firstStatement == 1
              && scanAttributeGlobal.violations.count == 1
              && scanAttributeGlobal.violations.first?.line == 2,
          "睡眠钩子-11", "扫描器自测：@available(iOS 13, *) private let → 剥属性后仍按全局分类（排在顶层语句之后 → 恰 1 条违规、行号正确）")

    let scanModifierChains = scanTopLevelGlobals([
        "launch()",
        "private(set) var a = 0",
        "public private(set) var b = 0",
        "nonisolated private let c = 1",
    ].joined(separator: "\n"))
    check(scanModifierChains.firstStatement == 1 && scanModifierChains.violations.map(\.line) == [2, 3, 4],
          "睡眠钩子-11", "扫描器自测：private(set) / public private(set) / nonisolated 前缀 → 各计 1 条违规（修饰符串形态不漏判）")

    let scanIfLet = scanTopLevelGlobals([
        "private let ok = 1",
        "if let value = optional {",
    ].joined(separator: "\n"))
    check(scanIfLet.firstStatement == 2 && scanIfLet.violations.isEmpty,
          "睡眠钩子-11", "扫描器自测：首语句 if let → 该行即 firstStatement 且不计违规（顶层语句语法不误判为全局）")

    let scanAttributeFunc = scanTopLevelGlobals([
        "@MainActor",
        "private func helper() {}",
        "run()",
    ].joined(separator: "\n"))
    check(scanAttributeFunc.firstStatement == 3 && scanAttributeFunc.violations.isEmpty,
          "睡眠钩子-11", "扫描器自测：@MainActor 独占一行 + private func → 都不算顶层语句（第 3 行才是首语句——既有行为回归保护）")

    // 第二轮修订直测（f–i）：不带修饰符的顶层声明同样按顶层代码顺序初始化——排在
    // 主循环（CFRunLoopRun() / dispatchMain()，永不返回）之后一样永不初始化。
    let scanUnmodifiedAfterRunLoop = scanTopLevelGlobals([
        "launch()",
        "CFRunLoopRun()",
        "let late = 1",
    ].joined(separator: "\n"))
    check(scanUnmodifiedAfterRunLoop.runLoopLine == 2
              && scanUnmodifiedAfterRunLoop.violations.count == 1
              && scanUnmodifiedAfterRunLoop.violations.first?.line == 3
              && scanUnmodifiedAfterRunLoop.violations.first?.kind == .unmodifiedAfterRunLoop,
          "睡眠钩子-11", "扫描器自测：let 排在 CFRunLoopRun() 之后 → 恰 1 条违规且在第 3 行（不带修饰符的顶层声明排在主循环之后——永不初始化）")

    let scanUnmodifiedBeforeRunLoop = scanTopLevelGlobals([
        "let a = 1",
        "CFRunLoopRun()",
    ].joined(separator: "\n"))
    check(scanUnmodifiedBeforeRunLoop.runLoopLine == 2
              && scanUnmodifiedBeforeRunLoop.firstStatement == 1
              && scanUnmodifiedBeforeRunLoop.violations.isEmpty,
          "睡眠钩子-11", "扫描器自测：主循环之前的不带修饰符顶层声明 → 合法（firstStatement == 1、零违规——依赖前面的语句是常态）")

    let scanDispatchMain = scanTopLevelGlobals([
        "launch()",
        "dispatchMain()",
    ].joined(separator: "\n"))
    check(scanDispatchMain.runLoopLine == 2,
          "睡眠钩子-11", "扫描器自测：dispatchMain() 亦识别为主循环（runLoopLine == 2）")

    let scanNoRunLoop = scanTopLevelGlobals([
        "launch()",
        "exit(0)",
    ].joined(separator: "\n"))
    check(scanNoRunLoop.runLoopLine == nil,
          "睡眠钩子-11", "扫描器自测：合成文本无主循环 → runLoopLine == nil（主断言按结构钉缺席即红）")

    // 睡眠钩子-12（0.23.29 名单钉）：7 个声明行前缀首次出现的位置全部先于第一条顶层
    // 语句；任一缺席即红（防扫描器漏判——名单独立于 -11 的正则分类）。
    // 注意第 4–6 项 iopsSource / lastPowerSourceEventAt / lastPowerSourceExternal
    // 运行期会被赋值，是 var 不是 let。前三项钉到行尾字面量——数值 = IOKit IOMessage.h
    // 的 iokit_common_msg（0x270 / 0x280 / 0x300；函数式宏 Swift 无法导入，源码直写
    // 数值），防同名声明漂移数值。
    let declarationLinePrefixes = [
        "private let kIOMessageCanSystemSleep: UInt32 = 0xE000_0270",
        "private let kIOMessageSystemWillSleep: UInt32 = 0xE000_0280",
        "private let kIOMessageSystemHasPoweredOn: UInt32 = 0xE000_0300",
        "private var iopsSource:",
        "private var lastPowerSourceEventAt =",
        "private var lastPowerSourceExternal:",
        "private let maintenanceFullChargeNotifyName =",
    ]
    let mainLines = mainSrc.split(separator: "\n", omittingEmptySubsequences: false)
    let driftedPrefixes = declarationLinePrefixes.filter { prefix in
        guard let found = mainLines.firstIndex(where: { $0.contains(prefix) }),
              let statement = wiringScan.firstStatement else { return true }
        return found + 1 >= statement
    }
    check(wiringScan.firstStatement != nil && driftedPrefixes.isEmpty, "睡眠钩子-12",
          driftedPrefixes.isEmpty
              ? "7 个声明行前缀首次出现全部先于第一条顶层语句（第 \(wiringScan.firstStatement ?? 0) 行）"
                  + "（名单任一缺席或晚于常驻 → 红）"
              : "声明行前缀缺席或未先于第一条顶层语句（漂移 → 红）：\(driftedPrefixes.joined(separator: "；"))")

    // 睡眠钩子-13（0.23.29 自检接线源钉）：调用点在维护充满注册之后、daemon 启动完成
    // 之前（先于常驻——切片零 CFRunLoopRun()）；自检函数体（右边界 = 其后的 0.23.25
    // 节 MARK，按落位必存在，任一边界缺席即红）内 problem 恰 1 次、fault ≥ 1 次、
    // persistLog 恰 2 次（失败臂 + 通过臂）、零 exit(（失败不退出——照 IOPS 注册失败先例）。
    if let callSlice = sliceBetween(mainSrc, "// 6.6 0.23.25 §2.1 charge-to-full 维护充满通知",
                                    "daemon 启动完成", scenario: "睡眠钩子-13") {
        check(callSlice.contains("runStartupWiringSelfCheck()") && !callSlice.contains("CFRunLoopRun()"),
              "睡眠钩子-13", "启动段含 runStartupWiringSelfCheck() 且零 CFRunLoopRun()（自检先于常驻——注册之后、启动完成之前）")
    }
    if let selfCheck = sliceBetween(mainSrc, "private func runStartupWiringSelfCheck",
                                    "// MARK: - 0.23.25 §2.1 charge-to-full 维护充满通知",
                                    scenario: "睡眠钩子-13") {
        check(occurrences(selfCheck, "PowerWiringSelfCheck.problem(") == 1
                  && occurrences(selfCheck, "lifecycleLog.fault(") >= 1,
              "睡眠钩子-13", "自检体：problem( 恰 1 次 + fault( ≥ 1 次（失败 fault 留痕；核对缺席 → 红）")
        check(occurrences(selfCheck, "DaemonCore.persistLog(") == 2 && !selfCheck.contains("exit("),
              "睡眠钩子-13", "自检体：persistLog( 恰 2 次（失败臂 + 通过臂）且零 exit(（失败退出 → 红——主功能不因接线停摆）")
    }

    // 睡眠钩子-14（0.23.29 纯函数直测）：全对 → nil；三个常量各取 0 → 非 nil 且消息
    // 点名对应变量；通知名未装载 → 非 nil 且点名 maintenanceFullChargeNotifyName。
    check(PowerWiringSelfCheck.problem(
              canSystemSleep: PowerWiringSelfCheck.canSystemSleep,
              systemWillSleep: PowerWiringSelfCheck.systemWillSleep,
              hasPoweredOn: PowerWiringSelfCheck.hasPoweredOn,
              notifyNameLoaded: true) == nil,
          "睡眠钩子-14", "三常量正确 + 通知名已装载 → nil（全部就绪）")
    // 常量本体钉向 IOKit 事实（审核 A4）：消除「全对 → nil」的恒真——期望值被改时
    // 这里先红，而不是靠 problem 的自洽比较兜底。
    check(PowerWiringSelfCheck.canSystemSleep == 0xE000_0270
              && PowerWiringSelfCheck.systemWillSleep == 0xE000_0280
              && PowerWiringSelfCheck.hasPoweredOn == 0xE000_0300,
          "睡眠钩子-14", "CellarCore 侧三常量钉向 IOKit 事实（IOMessage.h iokit_common_msg：0x270 / 0x280 / 0x300）")
    let canSystemSleepProblem = PowerWiringSelfCheck.problem(
        canSystemSleep: 0, systemWillSleep: PowerWiringSelfCheck.systemWillSleep,
        hasPoweredOn: PowerWiringSelfCheck.hasPoweredOn, notifyNameLoaded: true)
    check(canSystemSleepProblem != nil && canSystemSleepProblem!.contains("kIOMessageCanSystemSleep"),
          "睡眠钩子-14", "kIOMessageCanSystemSleep = 0 → 非 nil 且点名该变量（常量为 0 → 红）")
    let willSleepProblem = PowerWiringSelfCheck.problem(
        canSystemSleep: PowerWiringSelfCheck.canSystemSleep, systemWillSleep: 0,
        hasPoweredOn: PowerWiringSelfCheck.hasPoweredOn, notifyNameLoaded: true)
    check(willSleepProblem != nil && willSleepProblem!.contains("kIOMessageSystemWillSleep"),
          "睡眠钩子-14", "kIOMessageSystemWillSleep = 0 → 非 nil 且点名该变量（常量为 0 → 红）")
    let hasPoweredOnProblem = PowerWiringSelfCheck.problem(
        canSystemSleep: PowerWiringSelfCheck.canSystemSleep,
        systemWillSleep: PowerWiringSelfCheck.systemWillSleep,
        hasPoweredOn: 0, notifyNameLoaded: true)
    check(hasPoweredOnProblem != nil && hasPoweredOnProblem!.contains("kIOMessageSystemHasPoweredOn"),
          "睡眠钩子-14", "kIOMessageSystemHasPoweredOn = 0 → 非 nil 且点名该变量（常量为 0 → 红）")
    let notifyNameProblem = PowerWiringSelfCheck.problem(
        canSystemSleep: PowerWiringSelfCheck.canSystemSleep,
        systemWillSleep: PowerWiringSelfCheck.systemWillSleep,
        hasPoweredOn: PowerWiringSelfCheck.hasPoweredOn, notifyNameLoaded: false)
    check(notifyNameProblem != nil && notifyNameProblem!.contains("maintenanceFullChargeNotifyName"),
          "睡眠钩子-14", "通知名未装载 → 非 nil 且点名 maintenanceFullChargeNotifyName（空指针 → 红）")
}
