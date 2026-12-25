/// 探测结论三态（0.23.27 第一批 P2-7）。nil/键名承载不了「没探成」——
/// 传输类故障被当成机型事实，是 daemon sticky 误判的根因。
public enum CpuSkinProbeOutcome: Equatable, Sendable {
    /// 命中候选键（该键满足 flt/4B/值域门）。
    case found(key: String)
    /// 四候选键全部**确定**不中（缺席 / 类型或尺寸不符 / 值域门外）——机型事实。
    case notSupported
    /// 存在传输类失败（任一候选键的 keyInfo / read 抛非键域错误）——本次没有结论。
    case inconclusive
}

/// CPU 表面温度传感器（0.18 M2 T5 D-5b 共享化）：Ts 探测与 flt 读值的单一真相
/// ——daemon（DaemonCore+Fan.ensureCpuSkinProbeLocked / fanTickLocked）与 App 层
/// （CpuFanMonitor）共用同一实现，杜绝两处漂移（方案 R-4：双实例探测结果不一致
/// 的影响面收敛为各自独立判断，序列/值域门完全同源）。纯只读（方案 §3 红线 6：
/// App 层零写键）。
public struct CpuSkinSensor {
    /// 探测候选键序列（顺序试探；真机实测 Ts0C/D/E/P 有效且 dataType 为 "flt "
    /// 尾随空格——trim 后比对，照 probeFanFacts trim== 先例）。
    public static let candidateKeys = ["Ts0C", "Ts0D", "Ts0E", "Ts0P"]

    private init() {}

    /// 探测：顺序试探候选键，首个满足「keyInfo type **trim 后** == "flt" ∧
    /// size == 4 ∧ 读值 ∈ 10...90°C 合理域」的键名；全不命中 → nil。
    ///
    /// 0.23.27 第一批 P2-7 起为 `probeOutcome(connection:)` 的薄包装（App 侧
    /// CpuFanMonitor 缓存语义不变：不支持与不确定同为 nil——「没探成」不冒充
    /// 机型事实）。sticky 收口语义由调用方持有（daemon =
    /// FanRuntimeState.cpuSkin，App 侧 = CpuFanMonitor 探测缓存）。
    public static func probe(connection: SMCClient) -> String? {
        if case .found(let key) = probeOutcome(connection: connection) { return key }
        return nil     // App 侧缓存语义不变：不支持与不确定同为 nil
    }

    /// 三态探测（0.23.27 第一批 P2-7）：顺序试探候选键，分类口径**只有一条**——
    /// 抛出的错误经 `FanGuard.isKeyDomainError`（keyNotFound / invalidKey）判为
    /// 键域 → 确定不中（试下一候选）；其余（transportFailure / unexpectedResult /
    /// malformedReply / serviceNotFound …）→ 不确定、立即短路（不再继续打 SMC——
    /// 探测在主锁内的 status 组装路径上执行）。传输层成功返回后的判定（类型、
    /// 尺寸、解码、值域）沿用既有「该键跳过」语义——本批不扩大。
    public static func probeOutcome(connection: SMCClient) -> CpuSkinProbeOutcome {
        for key in candidateKeys {
            let info: SMCKeyInfo
            do {
                info = try connection.keyInfo(key)
            } catch {
                if FanGuard.isKeyDomainError(error) { continue }   // 键缺席 = 确定不中，试下一候选
                return .inconclusive                               // 传输类：不结论、短路
            }
            guard info.type.trimmingCharacters(in: .whitespaces) == "flt", info.size == 4 else { continue }
            let bytes: [UInt8]
            do {
                bytes = try connection.read(key)
            } catch {
                if FanGuard.isKeyDomainError(error) { continue }
                return .inconclusive
            }
            // 传输层成功返回后的不中（解码 nil / 非有限 / 值域外）一律视为确定不中——沿用既有语义。
            guard let valueC = FanSMC.decodeTemperatureC(bytes),
                  valueC.isFinite, valueC >= 10, valueC <= 90 else { continue }
            return .found(key: key)
        }
        return .notSupported
    }

    /// 读值：flt LE 解码（FanSMC.decodeTemperatureC 同源——Ts 系键与转速键同一
    /// LE 打包定版），返回摄氏度。
    ///
    /// ⚠️ 单位约定（工单定）：**°C（Double）**——Ts flt 原始值即 °C，不做 ×100
    /// 厘度换算：daemon tick 阈值比较与 App 层显示均为 °C 口径（与
    /// BatterySnapshot.temperatureC 同单位），厘度徒增两端换算面。
    /// nil = 键缺席 / 传输故障 / 字节数 ≠4（非抛——观察面降级由 nil 语义承载，
    /// 不做格式猜测）。
    public static func read(connection: SMCClient, key: String) -> Double? {
        guard let bytes = try? connection.read(key),
              let valueC = FanSMC.decodeTemperatureC(bytes) else { return nil }
        return Double(valueC)
    }
}
