/// 风扇模式键（FnMd）取值判读（0.23.28 第二批）。
///
/// 值域事实（docs/SMC-NOTES.md §11.3 与 §8 实测；2026-12-26 本机复核）：
/// - `0x00` 系统自动；`0x01` 手动解锁——**daemon 进入 boost 的唯一写入值**（回读一致才算进入）；
/// - `0x03` GA 固件的**风扇停转态**（低温静息签名 Md=3 / Tg=0 / Ac=0）——系统态，非残留；
/// - `0x00` 与 `0x03` 均拒绝 Tg 直写，`0x01` 唯一可写。
/// 因此「崩溃残留」⟺ `0x01`；其余值都不是本 daemon 写的。
public enum FanModeVerdict: Equatable, Sendable {
    case systemAuto
    case forcedByPolicy
    case systemRest
    case unknown(UInt8)
}

public enum FanModeValue {
    public static let auto: UInt8 = 0x00
    public static let forced: UInt8 = 0x01
    public static let systemRest: UInt8 = 0x03

    public static func verdict(md: UInt8) -> FanModeVerdict {
        switch md {
        case auto: return .systemAuto
        case forced: return .forcedByPolicy
        case systemRest: return .systemRest
        default: return .unknown(md)
        }
    }

    /// 残留需还原 ⟺ daemon 写入的解锁值滞留。
    public static func residueNeedsRestore(md: UInt8) -> Bool {
        verdict(md: md) == .forcedByPolicy
    }
}
