import ConvoNet
import Testing

/// The board by reference: `#expect` can't call what changes a value.
private final class Board {
    private var board = CallBoard()
    var prompt: CallBoard.Prompt? { board.prompt }
    var current: String? { board.current }
    func state(of peer: String) -> CallState { board.state(of: peer) }
    func isCurrent(_ peer: String, attempt: Int) -> Bool { board.isCurrent(peer, attempt: attempt) }
    func place(to peer: String) -> Int? { board.place(to: peer) }
    func accept(_ peer: String) -> [CallBoard.Step] { board.accept(peer) }
    func decline(_ peer: String) -> [CallBoard.Step] { board.decline(peer) }
    func hangUp(_ peer: String) -> [CallBoard.Step] { board.hangUp(peer) }
    func connected(_ peer: String, attempt: Int) -> Bool { board.connected(peer, attempt: attempt) }
    func failed(_ peer: String, attempt: Int) -> [CallBoard.Step] { board.failed(peer, attempt: attempt) }
    func offered(by peer: String, sdp: String) -> [CallBoard.Step] { board.offered(by: peer, sdp: sdp) }
    func answered(by peer: String) -> Int? { board.answered(by: peer) }
    func ended(by peer: String) -> [CallBoard.Step] { board.ended(by: peer) }
}

/// A board with a call on with `peer`.
private func inCall(with peer: String) throws -> Board {
    let board = Board()
    let attempt = try #require(board.place(to: peer))
    #expect(board.answered(by: peer) == attempt)
    #expect(board.connected(peer, attempt: attempt))
    return board
}

/// The attempt of the answer among `steps`.
private func answer(_ steps: [CallBoard.Step]) throws -> Int {
    try #require(steps.compactMap { if case .answer(_, _, let attempt) = $0 { attempt } else { nil } }.first)
}

/// The same numbers on every run, so a failure can be repeated.
private struct Repeatable: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

@Suite struct CallBoardTests {
    @Test func anIncomingCallRingsAndIsAccepted() throws {
        let board = Board()
        #expect(board.offered(by: "ann", sdp: "1").isEmpty)
        #expect(board.prompt == .init(peer: "ann", endsCurrent: false))
        let steps = board.accept("ann")
        let attempt = try answer(steps)
        #expect(steps == [.answer("ann", sdp: "1", attempt: attempt)])
        #expect(board.prompt == nil)
        #expect(board.connected("ann", attempt: attempt))
        #expect(board.state(of: "ann") == .active)
    }

    @Test func aSecondCallerIsShownWhileTheCallGoesOnUntouched() throws {
        let board = try inCall(with: "ann")
        #expect(board.offered(by: "bob", sdp: "2").isEmpty)
        #expect(board.prompt == .init(peer: "bob", endsCurrent: true))
        #expect(board.state(of: "ann") == .active)
        #expect(board.current == "ann")
    }

    @Test func endAndAcceptEndsTheFirstCallBeforeItAnswersTheSecond() throws {
        let board = try inCall(with: "ann")
        _ = board.offered(by: "bob", sdp: "2")
        let steps = board.accept("bob")
        #expect(steps == [.stopMedia("ann"), .sendEnd("ann"), .answer("bob", sdp: "2", attempt: try answer(steps))])
        #expect(board.state(of: "ann") == .none)
        #expect(board.current == "bob")
    }

    @Test func pressedTwiceItAnswersOnce() throws {
        let board = try inCall(with: "ann")
        _ = board.offered(by: "bob", sdp: "2")
        let attempt = try answer(board.accept("bob"))
        #expect(board.accept("bob").isEmpty)
        #expect(board.connected("bob", attempt: attempt))
        #expect(board.accept("bob").isEmpty)
        #expect(board.current == "bob")
    }

    @Test func theFirstCallEndingAtThatMomentIsNotEndedTwice() throws {
        let board = try inCall(with: "ann")
        _ = board.offered(by: "bob", sdp: "2")
        #expect(board.ended(by: "ann") == [.stopMedia("ann")])
        let steps = board.accept("bob")
        #expect(steps == [.answer("bob", sdp: "2", attempt: try answer(steps))])
        // Their `end`, crossing ours or late, touches nothing.
        #expect(board.ended(by: "ann").isEmpty)
        #expect(board.current == "bob")
    }

    @Test func declineStopsTheSecondCallersRingingAndKeepsTheCall() throws {
        let board = try inCall(with: "ann")
        _ = board.offered(by: "bob", sdp: "2")
        #expect(board.decline("bob") == [.sendEnd("bob")])
        #expect(board.prompt == nil)
        #expect(board.state(of: "bob") == .none)
        #expect(board.state(of: "ann") == .active)
    }

    @Test func aSecondCallerWhoGivesUpIsNoLongerShown() throws {
        // They hang up, or their minute of ringing is over: both send `end`.
        let board = try inCall(with: "ann")
        _ = board.offered(by: "bob", sdp: "2")
        // No media was made for a call that only rang, so none is stopped:
        // on the web the call that is on would lose its picture and sound.
        #expect(board.ended(by: "bob").isEmpty)
        #expect(board.prompt == nil)
        #expect(board.state(of: "ann") == .active)
        #expect(board.accept("bob").isEmpty)
        #expect(board.state(of: "ann") == .active)
    }

    @Test(arguments: [true, false]) func withTheFirstCallOverItBecomesAnOrdinaryCall(byThem: Bool) throws {
        let board = try inCall(with: "ann")
        _ = board.offered(by: "bob", sdp: "2")
        _ = byThem ? board.ended(by: "ann") : board.hangUp("ann")
        #expect(board.prompt == .init(peer: "bob", endsCurrent: false))
    }

    /// They hung up and called back, and their `end` never came.
    @Test func aNewCallOverAStaleOneEndsItAndRings() throws {
        let board = try inCall(with: "ann")
        #expect(board.offered(by: "ann", sdp: "2") == [.stopMedia("ann")])
        #expect(board.prompt == .init(peer: "ann", endsCurrent: false))
        #expect(board.current == nil)
    }

    @Test func aThirdCallerWaitsForTheirTurn() throws {
        let board = try inCall(with: "ann")
        _ = board.offered(by: "bob", sdp: "2")
        _ = board.offered(by: "cat", sdp: "3")
        #expect(board.prompt?.peer == "bob")
        _ = board.accept("bob")
        #expect(board.prompt == .init(peer: "cat", endsCurrent: true))
        #expect(board.current == "bob")
    }

    @Test func aCallBeingPlacedIsEndedByAcceptingAnother() throws {
        let board = Board()
        let placed = try #require(board.place(to: "ann"))
        _ = board.offered(by: "bob", sdp: "2")
        #expect(board.prompt == .init(peer: "bob", endsCurrent: true))
        #expect(board.accept("bob").prefix(2).elementsEqual([.stopMedia("ann"), .sendEnd("ann")]))
        // Its offer, made late, is not sent; their answer is not taken.
        #expect(!board.isCurrent("ann", attempt: placed))
        #expect(board.answered(by: "ann") == nil)
        #expect(board.current == "bob")
    }

    /// An answer that is ready after the call ended must not bring it back.
    @Test func aCallEndedWhileItConnectsStaysEnded() throws {
        let board = Board()
        _ = board.offered(by: "ann", sdp: "1")
        let attempt = try answer(board.accept("ann"))
        _ = board.ended(by: "ann")
        #expect(!board.connected("ann", attempt: attempt))
        #expect(board.failed("ann", attempt: attempt).isEmpty)
        #expect(board.state(of: "ann") == .none)
        #expect(board.current == nil)
    }

    @Test func anEarlierAttemptDoesNotSettleALaterCall() throws {
        let board = Board()
        _ = board.offered(by: "ann", sdp: "1")
        let first = try answer(board.accept("ann"))
        _ = board.offered(by: "ann", sdp: "2")
        let second = try answer(board.accept("ann"))
        #expect(!board.connected("ann", attempt: first))
        #expect(board.connected("ann", attempt: second))
    }

    @Test func aFailedAnswerTellsThem() throws {
        let board = Board()
        _ = board.offered(by: "ann", sdp: "1")
        let attempt = try answer(board.accept("ann"))
        #expect(board.failed("ann", attempt: attempt) == [.stopMedia("ann"), .sendEnd("ann")])
        #expect(board.current == nil)
    }

    @Test func declineTellsThem() {
        let board = Board()
        _ = board.offered(by: "ann", sdp: "1")
        #expect(board.decline("ann") == [.sendEnd("ann")])
        #expect(board.prompt == nil)
        #expect(board.state(of: "ann") == .none)
        #expect(board.decline("ann").isEmpty)
    }

    /// Both call each other at once: the call being placed gives way.
    @Test func theirCallWhileCallingThemRings() throws {
        let board = Board()
        let placed = try #require(board.place(to: "ann"))
        #expect(board.offered(by: "ann", sdp: "1") == [.stopMedia("ann")])
        #expect(!board.isCurrent("ann", attempt: placed))
        #expect(board.prompt == .init(peer: "ann", endsCurrent: false))
    }

    @Test func noCallIsPlacedWhileAnotherIsOnOrRings() throws {
        let board = try inCall(with: "ann")
        #expect(board.place(to: "bob") == nil)
        _ = board.hangUp("ann")
        _ = board.offered(by: "cat", sdp: "3")
        #expect(board.place(to: "bob") == nil)
    }

    /// Whatever happens, in whatever order, one call holds the line at most.
    @Test func thereAreNeverTwoCalls() {
        var random = Repeatable(state: 1)
        let peers = ["ann", "bob", "cat"]
        for _ in 0..<300 {
            let board = Board()
            var attempts: [(String, Int)] = []
            for _ in 0..<60 {
                let peer = peers.randomElement(using: &random)!
                var steps: [CallBoard.Step] = []
                switch Int.random(in: 0..<9, using: &random) {
                case 0: if let made = board.place(to: peer) { attempts.append((peer, made)) }
                case 1, 2: steps = board.offered(by: peer, sdp: "x")
                case 3, 4: steps = board.accept(peer)
                case 5: steps = board.decline(peer)
                case 6: steps = board.hangUp(peer) + board.ended(by: peer)
                case 7: _ = board.answered(by: peer)
                default: if let (who, attempt) = attempts.randomElement(using: &random) { _ = board.connected(who, attempt: attempt) }
                }
                for case .answer(let who, _, let attempt) in steps { attempts.append((who, attempt)) }
                #expect(peers.count { board.state(of: $0).holdsLine } <= 1)
            }
        }
    }
}
