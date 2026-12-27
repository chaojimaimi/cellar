import Foundation
import os
import CellarCore

// MARK: - WP2 topoffprotection <80% 限充通道（daemon 侧；方案 §3 全部）
//
// 扩展文件拆分（DaemonCore.swift 800 行纪律；可见性/属主惯例同 DaemonCore+Discharge：
// cellar-daemon 为 executable target，internal 符号模块外不可达）。语义决策全部经
// CellarCore.Topoff（convergenceRoute/channelTick/healTick——CellarCoreCheck 场景域
// 钉死），本扩展只做副作用（域写/通知/簿记/日志）与路由消费。
//
// 平台门控：全部消费点以 capabilities 含 "sub80" 为门（仅 27 终态上报——M1a 矩阵）；
// 26 及更早零触及（26 行为零变化红线）。topoff 同受 mode/actionActive 门（执法总开关），
// 不受编排开关门（§3.1 门语义）。
//
// 规模登记（0.23.26 评审建议）：daemon.log 自写段迁出（DaemonCore+Log.swift）后本文件
// 回到 800 行硬上限内；`topoffConvergenceRouteLocked` 本体存量超 50 行纪律（两识别
// 推进 + 迟滞 + 五臂读回 + 状态机消费同函数——拍内次序即契约，见维护充满-28 次序
// 钉），暂不拆分。整理批可把 maintenance 侧栏（noteMaintenanceFullChargeSignal /
// maintenanceFallingEdgeLocked / maintenanceExitReassertLocked）拆
// DaemonCore+Maintenance.swift——源钉维护充满-26/27/28 读本文件，需同批改路径。
extension DaemonCore {
    /// chargingDisabled 在窗判定（§3.1 汇聚目标派生输入——等价「完全放开」窗口）。
    /// ⚠️ 锁内只读谓词（调用方持主锁）；0.21.1 §1.1 门 b 起观测段自动放电共享
    /// 同一判定（单一真相——原 topoffConvergenceRouteLocked 内联计算原位收编）。
    var chargingDisabledWindowActiveLocked: Bool {
        scheduleState.lastAppliedEntryId != nil
            && policy.schedule?.entries.first(where: { $0.id == scheduleState.lastAppliedEntryId })?
                .chargingDisabled == true
    }

    /// 汇聚点路由消费（observationTickLocked ②内、applyScheduleTransitionLocked
    /// 之后调用——§3.1 路由挂点）。**0.23.1 编排退役**：原「返回编排断言目标
    /// desired」随断言链退役删除（desired 恒 nil，消费面已不存在）——本方法收敛
    /// 为 Void 副作用承载；topoff 副作用（域写/验证/重申/降级/自愈/卫生/关断清理）
    /// 在本方法内完成。
    func topoffConvergenceRouteLocked(
        now: Date, snapshot: BatterySnapshot, events: inout [LogEvent]
    ) {
        // 0.23.30：热钳「本拍评估过」与「实际生效」（0.23.30 审核修订 A——显示面
        // 专用）两标志每拍首行一并清零——置位点全文件恰两处（下方承载分支评估点、
        // fullOnce 卫生分支评估点，成对置位），消费点 = 观测段 lastAction「暂停中」
        // 注词门（DaemonCore+Orchestration.swift）。
        thermalClampEvaluatedThisTick = false
        thermalClampEffective = false
        let sub80Capable = capabilities?.contains(DaemonXPC.capabilitySub80) == true
        // chargingDisabled 在窗判定（§3.1 汇聚目标派生输入——等价「完全放开」窗口）。
        let chargingDisabledWindowActive = chargingDisabledWindowActiveLocked
        // 完全放开窗（fullOnce 临时放开窗 ∨ chargingDisabled 日程窗）——校准识别与
        // 维护充满识别共用的惰性拍输入（窗内充到 100 是显式意图）。本函数调用点在
        // observationTickLocked（27 平台判别门控）——26 执法段/瞬态窗口零触及
        // （红线：26 平台正常路径零变化）。
        let fullOpenWindowActive = fullOnceWindowActive
            || chargingDisabledWindowActive
        // 0.23.26 维护充满感知修正：域由他人掌权（完全放开窗 ∨ 放电/校准动作
        // 活跃 ∨ mode 非 active——域值由窗/动作序列/关断清理掌权）→ maintenance
        // 状态机惰性拍。
        let maintenanceDomainOwnedElsewhere = fullOpenWindowActive
            || actionTrack.isActive || policy.mode != "active"
        // 0.23.25 §2.2 → **0.23.26 维护充满感知修正（2026-12-07）**：charge-to-full
        // 系统维护充满状态机推进（**先于校准识别推进**——下方校准识别让位判定
        // 消费本拍退让结论；决策纯函数 MaintenanceFullCharge.tick——CellarCoreCheck
        // 场景域钉死）。信号边沿读清
        // （main.swift CFNotificationCenter 回调经 noteMaintenanceFullChargeSignal
        // 锁内置位——本拍消费；语义决策全在锁内 tick，照 IOPS watcher「回调只转发」
        // 纪律）。tick 消费**上拍锁存的域签名判定**（进入前由既有五臂读回预检回填
        // 〔下方 owned 分支〕、退让期由 maintenance-scoped 读回回填〔下方早退臂〕
        // ——数据流钉死）。边沿副作用：进入拍 violationTicks 清零（证据优先，照
        // 校准抑制 R1-P2-4 同款）+ 退出拍 B6 边沿重申写 + 进出 persistLog +
        // LogEvent（0.20.1 可观测纪律）。
        let maintenanceSignalBeat = maintenanceSignalPending
        maintenanceSignalPending = false
        // now 取清醒时钟（与看门狗同时基）：超时/配额窗不计睡眠——外接着合盖睡 8 h 醒来不应误报超时强退。
        let maintenanceTick = MaintenanceFullCharge.tick(
            state: maintenanceFullChargeState,
            signalPending: maintenanceSignalBeat,
            domainConsistent: maintenanceFullChargeState.lastDomainConsistent,
            percent: snapshot.percent,
            externalConnected: snapshot.externalConnected,
            isCharging: snapshot.isCharging,
            target: policy.upperLimit,
            domainOwnedElsewhere: maintenanceDomainOwnedElsewhere,
            now: HeartbeatWatchdog.awakeNow())
        maintenanceFullChargeState = maintenanceTick.state
        if maintenanceTick.entrySuppressed {
            // 配额耗尽一次性告警（上升沿 warn 一次——每拍都发会刷屏）。
            if !maintenanceEntrySuppressedAnnounced {
                maintenanceEntrySuppressedAnnounced = true
                let message = "维护充满进入命中但配额已耗尽（\(MaintenanceFullCharge.entryBudget) 次 / \(Int(MaintenanceFullCharge.episodeBudgetWindow / 3600)) h）——不再退让：真实维护充满约 21 天一次，短时反复疑为持续性「agent 无视域」形态或伪造通知，交还 strike/降级链"
                Self.persistLog("维护充满：\(message)")
                events.append(LogEvent(category: .control, level: .warn, message: message))
            }
        } else {
            maintenanceEntrySuppressedAnnounced = false
        }
        if maintenanceTick.risingEdge {
            // plan.violationTicksReset 消费（证据优先——退让开始即不带旧违规证据，
            // 防出退让后首拍误 strike；非持久化字段，零落盘面）。
            topoffState.violationTicks = 0
            let channel = maintenanceSignalBeat
                ? "通知边沿（chargingtofulloverride post——快路径）"
                : "行为指纹（域签名一致 ∧ 外接 ∧ 充电 ∧ 电量 > max(上限, 原生地板 \(Topoff.degradedLimit))+\(Topoff.violationMarginPercent) 持续 \(MaintenanceFullCharge.fingerprintTicksRequired) 拍——主路径）"
            let message = "维护充满退让进入：charge-to-full override 识别命中（\(channel)）——三臂退让（strike/轻量重申/域随写暂停），配合系统充满（约 1 h，99% 尾段更久，期间充电上限由系统临时接管）；读回节奏 \(Int(MaintenanceFullCharge.readbackInterval / 60)) min + 边沿拍，系统恢复后自动恢复执法（外接超时 \(Int(MaintenanceFullCharge.timeout / 3600)) h 强退兜底）"
            Self.persistLog("维护充满：\(message)")
            events.append(LogEvent(category: .control, level: .info, message: message))
        } else if maintenanceTick.fallingEdge {
            maintenanceFallingEdgeLocked(
                timeoutExit: maintenanceTick.timeoutExit,
                windowExit: maintenanceTick.windowExit,
                now: now, events: &events)
        }

        // 0.21.0 §3.1 校准窗口识别（模式指纹；决策纯函数 CalibrationCoexistence.tick
        // ——CellarCoreCheck 场景域钉死）。完全放开窗惰性拍——窗内充到 100 是显式
        // 意图，指纹不推进不进出（防误报「target=100 永不满足」的窗形态推广）。
        // 边沿副作用：识别命中拍同步清零 violationTicks（R1-P2-4：识别 10 tick <
        // strike 验证窗 20 tick——校准证据优先于违规证据；非持久化字段，零落盘面）
        // + 进出 persistLog（§3.2 可观测——daemon.log 持久轨迹 + LogEvent 环）。
        // **0.23.26 校准识别让位**（维护充满感知修正）：维护充满退让中、或指纹命中
        // 但进入配额耗尽的拍——① 识别态清零（写法照 fullOnce 窗清先例
        // DaemonCore+OneShot；半截识别窗不跨回合保留——否则退出后 100% 顶充几拍即
        // 凑满窗误报「校准」）；② 本拍惰性（复用完全放开窗的惰性拍语义：状态原样、
        // 不推进不进出）。动机：两识别在 ≥95% 充电段同形——0.23.25 真机事件实际由
        // 校准识别兜底承接，横幅语义错位（系统维护充满被标成「校准疑似」）且两横幅
        // 并存；维护充满识别（域签名 + 越限阈值）更具体，由它独占本回合的标注与
        // 退让。校准识别在维护充满退出拍即恢复（退出拍 active=false——100% 停充
        // 形态指纹不命中，从空态重新计窗）。
        let calibrationYield = maintenanceFullChargeState.active
            || maintenanceTick.entrySuppressed
        if calibrationYield,
           calibrationCoexistenceState != CalibrationCoexistence.State.empty {
            calibrationCoexistenceState = CalibrationCoexistence.State.empty
            let reason = maintenanceTick.entrySuppressed
                ? "进入配额耗尽，交还 strike/降级链"
                : "维护充满退让中"
            let message = "校准识别让位：维护充满识别接管（\(reason)）——校准识别态清零（更具体的识别独占回合标注，两横幅不再并存），维护充满退出后从空态重新识别"
            Self.persistLog("校准共存：\(message)")
            events.append(LogEvent(category: .control, level: .info, message: message))
        }
        let calibrationTick = CalibrationCoexistence.tick(
            state: calibrationCoexistenceState,
            percent: snapshot.percent,
            externalConnected: snapshot.externalConnected,
            isCharging: snapshot.isCharging,
            target: policy.upperLimit,
            fullOpenWindow: fullOpenWindowActive || calibrationYield
        )
        calibrationCoexistenceState = calibrationTick.state
        if calibrationTick.risingEdge {
            topoffState.violationTicks = 0
            let message = "校准抑制进入：模式指纹命中（≥\(CalibrationCoexistence.percentGate)% ∧ 外接 ∧ 充电 ∧ target ≤ \(CalibrationCoexistence.targetGate) 持续 \(CalibrationCoexistence.detectionTicks) tick）——strike/轻量重申/域随写暂停，校准结束自动恢复（识别误报可能：模式识别非公开信号，方案 §3.2 诚实边界）"
            Self.persistLog("校准共存：\(message)")
            events.append(LogEvent(category: .control, level: .info, message: message))
        } else if calibrationTick.fallingEdge {
            let message = "校准抑制退出：指纹失效（percent < \(CalibrationCoexistence.percentGate) ∨ target > \(CalibrationCoexistence.targetGate)）——既有链恢复（下拍幂等重写/域对账）"
            Self.persistLog("校准共存：\(message)")
            events.append(LogEvent(category: .control, level: .info, message: message))
        }
        // 0.21.0 §2.2：迟滞 tick 消费（**sub80 门内——26 零触及**；置于路由计算之前，
        // convergenceRoute 以本拍挂载结论为输入）。fullOnce 临时放开窗并入退出臂
        // （语义同 chargingDisabled 窗——「完全放开」期充到 100 是预期，迟滞执法
        // 75 会对抗放开，§1.3）。
        // ⚠️ 登记局限（code-review P3-3，接受不修）：本调用先于 healTick——探针
        // **启动拍**（healTick 内 healProbeActive 翻 true）本拍迟滞照常执法，迟滞
        // 翻转可能污染探针**首拍**观察（后续 19 拍静默互斥不受影响；最坏探针首拍
        // 弱信号 → 20 tick 无差别超时臂良性收口）。缝隙 = 1 拍 30s，自愈必经路径
        // 语境下代价可接受；消除需 tick 内二次求序，复杂度不值。
        if sub80Capable {
            hysteresisTickLocked(
                snapshot: snapshot,
                chargingDisabledWindow: chargingDisabledWindowActive,
                fullOnceWindow: fullOnceWindowActive, events: &events
            )
        }
        let route = currentConvergenceRouteLocked()
        guard sub80Capable else { return }   // 非 sub80 机：零行为（26 回归锚）
        // 0.20.2 §2 诚实性状态持久化：**写入点钉在 sub80 门内**（26 平台不生成
        // 状态文件——红线）。defer 收口本方法全部变更路径；触发源判定
        // （strike / 降级跳变 / off 关断）在 helper 内经 Topoff 纯函数承担，域写
        // 不触发（R2-P3）。主锁内 tmp+rename 直写（本方法调用方均持主锁）。
        let honestyBefore = topoffState
        defer { persistTopoffHonestyStateLocked(previous: honestyBefore) }
        // 0.20.1 观测性：每 tick 一行持久轨迹（wedge 事件教训——LogEvent 内存环随进程
        // 消失致事后不可溯源；本行落 daemon.log，卡死时最后一行即 wedge 现场）。
        // 0.23.30：行尾追加 thermal= 字段（锁存钳值或 -）。本行在任何子进程之前落盘
        //（wedge 取证纪律同上）；字段反映**本拍开始时**的锁存态——进入/退出边沿在
        // 本拍后段才发生，本行不反映。
        Self.persistLog("topoff tick：target=\(route.convergenceTarget.map(String.init) ?? "nil") owned=\(route.topoffOwned) percent=\(snapshot.percent) charging=\(snapshot.isCharging) ext=\(snapshot.externalConnected) degraded=\(topoffState.degraded) off=\(topoffState.off) lastWritten=\(topoffState.lastWrittenLimit.map(String.init) ?? "nil") maint=\(maintenanceFullChargeState.active ? 1 : 0) fp=\(maintenanceFullChargeState.fingerprintTicks) thermal=\(thermalClamp.active ? String(thermalClamp.clampPercent) : "-")")
        // 0.22.3 §3 失速检测（观测层第二传感器——锚点维护 + stallDue 判定；纯函数
        // Topoff.stallTick 钉面，daemon 只消费）。置于 owned 分支外——!owned 重置
        // 条件全拍生效（mode 关 / 全开窗等非承载拍锚点必清）；校准
        // 抑制拍 isCharging=true 天然落重置条件，锚点不滞留。
        let stallAnchorBefore = topoffState.stallAnchor
        let stallPlan = Topoff.stallTick(
            anchor: topoffState.stallAnchor,
            owned: route.topoffOwned,
            percent: snapshot.percent,
            target: route.convergenceTarget,
            externalConnected: snapshot.externalConnected,
            isCharging: snapshot.isCharging,
            now: now)
        topoffState.stallAnchor = stallPlan.anchor
        if stallPlan.anchor == nil, topoffState.stallConsistentCount != 0 {
            topoffState.stallConsistentCount = 0   // 锚点重置 → 失速计数归零
        }
        // §3.7 关断清理状态不变量（0.21.1 §2.2 重定版——**仅 mode 非 active 臂**）：
        // mode 非 active → 域随写 100 + off（幂等，守卫允许带 off 重试直至写成功）。
        // 覆盖：disable/SIGHUP/退出恢复事件路径、**重启 fresh 角点**（mode 非 active
        // ∧ topoffState fresh → 首拍清理）、事件钩子写失败后的逐拍重试——「残留域值
        // 不滞留执法」不变量。
        // 0.21.1 §2.2：**编排关 ∧ target ≥80 清理臂删除**（原第二条件）——域随写
        // 语义一致化：target 落入下方 §3.6 域随写卫生分支随写 target，编排关不断域
        // （消除域 100 顶掉用户系统 MCL + 乒乓循环的第①层根因，方案 §0.2/§2.1）。
        // 26 定谳（方案 §4.5）：本函数 `guard sub80Capable` 先行于本守卫——删除为
        // 27-only 变更，26 红线无虞。
        guard let convergenceTarget = route.convergenceTarget else {
            // 0.23.30：mode 关 → 清热钳锁存（Cellar 停用时关断清理写 100 掌权，不做
            // 热暂停——26 的 disabled 档同样无执法；锁存滞留会让重启用后按旧钳值钳）。
            thermalClamp = TopoffThermalGuard.State()
            // 0.23.25 全审 P2-②：mode 关断拍同步清零 maintenance 退让态（臂③语义
            // 在 daemon 结构承接处落位）——否则 off→on 复用期间窗毕域写被退让早退
            // 吞 + banner 残亮（与 0.21.0 §1.4 校准清零先例对称）。
            maintenanceFullChargeState = MaintenanceFullCharge.State.empty
            maintenanceLastReadbackAt = nil
            topoffShutdownCleanupLocked(now: now, events: &events)
            return
        }
        // 0.21.0 §3.1 三臂抑制消费（R1-P1-5——计划纯函数 CalibrationCoexistence.
        // suppressionPlan 钉面，CellarCoreCheck 场景域钉死）：校准态 topoff 臂全部
        // 静默——① strike 验证窗不推进（channelTick/healTick 不调用——自愈探针观察
        // 同冻结：校准期 percent ≥95 充电本身构成违规证据形态，推进必致误 strike/
        // 误降级/误 heal-fail 写 80 对抗校准）∧ 超带轻量重申不发（notifyOnly 随之
        // 静默）；③ 域随写卫生暂停（校准需要充满 100——域值随写会钉住 agent 停充；
        // 退出拍后既有链恢复，首拍幂等重写停摆期漂移）。mode
        // 关断清理（上方不变量——仅 mode 臂）优先级更高——硬关断不受校准抑制影响；**完全放开窗
        // 豁免**（窗内各臂天然指向 100——抑制会冻结域随写 100 的对账写，纯函数钉面）。
        let suppression = CalibrationCoexistence.suppressionPlan(
            suspected: calibrationCoexistenceState.suspected,
            fullOpenWindow: fullOpenWindowActive
        )
        if suppression.suspendTopoffArms {
            return
        }
        // **0.23.26 维护充满感知修正（2026-12-07）**：maintenance 退让早退臂——
        // 结构简化为「按节奏 maintenance-scoped 读回 → 只锁存域签名判定，不再同拍
        // 重评 tick」（退出判据已由上方每拍推进拍评估；若本臂再 tick 一次，会把
        // 同一拍快照的 clear 证据重复计数，破坏「连续 2 拍」语义）。退让期读回
        // 只为刷新「域被外部改写」证据（域签名不一致 → 下拍推进拍计 clear 证据
        // → 连续 2 拍退出——既有覆写自愈链接管）：周期 10 min（照健康稳态 2 子
        // 进程/10 min 成本口径）+ 信号边沿拍立即一次。**B5 红线不变**：本臂为
        // 新增臂——Topoff.swift 纯函数本体零改动；退让 = 调用侧早退 + 退出边沿
        // 副作用（B6——maintenanceFallingEdgeLocked，仅上方推进拍边沿可达）。
        // 既有五臂读回预检（下方 owned 分支）零改动；校准抑制早退先于本臂——
        // **0.23.26 起两态互斥**（上方校准识别让位：退让期校准识别态恒为空，
        // suppressionPlan 不早退，本臂恒可达。0.23.25「两态并存」形态随之消失——原
        // 并存期 B6 重申写可落在校准抑制仍 suspected 的窗口内，且维护充满退出后横幅
        // 残留「校准疑似」错位标注）。退让结束后校准识别从空态重新计窗。
        if maintenanceFullChargeState.active {
            if MaintenanceFullCharge.readbackDue(
                last: maintenanceLastReadbackAt,
                signalPending: maintenanceSignalBeat,
                now: now
            ) {
                let fresh = TopoffWriter.read(run: Self.runProcessCapture)
                maintenanceFullChargeState.lastDomainConsistent = MaintenanceFullCharge.domainConsistent(
                    readbackLimit: fresh?.limit, featureState: fresh?.featureState,
                    writtenLimit: topoffState.lastWrittenLimit)
                // 读尝试即推进节奏簿记（无论成败——评审 P2-2：失败不加速重试）。
                maintenanceLastReadbackAt = now
                let consistent = maintenanceFullChargeState.lastDomainConsistent
                Self.persistLog("维护充满退让读回（\(maintenanceSignalBeat ? "信号边沿拍" : "周期拍")）：域签名\(consistent == true ? "一致" : (consistent == false ? "不一致——本态下拍计 clear 证据" : "缺席/读失败"))（读回 limit=\(fresh?.limit.map(String.init) ?? "缺席") featureState=\(fresh?.featureState.map(String.init) ?? "缺席") 写入 \(topoffState.lastWrittenLimit.map(String.init) ?? "nil")）")
            }
            return   // 三臂早退（suspendEnforcementArms 消费点）——退出只经上方每拍推进拍
        }
        if route.topoffOwned {
            // 通道承载（<80 或域承载全区间）：off 清除（重新承载）→ 状态机推进。
            // **0.23.1 编排退役**：原「单通道互斥簿记」（discardStaleOrchestration-
            // PendingLocked——撤销在轨编排断言）随断言链退役删除（pending 状态已
            // 不存在）。
            if topoffState.off { topoffState.off = false }
            // 0.23.30：27 热钳推进（评估点 1/2——承载分支；mode 关臂、校准抑制臂、
            // 维护充满臂已在此前 return，让位期不评估不推进锁存，在位锁存原样保留）。
            let thermal = topoffThermalAdvanceLocked(
                base: convergenceTarget, percent: snapshot.percent,
                temperatureC: snapshot.temperatureC,
                externalConnected: snapshot.externalConnected, events: &events)
            thermalClampEvaluatedThisTick = true
            thermalClampEffective = TopoffThermalGuard.isEffective(state: thermalClamp, target: convergenceTarget, degraded: topoffState.degraded)
            let effectiveTarget = thermal.limit
            // 降级稳态（healTick 稳态臂不随目标重写）——对账形态，不只看边沿：
            // B6 重申写、任何其它写入方都可能在本拍之前把域值顶离钳值。
            if topoffState.degraded, !topoffState.healProbeActive {
                if thermalClamp.active {
                    if topoffState.lastWrittenLimit != effectiveTarget {
                        _ = topoffWriteThermalAwareLocked(limit: effectiveTarget, now: now, events: &events)
                    }
                } else if case .exit = thermal.edge {
                    // 退出拍显式边沿写 degradedWriteValue(for: 目标)（降级稳态写值
                    // 语义不因热钳退出漂移）+ 同步幂等簿记（activeTarget 对齐——
                    // 否则下拍状态机幂等分支会对同值二次写）。
                    let steady = Topoff.degradedWriteValue(for: convergenceTarget)
                    topoffState.violationTicks = 0
                    topoffState.activeTarget = steady
                    _ = topoffExecuteWriteLocked(limit: steady, now: now, events: &events)
                }
            }
            // 0.22.3 §3 失速拍观测（stallDue → 本拍强制域读回 + persistLog「失速
            // 检测触发」；锚点已在 stallTick 触发拍刷新——30 min 节奏封顶，防每
            // 30s 复读风暴）。
            var stallTriggered = false
            if stallPlan.stallDue {
                stallTriggered = true
                Self.persistLog("topoff 失速检测触发：电量 \(snapshot.percent)% 停驻（锚点 \(stallAnchorBefore.map { String($0.percent) } ?? "?")%）≥ \(Int(Topoff.stallThreshold / 60)) min ∧ 外接 ∧ 未充电 ∧ target \(convergenceTarget)%——本拍强制域读回（行为兜底第二传感器）")
            }
            // 0.22.3 §2 域读回预检四臂（0.21.3 §1.2 两臂扩版）+ §3 失速拍——**共用
            // 单点单次 TopoffWriter.read**（臂 3+4 同拍天然去重）：
            // ① 锁存期补采样（既有，非 degraded——review P1 半死态根治）；
            // ② 违规拍预判（既有，非 degraded）；
            // ③ **周期到期**（0.22.3 核心——**单独放宽 `!degraded` 门**：预检本就
            //    在 owned 分支内〔degraded 是 owned 子集〕，臂 3 含入降级态死寂面，
            //    任何静默漂移 ≤10 min 重捕获；nil 视为远古首拍即读）；
            // ④ 确认拍（pendingSuppressionConfirmation——上一拍未锁存签名命中 →
            //    本拍必读，30s 内完成「连续两次」锁存判定；非 degraded）；
            // ⑤ 失速拍（§3 行为兜底——degraded 同权）。
            // **读尝试即推进 lastPeriodicReadbackAt（无论成败——评审 P2-2：失败不
            // 加速重试，每失败周期 10 min 盲区有界）**、清确认拍请求。读失败 → 注入
            // nil（fail-open 按既有违规计数，不阻断防线）；degraded 态读回注入
            // healTick（签名簿记——wire 恢复可见 → App 恢复链降级态同样可点火）。
            var domainReadback: (limit: Int?, featureState: Int?)?
            let suppressedLatched = topoffState.suppressionConsecutive
                >= Topoff.suppressionThreshold
            let violationPredicted = Topoff.isViolationTick(
                percent: snapshot.percent, target: effectiveTarget,
                externalConnected: snapshot.externalConnected,
                isCharging: snapshot.isCharging)
            let periodicDue = Topoff.periodicReadbackDue(
                last: topoffState.lastPeriodicReadbackAt, now: now)
            let readbackArm: String?
            if !topoffState.degraded, suppressedLatched {
                readbackArm = "锁存期补采样"          // 臂 ①
            } else if !topoffState.degraded, violationPredicted {
                readbackArm = "违规拍预判"            // 臂 ②
            } else if periodicDue {
                readbackArm = "周期采样"              // 臂 ③（含 degraded）
            } else if !topoffState.degraded, topoffState.pendingSuppressionConfirmation {
                readbackArm = "确认拍"                // 臂 ④
            } else if stallTriggered {
                readbackArm = "失速检测"              // 臂 ⑤
            } else {
                readbackArm = nil
            }
            if let readbackArm {
                domainReadback = TopoffWriter.read(run: Self.runProcessCapture)
                // 0.23.26 维护充满感知修正：进入前回填域签名判定，供下拍指纹通道
                // 消费（「tick 消费上拍锁存值」数据流；臂面本体零改动——B5）。
                maintenanceFullChargeState.lastDomainConsistent = MaintenanceFullCharge.domainConsistent(
                    readbackLimit: domainReadback?.limit,
                    featureState: domainReadback?.featureState,
                    writtenLimit: topoffState.lastWrittenLimit)
                // 读尝试即推进周期簿记 + 清确认拍请求（无论读成败——评审 P2-2）。
                topoffState.lastPeriodicReadbackAt = now
                topoffState.pendingSuppressionConfirmation = false
                if let readback = domainReadback {
                    let overridden = readback.limit != topoffState.lastWrittenLimit
                        || readback.featureState != 1
                    // 注：计数以 channelTick/healTick 后的 plan.state 为准（幂等写
                    // 分支不消费读回——重定目标拍不递增；锁存边沿日志取准确值）。
                    Self.persistLog(overridden
                        ? "topoff 域读回（\(readbackArm)）：外部覆写签名命中（读回 limit=\(readback.limit.map(String.init) ?? "缺席") featureState=\(readback.featureState.map(String.init) ?? "缺席") ≠ 写入 \(topoffState.lastWrittenLimit.map(String.init) ?? "nil")）→ 覆写自愈路径（重写目标 \(convergenceTarget)；锁存后 10 min 限频；violationTicks 清零不耗 strike）"
                        : "topoff 域读回（\(readbackArm)）：签名一致（域文件未被外部覆写）→ \(suppressedLatched ? "释放持续性判定（连续 2 次一致 ∧ 过 120s 瞬态守卫才解除——0.22.3 单次一致虚假释放根治）" : (violationPredicted ? "违规拍正常计数（agent 无视域）" : "未锁存一致（周期盯防——健康稳态）"))")
                    // 0.22.3 §3 失速一致读回计数（失速拍触发读回才计——连续 ≥2 升级
                    // WARN；签名命中 = 机制关闭已知形态归零，交重写自愈链承接）。
                    if stallTriggered {
                        let next = Topoff.stallConsistentCountNext(
                            current: topoffState.stallConsistentCount, overridden: overridden)
                        topoffState.stallConsistentCount = next
                        if overridden {
                            Self.persistLog("topoff 失速读回：覆写签名命中（失速成因 = 机制被关闭——重写自愈链承接，失速计数归零）")
                        } else if next >= Topoff.stallConsistentWarnThreshold {
                            Self.persistLog("topoff 失速升级（WARN）：连续 \(next) 次一致读回——域文件正确但充电行为未跟随目标（机制可能被系统关闭；行为可见面 = doctor 行为启发/通用页横幅——无 wire 通道，方案 §3 定位登记）")
                        } else {
                            Self.persistLog("topoff 失速一致读回 #\(next)（连续 \(Topoff.stallConsistentWarnThreshold) 次升级 WARN）")
                        }
                    }
                } else {
                    Self.persistLog("topoff 域读回失败（fail-open——按既有违规计数）")
                }
            }
            // 0.23.30：target 实参 = 热钳有效目标（热钳把「交给状态机的目标」换成
            // effectiveTarget——其余一切原样消费）。
            var plan = topoffState.degraded
                ? Topoff.healTick(
                    state: topoffState, target: effectiveTarget, now: now,
                    percent: snapshot.percent,
                    externalConnected: snapshot.externalConnected,
                    isCharging: snapshot.isCharging,
                    domainReadback: domainReadback)
                : Topoff.channelTick(
                    state: topoffState, target: effectiveTarget, now: now,
                    percent: snapshot.percent,
                    externalConnected: snapshot.externalConnected,
                    isCharging: snapshot.isCharging,
                    domainReadback: domainReadback)
            let suppressedBefore = topoffState.suppressionConsecutive
                >= Topoff.suppressionThreshold
            // 0.23.30：计划经热钳修正后再落状态——钳在位时写值一律换成有效目标、
            // violationTicks 清零（代理跟随慢是固有时延非失效证据，见 adjust 注）；
            // 钳不在位逐字段透传。此后 plan.writeLimit 的消费不变。
            plan = TopoffThermalGuard.adjust(
                plan: plan, clampActive: thermalClamp.active, limit: effectiveTarget)
            topoffState = plan.state
            // 0.21.3 §1.3 suppressed 锁存边沿（≥2 连续覆写签名命中——UI-100 机制
            // 关闭形态）：LogEvent + persistLog（持久轨迹；wire sub80Mechanism-
            // Suppressed 随 buildStatusLocked 透出）。锁存后重写限频 10 min 在
            // channelTick 纯函数内（R1-P3-1 复用 reassertionCooldown 先例）。
            let suppressedAfter = topoffState.suppressionConsecutive
                >= Topoff.suppressionThreshold
            if suppressedAfter && !suppressedBefore {
                let message = "topoff 域机制被压制：系统设置充电上限 100% 已关闭原生限充机制（连续 \(topoffState.suppressionConsecutive) 拍覆写签名命中）——Cellar 正在自动恢复（重写限频 10 min）；若反复出现请在系统设置设一个具体上限（如 80%）"
                Self.persistLog("topoff suppressed 锁存：\(message)")
                events.append(LogEvent(category: .control, level: .warn, message: message))
            }
            // 0.21.2 §3.2 strike 边沿信号 → **0.23.0 自动放电自动机退役**：原边沿
            // 锁存置位臂（StrikeEdgeLatch + tick 时基）删除——strikeFired 语义保留
            //（降级拍产出不变），暂无消费者（无害：plan.strikeFired 仅被本处丢弃）。
            if let limit = plan.writeLimit {
                _ = topoffExecuteWriteLocked(limit: limit, now: now, events: &events)
            }
            // 0.20.2 §3 超带轻量重申消费：仅 notifyutil **独立轻调用** + persistLog
            // 一行——不走 topoffExecuteWriteLocked 的域写路径、**不动 strikes/
            // violationTicks/20 tick 验证窗与 strike×3 降级**（三套机制并行独立，
            // 验证窗满仍走 strike 原路径；语义边界方案 §3 钉死）。
            if plan.notifyOnly {
                let notified = Self.runProcessCapture(
                    "/usr/bin/notifyutil", ["-p", Topoff.notifyName]
                ).exitCode == 0
                Self.persistLog(notified
                    ? "topoff 轻量重申：通知已发（域值未变）"
                    : "topoff 轻量重申：通知发送失败（域值未变——strike 管道 10 min 兜底）")
            }
            // 0.23.30：进入拍下一拍的无条件重申（App 对账臂先取 status 再读 MCL 的
            // 交错窄窗压制到一拍；notifyutil 首发失败的二次通知）。状态机本拍没写
            //（plan.writeLimit == nil）时才补写——避免同拍双写。
            if thermal.reassert, plan.writeLimit == nil {
                _ = topoffExecuteWriteLocked(limit: effectiveTarget, now: now, events: &events)
            }
            return
        }
        // 动作活跃（放电/校准）→ 域写一并静默（维护分支掌权——域值由终态后同拍
        // 汇聚恢复，防动作期无谓写抖动）。
        guard !actionTrack.isActive else { return }
        // ≥80（含 chargingDisabled 窗 100）：§3.6 域随写卫生——域值同步随写至汇聚
        // 目标（先值后态 + 通知；消除稳态互搏，含 fresh 首 tick 的域残留同步）。
        // **可达性 = mode active ∧ 无动作**——域随写覆盖全区间（0.23.1 编排退役后
        // 域承载即全区间常态：编排关 ∧ ≥80 不走关断清理，域随写 target 即「域恢复
        // 滞回」根治面，target 100 场景域随写 100 与旧清理写 100 同值但语义=随写
        // 非退出）。26 平台无此卫生（sub80 门）。
        // 0.23.30：fullOnce 窗是本函数第二个（也是最后一个）热钳评估点——窗内目标
        // 100 同样受热钳约束（26 对偶：fullOnce/校准 chargeFull 保活三分支）。
        // chargingDisabled 日程窗走 else 臂：不评估、不置标志——窗内充到 100 是显式
        // 意图，滞留在锁存里的热暂停在该窗内不显示（lastAction 门），窗毕回承载
        // 分支：仍在暂停阈值以上就按锁存继续钳，已降温则退出。
        let thermal = fullOnceWindowActive
            ? topoffThermalAdvanceLocked(
                base: convergenceTarget, percent: snapshot.percent,
                temperatureC: snapshot.temperatureC,
                externalConnected: snapshot.externalConnected, events: &events)
            : (limit: convergenceTarget, edge: nil, reassert: false)
        if fullOnceWindowActive {
            thermalClampEvaluatedThisTick = true
            thermalClampEffective = TopoffThermalGuard.isEffective(state: thermalClamp, target: convergenceTarget, degraded: topoffState.degraded)
        }
        let effectiveTarget = thermal.limit
        if topoffState.off { topoffState.off = false }
        if topoffState.lastWrittenLimit != effectiveTarget {
            _ = topoffExecuteWriteLocked(limit: effectiveTarget, now: now, events: &events)
        } else if thermal.reassert {
            _ = topoffExecuteWriteLocked(limit: effectiveTarget, now: now, events: &events)
        }
    }

    // MARK: - 0.23.25 §2.2 charge-to-full 维护充满（daemon 侧边沿副作用/信号转发）

    /// Darwin 通知边沿置位（main.swift CFNotificationCenter 回调只转发——语义
    /// 决策全在锁内 tick，照 IOPS watcher 纪律）。锁内置位即返回；消费点 =
    /// topoffConvergenceRouteLocked 推进拍（读清）。回调随后触发
    /// sampleAndEnforce 立即拍（信号 → ≤1s 响应，照插拔即时执法成本口径）。
    func noteMaintenanceFullChargeSignal() {
        lock.lock()
        maintenanceSignalPending = true
        lock.unlock()
    }

    /// maintenance 退出边沿副作用（persistLog + LogEvent + B6 边沿重申写）。
    /// **0.23.26 维护充满感知修正（2026-12-07）**消息三选一：超时强退 warn（缠斗
    /// 回既有链——strike 验证窗/重申/降级语义照旧，诚实降级对覆写形态无益是既有
    /// 钉死语义，不新增对抗）；域由他人掌权 info（完全放开窗/校准动作序列/mode
    /// 关断接管域写）；默认 = 连续 2 拍 clear 确认退出 info（系统按上限停充/充满
    /// 完成/域被外部改写）。仅 27 观测段消费链内可达（26 红线零触及）。
    private func maintenanceFallingEdgeLocked(
        timeoutExit: Bool, windowExit: Bool, now: Date, events: inout [LogEvent]
    ) {
        let message: String
        let level: LogLevel
        if timeoutExit {
            level = .warn
            message = "维护充满退让退出：外接超时 \(Int(MaintenanceFullCharge.timeout / 3600)) h 强退（系统 override 在外接 2 h 内未清除——兜底系统 hang；缠斗回既有链：strike 验证窗/重申/降级语义照旧，warn 可溯源）"
        } else if windowExit {
            level = .info
            message = "维护充满退让退出：域由他人掌权（完全放开窗/校准动作/mode 关断）——窗/动作序列/关断清理接管域写"
        } else {
            level = .info
            message = "维护充满退让退出：连续 \(MaintenanceFullCharge.exitConfirmTicks) 拍确认系统已恢复按上限停充（或充满完成/域被外部改写）——既有链恢复（B6 边沿重申写 target + violationTicks 清零起步；边沿写失败由既有覆写签名重写臂兜底）"
        }
        Self.persistLog("维护充满：\(message)")
        events.append(LogEvent(
            category: .control, level: level, message: message
        ))
        // 读回节奏簿记随退出复位（与 mode 关断守卫 / fullOnce 窗清两处对称——否则
        // 退出后 10 min 内重入时首个 maintenance-scoped 读回被旧时间戳推迟）。
        maintenanceLastReadbackAt = nil
        maintenanceExitReassertLocked(now: now, events: &events)
    }

    /// 0.23.25 全审 P3-1：convergenceRoute 单一真相提取（主路由与 B6 退出重申写
    /// 原为六输入手工镜像——chargingDisabledWindow 输入源已现差异〔主路由局部变量
    /// vs 本处属性重算〕；主路由未来加输入而镜像漏更时 B6 重申写会按陈旧路由判
    /// owned）。⚠️ 锁内调用（读 policy/actionTrack/窗态——调用方持主锁）。
    private func currentConvergenceRouteLocked() -> (
        convergenceTarget: Int?, topoffOwned: Bool
    ) {
        Topoff.convergenceRoute(
            modeActive: policy.mode == "active",
            chargingDisabledWindow: chargingDisabledWindowActiveLocked,
            upperLimit: policy.upperLimit,
            sub80Capable: capabilities?.contains(DaemonXPC.capabilitySub80) == true,
            actionActive: actionTrack.isActive,
            // 0.21.0 §1.3：fullOnce 临时放开窗——汇聚目标强制 100（等价「完全
            // 放开」：域随写 100，M1 模型 v2 域写值直接执法）。
            fullOnceWindow: fullOnceWindowActive
        )
    }

    /// 0.23.25 B6：maintenance 退出边沿显式重申写（**新增臂**——B5 允许：不动
    /// 既有函数本体）。channelTick 幂等写仅在 `lastWrittenLimit != target` 时发射
    ///（Topoff.swift 幂等分支），退让期 daemon 停写账面值保持 =target，恢复第一拍
    /// 该分支不发射——故恢复 = 边沿显式重申写 target + violationTicks 清零起步。
    /// 边沿写失败的兜底 = 既有读回覆写签名重写臂（topoffExecuteWriteLocked 失败
    /// 不簿记，幂等分支不发射——下拍读回签名命中走重写自愈）。mode 关/动作活跃/
    /// 全开窗（route 非 owned）→ 不写（既有链掌权——关断清理/动作维护分支/窗语义
    /// 域随写 100 各自承接）。
    private func maintenanceExitReassertLocked(now: Date, events: inout [LogEvent]) {
        let route = currentConvergenceRouteLocked()
        guard route.topoffOwned, let target = route.convergenceTarget else { return }
        topoffState.violationTicks = 0
        _ = topoffExecuteWriteLocked(limit: target, now: now, events: &events)
    }

    /// 域写入执行（TopoffWriter 接线：defaults/notifyutil 子进程；daemon root 上下文）。
    /// 成功 → lastWritten/lastWriteAt 簿记（幂等重写判定输入）+ 失败连计清零（P3-1
    /// 恢复日志）；失败 → 不簿记（下 tick needsWrite 幂等重写）+ **降频日志**（P3-1：
    /// 首条 error、后续合并计数 warn）。返回写入是否成功（P3-2 清理 off 置位条件）。
    /// ⚠️ 可见性（0.23.2）：放宽为 internal——校准 27 适配（DaemonCore+Calibration.
    /// swift）的启动序列进相域写 100 / 恢复与中止臂域写 target 复用本簿记包装
    ///（方案 §4.2/§4.3——成功回填 lastWrittenLimit 消 10min 盲窗）；executable
    /// internal 模块外不可达，单一属主/写透纪律不变（照 persistPolicyLocked 放宽先例）。
    @discardableResult
    func topoffExecuteWriteLocked(
        limit: Int, now: Date, events: inout [LogEvent]
    ) -> Bool {
        let outcome = TopoffWriter.write(limit: limit, run: Self.runProcessCapture) { name in
            Self.runProcessCapture("/usr/bin/notifyutil", ["-p", name]).exitCode == 0
        }
        switch outcome {
        case .written(let notified):
            let recoveryNote = topoffWriteFailureStreak > 0
                ? "（写入恢复——此前连续失败 \(topoffWriteFailureStreak) 次）" : ""
            topoffWriteFailureStreak = 0
            topoffState.lastWrittenLimit = limit
            topoffState.lastWriteAt = now
            let notifyText = notified ? "已发" : "发送失败"
            Self.persistLog("topoff 域已写：mclLimitValue=\(limit)（通知\(notifyText)）\(recoveryNote)")
            events.append(LogEvent(
                category: .control, level: .info,
                message: "topoff 域已写：mclLimitValue=\(limit)（MCLFeatureState=1，先值后态；通知\(notifyText)——agent 分钟级跟随兜底）\(recoveryNote)"
            ))
            return true
        case .failed(let detail):
            topoffWriteFailureStreak += 1
            let firstFailure = topoffWriteFailureStreak == 1
            Self.persistLog("topoff 域写入失败第 \(topoffWriteFailureStreak) 次：\(detail)")
            events.append(LogEvent(
                category: .control, level: firstFailure ? .error : .warn,
                message: firstFailure
                    ? "topoff 域写入失败：\(detail)——下 tick 幂等重写（两笔未全成功不通知，§3.3 原子序）"
                    : "topoff 域写入连续失败第 \(topoffWriteFailureStreak) 次（\(detail)）——幂等重写中（日志降频）"
            ))
            return false
        }
    }

    /// 0.20.2 §2 诚实性状态持久化（主锁内直写——tmp+rename 原子替换，单写者 =
    /// tick 持锁线程；写入点钉在 sub80 门内，26 不生成状态文件）。触发源判定经
    /// Topoff.shouldPersistHonestyChange 纯函数（strike / 降级跳变 / off 关断任一
    /// 跳变即写，lastViolationAt/lastHealProbeAt 随同拍五字段快照落盘；域写与观察
    /// 窗簿记不触发——R2-P3，低频）。写失败仅 persistLog 可见化（fail-open——
    /// 重启后 fresh 重探/幂等重写兜底，不阻断通道）。
    private func persistTopoffHonestyStateLocked(previous: TopoffChannelState) {
        guard Topoff.shouldPersistHonestyChange(previous: previous, current: topoffState) else { return }
        do {
            try topoffStateStore.save(topoffState.honestySnapshot)
        } catch {
            Self.persistLog("topoff 诚实性状态持久化失败：\(error)（fail-open——重启后 fresh 兜底）")
        }
    }

    // MARK: - 0.21.0 §2 CHIE 迟滞备用通道（决策全在 CellarCore.CHHysteresis 纯函数）

    /// 迟滞每拍消费（degraded 降级稳态的第二生命线；§2.2）。纯函数出意图（挂载/
    /// 退出/带宽执法），本方法只做副作用：CHIE 写经 DischargeAdapterControl 面 +
    /// persistLog 执法写纪律 + 簿记回填（lastWritten/flipCount——照 topoffState.
    /// lastWrittenLimit 先例）。挂载门与互斥矩阵全在纯函数（degraded/opt-in/可写/
    /// mode/actionActive/healProbe 互斥/chargingDisabled 窗/合盖/热 + 目标 <80）；
    /// healProbe 观察窗执法空窗 ≈10 min 注记登记（仅域值兜底——探针是自愈必经路径，
    /// 方案 §2.4 接受）。
    private func hysteresisTickLocked(
        snapshot: BatterySnapshot, chargingDisabledWindow: Bool,
        fullOnceWindow: Bool, events: inout [LogEvent]
    ) {
        let plan = CHHysteresis.tick(
            state: hysteresisState,
            degraded: topoffState.degraded,
            optIn: policy.chHysteresisEnabled == true,
            chieWritable: dischargeControlWritableLocked,
            modeActive: policy.mode == "active",
            actionActive: actionTrack.isActive,
            healProbeActive: topoffState.healProbeActive,
            chargingDisabledWindow: chargingDisabledWindow,
            percent: snapshot.percent,
            target: policy.upperLimit,
            hysteresis: policy.hysteresis,
            externalConnected: snapshot.externalConnected,
            isCharging: snapshot.isCharging,
            clamshellClosed: lastClamshellClosed,
            temperatureC: snapshot.temperatureC,
            fullOnceWindow: fullOnceWindow
        )
        let mountedBefore = hysteresisState.mounted
        hysteresisState = plan.state
        // 挂载/退出跳变 persistLog（§2.2 状态与可观测——每次翻转落盘 daemon.log）。
        if plan.state.mounted != mountedBefore {
            Self.persistLog(plan.state.mounted
                ? "CHIE 迟滞挂载：备用通道执法中（实验性；域随写暂缓——降级稳态第二生命线，约 1 循环/天）"
                : "CHIE 迟滞退出：挂载解除（域随写恢复——thermalTerminated=\(plan.state.thermalTerminated)）")
        }
        guard let write = plan.adapterWrite else { return }
        hysteresisExecuteWriteLocked(
            enabled: write, exitRestoring: !plan.state.mounted, events: &events
        )
    }

    /// CHIE 写执行（写 + 回读校验；每次 tick 一拍尝试——失败 lastWritten 不回填，
    /// 下拍幂等重试：exit 臂逐拍重试 / 未挂载态由 §2.4 残留巡检兜底，与 topoff 域写
    /// 失败纪律同构）。exitRestoring = 退出恢复臂（成功簿记 lastWritten=nil resting
    /// 归位）；带宽执法臂（成功簿记 lastWritten=写入值 + flipCount +1 + persistLog
    /// 执法写计数——§2.3 成本告知；0.21.0 M1b 终审注记 b 措辞口径「翻转」→
    /// 「执法写」）。返回写入是否成功。
    @discardableResult
    private func hysteresisExecuteWriteLocked(
        enabled: Bool, exitRestoring: Bool, events: inout [LogEvent]
    ) -> Bool {
        guard let client = dischargeControlClientLocked else {
            events.append(LogEvent(
                category: .control, level: .error,
                message: "CHIE 迟滞写不可执行：控制面 client 缺席（可写判据与 client 判据失配——防御分支）"
            ))
            return false
        }
        do {
            try DischargeAdapterControl.setAdapterEnabled(enabled, client: client)
            let state = try DischargeAdapterControl.adapterState(client: client)
            guard state == enabled else {
                throw BackendError.verifyFailed(key: "CHIE", desired: enabled, actual: state ?? false)
            }
        } catch {
            events.append(LogEvent(
                category: .control, level: .warn,
                message: "CHIE 迟滞写失败（期望 \(enabled ? "0x00 使能" : "0x8 禁用")）：\(error)——下拍幂等重试（未挂载态交 §2.4 巡检兜底）"
            ))
            return false
        }
        if exitRestoring {
            hysteresisState.lastWrittenAdapterEnabled = nil   // resting 归位——退出静默
        } else {
            hysteresisState.lastWrittenAdapterEnabled = enabled
            hysteresisState.flipCount += 1
            // §2.3 执法写计数 persistLog（约 1 循环/天成本口径的观测面；措辞口径
            // 「翻转」→「执法写」——M1b 终审注记 b）。
            Self.persistLog("CHIE 迟滞执法写 #\(hysteresisState.flipCount)：\(enabled ? "0x00 恢复使能（percent ≤ target——回带）" : "0x8 适配器禁用（percent > target+滞回——越带）")")
        }
        events.append(LogEvent(
            category: .control, level: .info,
            message: "CHIE 迟滞执法：\(enabled ? "恢复 0x00（适配器使能）" : "禁用 0x8（适配器停充）")——实验性备用通道（域随写 target 保持双保险）"
        ))
        return true
    }

    /// §3.7 关断清理（第四处卫生）：域随写 100（先值后态 + 通知）+ off——杜绝
    /// 「UI 已停用、实际钉 75」（agent 每分钟跟随域值）。幂等：已 100 且 off → 零写
    ///（幂等守卫经 Topoff.shutdownCleanupNeeded 纯函数钉面——0.20.2 §2 off 持久化
    /// 跨重启兼容：重启 fresh lastWrittenLimit → 非 (100, off) → 一次幂等重写后
    /// 归位零写稳态）；**P3-2 评审修法：off 置位以写成功为条件**——失败不置位，
    /// 守卫允许带 off 缺席逐拍重试（「残留域值不滞留执法」不变量）。消费点（0.21.1
    /// §2.2 收缩为「真停用」）：汇聚点状态不变量（**仅 mode 非 active**——编排关
    /// ∧ 目标 ≥80 臂已删除）+ disable/restoreAndExit 事件路径。0.20.2 §2：off
    /// 关断为持久化触发源（命中拍诚实性快照落盘）。
    func topoffShutdownCleanupLocked(now: Date, events: inout [LogEvent]) {
        // 0.21.0 §2.1：全链清理含迟滞退出（off/关断语义不变；幂等——无挂载无 0x8
        // 驻留即零动作零日志）。事件路径（disable/restoreAndExit）无下拍 tick 兜底，
        // 同步恢复在此收口；恢复失败 → lastWritten 保留 → 下一拍清理/巡检重试。
        hysteresisExitLocked(events: &events)
        let honestyBefore = topoffState
        defer { persistTopoffHonestyStateLocked(previous: honestyBefore) }
        guard Topoff.shutdownCleanupNeeded(
            lastWrittenLimit: topoffState.lastWrittenLimit, off: topoffState.off
        ) else { return }
        let written = topoffExecuteWriteLocked(limit: Topoff.shutdownLimit, now: now, events: &events)
        guard written else {
            events.append(LogEvent(
                category: .control, level: .warn,
                message: "topoff 关断清理写失败——off 不置位，下拍重试（残留域值不滞留执法不变量）"
            ))
            return
        }
        topoffState.off = true
        topoffState.healProbeActive = false
        events.append(LogEvent(
            category: .control, level: .info,
            message: "topoff 关断清理：域随写 100 + 通道 off（sub80State=off——防 UI 已停用、域值残留钉 75）"
        ))
    }

    /// 0.21.0 §2.1 迟滞退出（关断清理全链挂点；幂等）：挂载解除 + 0x8 驻留恢复。
    /// 无挂载且无 0x8 驻留 → 零动作（关断清理逐拍调用路径的静默守卫）。恢复失败 →
    /// lastWritten 保留 → 下一拍清理重试 / §2.4 残留巡检兜底（mounted=false 即恢复
    /// 巡检执法）。成功 → lastWritten=nil（resting 归位——后续清理拍零动作零日志）。
    func hysteresisExitLocked(events: inout [LogEvent]) {
        guard hysteresisState.mounted || hysteresisState.lastWrittenAdapterEnabled == false else {
            return
        }
        let hadResidual = hysteresisState.lastWrittenAdapterEnabled == false
        hysteresisState.mounted = false
        if hadResidual {
            if hysteresisExecuteWriteLocked(enabled: true, exitRestoring: true, events: &events) {
                Self.persistLog("CHIE 迟滞关断清理：0x00 恢复已归位（残留禁用不滞留）")
            }
        } else {
            Self.persistLog("CHIE 迟滞关断清理：挂载解除（无 0x8 驻留——零写归位）")
        }
    }
}
