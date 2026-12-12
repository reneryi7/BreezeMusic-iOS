import Foundation
import CryptoKit
import Darwin
import Security

// MARK: - Device Hardware Info

public struct DeviceHardwareInfo: Codable, Hashable, Sendable {
    public var machineIdentifier: String
    public var marketingName: String
    public var brand: String
    public var manufacturer: String
    public var flavor: String
    public var isPad: Bool
    public var deviceCode: String
    public var displayDeviceName: String

    public init(
        machineIdentifier: String,
        marketingName: String,
        brand: String = "Apple",
        manufacturer: String = "Apple",
        flavor: String,
        isPad: Bool,
        deviceCode: String,
        displayDeviceName: String
    ) {
        self.machineIdentifier = machineIdentifier
        self.marketingName = marketingName
        self.brand = brand
        self.manufacturer = manufacturer
        self.flavor = flavor
        self.isPad = isPad
        self.deviceCode = deviceCode
        self.displayDeviceName = displayDeviceName
    }
}

// MARK: - DeviceIdentityProvider

/// Hardware-backed device identity generator separating iPhone (`IP`) and iPad (`PD`) scopes
/// to avoid multi-device login kick-out with BreezeMusic-Android or official clients.
public enum DeviceIdentityProvider: Sendable {
    private static let persistedDeviceIdentityKey = "breeze.device.identity.v1"

    /// Reads real hardware machine identifier via `sysctlbyname("hw.machine")`
    /// (falling back to `SIMULATOR_MODEL_IDENTIFIER` on Simulator).
    public static func currentMachineIdentifier() -> String {
        var size: size_t = 0
        guard sysctlbyname("hw.machine", nil, &size, nil, 0) == 0, size > 0 else {
            return "iPhone0,0"
        }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname("hw.machine", &buffer, &size, nil, 0) == 0 else {
            return "iPhone0,0"
        }
        let raw = String(cString: buffer).trimmingCharacters(in: .whitespacesAndNewlines)
        if raw == "x86_64" || raw == "arm64" || raw == "i386" {
            if let simId = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"],
               !simId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return simId.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return raw.isEmpty ? "iPhone0,0" : raw
    }

    /// Maps Apple `hw.machine` identifiers to human-readable marketing names.
    public static func marketingName(for machineIdentifier: String) -> String {
        let id = machineIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        if let mapped = machineNameTable[id] {
            return mapped
        }
        if id.hasPrefix("iPad") { return "iPad (\(id))" }
        if id.hasPrefix("iPhone") { return "iPhone (\(id))" }
        return id.isEmpty ? "iPhone" : id
    }

    public static func resolveHardwareInfo(machineIdentifier: String? = nil) -> DeviceHardwareInfo {
        let machine = (machineIdentifier ?? currentMachineIdentifier())
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveMachine = machine.isEmpty ? "iPhone0,0" : machine
        let isPad = effectiveMachine.lowercased().hasPrefix("ipad")
        let flavor = isPad ? "ipad" : "iphone"
        let marketing = marketingName(for: effectiveMachine)

        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
        let sanitizedCode = String(effectiveMachine.unicodeScalars.map {
            allowed.contains($0) ? Character($0) : "_"
        }).trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        let baseCode = sanitizedCode.isEmpty ? "ios_\(flavor)" : sanitizedCode
        let deviceCode = isPad ? "\(baseCode)-ipad" : "\(baseCode)-ios"
        let displayDeviceName = isPad ? "\(marketing) (iPad)" : marketing

        return DeviceHardwareInfo(
            machineIdentifier: effectiveMachine,
            marketingName: marketing,
            brand: "Apple",
            manufacturer: "Apple",
            flavor: flavor,
            isPad: isPad,
            deviceCode: deviceCode,
            displayDeviceName: displayDeviceName
        )
    }

    /// Lowercase 32-character MD5 hex digest matching Kugou protocol requirements.
    public static func md5Hex(_ text: String) -> String {
        let digest = Insecure.MD5.hash(data: Data(text.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// Computes Kugou `mid` as unsigned decimal integer string of `MD5(guid)` (exact parity with `BigInteger(md5(guid), 16).toString()`).
    public static func computeMid(forGuid guid: String) -> String {
        let hex = md5Hex(guid)
        return hexToUnsignedDecimalString(hex)
    }

    /// Generates an iPhone/iPad flavor-scoped 32-character hex GUID.
    public static func generateScopedGuid(
        flavor: String,
        seed: String = UUID().uuidString
    ) -> String {
        let normalizedFlavor = flavor.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let scope = normalizedFlavor == "ipad" ? "ipad" : "iphone"
        return md5Hex("breeze_ios_\(scope)_\(seed)")
    }

    /// Generates a device identifier token prefixed with `"IP"` (iPhone) or `"PD"` (iPad) plus 8 random uppercase alphanumeric characters.
    public static func generateScopedDev(isPad: Bool) -> String {
        let prefix = isPad ? "PD" : "IP"
        return prefix + secureRandomAlphanumeric(length: 8).uppercased()
    }

    /// Detects legacy synthetic client-side DFID values that must be replaced by server-registered DFIDs.
    public static func isLegacySynthesizedDfid(
        guid: String,
        dev: String,
        mid: String,
        candidate: String
    ) -> Bool {
        let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "-" { return true }
        let lower = trimmed.lowercased()
        if lower.hasPrefix("2localfallback") { return true }
        let fake1 = "2" + md5Hex("kugou_lite_dfid_\(guid)_\(dev)").prefix(23)
        let fake2 = "2" + md5Hex("kugou_lite_dfid_\(guid)_\(mid)").prefix(23)
        let fake3 = "2" + md5Hex("concept_dfid_\(guid)_\(mid)").prefix(23)
        let fake4 = "2" + md5Hex("kugou_lite_\(guid)_\(mid)_v1").prefix(23)
        return lower == fake1 || lower == fake2 || lower == fake3 || lower == fake4
    }

    public static func makeDeviceIdentity(
        guid: String? = nil,
        dev: String? = nil,
        dfid: String = "-",
        machineIdentifier: String? = nil
    ) -> DeviceIdentity {
        let hw = resolveHardwareInfo(machineIdentifier: machineIdentifier)
        let resolvedGuid = (guid?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
            ?? generateScopedGuid(flavor: hw.flavor)
        let resolvedDev = (dev?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
            ?? generateScopedDev(isPad: hw.isPad)
        let resolvedMid = computeMid(forGuid: resolvedGuid)
        let cleanDfid = dfid.trimmingCharacters(in: .whitespacesAndNewlines)
        let safeDfid = isLegacySynthesizedDfid(guid: resolvedGuid, dev: resolvedDev, mid: resolvedMid, candidate: cleanDfid)
            ? "-"
            : cleanDfid
        return DeviceIdentity(
            guid: resolvedGuid,
            mid: resolvedMid,
            dev: resolvedDev,
            mac: "02:00:00:00:00:00",
            dfid: safeDfid,
            brand: hw.brand,
            manufacturer: hw.manufacturer,
            model: hw.marketingName,
            deviceCode: hw.deviceCode,
            flavor: hw.flavor
        )
    }

    /// Loads an existing persisted `DeviceIdentity` from Keychain or creates and saves a new one.
    /// Existing `guid` / `mid` / `dev` values are strictly preserved across app upgrades.
    public static func loadOrCreatePersistedIdentity(
        keychain: KeychainStore,
        machineIdentifier: String? = nil
    ) -> DeviceIdentity {
        let hw = resolveHardwareInfo(machineIdentifier: machineIdentifier)
        if case .found(let stored) = keychain.readCodableFailSafe(DeviceIdentity.self, forKey: persistedDeviceIdentityKey),
           !stored.guid.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           !stored.dev.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let mid = stored.mid.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? computeMid(forGuid: stored.guid)
                : stored.mid
            let updated = DeviceIdentity(
                guid: stored.guid,
                mid: mid,
                dev: stored.dev,
                mac: stored.mac.isEmpty ? "02:00:00:00:00:00" : stored.mac,
                dfid: stored.dfid.isEmpty ? "-" : stored.dfid,
                brand: hw.brand,
                manufacturer: hw.manufacturer,
                model: hw.marketingName,
                deviceCode: hw.deviceCode,
                flavor: hw.flavor
            )
            if updated != stored {
                try? keychain.writeCodable(updated, forKey: persistedDeviceIdentityKey)
            }
            return updated
        }

        let created = makeDeviceIdentity(machineIdentifier: machineIdentifier)
        try? keychain.writeCodable(created, forKey: persistedDeviceIdentityKey)
        return created
    }

    public static func saveDfid(_ dfid: String, to keychain: KeychainStore, machineIdentifier: String? = nil) -> DeviceIdentity {
        var current = loadOrCreatePersistedIdentity(keychain: keychain, machineIdentifier: machineIdentifier)
        let clean = dfid.trimmingCharacters(in: .whitespacesAndNewlines)
        current.dfid = isLegacySynthesizedDfid(guid: current.guid, dev: current.dev, mid: current.mid, candidate: clean)
            ? "-"
            : clean
        try? keychain.writeCodable(current, forKey: persistedDeviceIdentityKey)
        return current
    }

    // MARK: - Internal Math & Random Helpers

    internal static func hexToUnsignedDecimalString(_ hex: String) -> String {
        var digits: [UInt8] = [0]
        for byte in hex.utf8 {
            let nibble: UInt32
            if byte >= 48 && byte <= 57 {
                nibble = UInt32(byte - 48)
            } else if byte >= 97 && byte <= 102 {
                nibble = UInt32(byte - 87)
            } else if byte >= 65 && byte <= 70 {
                nibble = UInt32(byte - 55)
            } else {
                continue
            }
            var carry = nibble
            for i in 0 ..< digits.count {
                let value = UInt32(digits[i]) * 16 + carry
                digits[i] = UInt8(value % 10)
                carry = value / 10
            }
            while carry > 0 {
                digits.append(UInt8(carry % 10))
                carry /= 10
            }
        }
        return String(digits.reversed().map { Character(UnicodeScalar(48 + $0)) })
    }

    private static func secureRandomAlphanumeric(length: Int) -> String {
        let alphabet = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ")
        var randomBytes = [UInt8](repeating: 0, count: length)
        let status = SecRandomCopyBytes(kSecRandomDefault, length, &randomBytes)
        if status != errSecSuccess {
            for i in 0 ..< length {
                randomBytes[i] = UInt8.random(in: 0 ... 255)
            }
        }
        var out = ""
        out.reserveCapacity(length)
        for b in randomBytes {
            out.append(alphabet[Int(b) % alphabet.count])
        }
        return out
    }

    // MARK: - Apple Hardware Identifier Table

    private static let machineNameTable: [String: String] = [
        // iPhone (iOS 17+ compatible models & recent releases)
        "iPhone11,2": "iPhone XS",
        "iPhone11,4": "iPhone XS Max",
        "iPhone11,6": "iPhone XS Max",
        "iPhone11,8": "iPhone XR",
        "iPhone12,1": "iPhone 11",
        "iPhone12,3": "iPhone 11 Pro",
        "iPhone12,5": "iPhone 11 Pro Max",
        "iPhone12,8": "iPhone SE (2nd gen)",
        "iPhone13,1": "iPhone 12 mini",
        "iPhone13,2": "iPhone 12",
        "iPhone13,3": "iPhone 12 Pro",
        "iPhone13,4": "iPhone 12 Pro Max",
        "iPhone14,2": "iPhone 13 Pro",
        "iPhone14,3": "iPhone 13 Pro Max",
        "iPhone14,4": "iPhone 13 mini",
        "iPhone14,5": "iPhone 13",
        "iPhone14,6": "iPhone SE (3rd gen)",
        "iPhone14,7": "iPhone 14",
        "iPhone14,8": "iPhone 14 Plus",
        "iPhone15,2": "iPhone 14 Pro",
        "iPhone15,3": "iPhone 14 Pro Max",
        "iPhone15,4": "iPhone 15",
        "iPhone15,5": "iPhone 15 Plus",
        "iPhone16,1": "iPhone 15 Pro",
        "iPhone16,2": "iPhone 15 Pro Max",
        "iPhone17,1": "iPhone 16 Pro",
        "iPhone17,2": "iPhone 16 Pro Max",
        "iPhone17,3": "iPhone 16",
        "iPhone17,4": "iPhone 16 Plus",
        "iPhone17,5": "iPhone 16e",

        // iPad (iPadOS 17+ compatible models & recent releases)
        "iPad7,5": "iPad (6th gen)",
        "iPad7,6": "iPad (6th gen)",
        "iPad7,11": "iPad (7th gen)",
        "iPad7,12": "iPad (7th gen)",
        "iPad8,1": "iPad Pro 11-inch (1st gen)",
        "iPad8,2": "iPad Pro 11-inch (1st gen)",
        "iPad8,3": "iPad Pro 11-inch (1st gen)",
        "iPad8,4": "iPad Pro 11-inch (1st gen)",
        "iPad8,5": "iPad Pro 12.9-inch (3rd gen)",
        "iPad8,6": "iPad Pro 12.9-inch (3rd gen)",
        "iPad8,7": "iPad Pro 12.9-inch (3rd gen)",
        "iPad8,8": "iPad Pro 12.9-inch (3rd gen)",
        "iPad8,9": "iPad Pro 11-inch (2nd gen)",
        "iPad8,10": "iPad Pro 11-inch (2nd gen)",
        "iPad8,11": "iPad Pro 12.9-inch (4th gen)",
        "iPad8,12": "iPad Pro 12.9-inch (4th gen)",
        "iPad11,1": "iPad mini (5th gen)",
        "iPad11,2": "iPad mini (5th gen)",
        "iPad11,3": "iPad Air (3rd gen)",
        "iPad11,4": "iPad Air (3rd gen)",
        "iPad11,6": "iPad (8th gen)",
        "iPad11,7": "iPad (8th gen)",
        "iPad12,1": "iPad (9th gen)",
        "iPad12,2": "iPad (9th gen)",
        "iPad13,1": "iPad Air (4th gen)",
        "iPad13,2": "iPad Air (4th gen)",
        "iPad13,4": "iPad Pro 11-inch (3rd gen)",
        "iPad13,5": "iPad Pro 11-inch (3rd gen)",
        "iPad13,6": "iPad Pro 11-inch (3rd gen)",
        "iPad13,7": "iPad Pro 11-inch (3rd gen)",
        "iPad13,8": "iPad Pro 12.9-inch (5th gen)",
        "iPad13,9": "iPad Pro 12.9-inch (5th gen)",
        "iPad13,10": "iPad Pro 12.9-inch (5th gen)",
        "iPad13,11": "iPad Pro 12.9-inch (5th gen)",
        "iPad13,16": "iPad Air (5th gen)",
        "iPad13,17": "iPad Air (5th gen)",
        "iPad13,18": "iPad (10th gen)",
        "iPad13,19": "iPad (10th gen)",
        "iPad14,1": "iPad mini (6th gen)",
        "iPad14,2": "iPad mini (6th gen)",
        "iPad14,3": "iPad Pro 11-inch (4th gen)",
        "iPad14,4": "iPad Pro 11-inch (4th gen)",
        "iPad14,5": "iPad Pro 12.9-inch (6th gen)",
        "iPad14,6": "iPad Pro 12.9-inch (6th gen)",
        "iPad14,8": "iPad Air 11-inch (M2)",
        "iPad14,9": "iPad Air 11-inch (M2)",
        "iPad14,10": "iPad Air 13-inch (M2)",
        "iPad14,11": "iPad Air 13-inch (M2)",
        "iPad16,1": "iPad mini (A17 Pro)",
        "iPad16,2": "iPad mini (A17 Pro)",
        "iPad16,3": "iPad Pro 11-inch (M4)",
        "iPad16,4": "iPad Pro 11-inch (M4)",
        "iPad16,5": "iPad Pro 13-inch (M4)",
        "iPad16,6": "iPad Pro 13-inch (M4)"
    ]
}
