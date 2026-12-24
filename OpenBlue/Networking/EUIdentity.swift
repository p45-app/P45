import CryptoKit
import Foundation
import Security

// Protocol constants and algorithms adapted from hyundai_kia_connect_api (MIT).
// See THIRD_PARTY_NOTICES. This client identity may change when Hyundai updates its API.
enum EUIdentity {
    static let accountHost = "https://idpconnect-eu.hyundai.com"
    static let cciHost = "https://cci-api-eu.hyundai.com"
    static let vehicleHost = "https://prd.eu-ccapi.hyundai.com:8080/api/v1/spa/"
    static let clientID = "4f4953b5-02e1-4dbc-8599-87e983ee1be5"
    static let redirectURI = "https://oneapp.hyundai.com/redirect"
    static let appID = "014d2225-8495-4735-812d-2616334fd15d"
    static let serviceID = "6d477c38-3ca4-4cf3-9557-2a1929a94654"

    static func fingerprint(headers: [String: String], body: String = "") -> String {
        let lower = Dictionary(uniqueKeysWithValues: headers.map { ($0.key.lowercased(), $0.value) })
        let identity = ["client-id", "client-name", "client-version", "client-os-code"].map { lower[$0] ?? "" }.joined()
        let key = identity + "OsZDfDuCyVX" + "yfqjCoA2JbX" + "2MrLpGwNBC"
        let compactBody = body.replacingOccurrences(of: "[ \\t\\n\\r\\u000B\\u000C]+", with: "", options: .regularExpression)
        let message = identity + (lower["client-os-version"] ?? "") + (lower["x-timestamp"] ?? "") + compactBody
        return HMAC<SHA256>.authenticationCode(for: Data(message.utf8), using: SymmetricKey(data: Data(key.utf8)))
            .map { String(format: "%02x", $0) }.joined()
    }

    static func cciHeaders(deviceID: String, now: Date = Date()) -> [String: String] {
        let offset = TimeZone(identifier: "Europe/Oslo")!.secondsFromGMT(for: now)
        let timezone = String(format: "%@%02d:%02d", offset >= 0 ? "+" : "-", abs(offset) / 3600, abs(offset) % 3600 / 60)
        var headers = [
            "client-id": "com.hyundai.oneapp.eu", "client-name": "HyundaiEU", "client-version": "1.4.0",
            "client-os-code": "android", "client-os-version": "14", "client-device-model": "SM-S918B",
            "client-device-id": deviceID, "client-notification-provider-type": "FCM", "locale": "NO",
            "timezone": timezone, "X-Brand": "Hyundai", "X-Region": "eu", "User-Agent": "okhttp/4.12.0",
            "Accept": "*/*", "Accept-Language": "no",
            "App-Request-Id": String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(24)) + "_" + deviceID.replacingOccurrences(of: "-", with: "") + "_AOS",
            "X-Timestamp": String(Int64(now.timeIntervalSince1970 * 1000))
        ]
        headers["X-Fingerprint"] = fingerprint(headers: headers)
        return headers
    }

    static func vehicleHeaders(session: AccountSession) -> [String: String] {
        let mask = Data(base64Encoded: "RFtoRq/vDXJmRndoZaZQyfOot7OrIqGVFj96iY2WL3yyH5Z/pUvlUhqmCxD2t+D65SQ=")!
        let source = Data("\(appID):\(Int(Date().timeIntervalSince1970))".utf8)
        let stamp = Data(zip(mask, source).map { $0 ^ $1 }).base64EncodedString()
        return ["Authorization": "Bearer " + session.accessToken, "ccsp-service-id": serviceID,
                "ccsp-application-id": appID, "Stamp": stamp, "ccsp-device-id": session.deviceID,
                "Ccuccs2protocolsupport": "0", "User-Agent": "okhttp/3.12.0", "Accept": "application/json"]
    }

    static func encryptedPassword(_ password: String, jwk: [String: Any]) throws -> String {
        func decode(_ key: String) throws -> Data {
            guard var value = jwk[key] as? String else { throw CarError.message(tr("Hyundai returned an incomplete login key.", "Hyundai sendte en ufullstendig innloggingsnøkkel.")) }
            value = value.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            value += String(repeating: "=", count: (4 - value.count % 4) % 4)
            guard let result = Data(base64Encoded: value), !result.isEmpty else { throw CarError.message(tr("Invalid login key.", "Ugyldig innloggingsnøkkel.")) }
            return result
        }
        func der(_ tag: UInt8, _ data: Data) -> Data {
            var length = Data()
            if data.count < 128 { length.append(UInt8(data.count)) }
            else {
                var count = data.count, bytes = [UInt8]()
                while count > 0 { bytes.insert(UInt8(count & 255), at: 0); count >>= 8 }
                length.append(UInt8(128 + bytes.count)); length.append(contentsOf: bytes)
            }
            return Data([tag]) + length + data
        }
        func integer(_ bytes: Data) -> Data {
            var bytes = Data(bytes.drop(while: { $0 == 0 }))
            if bytes.isEmpty { bytes.append(0) }
            if bytes.first! & 128 != 0 { bytes.insert(0, at: 0) }
            return der(2, bytes)
        }
        let keyData = try der(0x30, integer(decode("n")) + integer(decode("e")))
        var error: Unmanaged<CFError>?
        guard let key = SecKeyCreateWithData(keyData as CFData,
            [kSecAttrKeyType as String: kSecAttrKeyTypeRSA, kSecAttrKeyClass as String: kSecAttrKeyClassPublic] as CFDictionary, &error),
            let encrypted = SecKeyCreateEncryptedData(key, .rsaEncryptionPKCS1, Data(password.utf8) as CFData, &error) as Data? else {
            throw CarError.message(tr("Could not encrypt your password for Hyundai.", "Kunne ikke kryptere passordet for Hyundai."))
        }
        return encrypted.map { String(format: "%02x", $0) }.joined()
    }
}
