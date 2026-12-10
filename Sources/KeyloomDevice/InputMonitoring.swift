import IOKit.hid

/// macOS lets an app read a keyboard's reports, which the wireless link needs, only with Input Monitoring.
/// Only the user can grant it, in System Settings or in the prompt macOS shows.
public enum InputMonitoring {
    public enum State: Sendable { case granted, denied, unknown }

    public static var state: State {
        switch IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) {
        case kIOHIDAccessTypeGranted: .granted
        case kIOHIDAccessTypeDenied: .denied
        default: .unknown
        }
    }

    /// Shows the macOS prompt if the user has not decided yet.
    public static func ask() { _ = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent) }

    public static let settingsURL = "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"
}
