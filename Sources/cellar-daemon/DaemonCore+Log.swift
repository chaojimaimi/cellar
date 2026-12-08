import Foundation
import os
import CellarCore

// MARK: - daemon.log 自写（0.23.11 B5-4 双路线统一）+ 行首时间戳（0.23.26）
//
// 0.23.26 维护充满感知修正：daemon.log 自写段（DaemonCore+Topoff.swift 尾段
// `// MARK: - daemon.log 自写` 起）原样迁入本文件——Topoff 文件存量已超 800 行硬上限，
// 本批新增的行首时间戳成员不再向其追加。迁出为零语义搬家（成员、修饰符、次序零改动；
// persistLog/runProcessCapture 保持 internal 供跨文件调用，其余成员文件内 private）。
// 时间戳格式化与自写主体只经 `logTimestamp()` 一点耦合，且**必须在 logLock 持有期间
// 调用**（DateFormatter 非线程安全——见调用点 writeDaemonLog 步骤 3）。
// 安全源钉（CellarCoreCheck 纵深-6/7/8/13）随迁读本文件。

extension DaemonCore {

    /// daemon.log 行首时间戳格式化器（0.23.26 维护充满感知修正（2026-12-07）——
    /// 12-07 事故取证时 daemon.log 无时间戳，只能靠 os_log 启动态旁证定时刻）。
    /// en_US_POSIX + 固定格式：不受用户区域/12·24 小时制影响。DateFormatter 非线程
    /// 安全——**仅在 logLock 持有期间使用**（watchdog 独立队列遗言同样经 logLock 串行）。
    private static let logTimestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter
    }()

    /// 行首时间戳（本地时区、墙钟——**仅展示用**，与看门狗清醒时钟无关）。时区
    /// 每次调用刷新（系统时区变更即时跟随）。⚠️ 锁内调用（logLock 持有期间）。
    private static func logTimestamp() -> String {
        logTimestampFormatter.timeZone = .current
        return logTimestampFormatter.string(from: Date())
    }

    // MARK: - daemon.log 自写（0.23.11 B5-4 双路线统一）

    /// 文件日志目录/路径（CLI DaemonInstaller.logDirectory 同值——install 建目录
    /// 路线与 daemon 自写路线同目录；App BTM 路线无人建目录 → 本函数自建）。
    private static let daemonLogDirectory = "/Library/Logs/Cellar"
    private static let daemonLogPath = daemonLogDirectory + "/daemon.log"
    /// 轮转档（单份，覆盖旧档）。
    private static let daemonLogRotatedPath = daemonLogDirectory + "/daemon.log.1"
    /// rotate 阈值（≥8MB 轮转单份 daemon.log.1）。
    private static let daemonLogRotateBytes = 8 * 1024 * 1024
    /// 文件日志全程串行锁（stat/rotate/open/write）：DaemonCore 主锁内约 40 处
    /// persistLog 调用 + main.swift watchdog 独立队列遗言路径 ≥1 处例外——本锁
    /// 串行化文件面（R6：遗言与主线程并发写互不撕裂；O_APPEND 单写原子兜底）。
    private static let logLock = NSLock()
    /// 文件日志失败一次性告警标记（logLock 内访问——B3-1 词表缓存同款纪律）。
    nonisolated(unsafe) private static var daemonLogFailureAnnounced = false
    /// 文件日志降级告警通道（一次性 error，防每刷）。
    private static let daemonLogLogger = Logger(subsystem: "com.cellar", category: "daemon-log")

    /// 关键动作持久日志（0.23.11 B5-4 双路线统一）：stderr 保留（进程调试）+
    /// 自写 /Library/Logs/Cellar/daemon.log（**root:admin 0640**——与 daemon 鉴权
    /// 边界一致：admin 组可读排障，非 admin 本地用户不可读；8MB rotate 单份
    /// daemon.log.1）。**不依赖 launchd StandardErrorPath**（App BTM 路线内嵌
    /// plist 无该键——spawn 失败教训注释钉死；CLI 手工路线模板 0.23.11 起同步
    /// 删除，两路线日志统一由本函数承担）。**并发模型（plan-reviewer P2-a 修订）**：
    /// DaemonCore 锁内约 40 处调用 + watchdog 独立队列 ≥1 处例外（main.swift:199-216
    /// 遗言路径）——writeDaemonLog 自带 static NSLock 串行化 stat/rotate/open/write。
    /// 写失败降级 stderr-only + 一次性 os_log error（不每刷）。0.20.1 P0 溯源目标
    /// 在 App 主路线达成（0.20.1 时点 stderr 输出被 launchd 丢弃——persistLog 旧注记）。
    static func persistLog(_ message: String) {
        FileHandle.standardError.write(Data((message + "\n").utf8))
        writeDaemonLog(message)
    }

    /// daemon.log 自写（stderr 之外的第二落点）。全程持 logLock；任一失败 →
    /// 本函数 return（stderr-only 降级）+ 一次性 error——stderr 主路径永不失效。
    /// 步骤：①目录防护（CWE-59/61——投毒目录下 append-open 跟随 symlink = root
    /// 写任意文件，先于一切写路径判定）；②rotate ≥8MB（rename 前收敛属主/权限）；
    /// ③append 写 + 属主/权限定版（每次写路径双保，无需独立自举收敛段）。
    private static func writeDaemonLog(_ message: String) {
        logLock.lock()
        defer { logLock.unlock() }

        // 1. 目录防护先行：照 AppSide/CLI 目录纪律同款判定 verifyRootOwnedDirectory
        //    （uid==0 ∧ 无组/其他写位）。已存在且判定不过 → 疑似预创建投毒目录，
        //    不写文件日志（日志非关键路径，不 fail-secure 退出）。目录合规后
        //    （root 专属写位）+ 步骤 1.5 文件形态守卫在位，chown/chmod 收敛安全。
        var directoryStatus = stat()
        if stat(daemonLogDirectory, &directoryStatus) == 0 {
            guard verifyRootOwnedDirectory(path: daemonLogDirectory) else {
                announceFileLogDegraded("数据目录疑似非 root 属主，文件日志停用")
                return
            }
        } else {
            // 不存在 → createDirectory（root 上下文建）+ 归一化 root:wheel 0755
            // （照 CLI install/main.swift 自举先例）+ 复核一次 verifyRootOwnedDirectory
            // （stat→createDirectory 单调用窗闭窗——不过则当次降级 stderr-only）。
            do {
                try FileManager.default.createDirectory(
                    atPath: daemonLogDirectory, withIntermediateDirectories: true)
            } catch {
                announceFileLogDegraded("日志目录创建失败（\(error.localizedDescription)）")
                return
            }
            // B5 评审 P1 修复：createDirectory 对已存在目录静默成功——stat(ENOENT)
            // → create 之间的竞速窗内（/Library/Logs 组可写降级态）攻击者可植入投毒
            // 目录；**无条件 chown 会把投毒目录洗白成合规态**（摧毁 uid 证据）——照
            // CLI install P1-1 纪律（PlaceholderCommands「无条件 chown 会洗白」）：
            // uid≠0 的既有目录 chown 前拒，人工处置。
            var createdStatus = stat()
            if stat(daemonLogDirectory, &createdStatus) == 0,
               createdStatus.st_uid != 0 {
                announceFileLogDegraded("新建日志目录属主非 root（疑似竞态预创建），文件日志停用")
                return
            }
            chown(daemonLogDirectory, 0, 0)
            chmod(daemonLogDirectory, 0o755)
            guard verifyRootOwnedDirectory(path: daemonLogDirectory) else {
                announceFileLogDegraded("数据目录疑似非 root 属主，文件日志停用")
                return
            }
        }

        // 1.5 门后文件形态守卫（B5 评审 P1 修复）：目录复核只查目录属性面——竞态
        //    洗白形态下目录内的 daemon.log 可能是 symlink，步骤 2 的 chown/chmod 与
        //    步骤 3 的 open 均跟随 symlink = root 追写原语（如 /etc/sudoers 被改属主
        //    权限）。lstat 不跟随：存在且非普通文件（S_IFREG）→ 降级返回（与 B5-1
        //    同款纪律）；不存在（首写）→ 直接进 rotate/append。
        var fileLinkStatus = stat()
        if lstat(daemonLogPath, &fileLinkStatus) == 0,
           (fileLinkStatus.st_mode & S_IFMT) != S_IFREG {
            announceFileLogDegraded("日志文件形态异常（非普通文件，疑似符号链接），文件日志停用")
            return
        }

        // 2. rotate：写前 stat daemon.log size ≥ 8MB → rename 前对将轮转文件
        //    chown root:admin + chmod 0640（daemon.log.1 收敛挂此，与 daemon.log
        //    同批）→ rename 原子覆盖旧档。
        var logStatus = stat()
        if stat(daemonLogPath, &logStatus) == 0,
           logStatus.st_size >= off_t(daemonLogRotateBytes) {
            chown(daemonLogPath, 0, 80)   // root:admin（gid 80——鉴权模型信任 admin 组）
            chmod(daemonLogPath, 0o640)
            if rename(daemonLogPath, daemonLogRotatedPath) != 0 {
                announceFileLogDegraded("日志轮转 rename 失败（errno \(errno)）——本拍继续 append")
            }
        }

        // 3. append 写 + 属主/权限定版（root:admin 0640）：open mode 受 umask、
        //    launchd 历史建档 0644——每次写路径双保（chown/chmod），launchd 历史
        //    档在目录门 + logLock 内的首写即被矫正，无需独立自举收敛段。0.23.26：
        //    行首时间戳（yyyy-MM-dd HH:mm:ss 本地时区）仅进 daemon.log——stderr 行
        //    不带（persistLog 两行字面量是测试源钉 纵深-6，不得改动）。
        let fd = open(daemonLogPath, O_CREAT | O_WRONLY | O_APPEND, 0o640)
        guard fd >= 0 else {
            announceFileLogDegraded("日志文件打开失败（errno \(errno)）")
            return
        }
        chown(daemonLogPath, 0, 80)
        chmod(daemonLogPath, 0o640)
        let line = Data((Self.logTimestamp() + " " + message + "\n").utf8)
        let written = line.withUnsafeBytes { raw -> Int in
            guard let base = raw.baseAddress else { return -1 }
            return write(fd, base, raw.count)
        }
        close(fd)
        if written < line.count {
            announceFileLogDegraded("日志写入失败（written \(written)/\(line.count)）")
        }
    }

    /// 文件日志降级一次性告警（daemonLogFailureAnnounced 防刷屏；stderr 主路径
    /// 永不失效，降级仅指文件侧——日志非关键路径不阻塞执法动作）。
    private static func announceFileLogDegraded(_ reason: String) {
        guard !daemonLogFailureAnnounced else { return }
        daemonLogFailureAnnounced = true
        daemonLogLogger.error("daemon 文件日志停用（stderr-only 降级）：\(reason, privacy: .public)")
    }

    /// 子进程捕获（stdout+stderr 合并 + 退出码；DoctorCommand 同款实现——daemon root
    /// 上下文运行 defaults/notifyutil）。
    /// 0.20.1 P0 健壮性（真机 wedge 事件——走查②）：
    /// ①**先 read-to-EOF 后收尸**（原实现先 wait 后读——子进程输出塞满 64KB 管道
    ///   缓冲时子进程阻塞写、父进程阻塞等退出，互等死锁形态；read-to-EOF
    ///   在子进程退出/关闭 stdout 时自然返回，顺序不可倒置）；
    /// ②**10s 看门狗 terminate**（子进程挂起不永久持锁楔死 daemon）。
    /// 0.20.1 P0 死锁根治（真机 wedge 事件二——放电收尾拍，sample 线程栈实证）：
    /// ③**禁用 waitUntilExit——它在调用线程内嵌 RunLoop 等待**，等待期间主线程
    ///   心跳 timer 回调重入 performTickLocked，对同一线程已持有的状态锁
    ///   psynch 死锁（XPC handlePeerEvent 等锁全灭=daemon 整体失联）。改用
    ///   terminationHandler 信号 DispatchSemaphore——Foundation 在内部 GCD 线程
    ///   回调，不触碰调用方 RunLoop，重入路径不存在；wait 带 5s 兜底（EOF 后
    ///   信号通常已先行到达；超时再补 terminate 并短等，保证 terminationStatus
    ///   只在退出后读取）。
    static func runProcessCapture(
        _ executablePath: String, _ arguments: [String]
    ) -> (output: String, exitCode: Int32) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        // R3-P3 纪律：terminationHandler 前置于 run()——run 与赋值间隙退出的窄窗
        // 不再依赖 Foundation 追溯回调行为。
        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }
        do {
            try process.run()
        } catch {
            return ("", -1)
        }
        let watchdog = DispatchWorkItem {
            if process.isRunning { process.terminate() }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + .seconds(Topoff.subprocessTimeoutSeconds), execute: watchdog)
        // 先读至 EOF（子进程退出或被看门狗 terminate 时返回），再等退出信号收尸
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        if exited.wait(timeout: .now() + .seconds(5)) == .timedOut {
            if process.isRunning { process.terminate() }
            _ = exited.wait(timeout: .now() + .seconds(5))
        }
        watchdog.cancel()
        let exitCode = process.terminationStatus
        return (String(data: data, encoding: .utf8) ?? "", exitCode)
    }
}
