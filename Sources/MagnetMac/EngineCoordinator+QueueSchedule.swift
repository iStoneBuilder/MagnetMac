import Foundation
import MagnetMacCore

/// 阶段二扩展：队列管理 / 做种管理 / 定时调度的协调器入口
extension EngineCoordinator {
    /// 队列移动（批量；下载与做种队列统一排序）
    func moveTorrents(_ ids: [Int], direction: QueueDirection) async {
        var errors: [String] = []
        for id in ids {
            do {
                try await engine.moveTorrent(id: id, direction: direction)
            } catch {
                errors.append(error.localizedDescription)
            }
        }
        lastError = errors.isEmpty ? nil : errors.joined(separator: "\n")
    }

    /// 单任务做种率目标；enabled = false 恢复跟随全局
    func setSeedRatio(id: Int, limit: Double, enabled: Bool) async {
        do {
            try await engine.setSeedRatio(id: id, limit: limit, enabled: enabled)
            lastError = nil
        } catch {
            lastError = "设置做种率失败：\(error.localizedDescription)"
        }
    }

    /// 读取当前会话设置（设置页展示原生调度配置用）
    func fetchSessionSettings() async -> SessionSettings? {
        guard case .running = engineState else { return nil }
        return try? await engine.sessionSettings()
    }

    /// 读-改-写：只更新调度相关字段，不覆盖其它会话设置
    func updateAltSpeedSchedule(_ configure: (inout SessionSettings) -> Void) async {
        guard case .running = engineState else { return }
        do {
            var current = try await engine.sessionSettings()
            configure(&current)
            try await engine.updateSessionSettings(current)
            lastError = nil
        } catch {
            lastError = "写入调度设置失败：\(error.localizedDescription)"
        }
    }

    /// 应用级调度规则变更后重新评估
    func scheduleRuleDidChange() async {
        await scheduler.updateRule(settings.scheduleRule)
    }
}
