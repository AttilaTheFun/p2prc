/// Where one contact's call stands on this side (Part III §25).
public enum CallState: Equatable, Sendable {
    case none
    case outgoingRinging
    case incomingRinging(sdp: String)
    /// Answered, on either side; its media is being set up.
    case connecting
    case active

    /// Takes the one line there is: a call placed, being set up, or on.
    public var holdsLine: Bool {
        switch self {
        case .none, .incomingRinging: false
        case .outgoingRinging, .connecting, .active: true
        }
    }
}

/// Every contact's call, and the rule between them: one call at a time. A
/// second caller rings while a call is on, and accepting them ends it first.
///
/// It decides and does nothing itself: each change answers with the steps to
/// take, in order. `Peer` is a contact's id.
public struct CallBoard: Sendable {
    public typealias Peer = String

    public enum Step: Equatable, Sendable {
        /// Take this side's tracks off that peer's connection. Only for a
        /// call that had some: one that merely rang has no media to stop.
        case stopMedia(Peer)
        /// Tell them it is over (§25.4).
        case sendEnd(Peer)
        /// Answer their offer; then say how it went, with `attempt`
        /// (`connected` or `failed`).
        case answer(Peer, sdp: String, attempt: Int)
    }

    /// The incoming call to show.
    public struct Prompt: Equatable, Sendable {
        public let peer: Peer
        /// A call is on, which accepting this one ends: "End & Accept".
        public let endsCurrent: Bool

        public init(peer: String, endsCurrent: Bool) {
            self.peer = peer
            self.endsCurrent = endsCurrent
        }
    }

    private struct Call { var state: CallState; var attempt: Int }
    private var calls: [Peer: Call] = [:]
    /// Who rings here, the longest first.
    private var ringing: [Peer] = []
    private var attempts = 0

    public init() {}

    public func state(of peer: Peer) -> CallState { calls[peer]?.state ?? .none }

    /// The call that holds the line; never more than one.
    public var current: Peer? { calls.first { $0.value.state.holdsLine }?.key }

    /// One incoming call at a time, the longest ringing first. Another
    /// caller goes on ringing and is shown once this one is settled.
    public var prompt: Prompt? { ringing.first.map { Prompt(peer: $0, endsCurrent: current != nil) } }

    /// Whether this is still the call that `attempt` was made for.
    public func isCurrent(_ peer: Peer, attempt: Int) -> Bool {
        calls[peer].map { $0.attempt == attempt && $0.state.holdsLine } ?? false
    }

    // MARK: This side

    /// Places a call: its attempt, or nil while any other call is on or rings.
    public mutating func place(to peer: Peer) -> Int? {
        guard current == nil, ringing.isEmpty, state(of: peer) == .none else { return nil }
        return set(peer, .outgoingRinging)
    }

    /// Accepts `peer`'s call; one with someone else ends first. Pressed twice,
    /// the second does nothing.
    public mutating func accept(_ peer: Peer) -> [Step] {
        guard case .incomingRinging(let sdp) = state(of: peer) else { return [] }
        var steps: [Step] = []
        if let current { steps = hangUp(current) }
        steps.append(.answer(peer, sdp: sdp, attempt: set(peer, .connecting)))
        return steps
    }

    /// Refuses `peer`'s call: they are told, and stop ringing.
    public mutating func decline(_ peer: Peer) -> [Step] {
        guard case .incomingRinging = state(of: peer) else { return [] }
        clear(peer)
        return [.sendEnd(peer)]
    }

    public mutating func hangUp(_ peer: Peer) -> [Step] {
        let old = state(of: peer)
        guard old != .none else { return [] }
        clear(peer)
        return (old.holdsLine ? [.stopMedia(peer)] : []) + [.sendEnd(peer)]
    }

    /// The media is up: false if the call ended meanwhile, and whatever was
    /// set up for it must come down.
    public mutating func connected(_ peer: Peer, attempt: Int) -> Bool {
        guard state(of: peer) == .connecting, isCurrent(peer, attempt: attempt) else { return false }
        calls[peer]?.state = .active
        return true
    }

    /// The call could not be placed or answered.
    public mutating func failed(_ peer: Peer, attempt: Int) -> [Step] {
        isCurrent(peer, attempt: attempt) ? hangUp(peer) : []
    }

    // MARK: The other side

    /// Their offer: it rings. Only a new call sends one, so a call still open
    /// here with the same person is over (their `end` was lost, or never
    /// sent), and one being placed to them gives way; its media comes down.
    public mutating func offered(by peer: Peer, sdp: String) -> [Step] {
        let old = state(of: peer)
        set(peer, .incomingRinging(sdp: sdp))
        return old.holdsLine ? [.stopMedia(peer)] : []
    }

    /// Their answer to the call placed here: its attempt, or nil if there is none.
    public mutating func answered(by peer: Peer) -> Int? {
        guard state(of: peer) == .outgoingRinging else { return nil }
        calls[peer]?.state = .connecting
        return calls[peer]?.attempt
    }

    /// They ended it, gave up ringing, or the link to them is gone.
    public mutating func ended(by peer: Peer) -> [Step] {
        let old = state(of: peer)
        clear(peer)
        return old.holdsLine ? [.stopMedia(peer)] : []
    }

    // MARK: -

    @discardableResult
    private mutating func set(_ peer: Peer, _ state: CallState) -> Int {
        attempts += 1
        calls[peer] = Call(state: state, attempt: attempts)
        if case .incomingRinging = state {
            if !ringing.contains(peer) { ringing.append(peer) }
        } else {
            ringing.removeAll { $0 == peer }
        }
        return attempts
    }

    private mutating func clear(_ peer: Peer) {
        calls[peer] = nil
        ringing.removeAll { $0 == peer }
    }
}
