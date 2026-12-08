import Foundation

// MARK: - MaintenanceFullCharge 判定纯函数（0.23.26 维护充满感知修正）
//
// 自 MaintenanceFullCharge.swift「判定纯函数」段原样迁出（主文件回到 400 行纪律内；
// 同模块 extension——调用点与 CellarCoreCheck 行为断言零改动）。语义锚（判定次序即
// 契约）见主文件头注「识别两通道」「退让态逐拍证据（三态）」与各函数 doc。

extension MaintenanceFullCharge {
    // MARK: 判定纯函数

    /// 越限阈值 = max(target, 原生地板) + margin。原生地板复用
    /// `Topoff.degradedLimit`（80）定值：target < 80 的机器物理停在 80，不带地板
    /// 会把 80~82 的正常停充顶带误判为越限；margin 复用
    /// `Topoff.violationMarginPercent`（与 isViolationTick 同一常量——勿另立）。
    public static func overLimitThreshold(for target: Int) -> Int {
        max(target, Topoff.degradedLimit) + Topoff.violationMarginPercent
    }

    /// 域签名一致性——既有覆写签名规则（DaemonCore+Topoff.swift 读回臂
    /// `读回 limit != 写入 limit || featureState != 1`）的否定面。
    /// - 外层 nil：读回缺席/读失败/键缺席——证据不足（指纹不推进、退让态维持）；
    /// - writtenLimit nil（重启后尚无写入簿记）：与既有规则同形判不一致（false）
    ///   ——首拍写入簿记后下一读回即转一致。
    public static func domainConsistent(
        readbackLimit: Int?, featureState: Int?, writtenLimit: Int?
    ) -> Bool? {
        guard let readbackLimit, let featureState else { return nil }
        return readbackLimit == writtenLimit && featureState == 1
    }

    /// 单拍行为指纹：`域签名一致 ∧ 外接 ∧ 充电 ∧ percent > 阈值`。
    /// 采样缺席（nil）→ false（同 channelTick 采样缺席拍不推进窗的防误判纪律）。
    public static func fingerprintMatches(
        domainConsistent: Bool?, percent: Int?, externalConnected: Bool?,
        isCharging: Bool?, target: Int
    ) -> Bool {
        guard domainConsistent == true else { return false }
        guard let percent, let externalConnected, let isCharging else { return false }
        return externalConnected && isCharging
            && percent > overLimitThreshold(for: target)
    }

    /// 退让态单拍证据（三态）。
    public enum ExitEvidence: Equatable, Sendable {
        /// override 在位（外接 ∧ 充电 ∧ 越限）——维持退让。
        case overrideObserved
        /// 系统已恢复 / 充满完成 / 域被外部改写——清除证据（连续 N 拍退出）。
        case clear
        /// 无证据（采样缺席 / 电池态 / 上限内充电 / 回落下限内）——维持。
        case absent
    }

    /// 退让态单拍证据判定（判定次序即契约）：域签名不一致（锁存 false ∧ 外接）
    /// → clear；外接 ∧ 充电 → 越限 observed、否则 absent；外接 ∧ 未充电 →
    /// percent ≥ target 清除、否则 absent；未外接 / 采样缺席 → absent。
    public static func exitEvidence(
        domainConsistent: Bool?, percent: Int?, externalConnected: Bool?,
        isCharging: Bool?, target: Int
    ) -> ExitEvidence {
        guard let percent, let externalConnected, let isCharging else {
            return .absent
        }
        guard externalConnected else { return .absent }
        if domainConsistent == false { return .clear }
        if isCharging {
            return percent > overLimitThreshold(for: target) ? .overrideObserved : .absent
        }
        return percent >= target ? .clear : .absent
    }
}
