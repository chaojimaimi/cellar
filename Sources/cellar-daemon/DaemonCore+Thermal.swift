import Foundation
import CellarCore

// MARK: - Phase 5 v1.5 setThermal（方案 §2.2；全部锁内）

/// setThermal 的 daemon 侧实现（**独立扩展文件**——R1 P3 定版，UD-6 两套配置分离
/// 的文件面落地；可见性/属主不变量与 DaemonCore+Fan.swift 同款：cellar-daemon 为
/// executable target，internal 符号模块外不可达。全部锁内，复用 DaemonCore.lock
/// 单一锁，禁新锁）。
extension DaemonCore {
    /// setThermalConfig：校验（缺席保持合并 + validated 整包强校验）→ 应用 policy
    /// （**不改 mode**——setLimits 的「更新即切 active」语义不适用，照 setFanConfig
    /// 先例）→ 持久化 → 返回状态。无即时 tick 必要——下一 tick 守卫/保活即按新值
    /// 判定（30s 心跳内生效，方案 §2.2）。
    func setThermalConfig(_ wire: ThermalWire) throws -> DaemonStatus {
        var events: [LogEvent] = []
        lock.lock()
        defer {
            lock.unlock()
            emit(events)
        }

        guard let merged = wire.mergedPolicy(base: policy.thermal ?? ThermalPolicy.default) else {
            events.append(LogEvent(
                category: .control, level: .error,
                message: "setThermal 拒绝：热暂停参数越界（validated 整包 nil——绝不落半合法策略）"
            ))
            throw ThermalSetError.invalidParameters
        }
        // F-1 纪律：applyPolicyLocked 之外的直接字段更新——policy.thermal 是本命令
        // 的专属修改面（模式/限值/风扇/调度不动），与 setLimits/disable/enable 的
        // 重建点互斥（照 setFanConfig :83 先例）。
        policy.thermal = merged
        persistPolicyLocked(events: &events)
        events.append(LogEvent(
            category: .control, level: .info,
            message: "热暂停配置已更新：≥"
                + String(format: "%.1f", Double(merged.pauseCentiC) / 100)
                + "°C 暂停 / 滞回 "
                + String(format: "%.1f", Double(merged.hysteresisCentiC) / 100)
                + "°C（下一 tick 守卫即按新值判定）"
        ))
        return buildStatusLocked()
    }
}

// MARK: - 0.23.30 macOS 27 充电热保护（限充域通道热钳）
extension DaemonCore {
    /// 热钳推进 + 有效域上限。调用点全部在 27 门内、mode active 前提下；
    /// 同一拍多次调用输入相同则幂等（边沿只在第一次出现）。边沿留痕。
    @discardableResult
    func topoffThermalAdvanceLocked(
        base: Int, percent: Int, temperatureC: Double, externalConnected: Bool,
        events: inout [LogEvent]
    ) -> (limit: Int, edge: TopoffThermalGuard.Edge?, reassert: Bool) {
        let decision = TopoffThermalGuard.tick(
            state: thermalClamp, target: base, percent: percent,
            temperatureC: temperatureC, externalConnected: externalConnected,
            policy: policy.thermal ?? .default)
        thermalClamp = decision.state
        // 边沿：persistLog（验收 grep 面）+ LogEvent（0.20.1 可观测纪律——LogEvent
        // 内存环随进程消失，持久轨迹直写 daemon.log；同款先例 = 维护充满/校准共存
        // 边沿留痕）。文案前缀「热钳进入（27）：」「热钳退出（27）：」为验收 grep 面，
        // 一字不改。
        if let edge = decision.edge {
            let policyNow = policy.thermal ?? .default
            let pauseC = Double(policyNow.pauseCentiC) / 100
            let resumeC = pauseC - Double(policyNow.hysteresisCentiC) / 100
            let message: String
            switch edge {
            case .enter(let clamp):
                message = "热钳进入（27）：电池 "
                    + String(format: "%.1f", temperatureC) + "°C ≥ "
                    + String(format: "%.1f", pauseC) + "°C——域上限 \(base)% → 钳到当前电量 \(clamp)%（限充域通道；agent 分钟级跟随），冷却至 < "
                    + String(format: "%.1f", resumeC) + "°C 后恢复"
            case .exit:
                message = "热钳退出（27）：电池 "
                    + String(format: "%.1f", temperatureC) + "°C < "
                    + String(format: "%.1f", resumeC) + "°C——域上限恢复目标 \(base)%"
            }
            Self.persistLog(message)
            events.append(LogEvent(category: .control, level: .info, message: message))
        }
        return (decision.limit, decision.edge, decision.reassert)
    }

    /// 热钳感知的域写（校准恢复 / 中止 / 取消臂与 chargeFull 边沿共用）：写 limit；
    /// 钳在位时同步 channelTick 幂等分支的同款簿记（violationTicks 清零、activeTarget = limit），
    /// 使同拍 / 下拍的汇聚路由不对同一目标二次写。
    @discardableResult
    func topoffWriteThermalAwareLocked(
        limit: Int, now: Date, events: inout [LogEvent]
    ) -> Bool {
        if thermalClamp.active {
            topoffState.violationTicks = 0
            topoffState.activeTarget = limit
        }
        return topoffExecuteWriteLocked(limit: limit, now: now, events: &events)
    }
}

/// setThermal 拒绝（message = 用户可读文案；XPC errorReply 原文透传，App 上屏；
/// 形态照 FanSetError）。
enum ThermalSetError: Error, Equatable, Sendable, CustomStringConvertible {
    /// 参数越界（validated 整包 nil——不落半合法策略）。
    case invalidParameters

    public var message: String {
        switch self {
        case .invalidParameters: return "热暂停参数越界（暂停阈值 35-45°C，滞回 1-8°C）"
        }
    }

    public var description: String { message }
}
