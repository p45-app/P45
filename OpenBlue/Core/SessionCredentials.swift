import Foundation

protocol SessionStorage {
    func load() throws -> AccountSession?
    func save(_ session: AccountSession) throws
    func delete() throws
}

/// Account tokens needed for CCI refresh and the subsequent CCS exchange.
/// Stored only in the same device-only Keychain item as the vehicle token.
struct CCICredentials: Codable, Equatable {
    let accessToken: String
    let refreshToken: String
    let exchangeableAccessToken: String
    let exchangeableRefreshToken: String
    let nonCcsToken: String
    let nonCcsRefreshToken: String
    let idToken: String

    init(response: [String: Any], previous: Self? = nil) {
        accessToken = response["accessToken"] as? String ?? previous?.accessToken ?? ""
        refreshToken = response["refreshToken"] as? String ?? previous?.refreshToken ?? ""
        exchangeableAccessToken = response["exchangeableAccessToken"] as? String ?? previous?.exchangeableAccessToken ?? ""
        exchangeableRefreshToken = response["exchangeableRefreshToken"] as? String ?? previous?.exchangeableRefreshToken ?? ""
        nonCcsToken = response["nonCcsToken"] as? String ?? previous?.nonCcsToken ?? ""
        nonCcsRefreshToken = response["nonCcsRefreshToken"] as? String ?? previous?.nonCcsRefreshToken ?? ""
        idToken = response["idToken"] as? String ?? previous?.idToken ?? ""
    }

    var canRenew: Bool {
        !refreshToken.isEmpty || !exchangeableRefreshToken.isEmpty || !nonCcsRefreshToken.isEmpty
    }

    var payload: [String: Any] {
        ["accessToken": accessToken, "refreshToken": refreshToken,
         "exchangeableAccessToken": exchangeableAccessToken, "exchangeableRefreshToken": exchangeableRefreshToken,
         "nonCcsToken": nonCcsToken, "nonCcsRefreshToken": nonCcsRefreshToken, "idToken": idToken]
    }
}
