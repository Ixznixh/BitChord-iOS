import CryptoKit
import Foundation
import XCTest
@testable import Integrations

final class ConnectCryptoTests: XCTestCase {
    private func hex(_ value: String) -> Data {
        var bytes = Data()
        var index = value.startIndex
        while index < value.endIndex {
            let end = value.index(index, offsetBy: 2)
            bytes.append(UInt8(value[index..<end], radix: 16)!)
            index = end
        }
        return bytes
    }

    func testMatchesAndroidAndDesktopVector() throws {
        let client = try P256.KeyAgreement.PrivateKey(rawRepresentation: Data(repeating: 0x11, count: 32))
        let clientPublic = client.publicKey.x963Representation
        let serverPublic = hex("04d65a93977caa3d1b081852ff57a79e465f1660577304baead505dd3a48589cf350185e895372df6221ea3a137557e473fddb6755f05bd507c3c533fce9c91285")
        let cn = hex("000102030405060708090a0b0c0d0e0f")
        let sn = hex("101112131415161718191a1b1c1d1e1f")
        let shared = try ConnectCrypto.sharedSecret(privateKey: client, peerPublic: serverPublic)
        XCTAssertEqual(shared, hex("ccfc261f58193c98ca4ad4a53bbac6f0ee29bc4d48438090446908622ca79af6"))
        let transcript = ConnectCrypto.transcript(clientID: "pc-1", serverID: "phone-1", clientNonce: cn,
                                                  serverNonce: sn, clientPublic: clientPublic, serverPublic: serverPublic)
        XCTAssertEqual(transcript, hex("917f3df64a233368e3e6fd15c9a0299a88097a7e5f5c85373af37c212eb2cecd"))
        XCTAssertEqual(ConnectCrypto.code(shared: shared, transcript: transcript), "015679")
        let key = ConnectCrypto.pairingKey(shared: shared, transcript: transcript)
        XCTAssertEqual(key, hex("4395c41fe2edb50476682d294cc441beb83c3721cb756b86afe3a516db84d6bb"))
        let (c2s, s2c) = ConnectCrypto.sessionKeys(pairingKey: key, clientNonce: cn, serverNonce: sn)
        XCTAssertEqual(c2s, hex("5a1cc364da8fec0cff7e5e1e14bab99412c950ea5b07f52ebad3144feed8c4cd"))
        XCTAssertEqual(s2c, hex("5e0773202f352971f0ee9669dadf26d312e69dcb487e563f048af3bf45471565"))
        let frame = hex("0000000000000001127adc3851297a36a8a24bdb9988b8f379cba30a0503bff86b86cd81b0")
        var phone = try ConnectCrypto.Channel(sendKey: s2c, receiveKey: c2s)
        var desktop = try ConnectCrypto.Channel(sendKey: c2s, receiveKey: s2c)
        let ready = Data(#"{"t":"ready"}"#.utf8)
        XCTAssertEqual(try desktop.seal(ready), frame)
        XCTAssertEqual(phone.open(frame), ready)
        XCTAssertNil(phone.open(frame))
        var forged = try desktop.seal(Data("next".utf8))
        forged[forged.count - 1] ^= 1
        XCTAssertNil(phone.open(forged))
    }
}
