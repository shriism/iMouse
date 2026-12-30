import Foundation
import Network
import Security

/// What the QR code carries: which Mac to look for, and the secret that proves both sides belong together.
public struct Pairing: Codable, Equatable, Sendable {
    public static let serviceType = "_iphonemouse._tcp"

    /// Random Bonjour service name, so the Mac's real name isn't broadcast to the network.
    public let id: String
    public var name: String
    public let key: Data

    public init(id: String, name: String, key: Data) {
        self.id = id; self.name = name; self.key = key
    }

    public static func generate(name: String) -> Pairing {
        var generator = SystemRandomNumberGenerator()
        func random(_ count: Int) -> Data { Data((0..<count).map { _ in UInt8.random(in: 0...255, using: &generator) }) }
        return Pairing(id: random(8).map { String(format: "%02x", $0) }.joined(), name: name, key: random(32))
    }

    public var code: String {
        var components = URLComponents()
        components.scheme = "iphonemouse"
        components.host = "pair"
        components.queryItems = [
            .init(name: "id", value: id),
            .init(name: "key", value: key.map { String(format: "%02x", $0) }.joined()),
            .init(name: "name", value: name),
        ]
        return components.string ?? ""
    }

    public init?(code: String) {
        guard let components = URLComponents(string: code.trimmingCharacters(in: .whitespacesAndNewlines)),
              components.scheme == "iphonemouse", components.host == "pair" else { return nil }
        func value(_ name: String) -> String? { components.queryItems?.first { $0.name == name }?.value }
        guard let id = value("id"), !id.isEmpty, id.utf8.count <= 32,
              let hex = value("key"), hex.utf8.count == 64 else { return nil }
        var bytes: [UInt8] = [], index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            guard let byte = UInt8(hex[index..<next], radix: 16) else { return nil }
            bytes.append(byte); index = next
        }
        self.init(id: id, name: value("name") ?? "Mac", key: Data(bytes))
    }

    public var endpoint: NWEndpoint {
        .service(name: id, type: Self.serviceType, domain: "local.", interface: nil)
    }

    /// TLS keyed by the pairing secret: a peer without it can't finish the handshake.
    public func parameters() -> NWParameters {
        let tls = NWProtocolTLS.Options()
        let options = tls.securityProtocolOptions
        let secret = key.withUnsafeBytes { DispatchData(bytes: $0) }
        let identity = Data(id.utf8).withUnsafeBytes { DispatchData(bytes: $0) }
        sec_protocol_options_add_pre_shared_key(options, secret as __DispatchData, identity as __DispatchData)
        sec_protocol_options_append_tls_ciphersuite(
            options, tls_ciphersuite_t(rawValue: UInt16(TLS_PSK_WITH_AES_128_GCM_SHA256))!)
        sec_protocol_options_set_min_tls_protocol_version(options, .TLSv12)
        sec_protocol_options_set_max_tls_protocol_version(options, .TLSv12)

        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.connectionTimeout = 5
        let parameters = NWParameters(tls: tls, tcp: tcp)
        parameters.includePeerToPeer = true // Direct device-to-device Wi-Fi when there's no usable network.
        parameters.serviceClass = .interactiveVoice
        return parameters
    }
}

/// Keeps the pairing in the Keychain.
public enum PairingStore {
    private static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "com.shriism.iphonemouse.pairing",
        kSecAttrAccount as String: "default",
    ]

    public static func load() -> Pairing? {
        var request = query, result: CFTypeRef?
        request[kSecReturnData as String] = true
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess, let data = result as? Data
        else { return nil }
        return try? JSONDecoder().decode(Pairing.self, from: data)
    }

    @discardableResult
    public static func save(_ pairing: Pairing) -> Bool {
        guard let data = try? JSONEncoder().encode(pairing) else { return false }
        delete()
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    public static func delete() { SecItemDelete(query as CFDictionary) }
}
