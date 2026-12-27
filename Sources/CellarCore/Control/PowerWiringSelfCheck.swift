import Foundation

/// 电源通知接线自检：守护进程启动时核对「消息类型常量 / 维护充满通知名」已就绪。
/// 背景（0.23.29 根因）：main.swift 是顶层代码文件，声明在 CFRunLoopRun() 之后的全局永不初始化；
/// 常量为 0 时电源回调静默忽略一切消息，内核每次合盖睡眠等满 30 秒。
public enum PowerWiringSelfCheck {
    public static let canSystemSleep: UInt32 = 0xE000_0270
    public static let systemWillSleep: UInt32 = 0xE000_0280
    public static let hasPoweredOn: UInt32 = 0xE000_0300

    /// 第一条发现的问题（点名变量）；全部就绪 → nil。
    public static func problem(canSystemSleep: UInt32, systemWillSleep: UInt32,
                               hasPoweredOn: UInt32, notifyNameLoaded: Bool) -> String? {
        // 值按十六进制打印，与源码里的写法同口径。
        if canSystemSleep != self.canSystemSleep {
            return "kIOMessageCanSystemSleep = 0x" + String(canSystemSleep, radix: 16)
                + "（期望 0x" + String(self.canSystemSleep, radix: 16) + "）——声明位置在顶层代码之后，未初始化"
        }
        if systemWillSleep != self.systemWillSleep {
            return "kIOMessageSystemWillSleep = 0x" + String(systemWillSleep, radix: 16)
                + "（期望 0x" + String(self.systemWillSleep, radix: 16) + "）——声明位置在顶层代码之后，未初始化"
        }
        if hasPoweredOn != self.hasPoweredOn {
            return "kIOMessageSystemHasPoweredOn = 0x" + String(hasPoweredOn, radix: 16)
                + "（期望 0x" + String(self.hasPoweredOn, radix: 16) + "）——声明位置在顶层代码之后，未初始化"
        }
        if !notifyNameLoaded {
            return "maintenanceFullChargeNotifyName 为空——声明位置在顶层代码之后，未初始化"
        }
        return nil
    }
}
