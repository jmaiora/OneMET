import Foundation

// DemoMode.swift — a switch for showing the app in public without the owner's health data.
//
// With demo mode on, the app runs on SampleData only: no Apple Health reads, no Dexcom /
// LibreLinkUp / Nightscout polling, a made-up profile, and OneMET Pro unlocked so every
// screen can be shown. Everything a store saves goes under demo-prefixed keys, so editing
// the demo profile or "deleting" a demo workout never touches the real settings, and
// switching back brings the real app back exactly as it was.
//
// The switch is offered only in TestFlight (and debug) builds. An App Store install never
// shows it and never reads the flag as on, so a stray setting can't put a real user's app
// on sample data.
enum DemoMode {
    /// UserDefaults key of the switch. RootView's container watches it with @AppStorage and
    /// rebuilds the whole app when it flips, so every store starts again in the new mode.
    static let storageKey = "onemet.demoMode"

    /// TestFlight installs carry a sandbox receipt; App Store installs don't.
    static var isAvailable: Bool {
        #if DEBUG
        return true
        #else
        return Bundle.main.appStoreReceiptURL?.lastPathComponent == "sandboxReceipt"
        #endif
    }

    static var isOn: Bool {
        isAvailable && UserDefaults.standard.bool(forKey: storageKey)
    }

    /// The key a store should persist under: the real one, or a separate demo copy.
    static func key(_ base: String) -> String { isOn ? "demo." + base : base }

    /// The profile a fresh demo starts from. Fictional on purpose: this is what appears on
    /// screen in front of an audience.
    static var profile: UserProfile {
        var p = UserProfile()
        p.name = "Alex Demo"
        p.diabetesType = .type1
        p.diagnosisYear = 2012
        p.weightKg = 70
        p.insulinDelivery = .pump
        return p
    }
}
