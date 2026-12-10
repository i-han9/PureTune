import SwiftUI

/// 离线验收可增强辅助功能偏好，但绝不覆盖用户已启用的系统保护。
struct ShellAccessibilityOverrides {
    var reduceTransparency = false
    var increaseContrast = false
    var reduceMotion = false
}

private struct ShellAccessibilityOverridesKey: EnvironmentKey {
    static let defaultValue = ShellAccessibilityOverrides()
}

extension EnvironmentValues {
    var shellAccessibilityOverrides: ShellAccessibilityOverrides {
        get { self[ShellAccessibilityOverridesKey.self] }
        set { self[ShellAccessibilityOverridesKey.self] = newValue }
    }

    var shellReduceTransparency: Bool {
        accessibilityReduceTransparency || shellAccessibilityOverrides.reduceTransparency
    }

    var shellIncreaseContrast: Bool {
        colorSchemeContrast == .increased || shellAccessibilityOverrides.increaseContrast
    }

    var shellReduceMotion: Bool {
        accessibilityReduceMotion || shellAccessibilityOverrides.reduceMotion
    }
}
