import Foundation
import CellarCore

// MARK: - 0.23.28 第二批 P1-3：电源通知计数 + 跨睡眠观测（纯诊断）

/// 电源通知种类。
enum PowerNoticeKind: Sendable { case willSleep, didWake }

/// 电源观测状态。**自带一把小锁、与主状态锁无嵌套**：电源回调在放行前登记通知
/// （照 HeartbeatWatchdog.tickClockLock 纪律——绝不等主锁）；跨睡眠观测时钟同锁保护。
final class PowerObservation: @unchecked Sendable {
    private let lock = NSLock()
    private var sleepNotices = 0
    private var wakeNotices = 0
    private var lastWallTick: Date?
    private var lastAwakeTick: Date?

    struct Gap: Equatable {
        let slept: TimeInterval
        let wallGap: TimeInterval
        let awakeGap: TimeInterval
        let sleepNotices: Int
        let wakeNotices: Int
    }

    func note(_ kind: PowerNoticeKind) {
        lock.lock()
        defer { lock.unlock() }
        switch kind {
        case .willSleep: sleepNotices += 1
        case .didWake: wakeNotices += 1
        }
    }

    /// 每拍调用：两拍之间睡过去（`PowerEventPolicy.sleptSeconds`）则返回间隙并读清计数。
    func observeTick() -> Gap? {
        lock.lock()
        defer { lock.unlock() }
        let wall = Date()
        let awake = HeartbeatWatchdog.awakeNow()
        var gap: Gap?
        if let lastWall = lastWallTick, let lastAwake = lastAwakeTick {
            let wallGap = wall.timeIntervalSince(lastWall)
            let awakeGap = awake.timeIntervalSince(lastAwake)
            if let slept = PowerEventPolicy.sleptSeconds(wallGap: wallGap, awakeGap: awakeGap) {
                gap = Gap(slept: slept, wallGap: wallGap, awakeGap: awakeGap,
                          sleepNotices: sleepNotices, wakeNotices: wakeNotices)
                sleepNotices = 0
                wakeNotices = 0
            }
        }
        lastWallTick = wall
        lastAwakeTick = awake
        return gap
    }
}

extension DaemonCore {
    /// 电源回调线程登记（放行前调用——只取观测小锁，绝不取主锁）。
    func notePowerNotice(_ kind: PowerNoticeKind) {
        powerObservation.note(kind)
    }

    /// 跨睡眠观测（每拍一次，置于 tick 之前；纯诊断，不改执法行为）。
    func observeSleepGap() {
        guard let gap = powerObservation.observeTick() else { return }
        let deaf = gap.sleepNotices == 0 && gap.wakeNotices == 0
        let message = "跨睡眠观测：距上拍墙钟 \(Int(gap.wallGap)) s / 清醒 \(Int(gap.awakeGap)) s（睡眠约 \(Int(gap.slept)) s）——期间电源通知（累计）睡眠 \(gap.sleepNotices) 次 / 唤醒 \(gap.wakeNotices) 次"
            + (deaf ? "（未观测到任何电源通知——睡眠钩子可能失效，或为无睡眠的墙钟跳变；行为由定时器补拍兜底，请连同 daemon.log 上报）" : "")
        Self.persistLog(message)
        if deaf {
            emit([LogEvent(category: .lifecycle, level: .error, message: message)])
        }
    }
}
