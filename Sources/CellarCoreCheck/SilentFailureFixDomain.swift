// CellarCoreCheck —— 0.23.27-alpha 深审第一批静默失效修复批场景域（P1-1 + P2-5/6/7/8/11）：
// 风扇三字段持久化回流保真 / 载入四态分流 / 非有限转速收口 / 探测三态 sticky / facts
// 时机纯函数化 / 持久化失败可见化 / 场景地板——直测 + 源钉（照 WatchdogClockDomain 形态）。

import CellarCore
import Foundation

/// 0.23.27 深审第一批静默失效修复域入口（MainEntry 调用）。
func runSilentFailureFixDomainScenarios() throws {
    let repoRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()   // Sources/CellarCoreCheck
        .deletingLastPathComponent()   // Sources
        .deletingLastPathComponent()   // 仓库根
    func source(_ relativePath: String) -> String {
        let url = repoRoot.appendingPathComponent(relativePath)
        guard let data = try? Data(contentsOf: url),
              let text = String(data: data, encoding: .utf8) else {
            check(false, "静默修-策略-5", "源文件读取失败：\(relativePath)（结构钉面依赖仓库布局）")
            return ""
        }
        return text
    }
    // 临时目录 PolicyStore（ThermalPolicyDomain F-1 先例——daemon 为 executable 不可
    // import，逻辑层以 PolicyStore + 临时目录模拟持久化回流形态）。
    func makeTempPolicyStore(_ tag: String) throws -> (store: PolicyStore, url: URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("cellar-silentfix-\(tag)-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return (PolicyStore(url: directory.appendingPathComponent("policy.json")), directory)
    }
    func cleanup(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
    }
    // 载入形态归类：四态 → 字符串（多断言可组合；.loaded 的载荷另行 case 提取）。
    func outcomeKind(_ store: PolicyStore) -> String {
        switch store.loadOutcome() {
        case .loaded: return "loaded"
        case .missing: return "missing"
        case .unreadable: return "unreadable"
        case .invalid: return "invalid"
        }
    }

    // 静默修-策略-1（P1-1）：save → load 持久化回流三字段保真——cpuSkin 源策略
    //（source .cpuSkin / 6200 / 500，其余 7 字段取非默认）。0.23.27 第一批 P1-1：
    // 此前漏传三实参，默认参 = battery/5500/400，daemon 重启静默退回电池温控并回写落盘。
    do {
        let originalFan = FanPolicy(
            enabled: true, strategy: .twoStage,
            thresholdCentiC: 4200, releaseHysteresisCentiC: 300,
            speedPercent: 70, stage2Percent: 85, stage2RiseCentiC: 350,
            temperatureSource: .cpuSkin, cpuSkinThresholdCentiC: 6200, cpuSkinHysteresisCentiC: 500)
        let original = DaemonPolicy(
            mode: "active", upperLimit: 75, hysteresis: 3,
            autoDischargeEnabled: true, fan: originalFan)
        let (store, dir) = try makeTempPolicyStore("p1")
        defer { cleanup(dir) }
        try store.save(original)
        if let loaded = store.load(), let fan = loaded.fan {
            check(fan.temperatureSource == .cpuSkin && fan.cpuSkinThresholdCentiC == 6200
                      && fan.cpuSkinHysteresisCentiC == 500,
                  "静默修-策略-1", "三字段逐项保真（cpuSkin / 6200 / 500 不被默认参替换）")
            check(fan == originalFan && loaded == original,
                  "静默修-策略-1", "FanPolicy 十字段 + DaemonPolicy 整包往返保真（既有 7 字段零回归）")
        } else {
            check(false, "静默修-策略-1", "save → load 往返失败（load 返回 nil 或 fan 缺失）")
        }
    }

    // 静默修-策略-2（P1-1）：手写 JSON（App 写盘形态——FanPolicy encode 全键恒写，
    // 含三新键）→ load() 三字段保真（不走 save 的第二种回流形态）。
    do {
        let json = "{\"mode\":\"active\",\"upperLimit\":72,\"hysteresis\":4,\"autoDischargeEnabled\":true,\"fan\":{\"enabled\":true,\"strategy\":\"constantSpeed\",\"thresholdCentiC\":4200,\"releaseHysteresisCentiC\":300,\"speedPercent\":70,\"stage2Percent\":90,\"stage2RiseCentiC\":300,\"temperatureSource\":\"cpuSkin\",\"cpuSkinThresholdCentiC\":6200,\"cpuSkinHysteresisCentiC\":500}}"
        let (store, dir) = try makeTempPolicyStore("p2")
        defer { cleanup(dir) }
        try json.data(using: .utf8)!.write(to: store.url)
        let fan = store.load()?.fan
        check(fan?.temperatureSource == .cpuSkin && fan?.cpuSkinThresholdCentiC == 6200
                  && fan?.cpuSkinHysteresisCentiC == 500,
              "静默修-策略-2", "手写 JSON（App 写盘形态）三键经 load() 保真（cpuSkin/6200/500）")
    }

    // 静默修-策略-3（P1-1）：旧 JSON（无三键）→ load() 落默认 battery/5500/400
    //（升级兼容不回归——手写 decode decodeIfPresent 默认值路径）。
    do {
        let json = "{\"mode\":\"active\",\"upperLimit\":80,\"hysteresis\":2,\"fan\":{\"enabled\":false,\"strategy\":\"constantSpeed\",\"thresholdCentiC\":3700,\"releaseHysteresisCentiC\":200,\"speedPercent\":60,\"stage2Percent\":90,\"stage2RiseCentiC\":300}}"
        let (store, dir) = try makeTempPolicyStore("p3")
        defer { cleanup(dir) }
        try json.data(using: .utf8)!.write(to: store.url)
        let fan = store.load()?.fan
        check(fan?.temperatureSource == .battery && fan?.cpuSkinThresholdCentiC == 5500
                  && fan?.cpuSkinHysteresisCentiC == 400,
              "静默修-策略-3", "旧 JSON 缺三键 → 默认 battery/5500/400（升级兼容不回归）")
    }

    // 静默修-策略-4（P1-1）：cpuSkin 阈值越界（9999 > 7000）→ 整包 nil 纪律覆盖
    // 新字段（与既有 7 字段同纪律）。行为差异：此前越界值被静默换成默认 5500。
    do {
        let json = "{\"mode\":\"active\",\"upperLimit\":80,\"hysteresis\":2,\"fan\":{\"enabled\":true,\"strategy\":\"constantSpeed\",\"thresholdCentiC\":3700,\"releaseHysteresisCentiC\":200,\"speedPercent\":60,\"stage2Percent\":90,\"stage2RiseCentiC\":300,\"temperatureSource\":\"cpuSkin\",\"cpuSkinThresholdCentiC\":9999,\"cpuSkinHysteresisCentiC\":500}}"
        let (store, dir) = try makeTempPolicyStore("p4")
        defer { cleanup(dir) }
        try json.data(using: .utf8)!.write(to: store.url)
        check(store.load() == nil && outcomeKind(store) == "invalid",
              "静默修-策略-4", "cpuSkin 阈值越界 9999 → load() == nil ∧ loadOutcome() == .invalid（整包 nil，不落半合法）")
    }

    // 静默修-策略-5（P1-1）：源钉——PolicyStore.load 校验体透传三字段实参
    //（默认参只服务于既有 7 参调用点；持久化回流路径必须传全 10 参——封口）。
    let daemonPolicySrc = source("Sources/CellarCore/Daemon/DaemonPolicy.swift")
    check(daemonPolicySrc.contains("temperatureSource: decodedFan.temperatureSource")
              && daemonPolicySrc.contains("cpuSkinThresholdCentiC: decodedFan.cpuSkinThresholdCentiC")
              && daemonPolicySrc.contains("cpuSkinHysteresisCentiC: decodedFan.cpuSkinHysteresisCentiC"),
          "静默修-策略-5", "PolicyStore.load 校验体透传三字段实参（默认参封口——持久化回流不再丢字段）")

    // 静默修-载入-1（P2-5）：loadOutcome 四态直测——合法 / 不存在 / 路径是目录 /
    // 非 JSON / 值域越界（upperLimit 50 < 60 地板）。
    do {
        let (store, dir) = try makeTempPolicyStore("l1a")
        defer { cleanup(dir) }
        try store.save(DaemonPolicy.default)
        var loadedOK = false
        if case .loaded(let loadedPolicy) = store.loadOutcome() {
            loadedOK = loadedPolicy == DaemonPolicy.default && store.load() == loadedPolicy
        }
        check(loadedOK, "静默修-载入-1", "合法 → .loaded（携带值与 load() 等值——薄包装语义）")
        let (missing, dirM) = try makeTempPolicyStore("l1b")
        defer { cleanup(dirM) }
        check(outcomeKind(missing) == "missing",
              "静默修-载入-1", "文件不存在 → .missing（首次运行属预期——不再与损坏同文案）")
        let (_, dirCaseURL) = try makeTempPolicyStore("l1c")
        defer { cleanup(dirCaseURL) }
        check(outcomeKind(PolicyStore(url: dirCaseURL)) == "unreadable",
              "静默修-载入-1", "路径是目录 → .unreadable（读失败形态，非 missing）")
        let (garbage, dirG) = try makeTempPolicyStore("l1d")
        defer { cleanup(dirG) }
        try "not-json".data(using: .utf8)!.write(to: garbage.url)
        check(outcomeKind(garbage) == "invalid",
              "静默修-载入-1", "非 JSON → .invalid（JSON 解码失败）")
        let (outOfRange, dirO) = try makeTempPolicyStore("l1e")
        defer { cleanup(dirO) }
        try "{\"mode\":\"active\",\"upperLimit\":50,\"hysteresis\":2}".data(using: .utf8)!
            .write(to: outOfRange.url)
        check(outcomeKind(outOfRange) == "invalid",
              "静默修-载入-1", "upperLimit 50（< 60 地板）→ .invalid（强校验拒整包）")
    }

    // 静默修-载入-2（P2-5）：源钉——startup() 用 loadOutcome() 四态分流，「文件在却
    // 载不进」臂 error 级 + 锁内直写 daemon.log；旧合并 info 文案零残留。
    let daemonCoreSrc = source("Sources/cellar-daemon/DaemonCore.swift")
    check(daemonCoreSrc.contains("switch policyStore.loadOutcome()")
              && daemonCoreSrc.contains("case .unreadable(let detail), .invalid(let detail):"),
          "静默修-载入-2", "startup() 载入分流 = loadOutcome() 四态（缺失/不可读/非法三形态不再同文案）")
    if let switchRange = daemonCoreSrc.range(of: "switch policyStore.loadOutcome()"),
       let calibRange = daemonCoreSrc.range(of: "calibrationState = calibrationStateStore.load()"),
       switchRange.lowerBound < calibRange.lowerBound {
        let startupLoadSrc = String(daemonCoreSrc[switchRange.lowerBound..<calibRange.lowerBound])
        check(startupLoadSrc.contains("Self.persistLog("),
              "静默修-载入-2", "载入失败臂锁内直写 daemon.log（照崩溃恢复先例）")
    } else {
        check(false, "静默修-载入-2", "startup 载入段子串边界未找到（结构漂移）")
    }
    check(!daemonCoreSrc.contains("policy.json 缺失或非法，使用默认策略"),
          "静默修-载入-2", "旧合并文案「policy.json 缺失或非法，使用默认策略」零残留")

    // 静默修-转速-1（P2-6）：decodeRPM 非有限位型 → nil（NaN/±Inf——未上电/未填充
    // 键的常见位型按格式不符；消费点 Int(x.rounded()) 对非有限值运行时 trap）。
    check(FanSMC.decodeRPM([0xFF, 0xFF, 0xFF, 0xFF]) == nil
              && FanSMC.decodeRPM([0x00, 0x00, 0x80, 0x7F]) == nil
              && FanSMC.decodeRPM([0x00, 0x00, 0x80, 0xFF]) == nil,
          "静默修-转速-1", "非有限位型 → nil（NaN / +Inf / −Inf 按格式不符）")
    check(FanSMC.decodeRPM(FanSMC.encodeRPM(0)) == 0.0
              && FanSMC.decodeRPM(FanSMC.encodeRPM(1350)) == 1350.0
              && FanSMC.decodeRPM(FanSMC.encodeRPM(-12.5)) == -12.5,
          "静默修-转速-1", "有限值零回归（0 / 1350 / 负值照旧解出——符号语义交调用方）")
    check(FanSMC.decodeTemperatureC([0xFF, 0xFF, 0xFF, 0xFF]) == nil,
          "静默修-转速-1", "decodeTemperatureC 同源生效（NaN → nil）")

    // 静默修-转速-2（P2-6）：DoctorReportGenerator 直测——tgRPM=.nan ∧ tg1RPM=
    // .infinity → 不崩、两处落「读取失败」占位（夹具照 FanDoctorDomain 医生风-2；
    // 修复前此处 Int(x.rounded()) 运行时 trap、进程崩溃）。
    do {
        let inputs = DoctorInputs(
            isRoot: true, smcConnected: true,
            probe: .detected(name: "tahoe", keyNames: ["CHTE"]),
            chargingEnabled: false, chargingError: nil,
            snapshot: nil, snapshotError: nil,
            conflict: ConflictScanResult(exact: [], generic: []),
            fanProbe: FanDoctorProbe(
                keysPresent: ["F0Tg", "F0Md", "F0Ac", "F0Mn", "F0Mx"],
                mdValue: 0, tgRPM: .nan,
                config: FanStatus(enabled: false, strategy: .constantSpeed, state: .off,
                                  targetRPM: nil, currentRPM: nil, thresholdCentiC: 3700,
                                  conflictFlag: false),
                keys1Present: ["F1Tg", "F1Md", "F1Ac", "F1Mn", "F1Mx"],
                md1Value: 0, tg1RPM: .infinity
            )
        )
        let detail = DoctorReportGenerator.generate(inputs).checks.first { $0.name == "风扇控制" }?.detail
        check(detail?.contains("F0Tg 读取失败") == true && detail?.contains("F1Tg 读取失败") == true,
              "静默修-转速-2", "tgRPM=.nan ∧ tg1RPM=.infinity → 不崩、F0/F1Tg 均「读取失败」占位（纵深）")
    }

    // 静默修-转速-3（P2-6）：源钉——六处转换点全部 Int(exactly:)，旧
    // Int(x.rounded()) 形态零残留（DoctorReport 两处同文件——六处转换点落五文件）。
    let conversionFiles = [
        "Sources/CellarUI/StatusLineView.swift",
        "Sources/CellarUI/PowerFlowView.swift",
        "Sources/CellarUI/FanSectionView.swift",
        "Sources/CellarCLI/Commands/StatusCommand.swift",
        "Sources/CellarCore/Diagnostics/DoctorReport.swift",
    ]
    var rpmPinsHold = true
    for path in conversionFiles {
        let text = source(path)
        if text.isEmpty
            || !text.contains("Int(exactly:")
            || text.range(of: "Int\\([A-Za-z0-9_.]*\\.rounded\\(\\)\\)", options: .regularExpression) != nil {
            rpmPinsHold = false
        }
    }
    check(rpmPinsHold, "静默修-转速-3",
          "六处转换点（五文件）Int(exactly:) 全就位，旧 Int(x.rounded()) 形态零残留")

    // 静默修-探测-1..4（P2-7）：probeOutcome 三态矩阵（CheckTransport FIFO mock，照
    // CpuSkinSensorDomain 探-1..5 先例——SMCClient.read 两阶段语义：门 keyInfo + 读
    // 阶段 keyInfo + read）。flt 字节构造 = FanSMC.encodeRPM（同一 LE 打包定版）。
    do {
        func flt(_ value: Float) -> [UInt8] { FanSMC.encodeRPM(value) }
        func client(_ mock: CheckTransport) -> SMCClient { SMCClient(transport: mock) }
        func fourKeyNotFound() -> CheckTransport {
            let mock = CheckTransport()
            for _ in 0..<4 { mock.enqueue(reply(result: 132), for: Spec.keyInfo) }
            return mock
        }
        // 探测-1：门 keyInfo 传输故障（kr=1 → transportFailure）→ .inconclusive 且短路。
        let gateFault = CheckTransport()
        gateFault.enqueue(reply(), kr: 1, for: Spec.keyInfo)
        check(CpuSkinSensor.probeOutcome(connection: client(gateFault)) == .inconclusive
                  && gateFault.inputs.count == 1,
              "静默修-探测-1", "门 keyInfo 传输故障 → .inconclusive 且传输调用恰 1 次（短路，不冒充机型事实）")
        // 探测-2：门过、读阶段 keyInfo 传输故障 → .inconclusive。
        let readFault = CheckTransport()
        readFault.enqueue(reply(dataSize: 4, type: "flt "), for: Spec.keyInfo)
        readFault.enqueue(reply(), kr: 1, for: Spec.keyInfo)
        check(CpuSkinSensor.probeOutcome(connection: client(readFault)) == .inconclusive,
              "静默修-探测-2", "门过、读阶段 keyInfo 传输故障（kr=1）→ .inconclusive（读阶段同口径）")
        // 探测-3：keyNotFound ×4（result 132）→ .notSupported 恰 4 次调用；probe 包装仍 nil。
        let fourMiss = fourKeyNotFound()
        check(CpuSkinSensor.probeOutcome(connection: client(fourMiss)) == .notSupported
                  && fourMiss.inputs.count == 4,
              "静默修-探测-3", "四候选键 keyNotFound → .notSupported（机型事实，传输调用恰 4 次）")
        check(CpuSkinSensor.probe(connection: client(fourKeyNotFound())) == nil,
              "静默修-探测-3", "probe 包装语义不变：notSupported → nil（App 侧缓存语义不变）")
        // 探测-4：命中 / 类型不符推进 / 值域外推进。
        func hitTs0C() -> CheckTransport {
            let mock = CheckTransport()
            mock.enqueue(reply(dataSize: 4, type: "flt "), for: Spec.keyInfo)   // Ts0C 门 keyInfo
            mock.enqueue(reply(dataSize: 4, type: "flt "), for: Spec.keyInfo)   // Ts0C 读阶段 keyInfo
            mock.enqueue(reply(bytes: flt(36.5)), for: Spec.read)
            return mock
        }
        check(CpuSkinSensor.probeOutcome(connection: client(hitTs0C())) == .found(key: "Ts0C")
                  && CpuSkinSensor.probe(connection: client(hitTs0C())) == "Ts0C",
              "静默修-探测-4", "命中 → .found(\"Ts0C\")，probe 包装同值")
        let wrongType = CheckTransport()
        wrongType.enqueue(reply(dataSize: 4, type: "ui32"), for: Spec.keyInfo)   // Ts0C 门：非 flt
        wrongType.enqueue(reply(dataSize: 4, type: "flt "), for: Spec.keyInfo)   // Ts0D 门
        wrongType.enqueue(reply(dataSize: 4, type: "flt "), for: Spec.keyInfo)   // Ts0D 读阶段
        wrongType.enqueue(reply(bytes: flt(41.2)), for: Spec.read)
        check(CpuSkinSensor.probeOutcome(connection: client(wrongType)) == .found(key: "Ts0D"),
              "静默修-探测-4", "首键类型不符 → 确定不中、推进次键 .found(\"Ts0D\")")
        let outOfRange = CheckTransport()
        outOfRange.enqueue(reply(dataSize: 4, type: "flt "), for: Spec.keyInfo)   // Ts0C 门
        outOfRange.enqueue(reply(dataSize: 4, type: "flt "), for: Spec.keyInfo)   // Ts0C 读阶段
        outOfRange.enqueue(reply(bytes: flt(9.5)), for: Spec.read)                // 值 9.5 < 10
        outOfRange.enqueue(reply(dataSize: 4, type: "flt "), for: Spec.keyInfo)   // Ts0D 门
        outOfRange.enqueue(reply(dataSize: 4, type: "flt "), for: Spec.keyInfo)   // Ts0D 读阶段
        outOfRange.enqueue(reply(bytes: flt(45.0)), for: Spec.read)
        check(CpuSkinSensor.probeOutcome(connection: client(outOfRange)) == .found(key: "Ts0D"),
              "静默修-探测-4", "首键值域外（确定不中）→ 推进次键命中")
    }

    // 静默修-探测-5..8（P2-7）：CpuSkinProbeState sticky 收口纯值直测。
    do {
        // 探测-5：notSupported → false + falseGeneration 记代际；found → true + key。
        var falseState = FanGuard.CpuSkinProbeState()
        falseState.advance(.notSupported, generation: 7)
        check(falseState.supported == false && falseState.falseGeneration == 7 && falseState.key == nil,
              "静默修-探测-5", ".notSupported → false 且 falseGeneration == 7（供换代复核）")
        var trueState = FanGuard.CpuSkinProbeState()
        trueState.advance(.found(key: "Ts0C"), generation: 7)
        check(trueState.supported == true && trueState.key == "Ts0C" && trueState.falseGeneration == -1,
              "静默修-探测-5", ".found → true + key（falseGeneration 不动）")
        // 探测-6：inconclusive ×2 仍未决计数 2；×3 达限结论 false（bounded）。
        var pending = FanGuard.CpuSkinProbeState()
        pending.advance(.inconclusive, generation: 3)
        pending.advance(.inconclusive, generation: 3)
        check(pending.supported == nil && pending.inconclusiveCount == 2,
              "静默修-探测-6", "inconclusive ×2 → 仍未决（nil）、计数 2（不提前下结论）")
        pending.advance(.inconclusive, generation: 3)
        check(pending.supported == false && pending.falseGeneration == 3 && pending.inconclusiveCount == 0,
              "静默修-探测-6", "inconclusive ×3 达限 → false（有界——防传输故障期无限重探）")
        // 探测-7：瞬态不污染——×2 后 found → true 且计数清零。
        var recovered = FanGuard.CpuSkinProbeState()
        recovered.advance(.inconclusive, generation: 3)
        recovered.advance(.inconclusive, generation: 3)
        recovered.advance(.found(key: "Ts0D"), generation: 3)
        check(recovered.supported == true && recovered.key == "Ts0D" && recovered.inconclusiveCount == 0,
              "静默修-探测-7", "inconclusive ×2 后 found → true 且计数清零（瞬态不污染结论）")
        // 探测-8：同代复核零副作用；换代复核 false 一次；true 恒 sticky。
        var falseOnce = FanGuard.CpuSkinProbeState()
        falseOnce.advance(.notSupported, generation: 5)
        check(falseOnce.revalidateAfterClientRebuild(generation: 5) == false && falseOnce.supported == false,
              "静默修-探测-8", "同代复核 → false 零副作用（结论保持）")
        check(falseOnce.revalidateAfterClientRebuild(generation: 6) == true
                  && falseOnce.supported == nil && falseOnce.key == nil
                  && falseOnce.inconclusiveCount == 0,
              "静默修-探测-8", "换代（g+1）→ 复核重置：supported 回 nil（下轮重探）")
        check(falseOnce.revalidateAfterClientRebuild(generation: 6) == false,
              "静默修-探测-8", "重置后同代再复核 → false（nil 结论无 false 可复核）")
        var stillTrue = FanGuard.CpuSkinProbeState()
        stillTrue.advance(.found(key: "Ts0C"), generation: 5)
        check(stillTrue.revalidateAfterClientRebuild(generation: 6) == false
                  && stillTrue.supported == true && stillTrue.key == "Ts0C",
              "静默修-探测-8", "结论为 true 时换代 → 零副作用（true 恒 sticky——B7 只放宽 false）")
    }

    // 静默修-探测-9（P2-7）：源钉——ensureCpuSkinProbeLocked 三态接线（probeOutcome
    // + 换代复核）；daemon 全目录旧 probe(connection:) 调用零残留。
    let fanSwiftSrc = source("Sources/cellar-daemon/DaemonCore+Fan.swift")
    if let funcRange = fanSwiftSrc.range(of: "func ensureCpuSkinProbeLocked"),
       let markRange = fanSwiftSrc.range(of: "// MARK: - setFan XPC"),
       funcRange.lowerBound < markRange.lowerBound {
        let ensureSrc = String(fanSwiftSrc[funcRange.lowerBound..<markRange.lowerBound])
        check(ensureSrc.contains("CpuSkinSensor.probeOutcome(connection: client)")
                  && ensureSrc.contains("revalidateAfterClientRebuild(generation: fanState.clientGeneration)"),
              "静默修-探测-9", "ensureCpuSkinProbeLocked = 三态探测 + 客户端换代复核（传输故障不再 sticky 误判机型）")
    } else {
        check(false, "静默修-探测-9", "ensureCpuSkinProbeLocked 子串边界未找到（结构漂移）")
    }
    do {
        let daemonDir = repoRoot.appendingPathComponent("Sources/cellar-daemon")
        let daemonFiles = (try? FileManager.default.contentsOfDirectory(
            at: daemonDir, includingPropertiesForKeys: nil))?
            .filter { $0.pathExtension == "swift" } ?? []
        let probeResidue = daemonFiles.isEmpty || daemonFiles.contains { file in
            (try? String(contentsOf: file, encoding: .utf8))?.contains("CpuSkinSensor.probe(connection:") == true
        }
        check(!probeResidue,
              "静默修-探测-9", "daemon 全目录 CpuSkinSensor.probe(connection: 零残留（三态接线封口）")
    }

    // 静默修-facts-1（P2-8）：shouldProbeFacts 四格矩阵——unavailable 恒 false
    //（修复前形态为 true：恒非 boost → 每 10s 重探）；其余沿用既有语义原样。
    check(FanGuard.shouldProbeFacts(capability: .unavailable, boostActive: false, factsProbeGeneration: -1, clientGeneration: 0) == false,
          "静默修-facts-1", "(unavailable, !boost) → false（修复前形态为 true——每 10s 重探）")
    check(FanGuard.shouldProbeFacts(capability: .unverified, boostActive: false, factsProbeGeneration: 0, clientGeneration: 0) == true,
          "静默修-facts-1", "(unverified, !boost, 同代) → true（非 boost 期每 tick 重探，既有语义）")
    check(FanGuard.shouldProbeFacts(capability: .verified, boostActive: true, factsProbeGeneration: 0, clientGeneration: 0) == false,
          "静默修-facts-1", "(verified, boost, 同代) → false（boost 期用缓存，既有语义）")
    check(FanGuard.shouldProbeFacts(capability: .verified, boostActive: true, factsProbeGeneration: 0, clientGeneration: 1) == true,
          "静默修-facts-1", "(verified, boost, 异代) → true（SMC 客户端换代失效重探，既有语义）")

    // 静默修-facts-2（P2-8）：源钉——tick step 3 探测时机改调纯函数
    // FanGuard.shouldProbeFacts(...)，旧内联条件零残留（不可用的扇不再每 10s 重探）。
    check(fanSwiftSrc.contains("FanGuard.shouldProbeFacts("),
          "静默修-facts-2", "step 3 探测时机 = FanGuard.shouldProbeFacts(...)（纯函数可直测）")
    check(!fanSwiftSrc.contains("factsProbeGeneration != fanState.clientGeneration"),
          "静默修-facts-2", "旧内联条件 factsProbeGeneration != fanState.clientGeneration 零残留")

    // 静默修-持久化-1（P2-9）：源钉——persistPolicyLocked catch 臂补文件通道 + 后果
    // 明示（取材收紧到函数体：func persistPolicyLocked 至下一函数 buildStatusLocked）。
    if let funcRange = daemonCoreSrc.range(of: "func persistPolicyLocked"),
       let nextRange = daemonCoreSrc.range(of: "func buildStatusLocked"), funcRange.lowerBound < nextRange.lowerBound {
        let persistSrc = String(daemonCoreSrc[funcRange.lowerBound..<nextRange.lowerBound])
        check(persistSrc.contains("Self.persistLog(") && persistSrc.contains("守护进程重启后将回落到磁盘旧值"),
              "静默修-持久化-1", "persistPolicyLocked 失败臂落 daemon.log + 后果明示（内存生效、重启回落旧值）")
    } else {
        check(false, "静默修-持久化-1", "persistPolicyLocked / buildStatusLocked 子串边界未找到（结构漂移）")
    }

    // 静默修-地板-1（P2-11）：verdictExitCode 矩阵——先地板后失败数（低于地板
    // 无论失败数几何一律 2；地板命中时失败数照常分级 0/1）。
    let floor = Main.scenarioCountFloor
    check(Main.verdictExitCode(failures: 0, scenarioCount: floor) == 0
              && Main.verdictExitCode(failures: 1, scenarioCount: floor) == 1,
          "静默修-地板-1", "(0, N) → 0；(1, N) → 1（地板命中时按失败数分级）")
    check(Main.verdictExitCode(failures: 0, scenarioCount: floor - 1) == 2
              && Main.verdictExitCode(failures: 5, scenarioCount: floor - 1) == 2,
          "静默修-地板-1", "(0, N−1) → 2；(5, N−1) → 2（低于地板无论失败数几何一律 2）")

    // 静默修-地板-2（P2-11）：地板常量 > 1000（防误填 / 误置 0 使防线失效）；
    // 源钉——总结段调用 verdictExitCode（旧「仅按失败数判绿」形态零残留）。
    check(Main.scenarioCountFloor > 1000,
          "静默修-地板-2", "地板常量 > 1000（0.23.26 基线 1067 + 本批增量，防误置 0/负值失效）")
    let mainEntrySrc = source("Sources/CellarCoreCheck/MainEntry.swift")
    check(mainEntrySrc.contains("Self.verdictExitCode(failures:")
              && mainEntrySrc.contains("exitCode == 2"),
          "静默修-地板-2", "总结段 = verdictExitCode 判定（地板文案 + exit(exitCode)）")
}
