/// How two members find each other again when their direct link is down
/// (Part III §22): one side's rules, without the network and the clock. What
/// happens goes in as a call, what to do comes back as steps, and the caller
/// carries them out.
///
/// - Who offers: the lower identity, as soon as it sees the link down. The
///   higher one waits for that offer; asking for a connection (Reconnect Now)
///   makes it offer too.
/// - When the link may be gone (the connection reports "disconnected"): the
///   nodes are asked at once. "Restarted", which each side leaves there when
///   its app starts, settles it: the link is gone. An offer doesn't: it can be
///   a slow node's copy from before the link was up. It's kept, since a node
///   gives it out once, and answered if the link turns out to be gone. Without
///   a new "restarted", the link has its time to come back.
/// - One attempt at a time: an offer made and waiting for its answer, or an
///   offer of theirs being answered. Asking during one changes nothing.
/// - When an attempt is given up: 15 seconds after its offer was left at the
///   nodes, or after their offer was taken; 10 seconds into making an offer
///   that doesn't get made; at once when the connection offered fails. The
///   first offer since the link was up has only 5 seconds once it's answered:
///   a page loaded twice answers and is gone. The later ones have the whole
///   time, for a slow connection. The side that offered then offers again; a
///   side that answered does only if it's the lower identity. What the
///   connection before it still reports doesn't end an attempt.
/// - Which offer wins when both offer: the lower identity's. It ignores the
///   other's while its own is out; the higher one drops its own and answers.
///   A newer offer of theirs replaces the one being answered.
/// - Each offer and each answer is acted on once, though every node hands over
///   a copy, and an answer only by the attempt it belongs to: not sent once
///   that attempt is over, not taken unless an offer is out.
/// - Clients up to 0.7.1 answer each copy of an offer, and all but the last
///   answer are dead. A second answer to one offer gives them away: the offers
///   after it go to one node each, in turn, until the link is up.
public struct Reconnect: Sendable {
    public enum Stage: Sendable, Equatable { case none, offering, offered, answering }

    /// What a wait is for, handed back to `timeUp`.
    public enum Wait: Sendable, Equatable {
        /// An offer being made.
        case making
        /// The attempt as a whole.
        case attempt
    }

    public enum Step: Sendable, Equatable {
        /// Make an offer, then call `offerMade` with this attempt's number.
        /// Once the relay details are there, and if the attempt is still the
        /// current one, `timeUp(_, .making)` is due after `makingMS`.
        case makeOffer(attempt: Int)
        /// Take their offer and make an answer, then call `answerMade`.
        case makeAnswer(attempt: Int, offer: String)
        /// Leave the offer at every node, or at one: this number, counted
        /// round the nodes there are.
        case leaveOffer(String, node: Int?)
        case leaveAnswer(String)
        /// Hand their answer to the connection the offer was made for.
        case takeAnswer(String)
        /// Call `timeUp` with this attempt's number after so long.
        case wait(attempt: Int, ms: Int32)
    }

    public static let attemptMS: Int32 = 15_000
    /// How long an offer may take to make: gathering ends after 3 seconds.
    public static let makingMS: Int32 = 10_000
    /// How long the first offer has to connect once it's answered.
    public static let connectMS: Int32 = 5_000
    /// How many offers, answers and "restarted" are remembered as acted on. A
    /// slow node's copy can come after a newer one.
    static let remembered = 32

    /// Whether this side has the lower identity.
    public let isLower: Bool
    public private(set) var stage = Stage.none
    /// Which attempt it is, so that what an earlier one left running (a wait,
    /// a description still being made) changes nothing.
    public private(set) var attempt = 0
    public private(set) var isUp = false
    /// Whether a connection is wanted: from `start` or `ask` until it's up.
    public private(set) var isTrying = false
    /// Whether the link, still counted as up, may be gone.
    public private(set) var isInDoubt = false
    /// Whether offers go to one node at a time: the other side answers every
    /// copy.
    public private(set) var offersToOne = false
    /// Whether this attempt's offer has had an answer.
    private var isAnswered = false
    /// Offers made since the link was last up.
    private var offers = 0
    private var taken: [String] = []
    /// The last offer that came while the link was in doubt.
    private var heldOffer: String?

    public init(isLower: Bool) { self.isLower = isLower }

    // MARK: What happens

    /// A connection is wanted: the app started, or the link went down.
    public mutating func start() -> [Step] {
        guard !isUp, !isTrying else { return [] }
        isTrying = true
        if isLower { return offer() }
        guard let offer = heldOffer else { return [] }
        return receivedOffer(offer)
    }

    /// The person asked for a connection.
    public mutating func ask() -> [Step] {
        guard !isUp else { return [] }
        isTrying = true
        return offer()
    }

    /// The link is up.
    public mutating func up() {
        isUp = true
        isTrying = false
        isInDoubt = false
        heldOffer = nil
        offersToOne = false
        offers = 0
        begin(.none)
    }

    /// The link, or the connection this attempt offered, is gone.
    public mutating func down() {
        isUp = false
        isTrying = false
        isInDoubt = false
        begin(.none)
    }

    /// The link that is up may be gone, or is fine after all.
    public mutating func doubt(_ inDoubt: Bool) {
        isInDoubt = isUp && inDoubt
        if !isInDoubt { heldOffer = nil }
    }

    /// "Restarted" came from a node: whether it means that the link, still
    /// counted as up, is gone (`down`). Another node's copy says nothing new.
    public mutating func receivedRestarted(_ id: String) -> Bool {
        takesFirst(id) && isInDoubt
    }

    /// Whether "failed" or "closed", reported for this peer, means `down`.
    /// Otherwise it comes from the connection this attempt replaces. (An
    /// answer whose own connection fails is given up by the side that
    /// offered.)
    public func isDown(closed: Bool) -> Bool {
        if isUp || stage == .none { return true }
        return stage == .offered && !closed
    }

    /// The offer of this attempt was made, or couldn't be (nil).
    public mutating func offerMade(_ sdp: String?, attempt: Int) -> [Step] {
        guard attempt == self.attempt, stage == .offering else { return [] }
        stage = .offered
        let wait = Step.wait(attempt: attempt, ms: Self.attemptMS)
        guard let sdp else { return [wait] }
        return [.leaveOffer(sdp, node: offersToOne ? offers : nil), wait]
    }

    /// The answer of this attempt was made.
    public func answerMade(_ sdp: String, attempt: Int) -> [Step] {
        attempt == self.attempt && stage == .answering ? [.leaveAnswer(sdp)] : []
    }

    /// An offer of theirs came from a node.
    public mutating func receivedOffer(_ sdp: String) -> [Step] {
        if isInDoubt, !taken.contains(sdp) { heldOffer = sdp }
        let ours = stage == .offering || stage == .offered
        guard !isUp, !(ours && isLower), takesFirst(sdp) else { return [] }
        heldOffer = nil
        begin(.answering)
        return [.wait(attempt: attempt, ms: Self.attemptMS), .makeAnswer(attempt: attempt, offer: sdp)]
    }

    /// An answer of theirs came from a node.
    public mutating func receivedAnswer(_ sdp: String) -> [Step] {
        guard !isUp, stage == .offered, takesFirst(sdp) else { return [] }
        if isAnswered {
            offersToOne = true
            begin(.none)
            return offer()
        }
        isAnswered = true
        return [.takeAnswer(sdp)] + (offers == 1 ? [.wait(attempt: attempt, ms: Self.connectMS)] : [])
    }

    /// A wait is over.
    public mutating func timeUp(_ wait: Wait, attempt: Int) -> [Step] {
        guard attempt == self.attempt, wait == .attempt || stage == .offering else { return [] }
        let answered = stage == .answering
        begin(.none)
        return !answered || isLower ? offer() : []
    }

    // MARK: -

    private mutating func offer() -> [Step] {
        guard isTrying, !isUp, stage == .none else { return [] }
        begin(.offering)
        offers += 1
        return [.makeOffer(attempt: attempt)]
    }

    private mutating func begin(_ stage: Stage) {
        attempt += 1
        isAnswered = false
        self.stage = stage
    }

    private mutating func takesFirst(_ word: String) -> Bool {
        guard !taken.contains(word) else { return false }
        taken.append(word)
        if taken.count > Self.remembered { taken.removeFirst() }
        return true
    }
}
