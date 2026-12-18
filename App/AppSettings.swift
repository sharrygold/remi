import Foundation

/// Every preference key in one place. Values live in UserDefaults; Settings edits them with @AppStorage
/// and the app reacts to `UserDefaults.didChangeNotification`.
enum SettingsKey {
    static let autoTuck = "autoTuck"
    static let showCount = "showBadge"
    static let hideFromRecordings = "hideFromRecordings"
    static let showOverFullScreen = "showOverFullScreen"
    static let reminders = "remindersEnabled"
    /// Minutes after midnight on the due day.
    static let reminderMinutes = "reminderMinutes"
    static let hotKeyCode = "hotKeyCode"
    static let hotKeyModifiers = "hotKeyModifiers"
    static let hotKeyDisplay = "hotKeyDisplay"
    static let saveTabKeyCode = "saveTabKeyCode"
    static let saveTabModifiers = "saveTabModifiers"
    static let saveTabDisplay = "saveTabDisplay"
    static let clipboardNudge = ClipboardNudge.preferenceKey
    static let preferredBrowser = LinkOpener.preferenceKey
    static let welcomeSeen = "welcomeSeen"
    /// "system", "light" or "dark". Separate from Plumage, which only colours the companion and accent.
    static let appearance = "appearance"
    /// With the perched bird, the panel opens against the edge with the bird tucked away.
    static let panelHugsEdge = "panelHugsEdge"

    /// Defaults agreed in Phase 0: tuck on, count shown, hidden from recordings, reminders on at 09:00, ⌃Space.
    static func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            autoTuck: true,
            showCount: true,
            hideFromRecordings: true,
            showOverFullScreen: true,
            reminders: true,
            appearance: "system",
            panelHugsEdge: false,
            reminderMinutes: 9 * 60,
            clipboardNudge: true,
            hotKeyCode: HotKeyCombo.standard.keyCode,
            hotKeyModifiers: HotKeyCombo.standard.modifiers,
            hotKeyDisplay: HotKeyCombo.standard.display,
            saveTabKeyCode: HotKeyCombo.saveTabStandard.keyCode,
            saveTabModifiers: HotKeyCombo.saveTabStandard.modifiers,
            saveTabDisplay: HotKeyCombo.saveTabStandard.display,
        ])
    }
}
