import Foundation

/// 电源事件词表（WP6 触发契约，§0.5 定版）：决策的触发来源收敛于此词表，
/// WP6 不允许在词表外私加触发路径。
public enum PowerEvent: Equatable, Sendable {
    case powerConnected
    case powerDisconnected
    case batteryLevelChanged(percent: Int)  // 电量整数百分点变化（WP6 周期采样发出）
    case periodicTick                        // 周期心跳兜底（WP6 定时器发出）
    case systemSleep, systemWake
    case policyChanged                       // 用户改策略（XPC setLimits）
}

public enum PowerEventPolicy {
    /// 所有事件一律 true——任何事件后都必须全量重评估（评审 A-1：事件即触发契约）。
    public static func requiresReevaluation(on event: PowerEvent) -> Bool {
        true
    }

    /// 睡眠动作（§0.3 定版）：外接且当前允许充电 → 停充；否则 noop。
    /// 理由：CHTE 是开关键不是限充键，睡眠期间 daemon 不运行、无人守上限，
    /// 保持使能会无看管越过上限；睡眠耗电极低，停充无代价。
    /// ⚠️ 执行约束（评审 B-2，WP6 遵守）：该停充动作与 enforce 同规格——写后回读校验，
    /// 不一致按 verifyFailed 上报 os_log 告警（睡眠通知同步等待回复，不允许静默失败）。
    public static func sleepAction(externalConnected: Bool, currentChargingEnabled: Bool) -> ChargingAction {
        externalConnected && currentChargingEnabled ? .disableCharging : .noop
    }

    // MARK: - 0.23.28 第二批 P1-3：睡眠通知放行纪律常量与跨睡眠观测纯函数

    /// 睡眠通知回调等待 `sleepNow()` 的上限（秒）。内核给 app 的确认期限是 30 s——超时即
    /// `PM notification timeout`，整次睡眠被拖满 30 s（本机 2026-12-24 实证 14/14 次）。
    /// 预算只决定「回调等多久再放行」，不决定工作是否完成：超时后工作在后台继续，晚到
    /// 无害（唤醒拍全量重估）。1 s 覆盖健康 SMC 的典型耗时（回读阶梯首档 100 ms）。
    public static let sleepWorkBudget: TimeInterval = 1.0

    /// 跨睡眠观测阈值（秒）：墙钟间隔 − 清醒间隔 超过它即认定两拍之间经历过睡眠。
    /// 纯诊断——执法行为不依赖它（定时器在唤醒后立即补拍已是行为兜底）。
    public static let sleepGapThreshold: TimeInterval = 60

    /// 两拍之间「睡过去」的秒数：`wallGap - awakeGap > sleepGapThreshold` 时返回该差值，否则 nil。
    /// `awakeGap` 须取 `HeartbeatWatchdog.awakeNow()` 同源读数（睡眠期间不走表）。
    public static func sleptSeconds(wallGap: TimeInterval, awakeGap: TimeInterval) -> TimeInterval? {
        let gap = wallGap - awakeGap
        return gap > sleepGapThreshold ? gap : nil
    }
}