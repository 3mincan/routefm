import Foundation

/// The shared secret behind wireless access, kept in iCloud key-value storage.
///
/// Only devices signed into the same Apple Account see the same value, which is what restricts
/// wireless access to "my own iPhone". Without iCloud there is no secret and only the cable works.
@MainActor
public enum LinkPairing {
    static let key = "linkPairingSecret"

    /// The Mac creates the secret on first use; the phone only reads it.
    public static func secret(createIfMissing: Bool) -> Data? {
        let store = NSUbiquitousKeyValueStore.default
        store.synchronize()
        if let secret = store.data(forKey: key), secret.count == 32 { return secret }
        // Without iCloud the value stays local and never reaches the phone, so the cable is still required.
        guard createIfMissing else { return nil }
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { return nil }
        let secret = Data(bytes)
        store.set(secret, forKey: key)
        store.synchronize()
        return secret
    }

    /// Posted when another device changed the secret (e.g. it arrived from the Mac).
    public static var didChangeNotification: Notification.Name {
        NSUbiquitousKeyValueStore.didChangeExternallyNotification
    }
}
