import ArgumentParser

/// cellar CLI 根命令（WP5 规格 §0.1 命令树）。
///
/// 读写子命令齐备：控制写路径（set/enable/disable）经 root 守护进程 XPC 执行，
/// 安装/卸载走 sudo 手工路线（与 App 的 SMAppService 托管路线互斥，双向守卫）。
@main
struct Cellar: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "cellar",
        abstract: "macOS 电池管理工具（限充管理 + 诊断；App 菜单栏面板见项目主页）",
        // WP2' L1：与 DaemonXPC.daemonVersion 同步——**随 daemonVersion 同步——
        // 仅 daemon 行为/协议变更时 bump（0.23.17 起纪律显式化，App-only 批
        // 不动）**（0.20.1 起漏更停在 0.20.0，0.22.1 批修正；防 CLI 对 stale
        // daemon 诊断混淆，评审 F-3 同款核对依据）。0.23.25：维护充满退让批
        // （daemon 行为/协议变更——wire 追加 maintenanceFullChargeActive）；0.23.26：
        // 维护充满感知修正批（daemon 行为变更——wire 零 schema 变化）；0.23.27：
        // 深审第一批静默失效修复批（daemon 行为变更——wire 零 schema 变化）；0.23.28：
        // 深审第二批睡眠钩子放行安全 + 风扇 Md=3 判读批（daemon 行为变更——wire 零 schema 变化）；
        // 0.23.29：电源通知钩子初始化顺序修复批（daemon 行为变更——wire 零 schema 变化）。
        version: "0.23.29-alpha",
        subcommands: [
            StatusCommand.self,
            DoctorCommand.self,
            SetCommand.self,
            EnableCommand.self,
            DisableCommand.self,
            InstallCommand.self,
            UninstallCommand.self,
            CalibrateCommand.self,
        ]
    )
}