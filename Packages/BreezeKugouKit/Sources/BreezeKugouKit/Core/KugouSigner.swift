import Foundation
import CryptoKit
import CommonCrypto
import Security

// MARK: - Crypto Errors & Payloads

public enum KugouCryptoError: Error, LocalizedError, Sendable {
    case invalidKeyLength(Int)
    case invalidIVLength(Int)
    case invalidInput(String)
    case aesOperationFailed(CCCryptorStatus)
    case invalidPublicKey
    case rsaEncryptionFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidKeyLength(let n): return "无效的 AES 密钥长度: \(n)"
        case .invalidIVLength(let n): return "无效的 AES IV 长度: \(n)"
        case .invalidInput(let msg): return "无效的加解密输入: \(msg)"
        case .aesOperationFailed(let st): return "AES 加解密失败 (status=\(st))"
        case .invalidPublicKey: return "RSA 公钥解析失败"
        case .rsaEncryptionFailed(let msg): return "RSA 加密失败: \(msg)"
        }
    }
}

public enum KugouAESMode: Sendable {
    case cbc
    case ecb
}

public enum KugouAESPadding: Sendable {
    case pkcs7
    case zero
    case none
}

public struct KugouEncryptedPayload: Equatable, Hashable, Sendable {
    public let key: String
    public let ciphertext: String

    public init(key: String, ciphertext: String) {
        self.key = key
        self.ciphertext = ciphertext
    }
}

public struct KugouSimulatePayload: Equatable, Hashable, Sendable {
    public let sid: String
    public let ciphertext: String

    public init(sid: String, ciphertext: String) {
        self.sid = sid
        self.ciphertext = ciphertext
    }
}

// MARK: - KugouSigner

/// Pure-Swift cryptographic & signature engine 100% aligned with Kugou Concept Edition (`appid=3116`, `clientver=11440`).
/// Uses Apple system frameworks (`CryptoKit`, `CommonCrypto`, `Security`) with zero third-party dependencies.
public enum KugouSigner: Sendable {
    public static let appID: Int = KugouProtocolConstants.appID          // 3116
    public static let clientVersion: Int = KugouProtocolConstants.clientVersion // 11440

    public static let androidSalt: String = "LnT6xpN3khm36zse0QzvmgTZ3waWdRSA"
    public static let webSalt: String = "NVPh5oo715z5DIWAeQlhMDsWXXQV4hwt"
    public static let standardSalt: String = "OIlwieks28dk2k092lksi2UIkp"
    public static let simulateAesIV: String = "kugousecurity123"

    /// 1024-bit Lite / Concept Edition RSA public key (X.509 SPKI DER Base64).
    public static let publicKey: String =
        "MIGfMA0GCSqGSIb3DQEBAQUAA4GNADCBiQKBgQDECi0Np2UR87scwrvTr72L6oO0" +
        "1rBbbBPriSDFPxr3Z5syug0O24QyQO8bg27+0+4kBzTBTBOZ/WWU0WryL1JSXRTX" +
        "LgFVxtzIY41Pe7lPOgsfTCn5kZcvKhYKJesKnnJDNr5/abvTGf+rHG3YRwsCHcQ0" +
        "8/q6ifSioBszvb3QiwIDAQAB"

    /// 1024-bit Standard Edition RSA public key (X.509 SPKI DER Base64).
    public static let publicKeyStandard: String =
        "MIGfMA0GCSqGSIb3DQEBAQUAA4GNADCBiQKBgQDIAG7QOELSYoIJvTFJhMpe1s/g" +
        "bjDJX51HBNnEl5HXqTW6lQ7LC8jr9fWZTwusknp+sVGzwd40MwP6U5yDE27M/X1+" +
        "UR4tvOGOqp94TJtQ1EPnWGWXngpeIW5GxoQGao1rmYWAu6oi1z9XkChrsUdC6DJE" +
        "5E221wf/4WLFxwAtRQIDAQAB"

    /// 2048-bit OAEP SHA-256 public key for `/register/dev` simulate SID encryption.
    public static let publicKeySimulateOAEP: String =
        "MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEAoW2+Ylo8ALePSQTP0xBF" +
        "lFmEOHvBD9tS+s7DBlfKEu3RzzvZTaX1JtYbX4+AVUqj6ARz8IM+CKByqGFvbHN/" +
        "W64XxNI+q7z36ajCL3VTJ2W5G9MCJitc6oGbire4NQfhaEq0nC+hxBWQvCbIFflA" +
        "2ItrLUbSU7z1bHA/a+jlQm4OWvY+IKnTryOJTPuT1yNOVjbJ8wBLKy2DgQr9pPqW" +
        "PmEQtGpR5IM9V8Kao6PaSdKYOWGbX3i2+RzIKhvZUxxtJwdVbqPlDPlW9h4/xIBc" +
        "56Lgvr4aIl8nFtwbj4UJVUTFuGrs0tY9H/tXvZ22dUCKuGxW/gW7ZF+gXz6vHtYa" +
        "rQIDAQAB"

    private static let hexChars: [Character] = Array("0123456789abcdef")
    private static let alnumChars: [Character] = Array("1234567890ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz")
    private static let alnumPlaylistChars: [Character] = Array("0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ")

    // MARK: - Digests

    public static func md5(_ text: String) -> String {
        md5(Data(text.utf8))
    }

    public static func md5(_ data: Data) -> String {
        let digest = Insecure.MD5.hash(data: data)
        return bytesToHex(Array(digest))
    }

    public static func sha256(_ text: String) -> String {
        sha256(Data(text.utf8))
    }

    public static func sha256(_ data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return bytesToHex(Array(digest))
    }

    // MARK: - Random Generators

    public static func secureRandomBytes(count: Int) -> [UInt8] {
        guard count > 0 else { return [] }
        var bytes = [UInt8](repeating: 0, count: count)
        let status = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        if status != errSecSuccess {
            for i in 0 ..< count {
                bytes[i] = UInt8.random(in: 0 ... 255)
            }
        }
        return bytes
    }

    public static func random(_ length: Int = 16) -> String {
        guard length > 0 else { return "" }
        let rand = secureRandomBytes(count: length)
        var out = ""
        out.reserveCapacity(length)
        for b in rand {
            out.append(alnumChars[Int(b) % alnumChars.count])
        }
        return out
    }

    public static func randomHex(_ length: Int) -> String {
        guard length > 0 else { return "" }
        let rand = secureRandomBytes(count: length)
        var out = ""
        out.reserveCapacity(length)
        for b in rand {
            out.append(hexChars[Int(b) & 0x0F])
        }
        return out
    }

    public static func randomAlnum(_ length: Int) -> String {
        guard length > 0 else { return "" }
        let rand = secureRandomBytes(count: length)
        var out = ""
        out.reserveCapacity(length)
        for b in rand {
            out.append(alnumPlaylistChars[Int(b) % alnumPlaylistChars.count])
        }
        return out
    }

    // MARK: - Kugou Signatures

    /// Generic Kugou parameter signature supporting Android (Concept/Standard) and Web sorting rules.
    public static func signParams(
        _ params: [String: String],
        body: String = "",
        web: Bool = false,
        salt: String? = nil
    ) -> String {
        signature(params, body: body, web: web, salt: salt)
    }

    /// Android client signature (Concept Edition default salt `ANDROID_SALT`, sorted by key).
    public static func signAndroidParams(
        _ params: [String: String],
        body: String = "",
        salt: String = androidSalt
    ) -> String {
        signature(params, body: body, web: false, salt: salt)
    }

    /// Web / QR signature (`WEB_SALT`, sorted by `"k=v"` formatted string).
    public static func signWebParams(
        _ params: [String: String],
        body: String = "",
        salt: String = webSalt
    ) -> String {
        signature(params, body: body, web: true, salt: salt)
    }

    public static func signature(
        _ params: [String: String],
        body: String = "",
        web: Bool = false,
        salt: String? = nil
    ) -> String {
        let effectiveSalt = salt ?? (web ? webSalt : androidSalt)
        let sortedPart = formatSortedParams(params, web: web)
        return md5(effectiveSalt + sortedPart + body + effectiveSalt)
    }

    /// Binary-payload signature used by audio fingerprint recognition and binary upload gateways.
    public static func signatureBytes(
        _ params: [String: String],
        bodyBytes: Data = Data(),
        web: Bool = false,
        salt: String? = nil
    ) -> String {
        let effectiveSalt = salt ?? (web ? webSalt : androidSalt)
        let sortedPart = formatSortedParams(params, web: web)
        var hasher = Insecure.MD5()
        hasher.update(data: Data(effectiveSalt.utf8))
        hasher.update(data: Data(sortedPart.utf8))
        if !bodyBytes.isEmpty {
            hasher.update(data: bodyBytes)
        }
        hasher.update(data: Data(effectiveSalt.utf8))
        return bytesToHex(Array(hasher.finalize()))
    }

    private static func formatSortedParams(_ params: [String: String], web: Bool) -> String {
        if web {
            return params
                .map { "\($0.key)=\($0.value)" }
                .sorted()
                .joined()
        } else {
            return params
                .sorted { $0.key < $1.key }
                .map { "\($0.key)=\($0.value)" }
                .joined()
        }
    }

    /// `paramsKey`: `md5("\(appID)\(androidSalt)\(clientVersion)\(clientTime)\(extra)")` (aligned with KuGouMusicApi / Android `KugouSigner.paramsKey`).
    public static func paramsKey(
        clientTime: Int64,
        mid: String = "",
        appID: Int = KugouSigner.appID,
        clientVersion: Int = KugouSigner.clientVersion
    ) -> String {
        md5("\(appID)\(androidSalt)\(clientVersion)\(clientTime)\(mid)")
    }

    /// Standard edition `paramsKeyStandard`: `md5("\(appID)\(standardSalt)\(clientVersion)\(clientTime)\(extra)")`.
    public static func paramsKeyStandard(
        clientTime: Int64,
        extra: String = "",
        appID: Int = 1005,
        clientVersion: Int = 20489
    ) -> String {
        md5("\(appID)\(standardSalt)\(clientVersion)\(clientTime)\(extra)")
    }

    /// Standard edition parameter signature (`STANDARD_SALT`, sorted by key).
    public static func signatureStandard(
        _ params: [String: String],
        body: String = ""
    ) -> String {
        signature(params, body: body, web: false, salt: standardSalt)
    }

    /// Playback URL signing key: `md5(hash.lowercased() + "185672dd44712f60bb1736df5a377e82" + appID + mid + userId)`
    public static func signKey(
        hash: String,
        mid: String,
        userId: String,
        appID: Int = KugouSigner.appID
    ) -> String {
        md5("\(hash.lowercased())185672dd44712f60bb1736df5a377e82\(appID)\(mid)\(userId)")
    }

    /// Cloud disk direct URL signing key (`signCloudKey`).
    public static func signCloudKey(hash: String, pid: Int = 20026) -> String {
        md5("musicclound\(hash.lowercased())\(pid)ebd1ac3134c880bda6a2194537843caa0162e2e7")
    }

    /// BSS upload authorization `buVerifyCode`.
    public static func bssVerifyCode(bucket: String = "musicclound", appID: Int = KugouSigner.appID) -> String {
        md5("\(appID)\(bucket)8ae10344e9738dcb")
    }

    /// QQ PTLogin `hash33` algorithm for `ptqrtoken` and `g_tk` computation.
    public static func hash33(_ input: String) -> Int {
        var hash: Int32 = 0
        for scalar in input.unicodeScalars {
            hash = hash &+ (hash << 5) &+ Int32(bitPattern: scalar.value)
        }
        return Int(hash & 0x7FFF_FFFF)
    }

    // MARK: - Symmetric AES (CommonCrypto: AES-128/192/256, CBC/ECB, PKCS7/Zero/None)

    public static func aesEncrypt(
        _ data: Data,
        key: Data,
        iv: Data? = nil,
        mode: KugouAESMode = .cbc,
        padding: KugouAESPadding = .pkcs7
    ) throws -> Data {
        guard key.count == kCCKeySizeAES128 || key.count == kCCKeySizeAES192 || key.count == kCCKeySizeAES256 else {
            throw KugouCryptoError.invalidKeyLength(key.count)
        }
        if mode == .cbc {
            guard let iv, iv.count == kCCBlockSizeAES128 else {
                throw KugouCryptoError.invalidIVLength(iv?.count ?? 0)
            }
        }

        let inputData: Data
        var options: CCOptions = 0
        if mode == .ecb {
            options |= CCOptions(kCCOptionECBMode)
        }
        switch padding {
        case .pkcs7:
            options |= CCOptions(kCCOptionPKCS7Padding)
            inputData = data
        case .zero:
            let blockSize = kCCBlockSizeAES128
            let remainder = data.count % blockSize
            if remainder == 0 && !data.isEmpty {
                inputData = data
            } else {
                var padded = data
                let padCount = data.isEmpty ? blockSize : (blockSize - remainder)
                padded.append(Data(repeating: 0, count: padCount))
                inputData = padded
            }
        case .none:
            guard data.count % kCCBlockSizeAES128 == 0 else {
                throw KugouCryptoError.invalidInput("NoPadding 输入长度必须是 16 字节整数倍")
            }
            inputData = data
        }

        let outCapacity = inputData.count + kCCBlockSizeAES128
        var outBytes = [UInt8](repeating: 0, count: outCapacity)
        var outLength: size_t = 0

        let status: CCCryptorStatus = inputData.withUnsafeBytes { dataPtr in
            key.withUnsafeBytes { keyPtr in
                if let iv, mode == .cbc {
                    return iv.withUnsafeBytes { ivPtr in
                        CCCrypt(
                            CCOperation(kCCEncrypt),
                            CCAlgorithm(kCCAlgorithmAES),
                            options,
                            keyPtr.baseAddress,
                            key.count,
                            ivPtr.baseAddress,
                            dataPtr.baseAddress,
                            inputData.count,
                            &outBytes,
                            outCapacity,
                            &outLength
                        )
                    }
                } else {
                    return CCCrypt(
                        CCOperation(kCCEncrypt),
                        CCAlgorithm(kCCAlgorithmAES),
                        options,
                        keyPtr.baseAddress,
                        key.count,
                        nil,
                        dataPtr.baseAddress,
                        inputData.count,
                        &outBytes,
                        outCapacity,
                        &outLength
                    )
                }
            }
        }

        guard status == kCCSuccess else {
            throw KugouCryptoError.aesOperationFailed(status)
        }
        return Data(outBytes[0 ..< outLength])
    }

    public static func aesDecrypt(
        _ data: Data,
        key: Data,
        iv: Data? = nil,
        mode: KugouAESMode = .cbc,
        padding: KugouAESPadding = .pkcs7
    ) throws -> Data {
        guard key.count == kCCKeySizeAES128 || key.count == kCCKeySizeAES192 || key.count == kCCKeySizeAES256 else {
            throw KugouCryptoError.invalidKeyLength(key.count)
        }
        if mode == .cbc {
            guard let iv, iv.count == kCCBlockSizeAES128 else {
                throw KugouCryptoError.invalidIVLength(iv?.count ?? 0)
            }
        }
        guard !data.isEmpty, data.count % kCCBlockSizeAES128 == 0 else {
            throw KugouCryptoError.invalidInput("密文长度必须是 16 字节正整数倍")
        }

        var options: CCOptions = 0
        if mode == .ecb {
            options |= CCOptions(kCCOptionECBMode)
        }
        if padding == .pkcs7 {
            options |= CCOptions(kCCOptionPKCS7Padding)
        }

        let outCapacity = data.count + kCCBlockSizeAES128
        var outBytes = [UInt8](repeating: 0, count: outCapacity)
        var outLength: size_t = 0

        let status: CCCryptorStatus = data.withUnsafeBytes { dataPtr in
            key.withUnsafeBytes { keyPtr in
                if let iv, mode == .cbc {
                    return iv.withUnsafeBytes { ivPtr in
                        CCCrypt(
                            CCOperation(kCCDecrypt),
                            CCAlgorithm(kCCAlgorithmAES),
                            options,
                            keyPtr.baseAddress,
                            key.count,
                            ivPtr.baseAddress,
                            dataPtr.baseAddress,
                            data.count,
                            &outBytes,
                            outCapacity,
                            &outLength
                        )
                    }
                } else {
                    return CCCrypt(
                        CCOperation(kCCDecrypt),
                        CCAlgorithm(kCCAlgorithmAES),
                        options,
                        keyPtr.baseAddress,
                        key.count,
                        nil,
                        dataPtr.baseAddress,
                        data.count,
                        &outBytes,
                        outCapacity,
                        &outLength
                    )
                }
            }
        }

        guard status == kCCSuccess else {
            throw KugouCryptoError.aesOperationFailed(status)
        }
        var result = Data(outBytes[0 ..< outLength])
        if padding == .zero {
            while result.last == 0 {
                result.removeLast()
            }
        }
        return result
    }

    /// Standard Kugou login/account AES-256-CBC helper (`key = md5(tempKey)` 32 ASCII bytes, `iv = key.suffix(16)`, hex output).
    public static func encrypt(_ text: String, temporaryKey: String? = nil) throws -> KugouEncryptedPayload {
        let tempKey = (temporaryKey?.isEmpty == false) ? temporaryKey! : random(16)
        let keyHex = md5(tempKey)
        let keyData = Data(keyHex.utf8)
        let ivData = Data(keyHex.suffix(16).utf8)
        let encrypted = try aesEncrypt(Data(text.utf8), key: keyData, iv: ivData, mode: .cbc, padding: .pkcs7)
        return KugouEncryptedPayload(key: tempKey, ciphertext: bytesToHex(Array(encrypted)))
    }

    public static func decrypt(cipherHex: String, temporaryKey: String) throws -> String {
        guard let cipherData = hexToData(cipherHex) else {
            throw KugouCryptoError.invalidInput("无效的十六进制密文")
        }
        let keyHex = md5(temporaryKey)
        let keyData = Data(keyHex.utf8)
        let ivData = Data(keyHex.suffix(16).utf8)
        let plain = try aesDecrypt(cipherData, key: keyData, iv: ivData, mode: .cbc, padding: .pkcs7)
        return String(decoding: plain, as: UTF8.self)
    }

    /// Cloud playlist / cloud disk binary AES-128-CBC encryption (`key = 6 random alnum`, `md = md5(key)`, `encKey = md[0..<16]`, `iv = md[16..<32]`).
    public static func playlistAesEncryptBytes(_ plainText: String) throws -> (key: String, cipherBytes: Data) {
        let key = randomAlnum(6)
        let md = md5(key)
        let encKey = Data(md.prefix(16).utf8)
        let iv = Data(md.dropFirst(16).prefix(16).utf8)
        let cipher = try aesEncrypt(Data(plainText.utf8), key: encKey, iv: iv, mode: .cbc, padding: .pkcs7)
        return (key, cipher)
    }

    public static func playlistAesDecryptBytes(_ cipherBytes: Data, key: String) throws -> String {
        let md = md5(key)
        let encKey = Data(md.prefix(16).utf8)
        let iv = Data(md.dropFirst(16).prefix(16).utf8)
        let plain = try aesDecrypt(cipherBytes, key: encKey, iv: iv, mode: .cbc, padding: .pkcs7)
        return String(decoding: plain, as: UTF8.self)
    }

    /// Raw AES-CBC-PKCS7 encryption matching Android `KugouSigner.aes(plainText, key, iv)` (UTF-8 key/iv -> lowercase hex).
    public static func aesHex(_ plainText: String, key: String, iv: String) throws -> String {
        let encrypted = try aesEncrypt(
            Data(plainText.utf8),
            key: Data(key.utf8),
            iv: Data(iv.utf8),
            mode: .cbc,
            padding: .pkcs7
        )
        return bytesToHex(Array(encrypted))
    }

    public static func aes128CbcEncryptBase64(_ plainText: String, key: String, iv: String) throws -> String {
        let encrypted = try aesEncrypt(
            Data(plainText.utf8),
            key: Data(key.utf8),
            iv: Data(iv.utf8),
            mode: .cbc,
            padding: .pkcs7
        )
        return encrypted.base64EncodedString()
    }

    public static func aes128CbcDecryptBase64(_ base64Cipher: String, key: String, iv: String) throws -> String {
        guard let cipherData = Data(base64Encoded: base64Cipher) else {
            throw KugouCryptoError.invalidInput("无效的 Base64 密文")
        }
        let plain = try aesDecrypt(
            cipherData,
            key: Data(key.utf8),
            iv: Data(iv.utf8),
            mode: .cbc,
            padding: .pkcs7
        )
        return String(decoding: plain, as: UTF8.self)
    }

    /// Zero-padded AES-128-CBC used by `/register/dev` simulate payload.
    public static func aes128CbcZeroPadBase64(_ plainText: String, key: String, iv: String) throws -> String {
        let encrypted = try aesEncrypt(
            Data(plainText.utf8),
            key: Data(key.utf8),
            iv: Data(iv.utf8),
            mode: .cbc,
            padding: .zero
        )
        return encrypted.base64EncodedString()
    }

    // MARK: - Asymmetric RSA (Security.framework)

    /// Creates a `SecKey` from either X.509 SubjectPublicKeyInfo (SPKI) or PKCS#1 RSAPublicKey Base64 DER.
    public static func createPublicSecKey(fromBase64DER base64: String) throws -> SecKey {
        let cleaned = base64
            .replacingOccurrences(of: "-----BEGIN PUBLIC KEY-----", with: "")
            .replacingOccurrences(of: "-----END PUBLIC KEY-----", with: "")
            .replacingOccurrences(of: "-----BEGIN RSA PUBLIC KEY-----", with: "")
            .replacingOccurrences(of: "-----END RSA PUBLIC KEY-----", with: "")
            .components(separatedBy: .whitespacesAndNewlines)
            .joined()
        guard let der = Data(base64Encoded: cleaned), !der.isEmpty else {
            throw KugouCryptoError.invalidPublicKey
        }

        // Apple SecKeyCreateWithData accepts PKCS#1 RSAPublicKey natively on all iOS versions
        // and SPKI on newer versions; try PKCS#1 stripped payload first, then original DER.
        let candidates: [Data]
        if let pkcs1 = stripX509SPKIHeaderIfNeeded(der) {
            candidates = [pkcs1, der]
        } else {
            candidates = [der]
        }

        let attributes: [CFString: Any] = [
            kSecAttrKeyType: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass: kSecAttrKeyClassPublic
        ]

        for candidate in candidates {
            var error: Unmanaged<CFError>?
            if let key = SecKeyCreateWithData(candidate as CFData, attributes as CFDictionary, &error) {
                return key
            }
            _ = error?.takeRetainedValue()
        }
        throw KugouCryptoError.invalidPublicKey
    }

    /// Raw textbook RSA encryption with RIGHT zero-padding (`bytes.copyOf(blockSize)` -> `m^e mod n` -> lowercase hex).
    /// Supports multi-block chunking when plaintext exceeds 128 bytes (long OAuth/QR tokens).
    public static func rsaEncryptRaw(_ text: String, useStandardKey: Bool = false) throws -> String {
        let keyBase64 = useStandardKey ? publicKeyStandard : publicKey
        let secKey = try createPublicSecKey(fromBase64DER: keyBase64)
        let blockSize = SecKeyGetBlockSize(secKey)
        guard blockSize > 0 else {
            throw KugouCryptoError.invalidPublicKey
        }
        let rawBytes = Array(text.utf8)
        let totalChunks = max(1, (rawBytes.count + blockSize - 1) / blockSize)
        var outHex = ""
        outHex.reserveCapacity(totalChunks * blockSize * 2)

        for chunkIdx in 0 ..< totalChunks {
            let start = chunkIdx * blockSize
            let end = min(start + blockSize, rawBytes.count)
            var padded = [UInt8](repeating: 0, count: blockSize)
            if start < end {
                for i in 0 ..< (end - start) {
                    padded[i] = rawBytes[start + i]
                }
            }
            var error: Unmanaged<CFError>?
            guard let cipher = SecKeyCreateEncryptedData(
                secKey,
                .rsaEncryptionRaw,
                Data(padded) as CFData,
                &error
            ) as Data? else {
                let reason = error?.takeRetainedValue().localizedDescription ?? "unknown"
                throw KugouCryptoError.rsaEncryptionFailed(reason)
            }
            outHex.append(bytesToHex(Array(cipher)))
        }
        return outHex
    }

    /// Convenience alias matching Android `KugouSigner.rsa`.
    public static func rsa(_ text: String, useStandardKey: Bool = false) throws -> String {
        try rsaEncryptRaw(text, useStandardKey: useStandardKey)
    }

    /// RSA PKCS#1 v1.5 encryption returning raw encrypted bytes (used by CSCC `/v2/gen` Base64 payload).
    public static func rsaEncryptPKCS1Bytes(_ text: String, lite: Bool = true) throws -> Data {
        let keyBase64 = lite ? publicKey : publicKeyStandard
        let secKey = try createPublicSecKey(fromBase64DER: keyBase64)
        let blockSize = SecKeyGetBlockSize(secKey)
        let maxChunkSize = max(1, blockSize - 11)
        let rawBytes = Array(text.utf8)
        let totalChunks = max(1, (rawBytes.count + maxChunkSize - 1) / maxChunkSize)
        var outData = Data()
        outData.reserveCapacity(totalChunks * max(blockSize, 128))

        for chunkIdx in 0 ..< totalChunks {
            let start = chunkIdx * maxChunkSize
            let end = min(start + maxChunkSize, rawBytes.count)
            let chunkData = start < end ? Data(rawBytes[start ..< end]) : Data()
            var error: Unmanaged<CFError>?
            guard let cipher = SecKeyCreateEncryptedData(
                secKey,
                .rsaEncryptionPKCS1,
                chunkData as CFData,
                &error
            ) as Data? else {
                let reason = error?.takeRetainedValue().localizedDescription ?? "unknown"
                throw KugouCryptoError.rsaEncryptionFailed(reason)
            }
            outData.append(cipher)
        }
        return outData
    }

    /// RSA PKCS#1 v1.5 encryption returning lowercase hex (supports 117-byte multi-block chunking for 1024-bit keys).
    public static func rsaEncryptPKCS1(_ text: String, lite: Bool = true) throws -> String {
        let data = try rsaEncryptPKCS1Bytes(text, lite: lite)
        return bytesToHex(Array(data))
    }

    /// RSA OAEP-SHA256 encryption returning Base64 (matches Android `KugouSigner.rsaOaepBase64`).
    public static func rsaEncryptOAEP(
        _ text: String,
        publicKeyBase64: String = publicKeySimulateOAEP
    ) throws -> String {
        let secKey = try createPublicSecKey(fromBase64DER: publicKeyBase64)
        var error: Unmanaged<CFError>?
        guard let cipher = SecKeyCreateEncryptedData(
            secKey,
            .rsaEncryptionOAEPSHA256,
            Data(text.utf8) as CFData,
            &error
        ) as Data? else {
            let reason = error?.takeRetainedValue().localizedDescription ?? "unknown"
            throw KugouCryptoError.rsaEncryptionFailed(reason)
        }
        return cipher.base64EncodedString()
    }

    /// Lite token obfuscation (`"h5" + rsa("moc.uoguk.59::\(rawToken)").uppercased()`).
    public static func rsaNoPadLiteToken(_ rawToken: String) throws -> String {
        "h5" + (try rsaEncryptRaw("moc.uoguk.59::\(rawToken)", useStandardKey: false)).uppercased()
    }

    /// Generates `(sid, ciphertext)` pair for official `/register/dev` device registration.
    public static func generateSimulate(_ plainText: String) throws -> KugouSimulatePayload {
        let key16 = String(md5(random(16)).prefix(16))
        let sid = try rsaEncryptOAEP(key16, publicKeyBase64: publicKeySimulateOAEP)
        let cipher = try aes128CbcZeroPadBase64(plainText, key: key16, iv: simulateAesIV)
        return KugouSimulatePayload(sid: sid, ciphertext: cipher)
    }

    // MARK: - ASN.1 SPKI -> PKCS#1 Extractor & Hex Helpers

    /// Strips the X.509 SubjectPublicKeyInfo ASN.1 wrapper to yield raw PKCS#1 RSAPublicKey DER.
    internal static func stripX509SPKIHeaderIfNeeded(_ der: Data) -> Data? {
        let bytes = Array(der)
        var idx = 0

        func readTagAndLength() -> (tag: UInt8, length: Int)? {
            guard idx < bytes.count else { return nil }
            let tag = bytes[idx]
            idx += 1
            guard idx < bytes.count else { return nil }
            let lenByte = bytes[idx]
            idx += 1
            if (lenByte & 0x80) == 0 {
                return (tag, Int(lenByte))
            }
            let numOctets = Int(lenByte & 0x7F)
            guard numOctets > 0, numOctets <= 4, idx + numOctets <= bytes.count else { return nil }
            var length = 0
            for _ in 0 ..< numOctets {
                length = (length << 8) | Int(bytes[idx])
                idx += 1
            }
            return (tag, length)
        }

        // Outer SEQUENCE
        guard let outer = readTagAndLength(), outer.tag == 0x30 else { return nil }
        // Next element: if it's AlgorithmIdentifier SEQUENCE (0x30), this is SPKI; if INTEGER (0x02), already PKCS#1.
        guard idx < bytes.count else { return nil }
        if bytes[idx] == 0x02 {
            return der
        }
        guard let algId = readTagAndLength(), algId.tag == 0x30 else { return nil }
        idx += algId.length
        guard idx < bytes.count else { return nil }

        // BIT STRING (0x03) wrapping PKCS#1 RSAPublicKey
        guard let bitString = readTagAndLength(), bitString.tag == 0x03, bitString.length > 1 else {
            return nil
        }
        // First byte of BIT STRING is unused bits count (must be 0x00)
        guard idx < bytes.count, bytes[idx] == 0x00 else { return nil }
        idx += 1
        let pkcs1Len = bitString.length - 1
        guard idx + pkcs1Len <= bytes.count else { return nil }
        return Data(bytes[idx ..< (idx + pkcs1Len)])
    }

    public static func bytesToHex(_ bytes: [UInt8]) -> String {
        var out = ""
        out.reserveCapacity(bytes.count * 2)
        for b in bytes {
            out.append(hexChars[Int(b >> 4)])
            out.append(hexChars[Int(b & 0x0F)])
        }
        return out
    }

    public static func hexToData(_ hex: String) -> Data? {
        let clean = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.count % 2 == 0 else { return nil }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(clean.count / 2)
        let scalars = Array(clean.utf8)
        var i = 0
        while i < scalars.count {
            guard let hi = hexNibble(scalars[i]), let lo = hexNibble(scalars[i + 1]) else {
                return nil
            }
            bytes.append((hi << 4) | lo)
            i += 2
        }
        return Data(bytes)
    }

    /// Converts an arbitrary-length unsigned hex string (e.g. 32-char `t_mid`) into its exact base-10 decimal string
    /// (e.g. 39-digit Kugou `mid`) without third-party BigInt dependencies.
    public static func hex32ToDecimalString(_ hex: String) -> String? {
        let clean = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        var digits: [UInt8] = [0]
        for scalar in clean.utf8 {
            guard let nibble = hexNibble(scalar) else { return nil }
            var carry = Int(nibble)
            for i in 0 ..< digits.count {
                let val = Int(digits[i]) * 16 + carry
                digits[i] = UInt8(val % 10)
                carry = val / 10
            }
            while carry > 0 {
                digits.append(UInt8(carry % 10))
                carry /= 10
            }
        }
        while digits.count > 1 && digits.last == 0 {
            digits.removeLast()
        }
        return String(digits.reversed().map { Character(UnicodeScalar(48 + $0)) })
    }

    private static func hexNibble(_ ascii: UInt8) -> UInt8? {
        switch ascii {
        case 48 ... 57: return ascii - 48
        case 65 ... 70: return ascii - 55
        case 97 ... 102: return ascii - 87
        default: return nil
        }
    }
}
