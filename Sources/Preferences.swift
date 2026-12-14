import Foundation

/// All persisted keys live here so a rename never silently breaks an old setting.
enum Prefs {
    static let enabled = "enabled"
    static let debug = "debug"
    static let debugNoRowURLs = "debugNoRowURLs"
    static let lastByApp = "lastByApp"
    static let loginItemSet = "loginItemSet"
    static let placement = "namae.placement"
    static let textSize = "namae.textSize"
    static let theme = "namae.theme"
    static let wordWrap = "namae.wordWrap"
    static let hidePathBar = "namae.hidePathBar"
    static let legacyHidePathBar = "namae.hideBreadcrumb"
}
