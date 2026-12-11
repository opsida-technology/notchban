import CryptoKit
import XCTest
@testable import NotchbanCore

final class WireTests: XCTestCase {
    func testEveryMessageRoundTrips() throws {
        var card = Card(id: "AB-09", title: "Sign the installer", column: .review)
        card.source = "human"
        card.due = "2026-11-20"
        card.leaseExpires = Date(timeIntervalSince1970: 1_790_000_000.5)
        card.checklist = [ChecklistItem(text: "signed", done: true)]
        card.proof = ["spctl ok"]
        var board = Board(path: "/r/KANBAN.md", name: "r", cards: [card])
        board.title = "Shop"
        let messages: [WireMessage] = [
            .snapshot(boards: [board], at: Date(timeIntervalSince1970: 1_790_000_123.25)),
            .snapshot(boards: [], at: Date(timeIntervalSince1970: 1_790_000_200), ears: [
                Ear(name: "Codex", working: 0),
                Ear(name: "Claude", working: 3, fiveHour: 38.5, fiveHourResets: Date(timeIntervalSince1970: 1_790_009_000),
                    week: 71, weekResets: Date(timeIntervalSince1970: 1_790_300_000), recorded: Date(timeIntervalSince1970: 1_790_000_100)),
            ]),
            .result(id: UUID(), added: "AB-10", error: nil),
            .result(id: UUID(), added: nil, error: "This card has moved since your phone saw it."),
            .command(id: UUID(), .add(board: "/r/KANBAN.md", title: "Call the bank", notes: "before Friday", column: .ready)),
            .command(id: UUID(), .review(board: "/r/KANBAN.md", card: "AB-09", verdict: .changes, note: "wrong cert")),
            .command(id: UUID(), .note(board: "/r/KANBAN.md", card: "AB-09", text: "seen")),
            .command(id: UUID(), .due(board: "/r/KANBAN.md", card: "AB-09", day: nil)),
            .command(id: UUID(), .rename(board: "/r/KANBAN.md", name: "Books")),
            .challenge(nonce: Wire.newNonce(), key: Data(repeating: 5, count: 32), proof: Data(repeating: 7, count: 32)),
            .answer(key: Data(repeating: 6, count: 32), proof: Data(repeating: 9, count: 32)),
        ]
        for message in messages {
            XCTAssertEqual(try WireMessage.decode(message.encoded()), message)
        }
        guard case let .snapshot(boards, _, ears, _, _, _) = try WireMessage.decode(messages[0].encoded()) else { return XCTFail() }
        XCTAssertNil(ears)
        XCTAssertEqual(boards[0].displayName, "Shop")
        XCTAssertTrue(boards[0].cards[0].isHumanEntered)
    }

    func testASnapshotWithoutEarsStillReads() throws {
        // what a Mac from before the ears sends
        let json = #"{"snapshot":{"boards":[],"at":0}}"#
        let data = try (Data(json.utf8) as NSData).compressed(using: .lzfse) as Data
        guard case let .snapshot(boards, _, ears, _, _, _) = try WireMessage.decode(data) else { return XCTFail() }
        XCTAssertEqual(boards, [])
        XCTAssertNil(ears)
    }

    func testPairedInvitationProvesTheTokenAndGoesStale() throws {
        let token = Wire.newToken(), now = Date()
        let invitation = Invitation.paired(device: "phone-1", name: "iPhone", token: token, at: now)
        let sent = try JSONDecoder().decode(Invitation.self, from: JSONEncoder().encode(invitation))
        XCTAssertTrue(Wire.verify(sent, token: token, now: now.addingTimeInterval(30)))
        XCTAssertFalse(Wire.verify(sent, token: Wire.newToken(), now: now), "another phone's token")
        XCTAssertFalse(Wire.verify(sent, token: token, now: now.addingTimeInterval(600)), "replayed later")
        var forged = sent
        forged.device = "phone-2"
        XCTAssertFalse(Wire.verify(forged, token: token, now: now), "proof is bound to the device id")
        XCTAssertFalse(Wire.verify(Invitation(device: "phone-1", name: "iPhone"), token: token), "no proof")
    }

    func testSessionProofIsBoundToTokenRoleDeviceNonceAndKeys() {
        let token = Wire.newToken(), nonce = Wire.newNonce(), keys = Data(repeating: 3, count: 64)
        let phone = Wire.sessionProof(token: token, role: "phone", device: "phone-1", nonce: nonce, keys: keys)
        XCTAssertTrue(Wire.verify(sessionProof: phone, token: token, role: "phone", device: "phone-1", nonce: nonce, keys: keys))
        XCTAssertFalse(Wire.verify(sessionProof: phone, token: token, role: "mac", device: "phone-1", nonce: nonce, keys: keys), "a phone proof is not a Mac proof")
        XCTAssertFalse(Wire.verify(sessionProof: phone, token: token, role: "phone", device: "phone-1", nonce: Wire.newNonce(), keys: keys), "another session")
        XCTAssertFalse(Wire.verify(sessionProof: phone, token: Wire.newToken(), role: "phone", device: "phone-1", nonce: nonce, keys: keys))
        XCTAssertFalse(Wire.verify(sessionProof: phone, token: token, role: "phone", device: "phone-2", nonce: nonce, keys: keys))
        XCTAssertFalse(Wire.verify(sessionProof: phone, token: token, role: "phone", device: "phone-1", nonce: nonce,
                                   keys: Data(repeating: 4, count: 64)), "someone else's keys")
    }

    /// The handshake as the Mac and the phone run it; `relay` stands between them and may swap the keys.
    private func handshake(token: Data, swapMacKey: Bool = false) throws -> (mac: Channel, phone: Channel)? {
        let device = "phone-1", nonce = Wire.newNonce()
        let macOwn = Curve25519.KeyAgreement.PrivateKey(), relayOwn = Curve25519.KeyAgreement.PrivateKey()
        let macKey = macOwn.publicKey.rawRepresentation
        let macProof = Wire.sessionProof(token: token, role: "mac", device: device, nonce: nonce, keys: macKey)
        // the phone gets the Mac's key, or the relay's in its place, with the Mac's proof
        let seen = swapMacKey ? relayOwn.publicKey.rawRepresentation : macKey
        guard Wire.verify(sessionProof: macProof, token: token, role: "mac", device: device, nonce: nonce, keys: seen) else { return nil }
        let phoneOwn = Curve25519.KeyAgreement.PrivateKey(), phoneKey = phoneOwn.publicKey.rawRepresentation
        let phoneProof = Wire.sessionProof(token: token, role: "phone", device: device, nonce: nonce, keys: seen + phoneKey)
        guard Wire.verify(sessionProof: phoneProof, token: token, role: "phone", device: device, nonce: nonce, keys: macKey + phoneKey) else { return nil }
        return (try Channel(role: "mac", own: macOwn, mac: macKey, phone: phoneKey, token: token, device: device, nonce: nonce),
                try Channel(role: "phone", own: phoneOwn, mac: seen, phone: phoneKey, token: token, device: device, nonce: nonce))
    }

    func testChannelCarriesMessagesBothWays() throws {
        var (mac, phone) = try XCTUnwrap(handshake(token: Wire.newToken()))
        let command = WireMessage.command(id: UUID(), .note(board: "/b/KANBAN.md", card: "NB-1", text: "hi"))
        XCTAssertEqual(try mac.open(phone.seal(command)), command)
        let result = WireMessage.result(id: UUID(), added: nil, error: nil)
        XCTAssertEqual(try phone.open(mac.seal(result)), result)
        XCTAssertEqual(try phone.open(mac.seal(result)), result, "the second one opens under the next number")
    }

    func testAPairingKeepsAKeyOfItsOwnNotTheCodesToken() throws {
        let token = Wire.newToken()
        let (mac, phone) = try XCTUnwrap(handshake(token: token))
        XCTAssertEqual(mac.paired, phone.paired, "both ends keep the same key")
        XCTAssertEqual(mac.paired.count, 32)
        XCTAssertNotEqual(mac.paired, token, "a code seen later is worth nothing")
        let again = try XCTUnwrap(handshake(token: token))
        XCTAssertNotEqual(again.mac.paired, mac.paired, "it comes from the session's one-time keys")
    }

    func testARelayCannotSwapKeysReadReplayOrReflect() throws {
        XCTAssertNil(try handshake(token: Wire.newToken(), swapMacKey: true), "the Mac's proof does not cover the relay's key")

        var (mac, phone) = try XCTUnwrap(handshake(token: Wire.newToken()))
        let sealed = try phone.seal(.command(id: UUID(), .note(board: "/b/KANBAN.md", card: "NB-1", text: "once")))
        XCTAssertFalse(String(decoding: sealed, as: UTF8.self).contains("once"))
        _ = try mac.open(sealed)
        XCTAssertThrowsError(try mac.open(sealed), "replayed")
        var flipped = try phone.seal(.result(id: UUID(), added: nil, error: nil))
        flipped[0] ^= 1
        XCTAssertThrowsError(try mac.open(flipped), "changed on the way")
        var (mac2, _) = try XCTUnwrap(handshake(token: Wire.newToken()))
        let own = try mac2.seal(.result(id: UUID(), added: nil, error: nil))
        XCTAssertThrowsError(try mac2.open(own), "sent back to its sender")
        XCTAssertThrowsError(try mac.open(own), "from another session")
    }

    func testTokensAndThePairingCode() {
        XCTAssertEqual(Wire.newToken().count, 32)
        XCTAssertNotEqual(Wire.newToken(), Wire.newToken())
        let mac = UUID().uuidString
        for _ in 0..<50 {  // every base64 padding and the url-safe letters
            let offer = PairingOffer(mac: mac, token: Wire.newToken())
            let token = offer.link.components(separatedBy: "token=")[1]
            XCTAssertFalse(token.contains("+") || token.contains("/") || token.contains("="), token)
            XCTAssertEqual(PairingOffer(link: offer.link), offer)
        }
        let good = PairingOffer(mac: mac, token: Wire.newToken()).link
        XCTAssertNil(PairingOffer(link: good.replacingOccurrences(of: "notchban:", with: "https:")), "another scheme")
        XCTAssertNil(PairingOffer(link: good.replacingOccurrences(of: mac, with: "not-a-mac")))
        XCTAssertNil(PairingOffer(link: "notchban:pair?mac=\(mac)&token=AAAA"), "a short token")
        XCTAssertNil(PairingOffer(link: "notchban:pair?mac=\(mac)"))
        XCTAssertNil(PairingOffer(link: "123456"))
        let far = PairingOffer(mac: mac, token: Wire.newToken(), remote: "100.64.1.2")
        XCTAssertEqual(PairingOffer(link: far.link), far, "the Tailscale address travels with the code")
        XCTAssertNil(PairingOffer(link: good + "&at=evil.example/../x"), "a host is a host")
        XCTAssertNil(PairingOffer(link: good + "&at="), "an empty host")
    }

    func testFramesSurviveAnySplitAndRefuseOversizedMessages() throws {
        let a = Data("first".utf8), b = Data(repeating: 7, count: 300)
        let stream = Frames.wrap(a) + Frames.wrap(b) + Frames.wrap(Data())
        var frames = Frames(limit: 1_000), out: [Data] = []
        for chunk in stride(from: 0, to: stream.count, by: 3) { out += try frames.feed(stream.subdata(in: chunk..<min(chunk + 3, stream.count))) }
        XCTAssertEqual(out, [a, b, Data()])
        var small = Frames(limit: 100)
        XCTAssertThrowsError(try small.feed(Frames.wrap(b).prefix(4)))
    }

    func testASnapshotCarriesTheMacsTailscaleAddressAndOldOnesStillOpen() throws {
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        guard case let .snapshot(_, _, _, remote, _, _) = try WireMessage.decode(WireMessage.snapshot(boards: [], at: now, remote: "100.1.2.3").encoded())
        else { return XCTFail() }
        XCTAssertEqual(remote, "100.1.2.3")
        guard case let .snapshot(_, _, _, none, _, _) = try WireMessage.decode(WireMessage.snapshot(boards: [], at: now).encoded()) else { return XCTFail() }
        XCTAssertNil(none)
    }

    /// Each board's report rides in the snapshot; a phone built before them still opens it and drops them, and a 0.3
    /// phone, which shows `progress` as tiles above the boards, finds none.
    func testASnapshotCarriesEachBoardsReportAndOlderPhonesStillOpenIt() throws {
        enum Older: Codable { case snapshot(boards: [Board], at: Date, ears: [Ear]? = nil, remote: String? = nil) }
        enum Release: Codable {
            case snapshot(boards: [Board], at: Date, ears: [Ear]? = nil, remote: String? = nil, progress: [ProgressReport]? = nil)
        }
        let report = ProgressBuilder.broken(repo: "/r", today: "2026-11-29", why: "x")
        let message = WireMessage.snapshot(boards: [], at: Date(timeIntervalSince1970: 1_790_000_000), reports: [report])
        guard case let .snapshot(_, _, _, _, progress, reports) = try WireMessage.decode(message.encoded()) else { return XCTFail() }
        XCTAssertNil(progress)
        XCTAssertEqual(reports, [report])
        let json = try JSONEncoder().encode(message)
        guard case let .snapshot(boards, _, _, _) = try JSONDecoder().decode(Older.self, from: json) else { return XCTFail() }
        XCTAssertEqual(boards, [])
        guard case let .snapshot(_, _, _, _, tiles) = try JSONDecoder().decode(Release.self, from: json) else { return XCTFail() }
        XCTAssertNil(tiles)
    }

    /// A column this build does not know reads as In Progress instead of failing the whole snapshot.
    func testUnknownColumnDegrades() throws {
        let json = #"{"id":"AB-1","title":"t","column":"Somewhere New","after":[],"before":[],"checklist":[],"proof":[],"notes":""}"#
        XCTAssertEqual(try JSONDecoder().decode(Card.self, from: Data(json.utf8)).column, .progress)
    }

    /// A phone from before Agent Review sends no columns and gets those cards as In Progress; a newer one gets them as they are.
    func testOlderPhoneSeesAgentReviewAsInProgress() throws {
        let board = Board(path: "/r/KANBAN.md", name: "r", cards: [
            Card(id: "AB-1", title: "try on the trial install", column: .agentReview),
            Card(id: "AB-2", title: "sign", column: .review),
        ])
        let old = try JSONDecoder().decode(Invitation.self, from: Data(#"{"device":"d","name":"n"}"#.utf8))
        XCTAssertEqual(board.readable(by: old.readable).cards.map(\.column), [.progress, .review])
        let new = Invitation.paired(device: "d", name: "n", token: Data(repeating: 1, count: 32))
        XCTAssertEqual(board.readable(by: new.readable).cards.map(\.column), [.agentReview, .review])
    }
    // MARK: pairing hardening (NB-27)

    func testARelayedInvitationDoesNotUseUpThePairingCode() {
        let code = Wire.newToken(), now = Date()
        var door = Admission()
        door.open(code)
        let phone = Invitation.paired(device: "phone", name: "iPhone", token: code, at: now)
        // a nearby device that overheard the invitation passes it on first: it gets in, but cannot finish the handshake
        XCTAssertEqual(door.admit(phone, known: false, paired: nil, now: now), code)
        XCTAssertNotNil(door.code, "admitting is not using: the code stays open")
        XCTAssertNil(door.admit(phone, known: false, paired: nil, now: now), "the same proof gets in once")
        // the phone tries again a second later with a fresh proof, finishes, and that uses the code up
        let again = Invitation.paired(device: "phone", name: "iPhone", token: code, at: now + 1)
        XCTAssertEqual(door.admit(again, known: false, paired: nil, now: now + 1), code)
        XCTAssertTrue(door.use(code))
        XCTAssertFalse(door.use(code), "good once")
        XCTAssertNil(door.code)
        let late = Invitation.paired(device: "phone", name: "iPhone", token: code, at: now + 2)
        XCTAssertNil(door.admit(late, known: false, paired: nil, now: now + 2))
    }

    func testTheDoorTurnsAwayWrongStaleAndClosedProofs() {
        let code = Wire.newToken(), now = Date()
        var door = Admission()
        let early = Invitation.paired(device: "phone", name: "iPhone", token: code, at: now)
        XCTAssertNil(door.admit(early, known: false, paired: nil, now: now), "no code open")
        door.open(code)
        XCTAssertNil(door.admit(Invitation.paired(device: "phone", name: "x", token: Wire.newToken(), at: now), known: false, paired: nil, now: now))
        XCTAssertNil(door.admit(Invitation.paired(device: "phone", name: "x", token: code, at: now - 600), known: false, paired: nil, now: now))
        XCTAssertNil(door.admit(Invitation(device: "phone", name: "x"), known: false, paired: nil, now: now), "no proof")
        XCTAssertFalse(door.use(Wire.newToken()), "another token uses nothing")
        door.close()
        XCTAssertNil(door.admit(Invitation.paired(device: "phone", name: "x", token: code, at: now + 1), known: false, paired: nil, now: now + 1))
        XCTAssertFalse(door.use(code), "a code that ran out pairs no one")
    }

    func testAPairedPhoneGetsInWithItsOwnTokenOnly() {
        let own = Wire.newToken(), code = Wire.newToken(), now = Date()
        var door = Admission()
        door.open(code)
        XCTAssertEqual(door.admit(Invitation.paired(device: "p", name: "x", token: own, at: now), known: true, paired: own, now: now), Data())
        XCTAssertNil(door.admit(Invitation.paired(device: "p", name: "x", token: code, at: now + 1), known: true, paired: own, now: now + 1),
                     "a known phone does not fall through to the code")
        XCTAssertNil(door.admit(Invitation.paired(device: "p", name: "x", token: own, at: now + 2), known: true, paired: nil, now: now + 2),
                     "its token is missing: turned away")
        XCTAssertNotNil(door.code)
    }

    func testAHandshakeMessageCannotUnpackLarge() throws {
        let key = Data(repeating: 7, count: 32)
        let challenge = WireMessage.challenge(nonce: Wire.newNonce(), key: key, proof: key)
        XCTAssertEqual(try WireMessage.decode(challenge.encoded(), limit: Wire.handshakeLimit), challenge)
        // a few kilobytes that unpack to megabytes
        let bomb = WireMessage.result(id: UUID(), added: nil, error: String(repeating: "a", count: 4 << 20))
        let packed = try bomb.encoded()
        XCTAssertLessThan(packed.count, Wire.handshakeLimit)
        XCTAssertThrowsError(try WireMessage.decode(packed, limit: Wire.handshakeLimit))
        XCTAssertEqual(try WireMessage.decode(packed), bomb, "a sealed message may be large")
        XCTAssertThrowsError(try WireMessage.decode(Data("not lzfse".utf8)))
    }

    func testOnlyTailscalesOwnInterfaceCounts() {
        let v4: [UInt8] = [100, 101, 7, 9], other: [UInt8] = [100, 64, 0, 2]
        let v6: [UInt8] = [0xfd, 0x7a, 0x11, 0x5c, 0xa1, 0xe0] + Array(repeating: 1, count: 10)
        let otherV6: [UInt8] = [0xfd, 0x00] + Array(repeating: 1, count: 14)
        XCTAssertEqual(Wire.tailscaleAddress([("utun3", v4), ("utun3", v6)]), "100.101.7.9")
        XCTAssertEqual(Wire.tailscaleAddress([("utun1", other), ("utun1", otherV6), ("utun4", v6), ("utun4", v4)]), "100.101.7.9",
                       "another VPN in 100.64/10 is passed over")
        XCTAssertNil(Wire.tailscaleAddress([("utun1", other)]), "100.64/10 alone is not Tailscale")
        XCTAssertNil(Wire.tailscaleAddress([("utun1", other), ("utun2", v6)]), "the IPv6 address must be on the same interface")
        XCTAssertNil(Wire.tailscaleAddress([("en0", v4), ("en0", v6)]))
        XCTAssertNil(Wire.tailscaleAddress([("utun3", [100, 128, 0, 1]), ("utun3", v6)]), "outside 100.64/10")
        XCTAssertNil(Wire.tailscaleAddress([]))
    }
}
