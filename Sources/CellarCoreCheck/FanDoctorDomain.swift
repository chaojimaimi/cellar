// CellarCoreCheck —— Phase 5 v1.1 风扇 doctor 检查项场景域（方案 §8 CLI 段 /
// §11 验收可见化；与 FanDomain.swift 同域拆分——DoctorExtendedDomain 先例，
// 使 FanDomain.swift 保持在 800 行硬上限内）
//
import CellarCore
import Foundation

// MARK: - ⑦ doctor 风扇检查项（方案 §8 CLI 段 / §11 验收可见化；5 场景）
func runFanDoctorScenarios() {
    // 医生风-1：fanProbe 缺省 → 检查不渲染（既有到十二项断言零回归）。
    do {
        let inputs = DoctorInputs(
            isRoot: true, smcConnected: true,
            probe: .detected(name: "tahoe", keyNames: ["CHTE"]),
            chargingEnabled: false, chargingError: nil,
            snapshot: nil, snapshotError: nil,
            conflict: ConflictScanResult(exact: [], generic: [])
        )
        let report = DoctorReportGenerator.generate(inputs)
        check(!report.checks.contains { $0.name == "风扇控制" }, "医生风-1", "fanProbe 缺省 → 不渲染（条件渲染兼容）")
    }
    // 医生风-2：键全在位 + F0Md=0（系统自动）→ PASS。
    do {
        let inputs = DoctorInputs(
            isRoot: true, smcConnected: true,
            probe: .detected(name: "tahoe", keyNames: ["CHTE"]),
            chargingEnabled: false, chargingError: nil,
            snapshot: nil, snapshotError: nil,
            conflict: ConflictScanResult(exact: [], generic: []),
            fanProbe: FanDoctorProbe(
                keysPresent: ["F0Tg", "F0Md", "F0Ac", "F0Mn", "F0Mx"],
                mdValue: 0, tgRPM: 1350,
                config: FanStatus(
                    enabled: false, strategy: .constantSpeed, state: .off,
                    targetRPM: nil, currentRPM: nil, thresholdCentiC: 3700, conflictFlag: false
                )
            )
        )
        let report = DoctorReportGenerator.generate(inputs)
        let checkItem = report.checks.first { $0.name == "风扇控制" }
        check(checkItem?.status == .pass && checkItem?.detail.contains("F0Md=0") == true,
              "医生风-2", "键在位 + F0Md=0 → PASS（现态可见化：Tg≈1350rpm）")
    }
    // 医生风-3：F0Md=1（daemon 写入的解锁值——疑似残留）→ WARN（异常现态可见化——
    // §6.5 残留窗口收口佐证；0.23.28 审核修订：残留检查对 0x01 仍写 0，「可重启清理」指引保留）。
    do {
        let inputs = DoctorInputs(
            isRoot: true, smcConnected: true,
            probe: .detected(name: "tahoe", keyNames: ["CHTE"]),
            chargingEnabled: false, chargingError: nil,
            snapshot: nil, snapshotError: nil,
            conflict: ConflictScanResult(exact: [], generic: []),
            fanProbe: FanDoctorProbe(
                keysPresent: ["F0Tg", "F0Md", "F0Ac", "F0Mn", "F0Mx"],
                mdValue: 1, tgRPM: 3350, config: nil
            )
        )
        let report = DoctorReportGenerator.generate(inputs)
        let checkItem = report.checks.first { $0.name == "风扇控制" }
        check(checkItem?.status == .warn && checkItem?.detail.contains("F0Md=1") == true
                  && checkItem?.detail.contains("疑似残留") == true
                  && checkItem?.detail.contains("可重启清理") == true,
              "医生风-3", "F0Md=1（daemon 写入的解锁值——疑似残留）→ WARN，且保留「可重启清理」指引（残留检查对 0x01 仍写 0）")
    }
    // 医生风-4：核心键缺失 → INFO（本机不支持属预期，非健康失败）。
    do {
        let inputs = DoctorInputs(
            isRoot: true, smcConnected: true,
            probe: .detected(name: "tahoe", keyNames: ["CHTE"]),
            chargingEnabled: false, chargingError: nil,
            snapshot: nil, snapshotError: nil,
            conflict: ConflictScanResult(exact: [], generic: []),
            fanProbe: FanDoctorProbe(keysPresent: ["F0Mn"], mdValue: nil, tgRPM: nil, config: nil)
        )
        let report = DoctorReportGenerator.generate(inputs)
        let checkItem = report.checks.first { $0.name == "风扇控制" }
        check(checkItem?.status == .info, "医生风-4", "F0Tg/F0Md 缺失 → INFO（无风扇控制键 = 不支持，不抬退出码）")
    }
    // 医生风-5（P3-6）：风扇配置开启（enabled）时的 F0Md=1 是合法介入态（boost
    // 两步写的第一步行进中）——降级 INFO 措辞，避免硬件验收并发项（§11 项 2/6）
    // 误报 WARN；关闭/无配置态才按残留嫌疑 WARN。
    do {
        let inputs = DoctorInputs(
            isRoot: true, smcConnected: true,
            probe: .detected(name: "tahoe", keyNames: ["CHTE"]),
            chargingEnabled: false, chargingError: nil,
            snapshot: nil, snapshotError: nil,
            conflict: ConflictScanResult(exact: [], generic: []),
            fanProbe: FanDoctorProbe(
                keysPresent: ["F0Tg", "F0Md", "F0Ac", "F0Mn", "F0Mx"],
                mdValue: 1, tgRPM: 3350,
                config: FanStatus(
                    enabled: true, strategy: .constantSpeed, state: .boost,
                    targetRPM: 3350, currentRPM: 3300, thresholdCentiC: 3700, conflictFlag: false
                )
            )
        )
        let report = DoctorReportGenerator.generate(inputs)
        let checkItem = report.checks.first { $0.name == "风扇控制" }
        check(checkItem?.status == .info && checkItem?.detail.contains("策略介入中") == true,
              "医生风-5", "配置开启 + F0Md=1 → INFO（合法介入态，非残留）")
    }
    // 医生风-6（0.23.28 第二批 Md=3）：停转态 + 配置开启 → PASS「系统停转态——低温静息」，
    // 不再被误标「策略介入中」（Md=3 是 GA 固件风扇停转态，非 daemon 介入）。
    do {
        let inputs = DoctorInputs(
            isRoot: true, smcConnected: true,
            probe: .detected(name: "tahoe", keyNames: ["CHTE"]),
            chargingEnabled: false, chargingError: nil,
            snapshot: nil, snapshotError: nil,
            conflict: ConflictScanResult(exact: [], generic: []),
            fanProbe: FanDoctorProbe(
                keysPresent: ["F0Tg", "F0Md", "F0Ac", "F0Mn", "F0Mx"],
                mdValue: 3, tgRPM: 0,
                config: FanStatus(
                    enabled: true, strategy: .constantSpeed, state: .off,
                    targetRPM: nil, currentRPM: nil, thresholdCentiC: 3700, conflictFlag: false
                )
            )
        )
        let report = DoctorReportGenerator.generate(inputs)
        let checkItem = report.checks.first { $0.name == "风扇控制" }
        check(checkItem?.status == .pass && checkItem?.detail.contains("系统停转态") == true
                  && checkItem?.detail.contains("策略介入中") == false,
              "医生风-6", "配置开启 + F0Md=3 → PASS（系统停转态——低温静息，不误标策略介入中）")
    }
    // 医生风-7（0.23.28 第二批 Md=3）：停转态 + 无配置 → PASS（修复前为 WARN「疑似残留」）。
    do {
        let inputs = DoctorInputs(
            isRoot: true, smcConnected: true,
            probe: .detected(name: "tahoe", keyNames: ["CHTE"]),
            chargingEnabled: false, chargingError: nil,
            snapshot: nil, snapshotError: nil,
            conflict: ConflictScanResult(exact: [], generic: []),
            fanProbe: FanDoctorProbe(
                keysPresent: ["F0Tg", "F0Md", "F0Ac", "F0Mn", "F0Mx"],
                mdValue: 3, tgRPM: 0, config: nil
            )
        )
        let report = DoctorReportGenerator.generate(inputs)
        let checkItem = report.checks.first { $0.name == "风扇控制" }
        check(checkItem?.status == .pass && checkItem?.detail.contains("疑似残留") == false,
              "医生风-7", "无配置 + F0Md=3 → PASS（修复前 WARN 疑似残留——系统态不再误报）")
    }
    // 医生风-8（0.23.28 第二批 Md=3）：其它非 0 值（2）→ 仍 WARN（显式化不变），但不再承诺
    // 「可重启清理」（审核修订：残留检查对未知值不写 0——指引须与行为一致）。
    do {
        let inputs = DoctorInputs(
            isRoot: true, smcConnected: true,
            probe: .detected(name: "tahoe", keyNames: ["CHTE"]),
            chargingEnabled: false, chargingError: nil,
            snapshot: nil, snapshotError: nil,
            conflict: ConflictScanResult(exact: [], generic: []),
            fanProbe: FanDoctorProbe(
                keysPresent: ["F0Tg", "F0Md", "F0Ac", "F0Mn", "F0Mx"],
                mdValue: 2, tgRPM: 0, config: nil
            )
        )
        let report = DoctorReportGenerator.generate(inputs)
        let checkItem = report.checks.first { $0.name == "风扇控制" }
        check(checkItem?.status == .warn && checkItem?.detail.contains("F0Md=2") == true
                  && checkItem?.detail.contains("可重启清理") == false
                  && checkItem?.detail.contains("非守护进程写入") == true,
              "医生风-8", "无配置 + F0Md=2 → WARN（仍显式化），但不再承诺「可重启清理」（残留检查对未知值不写 0）")
    }
    // 医生风-9（0.23.28 第二批 Md=3）：第二扇停转态 → PASS 且 F1 行「系统停转态」（F0=0 不受影响）。
    do {
        let inputs = DoctorInputs(
            isRoot: true, smcConnected: true,
            probe: .detected(name: "tahoe", keyNames: ["CHTE"]),
            chargingEnabled: false, chargingError: nil,
            snapshot: nil, snapshotError: nil,
            conflict: ConflictScanResult(exact: [], generic: []),
            fanProbe: FanDoctorProbe(
                keysPresent: ["F0Tg", "F0Md", "F0Ac", "F0Mn", "F0Mx"],
                mdValue: 0, tgRPM: 1350, config: nil,
                keys1Present: ["F1Tg", "F1Md"],
                md1Value: 3, tg1RPM: 0
            )
        )
        let report = DoctorReportGenerator.generate(inputs)
        let checkItem = report.checks.first { $0.name == "风扇控制" }
        check(checkItem?.status == .pass && checkItem?.detail.contains("F1Md=3（系统停转态") == true,
              "医生风-9", "F0Md=0 + F1Md=3 → PASS（第二扇停转态——低温静息，非残留）")
    }
}
