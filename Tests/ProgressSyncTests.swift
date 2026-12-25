import CryptoKit
import XCTest
@testable import PandiCore

final class ProgressSyncTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private func at(_ minutes: Double) -> Date { start.addingTimeInterval(minutes * 60) }

    // MARK: Event log

    func testMergingLogsFromTwoDevicesKeepsEveryAnswer() {
        var phone = CharacterDrillState()
        var mac = CharacterDrillState()
        phone.recordAnswer(character: "猫", correct: true, at: at(0))
        mac.recordAnswer(character: "猫", correct: true, at: at(10))
        phone.recordAnswer(character: "狗", correct: false, at: at(20))

        XCTAssertTrue(phone.merge(mac.events))
        XCTAssertTrue(mac.merge(phone.events))
        XCTAssertFalse(phone.merge(mac.events), "Nothing new the second time")

        XCTAssertEqual(phone.progress, mac.progress)
        XCTAssertEqual(phone.progress["猫"]?.correctCount, 2)
        XCTAssertEqual(phone.progress["猫"]?.streak, 2)
        XCTAssertEqual(phone.progress["狗"]?.incorrectCount, 1)
    }

    func testStreakFollowsTheMergedOrderOfAnswers() {
        var phone = CharacterDrillState()
        var mac = CharacterDrillState()
        phone.recordAnswer(character: "猫", correct: true, at: at(0))
        mac.recordAnswer(character: "猫", correct: false, at: at(5))
        phone.recordAnswer(character: "猫", correct: true, at: at(10))
        phone.merge(mac.events)
        XCTAssertEqual(phone.progress["猫"]?.streak, 1, "The wrong answer on the Mac broke the streak")
        XCTAssertEqual(phone.progress["猫"]?.correctCount, 2)
    }

    func testResetOnOneDeviceClearsEarlierProgressEverywhere() {
        var phone = CharacterDrillState()
        var mac = CharacterDrillState()
        phone.markKnown("的", at: at(0))
        mac.recordAnswer(character: "猫", correct: true, at: at(1))
        mac.reset(at: at(2))
        mac.recordAnswer(character: "狗", correct: true, at: at(3))
        phone.merge(mac.events)
        XCTAssertNil(phone.progress["的"])
        XCTAssertNil(phone.progress["猫"])
        XCTAssertEqual(phone.progress["狗"]?.correctCount, 1)
    }

    func testDeliveredNotificationsBecomeEventsAndSurviveEncoding() throws {
        var state = CharacterDrillState(scheduled: [
            ScheduledDrillItem(kind: .show, character: "猫", gloss: "cat", pinyin: "māo", fireDate: at(0)),
            ScheduledDrillItem(kind: .quiz, character: "猫", gloss: "cat", pinyin: "māo", fireDate: at(60))
        ])
        state.commitDelivered(before: at(90))
        XCTAssertEqual(state.events.map(\.kind), [.shown, .asked])
        let decoded = try JSONDecoder().decode(CharacterDrillState.self, from: JSONEncoder().encode(state))
        XCTAssertEqual(decoded.progress, state.progress)
        XCTAssertEqual(decoded.progress["猫"]?.lastQuizzedAt, at(60))
    }

    // MARK: Pairing and channel (ported from Pandaw)

    func testBothSidesDeriveTheSameCodeAndKey() throws {
        let initiator = Curve25519.KeyAgreement.PrivateKey(), responder = Curve25519.KeyAgreement.PrivateKey()
        let iKey = initiator.publicKey.rawRepresentation, rKey = responder.publicKey.rawRepresentation
        let iNonce = SyncPairing.nonce(), rNonce = SyncPairing.nonce()
        let commitment = SyncPairing.commitment(responderKey: rKey, initiatorKey: iKey, responderNonce: rNonce)
        XCTAssertEqual(commitment, SyncPairing.commitment(responderKey: rKey, initiatorKey: iKey, responderNonce: rNonce))
        XCTAssertNotEqual(commitment, SyncPairing.commitment(responderKey: rKey, initiatorKey: iKey, responderNonce: SyncPairing.nonce()))

        let code = SyncPairing.code(initiatorKey: iKey, responderKey: rKey, initiatorNonce: iNonce, responderNonce: rNonce)
        XCTAssertEqual(code.count, 7)
        let a = try SyncPairing.pairKey(privateKey: initiator, peerKey: rKey, initiatorKey: iKey, responderKey: rKey,
                                        initiatorNonce: iNonce, responderNonce: rNonce)
        let b = try SyncPairing.pairKey(privateKey: responder, peerKey: iKey, initiatorKey: iKey, responderKey: rKey,
                                        initiatorNonce: iNonce, responderNonce: rNonce)
        XCTAssertEqual(a.withUnsafeBytes { Data($0) }, b.withUnsafeBytes { Data($0) })
    }

    func testSecureChannelRoundTripsAndRejectsReplay() throws {
        let key = SymmetricKey(size: .bits256)
        let clientID = UUID(), serverID = UUID(), cn = SyncPairing.nonce(), sn = SyncPairing.nonce()
        var client = SyncSecureChannel(role: .client, pairKey: key, clientID: clientID, serverID: serverID, clientNonce: cn, serverNonce: sn)
        var server = SyncSecureChannel(role: .server, pairKey: key, clientID: clientID, serverID: serverID, clientNonce: cn, serverNonce: sn)
        let events = [DrillEvent(kind: .correct, character: "猫", date: start)]
        let sealed = try client.seal(SyncRecordCodec.encode(.events(events)))
        let (message, _) = try SyncRecordCodec.decode(server.open(sealed))
        XCTAssertEqual(message, .events(events))
        XCTAssertThrowsError(try server.open(sealed), "A replayed record is refused")

        let proof = SyncSecureChannel.proof("server", key: key, clientID: clientID, serverID: serverID, clientNonce: cn, serverNonce: sn)
        XCTAssertTrue(SyncSecureChannel.verify(proof, "server", key: key, clientID: clientID, serverID: serverID, clientNonce: cn, serverNonce: sn))
        XCTAssertFalse(SyncSecureChannel.verify(proof, "client", key: key, clientID: clientID, serverID: serverID, clientNonce: cn, serverNonce: sn))
    }

    func testFrameBufferSplitsAStreamIntoRecords() throws {
        var buffer = SyncFrameBuffer()
        let stream = SyncFrameBuffer.frame(Data("one".utf8)) + SyncFrameBuffer.frame(Data("two".utf8))
        XCTAssertEqual(try buffer.append(stream.prefix(5)), [])
        XCTAssertEqual(try buffer.append(stream.dropFirst(5)), [Data("one".utf8), Data("two".utf8)])
    }
}
