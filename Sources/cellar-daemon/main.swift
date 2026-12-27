// cellar-daemon —— root LaunchDaemon 入口（WP6）。
//
// 装配顺序（规格 §3）：
//   1. 单一属主 DaemonCore（策略/控制器/backend 唯一归属）
//   2. startup：载入（校验式）策略 → 探测 → active 则 enforce（启动即校对）
//   3. raw XPC 监听（⚠️ 非 launchd 手动直跑/监听失败 → fatal 退出，防双写者野进程）
//   4. 信号：先 signal(SIG, SIG_IGN) 再建 DispatchSourceSignal（评审 C-4）；
//      SIGTERM/SIGINT → restoreAndExit；SIGHUP → 重读 policy（不退出）
//   5. 30 秒心跳（主 RunLoop CFRunLoopTimer）
//   6. 电源通知（IORegisterForSystemPower + 独立线程 RunLoop source；有界等待后放行——放行不等待 SMC / 主锁 / 主 RunLoop，0.23.28 第二批 P1-3）
//   7. CFRunLoopRun()
//
// 本文件是纯装配：全部状态操作经 DaemonCore 加锁方法，os_log 在锁外（生命周期日志在此层）。

import Foundation
import IOKit
import IOKit.pwr_mgt
import IOKit.ps
import Darwin
import os
import CellarCore

// MARK: - 全局桥（C 回调/信号处理器经此访问单一属主）

/// 非隔离全局：仅在主线程装配后由 C 回调/定时器读取（电源回调线程在装配之后才启动——注册晚于赋值）；DaemonCore 内部有锁，读取本身无数据竞争面。
nonisolated(unsafe) private var daemonCore: DaemonCore?

/// 系统电源根端口（IORegisterForSystemPower 返回；⚠️ 强引用防释放——释放后电源回调全部失效）。
nonisolated(unsafe) private var powerRootPort: io_connect_t = 0

/// 信号源强引用（DispatchSourceSignal 释放即失效）。
nonisolated(unsafe) private var signalSources: [DispatchSourceSignal] = []

/// 跨进程互斥锁 fd（防线 b）：进程生命周期全局持有，从不关闭——文件锁随进程退出自动释放。
nonisolated(unsafe) private var daemonLockFD: Int32 = -1

/// 0.20.1 §2.2 心跳 watchdog 定时器强引用（释放即失效）。
nonisolated(unsafe) private var watchdogTimer: DispatchSourceTimer?

/// 睡眠工作串行队列（0.23.28 第二批 P1-3）：`sleepNow()`（主锁内 SMC 写 / 回读）在此执行，
/// 电源回调线程只做有界等待 + 放行——睡眠确认不再被 SMC I/O 或主锁拖过内核 30 s 期限。
/// 串行：相邻两次睡眠通知的工作按序执行（暗唤醒后立即再睡的形态）。
private let sleepWorkQueue = DispatchQueue(label: "com.cellar.daemon.sleepwork", qos: .userInitiated)

private let lifecycleLog = Logger(subsystem: "com.cellar.daemon", category: "lifecycle")

// ⚠️ 本文件是顶层代码文件：文件作用域的全局（含不带修饰符的顶层 let / var）按源码顺序、
// 作为顶层代码的一部分初始化。带访问修饰符的 let / var 声明必须全部放在第一条顶层语句之前；
// 任何声明都不得排在 CFRunLoopRun() 之后——排在其后的全局永远不会被初始化
//（0.23.29 根因：消息类型常量为 0，电源回调忽略一切消息）。门禁：CellarCoreCheck 睡眠钩子-11 / -12。

// IOMessage.h 的 kIOMessage* 常量为函数式宏（iokit_common_msg），Swift 无法导入；
// 数值 = sys_iokit(0xE0000000) | sub_iokit_common(0) | 消息号（IOReturn.h/mach error.h 宏展开）。
private let kIOMessageCanSystemSleep: UInt32 = 0xE000_0270
private let kIOMessageSystemWillSleep: UInt32 = 0xE000_0280
private let kIOMessageSystemHasPoweredOn: UInt32 = 0xE000_0300

/// IOPS 通知源（create-rule 所有权；进程存活期持有，从不释放）。
nonisolated(unsafe) private var iopsSource: CFRunLoopSource?
/// ≥1s 节流基准 + 上次外部电源态（翻转检测；nil = 尚未读到——首个事件必 tick）。
nonisolated(unsafe) private var lastPowerSourceEventAt = Date.distantPast
nonisolated(unsafe) private var lastPowerSourceExternal: Bool?

/// Darwin 通知名（§0 实证：powerd Charge To Full System Level Request → post）。
/// ⚠️ nonisolated(unsafe)：非隔离上下文（C 函数指针回调邻接的装配函数）引用——
/// CFString 常量不可变，照文件头全局桥 nonisolated(unsafe) 纪律。
nonisolated(unsafe) private let maintenanceFullChargeNotifyName =
    "com.apple.system.powersources.chargingtofulloverride" as CFString

// MARK: - 入口

// 0. 跨进程互斥（防线 b，第一条可执行逻辑）：双路线（App 托管 / CLI 手工）可注册同一
// Label——launchd 对同 Label 碰撞的行为未经隔离实证，flock 是进程级兜底：另一路线的
// daemon 存活即拿不到锁。失败 → fault + 非零退出；配合 KeepAlive 与 launchd 默认
// ThrottleInterval=10s，最坏每 10s 一次快速失败——另一方死后本进程在下一节流窗接管。
if !acquireDaemonLock() {
    lifecycleLog.fault("互斥锁获取失败（\(DaemonRegistration.daemonLockPath) 被占用）——另一 daemon 实例运行中，退出")
    exit(1)
}

// 0.5 自举策略目录（幂等）：嵌入路线无 CLI install 创建目录，缺目录仅影响持久化
// （PolicyStore 写失败记日志，内存策略继续生效）——显式创建并可见化失败，不静默。
do {
    try FileManager.default.createDirectory(
        atPath: "/Library/Application Support/Cellar",
        withIntermediateDirectories: true
    )
    // 归一化 root:wheel 0755（daemon 以 root 运行；createDirectory 组继承父目录
    // admin——与 install 侧同一纪律）。⚠️ 只对既有 root 属主目录归一化（审查 P1-1：
    // 父目录组可写时非 root 可预创建投毒目录，无条件 chown 会洗白）——uid≠0 的
    // 既有目录跳过归一化，交由下方校验 fail-secure 退出。
    var st = stat()
    if stat("/Library/Application Support/Cellar", &st) == 0, st.st_uid == 0 {
        chown("/Library/Application Support/Cellar", 0, 0)
        chmod("/Library/Application Support/Cellar", 0o755)
    }
} catch {
    lifecycleLog.error("自举策略目录失败（\(error)）——策略持久化将不可用（内存策略继续生效）")
}
// 0.4.1 安全审计 F-3（纵深防御）：数据目录须 root 属主且无组/其他可写位——
// 固定名临时文件（.policy.json.tmp）的 symlink 竞态在目录可被非 root 预创建时
// 成为 root 写原语。不合规 → fault 退出（fail-secure；launchd KeepAlive 节流重试）。
if !verifyRootOwnedDirectory(path: "/Library/Application Support/Cellar") {
    lifecycleLog.fault("数据目录属主/权限校验失败（须 root 属主且无组/其他可写位）——fail-secure 退出")
    exit(1)
}

// 1/2. 单一属主 + 启动即校对（失败只记日志，绝不退出）。
// daemonCore 为 nonisolated(unsafe) 全局：信号/C 回调等非隔离上下文经它访问属主。
daemonCore = DaemonCore(policyStore: PolicyStore(url: PolicyStore.defaultURL), log: lifecycleLog)
let core = daemonCore!
core.startup()

// 3. raw XPC 监听；失败 → fatal。
// 0.23.13 B6-2：启动期客户端锚点解析（App-route 自锚 → pinned 身份钉扎启用；
// CLI-route/解析失败 → legacy 诚实降级维持 admin 门——一次性日志不静默）。锚点
// 进程生存期不可变，随 XPCServer init 注入（无共享可变态——纯装配纪律保持）。
let clientAnchor = resolveClientAnchor(executablePath: Bundle.main.executableURL?.path)
let server = XPCServer(core: core, log: lifecycleLog, clientAnchor: clientAnchor)
server.start()

// 4. 信号（先忽略默认处置，再建 DispatchSourceSignal——评审 C-4 定版顺序）。
installSignal(SIGTERM) {
    guard let core = daemonCore else { return }
    core.restoreAndExit()
}
installSignal(SIGINT) {
    guard let core = daemonCore else { return }
    core.restoreAndExit()
}
installSignal(SIGHUP) {
    daemonCore?.reloadPolicy()
}

// 5. 心跳：30 秒主 RunLoop 定时器（percent 整数变化即 batteryLevelChanged；
//    periodicTick 兜底——WP4 触发词表内，规格 §0.5）。
scheduleHeartbeat(core: core)

// 5.25 0.20.1 §2.2 心跳停摆自杀 watchdog（真机 wedge 一/二修复形态——KeepAlive
//    只管退出不管挂起；独立 GCD 队列，主 RunLoop 冻结时照常检出，exit(42) 自杀
//    → KeepAlive SuccessfulExit:false 重拉。装配在 startup 之后：active 模式首
//    tick 已落 lastTickAt，disabled 模式以装配时刻为参照——HeartbeatWatchdog）。
//    0.23.26 维护充满感知修正：时基全取清醒时钟 awakeNow()——睡眠间隙不走表，
//    睡醒不因墙钟跳变误杀；真停摆（清醒态 >150s 无 tick）仍自杀。
scheduleHeartbeatWatchdog(core: core, startedAt: HeartbeatWatchdog.awakeNow())

// 5.5 Phase 5 v1.1：风扇 tick（10 秒；与心跳错峰，锁内短临界区——方案 §3 锁纪律）。
scheduleFanTick(core: core)

// 6. 电源通知（独立线程，0.23.28）。
registerPowerNotifications(core: core)

// 6.5 IOPS 插拔即时执法（WP3 折叠项：插电恢复充电从 ≤30s 缩到 1-2s）。
registerPowerSourceWatcher()

// 6.6 0.23.25 §2.1 charge-to-full 维护充满通知（Darwin 中心快路径；0.23.26 实证：
//    通知仅 0→1 上升沿 post 一次且 DarkWake 内可能不触发——行为指纹（10 拍 ≈ 5 min）
//    是主路径，通知仅作立即评估触发器；注册失败同样只影响响应时延）。
registerMaintenanceFullChargeWatcher()

// 6.7 启动自检（0.23.29 §2.2）：常量 / 通知名就绪性核对——先于常驻，结果落 daemon.log。
runStartupWiringSelfCheck()

lifecycleLog.info("daemon 启动完成：version=\(DaemonXPC.daemonVersion, privacy: .public)")

// 常驻：主 RunLoop 驱动定时器；电源通知在独立线程（registerPowerNotifications，0.23.28）；XPC/信号在各自队列。
CFRunLoopRun()

// MARK: - 跨进程互斥（防线 b，flock 实现）

/// 对 `DaemonRegistration.daemonLockPath` 加 flock(LOCK_EX|LOCK_NB)：成功 → fd 存
/// 全局（进程存活期不关闭）；失败（另一实例持有/路径打开失败）→ 返回 false。
private func acquireDaemonLock() -> Bool {
    let fd = open(DaemonRegistration.daemonLockPath, O_CREAT | O_RDWR, 0o644)
    guard fd >= 0 else { return false }
    guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
        close(fd)
        return false
    }
    daemonLockFD = fd
    return true
}

// MARK: - 信号（评审 C-4：先 signal(SIG_IGN) 再 DispatchSourceSignal；全局队列）

private func installSignal(_ sig: Int32, _ handler: @escaping @Sendable () -> Void) {
    signal(sig, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: sig, queue: .global(qos: .userInitiated))
    source.setEventHandler(handler: handler)
    source.resume()
    signalSources.append(source)
}

// MARK: - 心跳（主 RunLoop 定时器，30 秒）

private func scheduleHeartbeat(core: DaemonCore) {
    var context = CFRunLoopTimerContext(
        version: 0,
        info: UnsafeMutableRawPointer(Unmanaged.passUnretained(core).toOpaque()),
        retain: nil, release: nil, copyDescription: nil
    )
    let timer = CFRunLoopTimerCreate(
        kCFAllocatorDefault,
        CFAbsoluteTimeGetCurrent() + 30, 30, 0, 0,
        { _, info in
            guard let info else { return }
            Unmanaged<DaemonCore>.fromOpaque(info).takeUnretainedValue().sampleAndEnforce()
        },
        &context
    )
    CFRunLoopAddTimer(CFRunLoopGetMain(), timer, .commonModes)
}

// MARK: - Phase 5 v1.1 风扇 tick（10 秒；方案 §3：与 30s 心跳错峰，锁内短临界区）

private func scheduleFanTick(core: DaemonCore) {
    var context = CFRunLoopTimerContext(
        version: 0,
        info: UnsafeMutableRawPointer(Unmanaged.passUnretained(core).toOpaque()),
        retain: nil, release: nil, copyDescription: nil
    )
    let timer = CFRunLoopTimerCreate(
        kCFAllocatorDefault,
        CFAbsoluteTimeGetCurrent() + 10, 10, 0, 0,
        { _, info in
            guard let info else { return }
            // 锁在 core 内（runFanTick 自取锁）；温度/决策/写副作用全在锁内。
            Unmanaged<DaemonCore>.fromOpaque(info).takeUnretainedValue().runFanTick()
        },
        &context
    )
    CFRunLoopAddTimer(CFRunLoopGetMain(), timer, .commonModes)
}

// MARK: - 0.20.1 §2.2 心跳停摆自杀 watchdog（独立 GCD 队列）

/// 每 30s 检查 `lastTickAt`（专用小锁读口，**永不取主状态锁**——无锁序倒置，
/// 主线程持锁楔死时本线程照常运行）：清醒时钟口径（0.23.26——三时间输入全取
/// `HeartbeatWatchdog.awakeNow()`，睡眠期间 CLOCK_UPTIME_RAW 不走表，睡醒不误杀；
/// 真停摆 = 清醒态 >150s（3×30s tick + 60s 余量）无 tick）→ persistLog 遗言 →
/// exit(42) 自杀（KeepAlive 重拉）。遗言与主线程 persistLog 并发写 stderr：
/// 一次性、退出前，最坏一条交错行——可接受（方案 §2.2 注记）。
private func scheduleHeartbeatWatchdog(core: DaemonCore, startedAt: Date) {
    let timer = DispatchSource.makeTimerSource(
        queue: DispatchQueue(label: "com.cellar.daemon.watchdog", qos: .utility)
    )
    timer.schedule(
        deadline: .now() + HeartbeatWatchdog.checkInterval,
        repeating: HeartbeatWatchdog.checkInterval
    )
    timer.setEventHandler { [weak core] in
        guard let core else { return }
        // 0.23.26：检查拍 now 同取清醒时钟——与 lastTickAt/装配时刻同源作差才有
        // 「睡眠不计时」语义（混入墙钟读数即回到睡眠误杀）。
        let now = HeartbeatWatchdog.awakeNow()
        let lastTick = core.lastTickAtSnapshot()
        guard HeartbeatWatchdog.shouldSelfTerminate(
            lastTickAt: lastTick, watchdogStart: startedAt, now: now
        ) else { return }
        let age = Int(now.timeIntervalSince(lastTick ?? startedAt))
        DaemonCore.persistLog("心跳停摆，自杀重启（lastTick 距今 \(age)s，清醒时钟——不含睡眠）——KeepAlive 将重拉")
        exit(HeartbeatWatchdog.suicideExitCode)
    }
    timer.resume()
    watchdogTimer = timer
}

// MARK: - 电源通知（逐消息 ack 纪律，规格 §3 表；评审 D-1：kIOPMNoneLastCall 不存在）

private func powerCallback(
    context: UnsafeMutableRawPointer?,
    service: io_service_t,
    messageType: UInt32,
    messageArgument: UnsafeMutableRawPointer?
) {
    guard let core = daemonCore else { return }
    let token = Int(bitPattern: messageArgument)

    switch messageType {
    case kIOMessageCanSystemSleep:
        // 本 daemon 永不 veto 空闲睡眠：立即放行。
        _ = IOAllowPowerChange(powerRootPort, token)
    case kIOMessageSystemWillSleep:
        // 0.23.28 第二批 P1-3：**放行不等待 SMC**。此前 `core.sleepNow()` 在回调线程同步
        // 执行之后才向内核确认——sleepNow 持主锁做 SMC 写 / 回读（风扇释放、≤26 睡前停充），
        // 一旦 SMC 在睡眠过渡期停滞、或主锁被在途 tick 持有，确认就被拖过内核 30 s 期限
        // （本机 2026-12-24 实证 14/14 次睡眠 timed out(30000 ms)）。
        // 现：工作转后台串行队列，回调只做有界等待——预算内完成 = 照旧「先完成后放行」
        // （≤26 睡前停充语义保留）；超时 = 照常放行，工作后台继续（晚到无害：唤醒拍全量
        // 重估）。放行前不取主锁、不做 SMC I/O（源钉 睡眠钩子-3）；确认调用恰一次
        // （评审 D-1：不确认会卡死系统睡眠 30 s）。
        core.notePowerNotice(.willSleep)
        let enteredAt = Date()
        let done = DispatchSemaphore(value: 0)
        sleepWorkQueue.async {
            let startedAt = Date()
            core.sleepNow()
            let workMs = elapsedMs(since: startedAt)
            DaemonCore.persistLog("睡眠工作完成：耗时 \(workMs) ms")
            done.signal()
        }
        let awaited = done.wait(timeout: .now() + PowerEventPolicy.sleepWorkBudget)
        let ackMs = elapsedMs(since: enteredAt)
        let kr = IOAllowPowerChange(powerRootPort, token)
        let outcome = awaited == .success
            ? "工作先完成"
            : "等待超时（预算 \(Int(PowerEventPolicy.sleepWorkBudget * 1000)) ms——工作转后台继续）"
        DaemonCore.persistLog("睡眠通知：\(outcome)，已放行（入口→放行 \(ackMs) ms，kr=\(kr)）")
        if kr != kIOReturnSuccess {
            lifecycleLog.error("IOAllowPowerChange 失败 kr=\(kr, privacy: .public)——睡眠放行失败")
        }
    case kIOMessageSystemHasPoweredOn:
        // DarkWake 频繁触发可接受，全量 enforce 成本低。唤醒拍同样不在电源线程同步执行：
        // 整拍含子进程 / 回读阶梯，卡住电源线程 RunLoop 会让紧随其后的再睡通知投递延迟
        // （暗唤醒后立即再睡是常态形态）。派发到同一串行队列——与睡眠工作按序：迟到的
        // 睡眠工作先完成，唤醒拍后全量重估，终态由唤醒拍决定。
        core.notePowerNotice(.didWake)
        let queuedAt = Date()
        sleepWorkQueue.async {
            core.wakeUp()
            DaemonCore.persistLog("唤醒通知：全量 tick 完成（排队 + 执行耗时 \(elapsedMs(since: queuedAt)) ms）")
        }
    default:
        break
    }
}

/// 毫秒耗时（仅日志展示——墙钟）。
private func elapsedMs(since start: Date) -> Int {
    Int(Date().timeIntervalSince(start) * 1000)
}

private func registerPowerNotifications(core: DaemonCore) {
    // 0.23.28 第二批 P1-3：电源通知独占线程。此前 source 挂在主 RunLoop——tick 与电源
    // 回调同线程串行，主线程卡在长 tick（27 路径 defaults / notifyutil 子进程单次最坏约
    // 20 s、风扇回读阶梯）时 WillSleep 消息来不及投递。独立线程 RunLoop 只服务电源通知：
    // 回调线程 = 本线程，确认路径不经过主循环、不取主锁、不做 SMC I/O。
    // 注册与自检在本线程内完成（source 只能加在本线程的 RunLoop 上）。
    let thread = Thread {
        var notificationPort: IONotificationPortRef?
        var notifier: io_object_t = 0
        powerRootPort = IORegisterForSystemPower(nil, &notificationPort, powerCallback, &notifier)

        guard powerRootPort != 0, let notificationPort else {
            lifecycleLog.error("电源通知注册失败——睡眠期间限充策略不会执行（daemon 将继续运行）")
            DaemonCore.persistLog("电源通知：注册失败（IORegisterForSystemPower 返回 0）——睡眠 / 唤醒钩子不可用，限充由 topoff 域 / 定时器兜底")
            return
        }
        guard let source = IONotificationPortGetRunLoopSource(notificationPort) else {
            lifecycleLog.error("获取电源通知 RunLoop source 失败")
            DaemonCore.persistLog("电源通知：RunLoop source 获取失败——睡眠 / 唤醒钩子不可用")
            return
        }
        let runLoopSource = source.takeUnretainedValue()
        let runLoop = CFRunLoopGetCurrent()
        CFRunLoopAddSource(runLoop, runLoopSource, .commonModes)
        // 注册自检——此前没有任何持久痕迹，真机超时事后无法区分「没注册上」与「回调里阻塞」。
        let attached = CFRunLoopContainsSource(runLoop, runLoopSource, .defaultMode)
        DaemonCore.persistLog("电源通知：已注册（独立线程 com.cellar.daemon.power，source 已加入该线程 RunLoop=\(attached)）——此后每次睡眠 / 唤醒各记一行")
        if !attached {
            lifecycleLog.error("电源通知 source 未挂上线程 RunLoop——睡眠 / 唤醒钩子不会触发")
        }
        CFRunLoopRun()
    }
    // 线程名本 SDK 无 Thread(name:block:) 便利构造——以 name 属性赋值补足（注册自检行
    // 与注册失败臂均引用该名，诊断面可定位本线程）。
    thread.name = "com.cellar.daemon.power"
    thread.qualityOfService = .userInitiated
    thread.start()
}

// MARK: - IOPS 插拔即时执法（WP3 折叠项；App/PowerSourceMonitor.swift 同 API 模式）

/// IOPS 电源事件回调（App 侧同款模式，root 可用）：≥1s 节流 → 解析
/// IOPSGetPowerSourceDescription（"Power Source State" == "AC Power" 判外部电源）
/// → 与上值比较无变化 no-op → `core.sampleAndEnforce()` 全量 tick。
/// ⚠️ 回调在主 runloop（与心跳同串行；电源通知 0.23.28 起在独立线程），core 内部有锁——无重入风险，
/// 但本回调不做重活（只转发，语义决策全在锁内 tick）。
private func iopsPowerCallback(context: UnsafeMutableRawPointer?) {
    guard let core = daemonCore else { return }
    let now = Date()
    guard now.timeIntervalSince(lastPowerSourceEventAt) >= 1 else { return }
    lastPowerSourceEventAt = now
    guard let external = readIOPSExternalPower() else {
        // 读取失败：保持上值不 tick（心跳兜底仍在）。
        return
    }
    guard external != lastPowerSourceExternal else { return }
    lastPowerSourceExternal = external
    // 插电 → ≤1s tick → decide(enable) 写 CHTE=0 → 1-2s 内恢复充电；拔电 → 全量
    // 重估（状态如实）。翻转门/温度守卫/自动放电触发同步即时化。
    core.sampleAndEnforce()
}

/// 读 IOPS 外部电源态（"Power Source State" == "AC Power"；macOS 26 运行时字典
/// 已无 ExternalConnected 键——App 侧 2026-09-02 实测键位语义同源）。描述字典为
/// 借用引用（takeUnretainedValue）；读取失败 → nil（不 tick）。
private func readIOPSExternalPower() -> Bool? {
    guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue() else { return nil }
    guard let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() else { return nil }
    for index in 0..<CFArrayGetCount(sources) {
        guard let rawSource = CFArrayGetValueAtIndex(sources, index) else { continue }
        let source = unsafeBitCast(rawSource, to: CFTypeRef.self)
        guard let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() else { continue }
        if let state = (description as NSDictionary)["Power Source State"] as? String {
            return state == "AC Power"
        }
    }
    return nil
}

/// 注册 IOPS 电源事件（context = nil：回调只读全局；回调在主 RunLoop 派发）。
/// 注册失败 → error 日志（30s 心跳兜底仍在，**不退出**）。
private func registerPowerSourceWatcher() {
    guard let source = IOPSNotificationCreateRunLoopSource(iopsPowerCallback, nil)?.takeRetainedValue() else {
        lifecycleLog.error("IOPS 电源通知注册失败——插拔即时执法降级为 30s 心跳（daemon 继续运行）")
        return
    }
    iopsSource = source
    CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
}

// MARK: - 启动自检（0.23.29）

/// 0.23.29 §2.2：启动即核对「消息类型常量 / 维护充满通知名」已就绪——结构扫描
/// （睡眠钩子-11/-12）是文本门禁，这里是运行时实证：常量为 0 / 通知名为空时电源
/// 回调静默忽略一切消息，唯一可见症状是内核 30 s 确认超时。失败只记 fault +
/// daemon.log，不退出（照 IOPS 注册失败先例——限充主功能不因通知接线停摆）。
private func runStartupWiringSelfCheck() {
    let problem = PowerWiringSelfCheck.problem(
        canSystemSleep: kIOMessageCanSystemSleep,
        systemWillSleep: kIOMessageSystemWillSleep,
        hasPoweredOn: kIOMessageSystemHasPoweredOn,
        // CFString 在 Swift 里是非可选类型：空指针只能按位判。
        notifyNameLoaded: unsafeBitCast(maintenanceFullChargeNotifyName, to: UnsafeRawPointer?.self) != nil)
    if let problem {
        lifecycleLog.fault("启动自检失败：\(problem, privacy: .public)——电源通知将不生效")
        DaemonCore.persistLog("启动自检失败：\(problem)")
        return
    }
    DaemonCore.persistLog("启动自检通过：电源通知常量与维护充满通知名已就绪")
}

// MARK: - 0.23.25 §2.1 charge-to-full 维护充满通知（全库首个 CFNotificationCenter
// 先例——本批新引；Darwin 中心基于 <notify.h>，随进程终止自清，无显式注销先例 §2.6）

/// Darwin 通知回调（**C 函数指针形态**——无 Swift 闭包捕获，context/observer 传
/// nil：只读全局 daemonCore，照 iopsPowerCallback context 纪律）。Darwin 通知无
/// payload——边沿语义由锁内 tick 状态机判定（MaintenanceFullCharge.tick），不假设
/// post 次数；回调只转发（锁内置位 + 立即跑一拍，语义决策全在锁内 tick）。
/// ⚠️ suspensionBehavior 注记（§2.1 如实注记）：Darwin 中心**忽略该参数**（头文档
/// 钉死「no suspension behaviors (always deliver immediately)」——取 .coalesce
/// 占位无语义；DarkWake 投递语义实证不可达，R1 探针留真机验收）。
private func maintenanceFullChargeCallback(
    center: CFNotificationCenter?, observer: UnsafeMutableRawPointer?,
    name: CFNotificationName?, object: UnsafeRawPointer?, userInfo: CFDictionary?
) {
    guard let core = daemonCore else { return }
    core.noteMaintenanceFullChargeSignal()
    core.sampleAndEnforce()
}

/// 注册 charge-to-full 通知（Darwin 中心；回调在主 RunLoop 派发——与心跳
/// 同串行，core 内部有锁无重入风险）。注册失败 → error 日志（行为指纹
/// 10 拍窗 ≈ 5 min 保底仍在，**不退出**——通知丢失只影响响应时延，§2.1）。
private func registerMaintenanceFullChargeWatcher() {
    let center = CFNotificationCenterGetDarwinNotifyCenter()
    CFNotificationCenterAddObserver(
        center, nil, maintenanceFullChargeCallback,
        maintenanceFullChargeNotifyName, nil, .coalesce)
    lifecycleLog.info("charge-to-full 维护充满通知监听已注册（\(maintenanceFullChargeNotifyName, privacy: .public)）")
}
