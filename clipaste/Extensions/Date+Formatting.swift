import Foundation

extension Date {
    // ⚡️ 性能关键：DateFormatter 创建成本高（约 0.1–1ms/个），列表每行每次渲染都会读取时间文案。
    // 这里静态缓存、配置后不再变更；NSDateFormatter 在 macOS 10.9+ 对只读格式化是线程安全的。
    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    private static let monthDayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "MM/dd"
        return formatter
    }()

    private static let fullDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy/MM/dd"
        return formatter
    }()

    private static let tooltipFormatStyle = Date.FormatStyle(date: .complete, time: .standard)

    /// 返回 "HH:mm" 格式的时间字符串，如 "22:30"
    var timeString: String {
        Self.timeFormatter.string(from: self)
    }

    /// 智能日期字符串：
    /// - 今天 → "今天"
    /// - 昨天 → "昨天"
    /// - 今年内 → "MM/dd"
    /// - 跨年 → "yyyy/MM/dd"
    var dateString: String {
        let calendar = Calendar.current
        if calendar.isDateInToday(self) {
            return String(localized: "今天")
        }
        if calendar.isDateInYesterday(self) {
            return String(localized: "昨天")
        }

        if calendar.isDate(self, equalTo: Date(), toGranularity: .year) {
            return Self.monthDayFormatter.string(from: self)
        }
        return Self.fullDateFormatter.string(from: self)
    }

    /// 悬浮提示用的完整时间文案（缓存 FormatStyle，避免每行渲染重复构建）
    var fullTooltipString: String {
        formatted(Self.tooltipFormatStyle)
    }
}
