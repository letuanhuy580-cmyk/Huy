import Foundation

/// "Truyền ẩn": one setting with two mutually exclusive behaviours when FloatWeb leaves the foreground.
/// The engine reads this same value, so the checkmark in Settings always matches what the app does.
enum HiddenAirPlayMode: String, CaseIterable {
    case pip
    case noPiP

    static let defaultsKey = "floatweb.hiddenAirPlayMode"

    static var current: HiddenAirPlayMode {
        let defaults = UserDefaults.standard
        if let raw = defaults.string(forKey: defaultsKey), let mode = HiddenAirPlayMode(rawValue: raw) {
            return mode
        }
        // Earlier builds had a separate auto-PiP switch. Keep the choice of anyone who turned it off.
        if defaults.object(forKey: "floatweb.autoPiP.enabled") as? Bool == false {
            return .noPiP
        }
        return .pip
    }

    func save() {
        UserDefaults.standard.set(rawValue, forKey: Self.defaultsKey)
    }

    var title: String {
        switch self {
        case .pip: return "Có PiP"
        case .noPiP: return "Không PiP"
        }
    }

    var detail: String {
        switch self {
        case .pip:
            return "Thử mở PiP khi bạn rời app và có nút PiP trong menu. Thường ổn định hơn; iOS có thể giới hạn khung hình."
        case .noPiP:
            return "FloatWeb không tự mở PiP. Có thể kém ổn định hơn: video có phát tiếp lên TV khi rời app hay không là do iOS và trang web."
        }
    }

    var symbol: String {
        switch self {
        case .pip: return "pip"
        case .noPiP: return "rectangle.slash"
        }
    }
}
