import AVFAudio
import BitChordCore
import CryptoKit
import Foundation
import Integrations
import Network
import Observation
import UIKit

/// Opt-in BitChord Connect phone speaker. No network listener is opened until the owner enables it.
/// Only authenticated peers can read metadata or operate the existing playback controller.
@MainActor
@Observable
final class PhoneConnectService {
    struct PairingPrompt: Identifiable {
        let id = UUID()
        let name: String
        let code: String
    }

    private enum Phase: Equatable { case hello, offerOrReady, awaitingApproval, readyAfterApproval, active }
    private final class Peer {
        let connection: NWConnection
        var phase: Phase = .hello
        var id = ""
        var name = ""
        var clientNonce = Data()
        var serverNonce = Data()
        var pendingKey: Data?
        var channel: ConnectCrypto.Channel?
        var outstandingWrites = 0
        var lastQueue: Data?
        var queueStart = 0
        var queueIDs: [String] = []
        init(_ connection: NWConnection) { self.connection = connection }
    }

    private(set) var enabled = false
    private(set) var connectedName: String?
    private(set) var status = "Off"
    private(set) var pairing: PairingPrompt?
    private(set) var savedPeers: [String: String]
    private let deviceID: String
    private let player: PlayerController
    private let defaults: UserDefaults
    private let credentials: CredentialStoring
    @ObservationIgnored private var listener: NWListener?
    @ObservationIgnored private var peer: Peer?
    @ObservationIgnored private var heartbeat: Task<Void, Never>?
    @ObservationIgnored private var handshakeTimeout: Task<Void, Never>?
    private static let serviceType = "_bitchord._tcp"
    private static let peerNamesKey = "connect_peer_names_v1"

    init(player: PlayerController, defaults: UserDefaults = .standard, credentials: CredentialStoring = KeychainStore()) {
        self.player = player
        self.defaults = defaults
        self.credentials = credentials
        let id = defaults.string(forKey: "connect_device_id_v1").flatMap(UUID.init(uuidString:))?.uuidString.lowercased() ?? UUID().uuidString.lowercased()
        self.deviceID = id
        defaults.set(id, forKey: "connect_device_id_v1")
        savedPeers = defaults.dictionary(forKey: Self.peerNamesKey) as? [String: String] ?? [:]
    }

    func start() {
        guard !enabled else { return }
        do {
            let options = NWProtocolWebSocket.Options()
            options.autoReplyPing = true
            options.maximumMessageSize = ConnectCrypto.maximumFrameBytes
            let parameters = NWParameters(tls: nil, tcp: NWProtocolTCP.Options())
            parameters.defaultProtocolStack.applicationProtocols.insert(options, at: 0)
            parameters.includePeerToPeer = false
            let listener = try NWListener(using: parameters, on: 47231)
            let name = "BitChord " + String(deviceID.prefix(8))
            let strings = ["id=" + deviceID, "v=1", "platform=ios"]
            var txt = Data()
            for entry in strings {
                let data = Data(entry.utf8)
                txt.append(UInt8(data.count))
                txt.append(data)
            }
            listener.service = NWListener.Service(name: String(name), type: Self.serviceType, domain: nil, txtRecord: txt)
            self.listener = listener
            enabled = true
            status = "Starting"
            listener.stateUpdateHandler = { [weak self, weak listener] state in
                Task { @MainActor in
                    guard let self, let listener, self.listener === listener else { return }
                    switch state {
                    case .ready: self.status = "Available on local network"
                    case .waiting: self.status = "Waiting for network"
                    case .failed:
                        self.stop()
                        self.status = "Local network listener unavailable"
                    default: break
                    }
                }
            }
            listener.newConnectionHandler = { [weak self, weak listener] connection in
                Task { @MainActor in
                    guard let self, let listener else { connection.cancel(); return }
                    self.accept(connection, from: listener)
                }
            }
            listener.start(queue: .main)
        } catch {
            enabled = false
            status = "Could not start local connection"
        }
    }

    func stop() {
        enabled = false
        listener?.cancel()
        listener = nil
        disconnect()
        status = "Off"
    }

    func disconnect() {
        handshakeTimeout?.cancel()
        handshakeTimeout = nil
        heartbeat?.cancel()
        heartbeat = nil
        let old = peer
        peer = nil
        old?.connection.cancel()
        pairing = nil
        connectedName = nil
        if enabled { status = "Available on local network" }
    }

    func forget(_ id: String) {
        if peer?.id == id { disconnect() }
        do {
            try credentials.removeValue(forKey: "connect_pair_" + id)
            savedPeers.removeValue(forKey: id)
            defaults.set(savedPeers, forKey: Self.peerNamesKey)
        } catch { status = "Could not forget this device" }
    }

    private func accept(_ connection: NWConnection, from source: NWListener) {
        guard enabled, listener === source, peer == nil else { connection.cancel(); return }
        let session = Peer(connection)
        peer = session
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            Task { @MainActor in
                guard let self, let connection, self.peer?.connection === connection else { return }
                switch state {
                case .ready: self.receive(connection)
                case .failed, .cancelled: self.disconnect()
                default: break
                }
            }
        }
        connection.start(queue: .main)
        handshakeTimeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(90))
            guard !Task.isCancelled, let self, self.peer?.phase != .active else { return }
            self.disconnect()
        }
    }

    private func receive(_ connection: NWConnection) {
        connection.receiveMessage { [weak self, weak connection] data, context, _, error in
            let metadata = context?.protocolMetadata(definition: NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata
            let binary = metadata?.opcode == .binary
            let text = metadata?.opcode == .text
            Task { @MainActor in
                guard let self, let connection, let peer = self.peer, peer.connection === connection else { return }
                guard error == nil, let data, data.count <= ConnectCrypto.maximumFrameBytes, binary || text else {
                    self.disconnect()
                    return
                }
                self.handle(data, binary: binary, peer: peer)
                if self.peer === peer { self.receive(connection) }
            }
        }
    }

    private func send(_ value: [String: Any], peer: Peer, sealed: Bool) {
        guard self.peer === peer, peer.outstandingWrites < 12,
              let plain = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]) else {
            disconnect(); return
        }
        let data: Data
        if sealed {
            guard let frame = try? peer.channel?.seal(plain) else { disconnect(); return }
            data = frame
        } else { data = plain }
        let metadata = NWProtocolWebSocket.Metadata(opcode: sealed ? .binary : .text)
        let context = NWConnection.ContentContext(identifier: "bitChordConnect", metadata: [metadata])
        peer.outstandingWrites += 1
        peer.connection.send(content: data, contentContext: context, isComplete: true,
                             completion: .contentProcessed { [weak self, weak connection = peer.connection] error in
            Task { @MainActor in
                guard let self, let connection, let peer = self.peer, peer.connection === connection else { return }
                peer.outstandingWrites = max(0, peer.outstandingWrites - 1)
                if error != nil { self.disconnect() }
            }
        })
    }

    private func handle(_ frame: Data, binary: Bool, peer: Peer) {
        let plain: Data
        if binary {
            guard let opened = peer.channel?.open(frame) else { disconnect(); return }
            plain = opened
        } else {
            guard peer.phase == .hello || peer.phase == .offerOrReady, frame.count <= 16_384 else { disconnect(); return }
            plain = frame
        }
        guard let object = (try? JSONSerialization.jsonObject(with: plain)) as? [String: Any],
              let type = object["t"] as? String else { disconnect(); return }

        switch peer.phase {
        case .hello:
            guard !binary, type == "hello", object["v"] as? Int == 1,
                  let id = object["id"] as? String, !id.isEmpty, id.utf8.count <= 128,
                  id.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) ||
                       (48...57).contains($0) || $0 == 45 || $0 == 95 }),
                  let name = object["name"] as? String, name.count <= 128,
                  let encoded = object["nonce"] as? String, let nonce = Data(base64Encoded: encoded), nonce.count == 16 else {
                disconnect(); return
            }
            peer.id = id
            peer.name = name
            peer.clientNonce = nonce
            peer.serverNonce = ConnectCrypto.nonce()
            if savedPeers[id] != nil, let key = try? credentials.data(forKey: "connect_pair_" + id), key.count == 32 {
                setChannel(key, peer: peer)
            }
            peer.phase = .offerOrReady
            send(["t": "hello", "v": 1, "id": deviceID, "name": "BitChord iOS", "platform": "ios",
                  "form": UIDevice.current.userInterfaceIdiom == .pad ? "tablet" : "phone",
                  "app": Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "",
                  "nonce": peer.serverNonce.base64EncodedString(), "known": peer.channel != nil],
                 peer: peer, sealed: false)
        case .offerOrReady:
            if binary, type == "ready", peer.channel != nil {
                send(["t": "ready", "name": "BitChord iOS"], peer: peer, sealed: true)
                activate(peer)
            } else if !binary, type == "pair", let pub = object["pub"] as? String,
                      let clientPublic = Data(base64Encoded: pub),
                      let offer = try? ConnectCrypto.makePairing(clientID: peer.id, serverID: deviceID,
                            clientNonce: peer.clientNonce, serverNonce: peer.serverNonce, clientPublic: clientPublic) {
                peer.pendingKey = offer.key
                peer.channel = nil
                peer.phase = .awaitingApproval
                pairing = PairingPrompt(name: peer.name, code: offer.code)
                send(["t": "pair", "pub": offer.publicKey.base64EncodedString()], peer: peer, sealed: false)
            } else { disconnect() }
        case .awaitingApproval:
            disconnect()
        case .readyAfterApproval:
            guard binary, type == "ready", let key = peer.pendingKey else { disconnect(); return }
            do {
                try credentials.setData(key, forKey: "connect_pair_" + peer.id)
                savedPeers[peer.id] = peer.name
                defaults.set(savedPeers, forKey: Self.peerNamesKey)
                peer.pendingKey = nil
                activate(peer)
            } catch { disconnect() }
        case .active:
            guard binary else { disconnect(); return }
            switch type {
            case "ping":
                if let at = object["at"] as? Int64 { send(["t": "pong", "at": at], peer: peer, sealed: true) }
            case "control": control(object, peer: peer)
            case "favorite":
                if !player.isInParty, !player.controlsLocked, let id = object["id"] as? String, let song = player.currentSong,
                   wireID(song) == id, let liked = object["liked"] as? Bool,
                   (player.likeStatus(of: song) == .like) != liked { _ = player.toggleLike(song) }
            case "addonsRequest":
                // Never transmit addon URLs or account tokens implicitly.
                send(["t": "addons", "addons": []], peer: peer, sealed: true)
            case "lyricsRequest":
                if let id = object["id"] as? String { send(["t": "lyrics", "id": id, "found": false, "lines": []], peer: peer, sealed: true) }
            case "load": send(["t": "error", "code": "unplayable", "message": "Playback handoff is not available on iOS yet."], peer: peer, sealed: true)
            default: break
            }
        }
    }

    func decide(accept: Bool) {
        guard let peer, peer.phase == .awaitingApproval, let key = peer.pendingKey else { return }
        pairing = nil
        guard accept else { disconnect(); return }
        setChannel(key, peer: peer)
        peer.phase = .readyAfterApproval
        send(["t": "ready", "name": "BitChord iOS"], peer: peer, sealed: true)
    }

    private func setChannel(_ key: Data, peer: Peer) {
        let (c2s, s2c) = ConnectCrypto.sessionKeys(pairingKey: key, clientNonce: peer.clientNonce, serverNonce: peer.serverNonce)
        peer.channel = try? ConnectCrypto.Channel(sendKey: s2c, receiveKey: c2s)
    }

    private func activate(_ peer: Peer) {
        guard self.peer === peer else { return }
        peer.phase = .active
        connectedName = peer.name
        status = "Connected"
        handshakeTimeout?.cancel()
        handshakeTimeout = nil
        publish(peer)
        guard self.peer === peer else { return }
        heartbeat = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self, let peer = self.peer, peer.phase == .active else { return }
                self.publish(peer)
            }
        }
    }

    private func wireID(_ song: Song) -> String {
        let id = song.videoId
        if id.utf8.count == 11, id.utf8.allSatisfy({
            (65...90).contains($0) || (97...122).contains($0) ||
            (48...57).contains($0) || $0 == 45 || $0 == 95
        }) { return id }
        return "local-" + SHA256.hash(data: Data(id.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private func track(_ song: Song) -> [String: Any] {
        var out: [String: Any] = ["id": wireID(song), "title": song.title, "artist": song.artist,
                                  "video": song.isVideo, "explicit": song.isExplicit ?? false]
        if let album = song.albumName { out["album"] = album }
        if let albumId = song.albumId { out["albumId"] = albumId }
        if let artistId = song.artistId { out["artistId"] = artistId }
        if let thumbnail = song.thumbnailUrl, var url = URLComponents(string: thumbnail),
           url.scheme == "https", let host = url.host,
           ["i.ytimg.com", "yt3.googleusercontent.com", "lh3.googleusercontent.com"].contains(host),
           url.user == nil, url.password == nil {
            url.query = nil
            url.fragment = nil
            out["thumbnail"] = url.string
        }
        if song.durationMillis > 0 { out["durationMs"] = song.durationMillis }
        return out
    }

    private var repeatValue: String { player.repeatMode == .one ? "one" : player.repeatMode == .all ? "all" : "off" }

    private func millis(_ seconds: TimeInterval) -> Int64 {
        guard seconds.isFinite, seconds >= 0 else { return 0 }
        return Int64(min(seconds * 1000, 172_800_000))
    }

    private func publish(_ peer: Peer) {
        guard self.peer === peer, peer.phase == .active else { return }
        let song = player.currentSong
        var state: [String: Any] = [
            "t": "state", "active": song != nil && !player.isInParty, "playing": player.isPlaying && !player.isInParty,
            "buffering": player.isBuffering && !player.isInParty, "ended": false, "positionMs": player.isInParty ? 0 : millis(player.position),
            "durationMs": player.isInParty ? 0 : millis(player.duration), "volume": Double(AVAudioSession.sharedInstance().outputVolume),
            "repeat": repeatValue, "shuffle": player.shuffleEnabled, "rate": Double(player.speed)
        ]
        if let song, !player.isInParty { state["track"] = track(song) }
        send(state, peer: peer, sealed: true)

        let songs = player.isInParty ? [] : player.songs
        let index = player.currentIndex
        let start = min(songs.count, max(0, index - 20))
        let end = min(songs.count, max(start, index + 151))
        let window = Array(songs[start..<end])
        let queue: [String: Any] = ["t": "queue", "index": songs.isEmpty ? -1 : index - start,
                                    "tracks": window.map(track)]
        if let data = try? JSONSerialization.data(withJSONObject: queue, options: [.sortedKeys]), data != peer.lastQueue {
            peer.lastQueue = data
            peer.queueStart = start
            peer.queueIDs = window.map(\.videoId)
            send(queue, peer: peer, sealed: true)
        }
    }

    private func control(_ value: [String: Any], peer: Peer) {
        guard !player.isInParty, !player.controlsLocked, let action = value["action"] as? String else { return }
        switch action {
        case "play": player.play()
        case "pause", "stop": player.pause()
        case "next": _ = player.next()
        case "previous": _ = player.previous()
        case "seek":
            if let ms = value["positionMs"] as? Int64, ms >= 0, ms <= millis(player.duration) {
                player.seek(to: Double(ms) / 1000)
            }
        case "jump":
            if let index = value["index"] as? Int, peer.queueIDs.indices.contains(index),
               player.songs.indices.contains(peer.queueStart + index),
               player.songs[peer.queueStart + index].videoId == peer.queueIDs[index] {
                _ = player.jump(to: peer.queueStart + index)
            }
        case "repeat":
            if let mode = value["repeat"] as? String, ["one", "all", "off"].contains(mode) {
                player.setRepeatMode(mode == "one" ? .one : mode == "all" ? .all : .off)
            }
        case "shuffle":
            if let on = value["shuffle"] as? Bool, on != player.shuffleEnabled { player.toggleShuffle() }
        case "autoplay":
            if let on = value["autoplay"] as? Bool, on != player.isAutoplayEnabled { player.toggleAutoplay() }
        default: break
        }
        publish(peer)
    }
}
