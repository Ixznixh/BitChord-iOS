import CryptoKit
import Foundation

/// BitChord Connect v1 wire-compatible crypto (matches the Android/desktop vectors).
public enum ConnectCrypto {
    public static let maximumFrameBytes = 2 * 1024 * 1024

    public struct Pairing: Sendable {
        public let publicKey: Data
        public let key: Data
        public let code: String
    }

    public static func nonce() -> Data {
        var rng = SystemRandomNumberGenerator()
        return Data((0..<16).map { _ in UInt8.random(in: 0...255, using: &rng) })
    }

    public static func transcript(clientID: String, serverID: String, clientNonce: Data,
                                  serverNonce: Data, clientPublic: Data, serverPublic: Data) -> Data {
        var data = Data("bitchord-connect/v1 pair".utf8)
        for id in [clientID, serverID] {
            data.append(0)
            data.append(Data(id.utf8))
        }
        data.append(0)
        for part in [clientNonce, serverNonce, clientPublic, serverPublic] { data.append(part) }
        return Data(SHA256.hash(data: data))
    }

    public static func sharedSecret(privateKey: P256.KeyAgreement.PrivateKey, peerPublic: Data) throws -> Data {
        let peer = try P256.KeyAgreement.PublicKey(x963Representation: peerPublic)
        return try privateKey.sharedSecretFromKeyAgreement(with: peer).withUnsafeBytes { Data($0) }
    }

    public static func code(shared: Data, transcript: Data) -> String {
        let mac = HMAC<SHA256>.authenticationCode(for: transcript, using: SymmetricKey(data: shared))
        let n = mac.prefix(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) } & 0x7fffffff
        return String(format: "%06d", Int(n % 1_000_000))
    }

    public static func pairingKey(shared: Data, transcript: Data) -> Data {
        let key = HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: shared), salt: transcript,
                                        info: Data("bitchord-connect/v1 key".utf8), outputByteCount: 32)
        return key.withUnsafeBytes { Data($0) }
    }

    public static func sessionKeys(pairingKey: Data, clientNonce: Data, serverNonce: Data) -> (Data, Data) {
        let key = HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: pairingKey),
                                        salt: clientNonce + serverNonce,
                                        info: Data("bitchord-connect/v1 session".utf8), outputByteCount: 64)
        let bytes = key.withUnsafeBytes { Data($0) }
        return (Data(bytes.prefix(32)), Data(bytes.suffix(32)))
    }

    public static func makePairing(clientID: String, serverID: String, clientNonce: Data,
                                   serverNonce: Data, clientPublic: Data) throws -> Pairing {
        guard clientNonce.count == 16, serverNonce.count == 16, clientPublic.count == 65,
              clientPublic.first == 4 else { throw WireError.invalid }
        let own = P256.KeyAgreement.PrivateKey()
        let publicKey = own.publicKey.x963Representation
        let shared = try sharedSecret(privateKey: own, peerPublic: clientPublic)
        let transcript = transcript(clientID: clientID, serverID: serverID, clientNonce: clientNonce,
                                    serverNonce: serverNonce, clientPublic: clientPublic, serverPublic: publicKey)
        return Pairing(publicKey: publicKey, key: pairingKey(shared: shared, transcript: transcript),
                       code: code(shared: shared, transcript: transcript))
    }

    public enum WireError: Error { case invalid }

    /// A channel belongs to one serial session. The counter is committed only after authentication.
    public struct Channel {
        private let sendKey: SymmetricKey
        private let receiveKey: SymmetricKey
        private var sent: UInt64 = 0
        private var received: UInt64 = 0

        public init(sendKey: Data, receiveKey: Data) throws {
            guard sendKey.count == 32, receiveKey.count == 32 else { throw WireError.invalid }
            self.sendKey = SymmetricKey(data: sendKey)
            self.receiveKey = SymmetricKey(data: receiveKey)
        }

        private static func bytes(_ counter: UInt64) -> Data {
            withUnsafeBytes(of: counter.bigEndian) { Data($0) }
        }

        public mutating func seal(_ plain: Data) throws -> Data {
            guard sent < UInt64(Int64.max), plain.count <= ConnectCrypto.maximumFrameBytes - 24 else { throw WireError.invalid }
            sent += 1
            let header = Self.bytes(sent)
            let nonce = try AES.GCM.Nonce(data: Data(repeating: 0, count: 4) + header)
            let sealed = try AES.GCM.seal(plain, using: sendKey, nonce: nonce)
            return header + sealed.ciphertext + sealed.tag
        }

        public mutating func open(_ frame: Data) -> Data? {
            guard frame.count >= 24, frame.count <= ConnectCrypto.maximumFrameBytes else { return nil }
            let counter = frame.prefix(8).reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
            guard counter > received, counter <= UInt64(Int64.max) else { return nil }
            do {
                let nonce = try AES.GCM.Nonce(data: Data(repeating: 0, count: 4) + Self.bytes(counter))
                let box = try AES.GCM.SealedBox(nonce: nonce, ciphertext: Data(frame.dropFirst(8).dropLast(16)), tag: Data(frame.suffix(16)))
                let plain = try AES.GCM.open(box, using: receiveKey)
                received = counter
                return plain
            } catch { return nil }
        }
    }
}
