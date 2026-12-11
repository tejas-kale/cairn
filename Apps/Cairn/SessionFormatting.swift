import Foundation

/// Session dates and lengths as Cairn shows them, on the Mac and the iPhone.
enum SessionFormatting {
    /// "Tue 21:00", for Move to buttons.
    static func weekdayAndTime(_ date: Date, calendar: Calendar = .current) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "en_GB")
        formatter.dateFormat = "EEE"
        return "\(formatter.string(from: date)) \(time(date, calendar: calendar))"
    }

    static func time(_ date: Date, calendar: Calendar = .current) -> String {
        let hour = calendar.component(.hour, from: date)
        let minute = calendar.component(.minute, from: date)
        return String(format: "%02d:%02d", hour, minute)
    }

    static func day(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let day = calendar.startOfDay(for: date)
        let today = calendar.startOfDay(for: now)
        if day == today { return "Today" }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: today), day == tomorrow {
            return "Tomorrow"
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: today), day == yesterday {
            return "Yesterday"
        }
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "en_GB")
        formatter.dateFormat = "EEE d MMM"
        return formatter.string(from: date)
    }

    static func length(minutes: Int) -> String {
        switch minutes {
        case 30: return "30 min"
        case 60: return "1 hour"
        case 90: return "1½ hours"
        case 120: return "2 hours"
        default:
            if minutes > 0, minutes % 60 == 0 {
                let hours = minutes / 60
                return hours == 1 ? "1 hour" : "\(hours) hours"
            }
            return "\(minutes) min"
        }
    }
}
