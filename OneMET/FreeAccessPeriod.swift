import Foundation
import Security
import StoreKit

// FreeAccessPeriod.swift — the week of full access every person gets, counted from the day
// they downloaded OneMET, before the paywall ever appears.
//
// This is deliberately not Apple's introductory free trial. That one asks the person to
// subscribe first — Apple Account, Face ID, a card on file — and turns into a charge on day
// eight unless they cancel. Most people never get past that sheet, and someone still
// deciding whether an app about their diabetes is any good shouldn't have to hand over a
// payment method to find out. So the week is given by the app itself: everything unlocked,
// no purchase sheet, and the paywall appears only once it is over.
//
// Where the start date comes from, in order of preference:
//
//  1. `AppTransaction.originalPurchaseDate` — the day this Apple Account first got the app,
//     signed by Apple. It is the honest answer to "a week from install": it survives
//     deleting and reinstalling, it is the same on the person's iPhone and iPad, and it
//     cannot be moved by changing the device clock.
//  2. The first launch that asked, kept in the keychain, for when that transaction can't be
//     read — no network on first run, mainly. The keychain survives deleting the app, so a
//     reinstall doesn't hand out a fresh week either.
//
// A fallback date is marked as such, and replaced the first time Apple's own date can be
// read. That correction can only move the start earlier, never later: nobody gains days by
// launching offline.
enum FreeAccessPeriod {

    static let days = 7

    private static let service = "eus.ehu.onemet.freeaccess"
    private static let account = "start"

    private struct Stored {
        let date: Date
        /// False while the date is only "the first time we looked", not Apple's own.
        let authoritative: Bool
    }

    /// The day the week began. Call it on launch: the first call settles the date and every
    /// later call is a keychain read.
    static func start() async -> Date {
        let stored = read()
        if let stored, stored.authoritative { return stored.date }

        if let purchased = await originalPurchaseDate() {
            write(Stored(date: purchased, authoritative: true))
            return purchased
        }
        if let stored { return stored.date }

        let now = Date()
        write(Stored(date: now, authoritative: false))
        return now
    }

    static func end(from start: Date) -> Date {
        start.addingTimeInterval(TimeInterval(days) * 86_400)
    }

    /// Whole days left, rounded up, so the final day reads "1 day left" and not "0".
    static func daysLeft(end: Date, now: Date = Date()) -> Int {
        let seconds = end.timeIntervalSince(now)
        guard seconds > 0 else { return 0 }
        return Int(ceil(seconds / 86_400))
    }

    // MARK: Apple's own install date

    /// Never calls `AppTransaction.refresh()`: that can put a sign-in sheet in front of
    /// someone who has just opened the app, and a missing date is recoverable on the next
    /// launch. `shared` answers from the receipt already on the device whenever there is one.
    private static func originalPurchaseDate() async -> Date? {
        guard case .verified(let transaction)? = try? await AppTransaction.shared else { return nil }
        return transaction.originalPurchaseDate
    }

    // MARK: Keychain

    private static func read() -> Stored? {
        var query = baseQuery()
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data
        else { return nil }
        // "<seconds since 1970>|a" for Apple's date, "|f" for the first-launch fallback.
        let parts = String(decoding: data, as: UTF8.self).split(separator: "|")
        guard let seconds = TimeInterval(parts.first ?? "") else { return nil }
        return Stored(date: Date(timeIntervalSince1970: seconds), authoritative: parts.last == "a")
    }

    private static func write(_ stored: Stored) {
        let query = baseQuery()
        SecItemDelete(query as CFDictionary)
        var insert = query
        let body = "\(stored.date.timeIntervalSince1970)|\(stored.authoritative ? "a" : "f")"
        insert[kSecValueData as String] = Data(body.utf8)
        // AfterFirstUnlock, not WhenUnlocked: a background refresh may read this before the
        // person has unlocked the phone today, and a nil read would restart the week.
        insert[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(insert as CFDictionary, nil)
    }

    private static func baseQuery() -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }
}
