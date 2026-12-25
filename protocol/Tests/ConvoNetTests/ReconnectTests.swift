import ConvoNet
import Testing

@Suite struct ReconnectTests {
    /// A side whose first offer is at the nodes.
    private func offered(isLower: Bool = true) -> Reconnect {
        var side = Reconnect(isLower: isLower)
        #expect(side.ask() == [.makeOffer(attempt: 1)])
        #expect(side.offerMade("offer 1", attempt: 1) == [.leaveOffer("offer 1", node: nil), .wait(attempt: 1, ms: Reconnect.attemptMS)])
        return side
    }

    @Test func onlyTheLowerIdentityOffersByItself() {
        var lower = Reconnect(isLower: true), higher = Reconnect(isLower: false)
        #expect(lower.start() == [.makeOffer(attempt: 1)])
        #expect(higher.start() == [])
        #expect(higher.ask() == [.makeOffer(attempt: 1)])
    }

    @Test(arguments: [true, false]) func restartedSettlesALinkInDoubtOnce(isLower: Bool) {
        var side = Reconnect(isLower: isLower)
        side.up()
        #expect(side.receivedRestarted("before") == false)   // the link is fine
        side.doubt(true)
        #expect(side.receivedRestarted("before") == false)   // a slow node's copy
        #expect(side.receivedRestarted("again") == true)
        side.down()
        #expect(!side.isInDoubt)
        #expect(side.start() == (isLower ? [.makeOffer(attempt: side.attempt)] : []))
        side.up()
        side.doubt(true)
        #expect(side.receivedRestarted("again") == false)
    }

    @Test(arguments: [true, false]) func anOldOfferDoesNotEndALinkInDoubt(isLower: Bool) {
        var side = Reconnect(isLower: isLower)
        side.up()
        side.doubt(true)
        #expect(side.receivedOffer("a slow node's copy") == [])
        #expect(side.isUp)
        side.doubt(false)   // it came back: the offer was old
        side.down()
        #expect(side.start() == (isLower ? [.makeOffer(attempt: side.attempt)] : []))
    }

    @Test func anOfferThatCameInDoubtIsAnsweredOnceTheLinkIsGone() {
        var side = Reconnect(isLower: false)
        side.up()
        side.doubt(true)
        #expect(side.receivedOffer("new") == [])
        side.down()
        #expect(side.start() == [.wait(attempt: side.attempt, ms: Reconnect.attemptMS), .makeAnswer(attempt: side.attempt, offer: "new")])
        #expect(side.receivedOffer("new") == [])   // another node's copy
        side.down()
        #expect(side.start() == [])
    }

    @Test func aLinkThatComesBackIsNotInDoubt() {
        var side = Reconnect(isLower: true)
        side.doubt(true)
        #expect(!side.isInDoubt)   // there is no link
        side.up()
        side.doubt(true)
        side.doubt(false)
        #expect(side.receivedRestarted("late") == false)
        #expect(side.isUp)
    }

    @Test func aFrameNobodyKnowsYetIsAnError() throws {
        let restarted = SignalingFrame.restarted(id: "00ff")
        #expect(try SignalingFrame.fromWire(restarted.wire) == restarted)
        #expect(throws: (any Error).self) { try SignalingFrame.fromWire([4] + restarted.wire.dropFirst()) }
    }

    @Test func threeCopiesOfAnOfferGetOneAnswer() {
        var side = Reconnect(isLower: false)
        _ = side.start()
        #expect(side.receivedOffer("offer") == [.wait(attempt: 1, ms: Reconnect.attemptMS), .makeAnswer(attempt: 1, offer: "offer")])
        #expect(side.receivedOffer("offer") == [])
        #expect(side.receivedOffer("offer") == [])
        #expect(side.answerMade("answer", attempt: 1) == [.leaveAnswer("answer")])
    }

    @Test func aSlowNodesCopyAfterANewerOfferIsNotAnswered() {
        var side = Reconnect(isLower: false)
        _ = side.start()
        _ = side.receivedOffer("offer 1")
        #expect(side.receivedOffer("offer 2").contains(.makeAnswer(attempt: 2, offer: "offer 2")))
        #expect(side.receivedOffer("offer 1") == [])
        // The answer to the offer that was replaced isn't sent.
        #expect(side.answerMade("answer 1", attempt: 1) == [])
        #expect(side.answerMade("answer 2", attempt: 2) == [.leaveAnswer("answer 2")])
    }

    @Test func whenBothOfferTheLowerIdentitysStands() {
        var lower = offered(isLower: true), higher = offered(isLower: false)
        #expect(lower.receivedOffer("theirs") == [])
        #expect(lower.stage == .offered)
        #expect(higher.receivedOffer("theirs").contains(.makeAnswer(attempt: 2, offer: "theirs")))
        // Also while its own offer is still being made.
        var making = Reconnect(isLower: true)
        _ = making.start()
        #expect(making.receivedOffer("theirs") == [])
        #expect(making.stage == .offering)
    }

    @Test func askingDuringAnAttemptChangesNothing() {
        var lower = offered()
        #expect(lower.ask() == [])
        #expect(lower.attempt == 1)
        var higher = Reconnect(isLower: false)
        _ = higher.receivedOffer("offer")
        #expect(higher.ask() == [])
        #expect(higher.answerMade("answer", attempt: 1) == [.leaveAnswer("answer")])
    }

    @Test func anOfferThatNeverGetsMadeIsFollowedByAnother() {
        var side = Reconnect(isLower: true)
        #expect(side.start() == [.makeOffer(attempt: 1)])
        #expect(side.timeUp(.making, attempt: 1) == [.makeOffer(attempt: 3)])
        // Made after all, too late: not left at the nodes.
        #expect(side.offerMade("offer 1", attempt: 1) == [])
        #expect(side.offerMade("offer 2", attempt: 3).first == .leaveOffer("offer 2", node: nil))
        // An offer made in time isn't given up by that wait.
        #expect(side.timeUp(.making, attempt: 3) == [])
        #expect(side.stage == .offered)
    }

    @Test func anOfferThatCannotBeMadeIsTriedAgainLater() {
        var side = Reconnect(isLower: true)
        _ = side.start()
        #expect(side.offerMade(nil, attempt: 1) == [.wait(attempt: 1, ms: Reconnect.attemptMS)])
        #expect(side.timeUp(.attempt, attempt: 1) == [.makeOffer(attempt: 3)])
    }

    @Test func aLateAnswerToAnOfferGivenUpIsIgnored() {
        var side = offered()
        #expect(side.timeUp(.attempt, attempt: 1) == [.makeOffer(attempt: 3)])
        #expect(side.receivedAnswer("answer 1") == [])
        #expect(side.stage == .offering)
        // A wait of the attempt before changes nothing either.
        #expect(side.timeUp(.attempt, attempt: 1) == [])
    }

    @Test func onlyTheFirstOfferHasAShortTimeOnceAnswered() {
        var side = offered()
        #expect(side.receivedAnswer("answer 1") == [.takeAnswer("answer 1"), .wait(attempt: 1, ms: Reconnect.connectMS)])
        #expect(side.receivedAnswer("answer 1") == [])
        #expect(side.timeUp(.attempt, attempt: 1) == [.makeOffer(attempt: 3)])
        _ = side.offerMade("offer 2", attempt: 3)
        #expect(side.receivedAnswer("answer 2") == [.takeAnswer("answer 2")])
        // Again after the link was up.
        side.up()
        side.down()
        #expect(side.start() == [.makeOffer(attempt: side.attempt)])
        _ = side.offerMade("offer 3", attempt: side.attempt)
        #expect(side.receivedAnswer("answer 3").count == 2)
    }

    @Test func aSecondAnswerSendsOffersToOneNodeUntilTheLinkIsUp() {
        var side = offered()
        _ = side.receivedAnswer("answer 1")
        #expect(side.receivedAnswer("another answer") == [.makeOffer(attempt: 3)])
        #expect(side.offersToOne)
        guard case .leaveOffer("offer 2", .some)? = side.offerMade("offer 2", attempt: 3).first else { Issue.record("not to one node"); return }
        side.up()
        #expect(!side.offersToOne)
    }

    @Test(arguments: [2, 3]) func offersToOneNodeTakeTurns(nodes: Int) {
        var side = offered()
        _ = side.receivedAnswer("answer 1")
        var steps = side.receivedAnswer("another answer"), turns: [Int] = []
        for _ in 0..<2 * nodes {
            guard case .makeOffer(let attempt)? = steps.first,
                  case .leaveOffer(_, let node?)? = side.offerMade("offer \(attempt)", attempt: attempt).first else { Issue.record("no offer to one node"); return }
            turns.append(node % nodes)
            steps = side.timeUp(.attempt, attempt: attempt)
        }
        for i in 0..<nodes { #expect(Set(turns[i..<i + nodes]).count == nodes) }
    }

    @Test func anOldConnectionsEndDoesNotEndAnAttempt() {
        var side = Reconnect(isLower: true)
        #expect(side.isDown(closed: true))   // nothing under way
        _ = side.start()
        #expect(!side.isDown(closed: true) && !side.isDown(closed: false))
        _ = side.offerMade("offer", attempt: 1)
        #expect(!side.isDown(closed: true))
        #expect(side.isDown(closed: false))  // the connection offered failed
        side.up()
        #expect(side.isDown(closed: true) && side.isDown(closed: false))
        var other = Reconnect(isLower: false)
        _ = other.receivedOffer("offer")
        #expect(!other.isDown(closed: true) && !other.isDown(closed: false))
    }

    @Test func afterAnAnswerOnlyTheLowerIdentityGoesOn() {
        var higher = Reconnect(isLower: false)
        _ = higher.start()
        _ = higher.receivedOffer("offer")
        #expect(higher.timeUp(.attempt, attempt: 1) == [])
        #expect(higher.ask() == [.makeOffer(attempt: 3)])
    }

    @Test func nothingHappensWhileTheLinkIsUp() {
        var side = offered()
        side.up()
        #expect(side.start() == [] && side.ask() == [])
        #expect(side.receivedOffer("theirs") == [] && side.receivedAnswer("answer") == [])
        #expect(side.timeUp(.attempt, attempt: 1) == [])
    }

    // MARK: Two sides, three nodes and a clock

    /// Both sides asking for a connection again and again: together within 30
    /// seconds of the start, however the asking falls.
    @Test(arguments: 0..<20) func bothAskingAgainAndAgainStillConnect(seed: Int) {
        var pair = Pair(seed: UInt64(seed))
        for side in 0...1 {
            pair.at(0) { $0.perform($0.sides[side].start(), side) }
            var t = 100 + 37 * seed * (side + 1) % 400
            while t < 9_000 {
                pair.at(t) { $0.perform($0.sides[side].ask(), side) }
                t += 150 + Int(pair.random(250))
            }
        }
        pair.run(until: 30_000)
        #expect(pair.sides[0].isUp && pair.sides[1].isUp)
    }

    /// The same, with nothing asked and an offer that never gets made.
    @Test func anOfferThatHangsCostsTenSeconds() {
        var pair = Pair(seed: 1)
        pair.hangs = 1
        for side in 0...1 { pair.at(0) { $0.perform($0.sides[side].start(), side) } }
        pair.run(until: 20_000)
        #expect(pair.sides[0].isUp && pair.sides[1].isUp)
    }
}

/// Two sides carrying out their steps: descriptions take 3 seconds to make,
/// each side looks into its box at three nodes every 2.5 seconds, and a
/// connection comes up when an answer reaches the very connection its offer
/// was made for, while the answering side still has the one it made.
private struct Pair {
    var sides = [Reconnect(isLower: true), Reconnect(isLower: false)]
    /// How many offers never get made.
    var hangs = 0
    private var connection = [0, 0]                      // each side's current one
    private var boxes: [[[String]]] = [[[], [], []], [[], [], []]]
    private var answersFrom: [String: Int] = [:]          // answer → the connection that made it
    private var now = 0, order = 0, state: UInt64
    private var events: [(at: Int, order: Int, run: (inout Pair) -> Void)] = []

    init(seed: UInt64) {
        state = seed &* 0x9E37_79B9_7F4A_7C15 | 1
        for side in 0...1 { at(1_000 * side) { $0.poll(side) } }
    }

    mutating func random(_ below: UInt64) -> UInt64 {
        state ^= state << 13; state ^= state >> 7; state ^= state << 17
        return state % below
    }

    mutating func at(_ time: Int, _ run: @escaping (inout Pair) -> Void) {
        order += 1
        events.append((time, order, run))
    }

    mutating func run(until end: Int) {
        while let next = events.indices.min(by: { (events[$0].at, events[$0].order) < (events[$1].at, events[$1].order) }), events[next].at <= end {
            let event = events.remove(at: next)
            now = event.at
            event.run(&self)
        }
    }

    mutating func poll(_ side: Int) {
        guard !sides[side].isUp else { return }
        for node in 0..<3 {
            let found = boxes[side][node]
            boxes[side][node] = []
            for frame in found {
                perform(frame.hasPrefix("offer") ? sides[side].receivedOffer(frame) : sides[side].receivedAnswer(frame), side)
            }
        }
        at(now + 2_500) { $0.poll(side) }
    }

    mutating func perform(_ steps: [Reconnect.Step], _ side: Int) {
        for step in steps {
            switch step {
            case .makeOffer(let attempt):
                connection[side] += 1
                let sdp = "offer \(side) \(connection[side])"
                at(now + Int(Reconnect.makingMS)) { $0.perform($0.sides[side].timeUp(.making, attempt: attempt), side) }
                if hangs > 0 { hangs -= 1; continue }
                at(now + 3_000) { $0.perform($0.sides[side].offerMade(sdp, attempt: attempt), side) }
            case .makeAnswer(let attempt, let offer):
                connection[side] += 1
                let sdp = "answer \(side) \(connection[side]) to \(offer)"
                answersFrom[sdp] = connection[side]
                at(now + 3_000) { $0.perform($0.sides[side].answerMade(sdp, attempt: attempt), side) }
            case .leaveOffer(let sdp, let node):
                for n in 0..<3 where node == nil || node! % 3 == n { boxes[1 - side][n].append(sdp) }
            case .leaveAnswer(let sdp):
                for n in 0..<3 { boxes[1 - side][n].append(sdp) }
            case .takeAnswer(let sdp):
                guard sdp.hasSuffix("to offer \(side) \(connection[side])"), answersFrom[sdp] == connection[1 - side] else { continue }
                sides[0].up()
                sides[1].up()
            case .wait(let attempt, let ms):
                at(now + Int(ms)) { $0.perform($0.sides[side].timeUp(.attempt, attempt: attempt), side) }
            }
        }
    }
}
