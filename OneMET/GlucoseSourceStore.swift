import Foundation
import Security

// GlucoseSourceStore.swift — persists the Nightscout config (URL + enabled in
// UserDefaults, secret in the Keychain).

enum Keychain {
    static func set(_ value: String, for key: String) {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrAccount as String: key]
        SecItemDelete(base as CFDictionary)
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        SecItemAdd(add as CFDictionary, nil)
    }
    static func get(_ key: String) -> String? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                     kSecAttrAccount as String: key,
                                     kSecReturnData as String: true,
                                     kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
    static func delete(_ key: String) {
        SecItemDelete([kSecClass as String: kSecClassGenericPassword,
                       kSecAttrAccount as String: key] as CFDictionary)
    }
}

@MainActor
final class GlucoseSourceStore: ObservableObject {
    @Published var config: NightscoutConfig { didSet { persist() } }
    @Published var dexcom: DexcomConfig { didSet { persistDexcom() } }
    @Published var libre: LibreLinkUpConfig { didSet { persistLibre() } }

    // Demo mode reads and writes a separate, empty set: no real account, password or
    // token is loaded, shown in an editor or polled.
    private let urlKey = DemoMode.key("onemet.ns.url")
    private let enabledKey = DemoMode.key("onemet.ns.enabled")
    private let tokenKey = DemoMode.key("onemet.ns.token")

    private let dexUserKey = DemoMode.key("onemet.dex.user")
    private let dexEnabledKey = DemoMode.key("onemet.dex.enabled")
    private let dexOusKey = DemoMode.key("onemet.dex.ous")
    private let dexPassKey = DemoMode.key("onemet.dex.pass")

    private let libreEmailKey = DemoMode.key("onemet.libre.email")
    private let libreRegionKey = DemoMode.key("onemet.libre.region")
    private let libreEnabledKey = DemoMode.key("onemet.libre.enabled")
    private let librePassKey = DemoMode.key("onemet.libre.pass")

    init() {
        let url = UserDefaults.standard.string(forKey: urlKey) ?? ""
        let enabled = UserDefaults.standard.bool(forKey: enabledKey)
        let secret = Keychain.get(tokenKey) ?? ""
        config = NightscoutConfig(urlString: url, secret: secret, enabled: enabled)

        let dexUser = UserDefaults.standard.string(forKey: dexUserKey) ?? ""
        let dexEnabled = UserDefaults.standard.bool(forKey: dexEnabledKey)
        let dexOus = UserDefaults.standard.object(forKey: dexOusKey) as? Bool ?? true
        let dexPass = Keychain.get(dexPassKey) ?? ""
        dexcom = DexcomConfig(username: dexUser, password: dexPass, ous: dexOus, enabled: dexEnabled)

        let libreEmail = UserDefaults.standard.string(forKey: libreEmailKey) ?? ""
        let libreRegion = UserDefaults.standard.string(forKey: libreRegionKey) ?? "eu"
        let libreEnabled = UserDefaults.standard.bool(forKey: libreEnabledKey)
        let librePass = Keychain.get(librePassKey) ?? ""
        libre = LibreLinkUpConfig(email: libreEmail, password: librePass,
                                  region: libreRegion, enabled: libreEnabled)
    }

    private func persist() {
        UserDefaults.standard.set(config.urlString, forKey: urlKey)
        UserDefaults.standard.set(config.enabled, forKey: enabledKey)
        if config.secret.isEmpty { Keychain.delete(tokenKey) }
        else { Keychain.set(config.secret, for: tokenKey) }
    }

    private func persistDexcom() {
        UserDefaults.standard.set(dexcom.username, forKey: dexUserKey)
        UserDefaults.standard.set(dexcom.enabled, forKey: dexEnabledKey)
        UserDefaults.standard.set(dexcom.ous, forKey: dexOusKey)
        if dexcom.password.isEmpty { Keychain.delete(dexPassKey) }
        else { Keychain.set(dexcom.password, for: dexPassKey) }
    }

    private func persistLibre() {
        UserDefaults.standard.set(libre.email, forKey: libreEmailKey)
        UserDefaults.standard.set(libre.region, forKey: libreRegionKey)
        UserDefaults.standard.set(libre.enabled, forKey: libreEnabledKey)
        if libre.password.isEmpty { Keychain.delete(librePassKey) }
        else { Keychain.set(libre.password, for: librePassKey) }
    }
}
