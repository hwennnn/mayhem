import Foundation

public struct SessionTracker: Sendable {
    public static let apiGrace: TimeInterval = 10
    /// A game clock that went back by more than this is another game. Less is the same game catching up
    /// after a reconnect or a pause, and must not wipe an offer that is still on screen.
    public static let rewindMeansNewGame: Double = 5
    public static let offerDelay: TimeInterval = 7.0 / 32
    public static let negativesToHide = 2
    public static let captureWatchdog: TimeInterval = 5
    /// One early recovery for a visible offer. A persistent stall falls back to the normal watchdog.
    static let visibleWatchdog: TimeInterval = 0.75
    public static let slots = 3

    public struct Offer: Equatable, Sendable {
        public let cards: [ReadCard]
        public let unreadSlots: Int
        /// How many cards the offer has, read or not.
        public var slotCount: Int { cards.count + unreadSlots }

        public var augmentIDs: [String] { cards.map(\.augmentID) }
    }

    public struct Output: Equatable, Sendable {
        public let match: Int
        public let phase: GamePhase
        public let snapshot: GameSnapshot?
        public let offer: Offer?
        public let nextProbeDelay: TimeInterval?
        public let capture: Int?
        public let events: [DiagnosticEvent]
    }

    private var match = 0
    private var schedule: ProbeSchedule
    private let pickLevels: [Int]
    private var snapshot: GameSnapshot?
    private var mode: GameModeKind?
    private var lastGoodAt: TimeInterval = 0
    private var pollFailing = false
    private var idlePhase = GamePhase.noGame
    private var reportedPhase = GamePhase.noGame
    private var reportedAPI: (outcome: APIOutcome, trust: TrustPath?)?
    private var offer: Offer?
    private var stable = StableCards()
    private var pickerSeen = false
    private var negatives = 0
    private var generation = 0
    private var appliedGeneration = 0
    private var inFlight: (generation: Int, deadline: TimeInterval)?
    private var nextProbeAt: TimeInterval?
    private var events: [DiagnosticEvent] = []

    public init(pickLevels: [Int]) {
        self.pickLevels = pickLevels
        self.schedule = ProbeSchedule(pickLevels: pickLevels)
    }

    public mutating func apiResult(_ fetch: LiveFetch, now: TimeInterval) -> Output {
        if reportedAPI?.outcome != fetch.outcome || reportedAPI?.trust != fetch.trust {
            reportedAPI = (fetch.outcome, fetch.trust)
            events.append(.api(outcome: fetch.outcome, latencyMs: fetch.latencyMs, trust: fetch.trust))
        }
        guard case let .inGame(current) = fetch.state else {
            pollFailing = true
            let idle: GamePhase = fetch.state == .loading ? .loading : .noGame
            if snapshot == nil {
                idlePhase = idle
            } else if now - lastGoodAt > Self.apiGrace {
                endGame(idle: idle)
            }
            return output(now: now)
        }

        if let previous = snapshot,
           current.gameTime < previous.gameTime - Self.rewindMeansNewGame ||
            GameModeKind(gameMode: current.gameMode) != mode {
            endGame(idle: .loading)
        }
        if let previous = snapshot, previous.localPlayerToken != current.localPlayerToken {
            endGame(idle: .loading)
        }
        let previousLevel = snapshot?.level
        snapshot = current
        lastGoodAt = now
        pollFailing = false

        let currentMode = GameModeKind(gameMode: current.gameMode)
        if mode != currentMode {
            mode = currentMode
            events.append(.gameMode(currentMode))
        }
        guard currentMode.offersAugments else {
            nextProbeAt = nil
            return output(now: now)
        }
        let input = ProbeSchedule.Input(inGame: true, previousLevel: previousLevel, level: current.level, secondsSincePicker: nil)
        let delay = schedule.nextDelay(input, now: now) ?? ProbeSchedule.slowDelay
        // A pick level can arrive during the quiet rest. Use this poll as a wakeup.
        let immediate = schedule.startsFastWindow(from: previousLevel, to: current.level)
        nextProbeAt = immediate ? now : min(nextProbeAt ?? .infinity, now + delay)
        return output(now: now)
    }

    public mutating func reading(_ reading: PickerReading?, generation: Int, now: TimeInterval) -> Output {
        guard accept(generation) else { return output(now: now) }

        if let reading {
            let cards = stable.observe(reading.slots, exactTriple: reading.exactTriple, prints: reading.prints)
            let next = cards.isEmpty ? nil : Offer(cards: cards, unreadSlots: max(reading.slots.count, cards.count) - cards.count)
            if let next, offer?.augmentIDs != next.augmentIDs {
                events.append(.overlay(shown: true, reason: offer == nil ? .newOffer : .offerChanged, cards: next.cards.count))
            } else if next == nil, offer != nil {
                events.append(.overlay(shown: false, reason: .cardsGone, cards: 0))
            }
            offer = next
            negatives = 0
            pickerSeen = true
        } else {
            negative()
        }
        nextProbeAt = now + probeDelay(now: now)
        return output(now: now)
    }

    public mutating func captureFailed(_ reason: FailureReason, generation: Int, now: TimeInterval) -> Output {
        events.append(.failure(reason))
        guard accept(generation) else { return output(now: now) }
        negative()
        nextProbeAt = now + probeDelay(now: now)
        return output(now: now)
    }

    /// One fresh witness on a press, without superseding a read or extending the fast window.
    public mutating func witnessIfIdle(now: TimeInterval) -> Output? {
        guard inFlight == nil, offer != nil else { return nil }
        nextProbeAt = now
        return output(now: now)
    }

    public mutating func manualRead(now: TimeInterval) -> Output {
        if let snapshot, mode?.offersAugments == true {
            let input = ProbeSchedule.Input(inGame: true, previousLevel: snapshot.level, level: snapshot.level, secondsSincePicker: nil, manualRequest: true)
            _ = schedule.nextDelay(input, now: now)
            nextProbeAt = now
            inFlight = nil
        }
        return output(now: now)
    }

    public mutating func tick(now: TimeInterval) -> Output {
        output(now: now)
    }

    private mutating func accept(_ generation: Int) -> Bool {
        if inFlight?.generation == generation {
            inFlight = nil
        }
        let reason: DiscardReason?
        if snapshot == nil {
            reason = .noGame
        } else if mode?.offersAugments != true {
            reason = .modeGated
        } else if generation <= appliedGeneration {
            reason = .stale
        } else {
            reason = nil
        }
        if let reason {
            events.append(.readingDiscarded(reason))
            return false
        }
        appliedGeneration = generation
        return true
    }

    private mutating func negative() {
        negatives += 1
        guard negatives >= Self.negativesToHide else { return }
        pickerSeen = false
        stable.reset()
        if offer != nil {
            offer = nil
            events.append(.overlay(shown: false, reason: .cardsGone, cards: 0))
        }
    }

    private mutating func endGame(idle: GamePhase) {
        if offer != nil {
            events.append(.overlay(shown: false, reason: idle == .noGame ? .gameEnded : .newGame, cards: 0))
        }
        match += 1
        snapshot = nil
        mode = nil
        offer = nil
        stable.reset()
        pickerSeen = false
        negatives = 0
        generation += 1
        appliedGeneration = generation
        inFlight = nil
        nextProbeAt = nil
        idlePhase = idle
        schedule = ProbeSchedule(pickLevels: pickLevels)
    }

    private mutating func probeDelay(now: TimeInterval) -> TimeInterval {
        guard let snapshot, !pickerSeen else { return Self.offerDelay }
        let input = ProbeSchedule.Input(inGame: true, previousLevel: snapshot.level, level: snapshot.level, secondsSincePicker: nil)
        return schedule.nextDelay(input, now: now) ?? ProbeSchedule.slowDelay
    }

    private mutating func output(now: TimeInterval) -> Output {
        if pollFailing, snapshot != nil, now - lastGoodAt > Self.apiGrace {
            endGame(idle: .noGame)
        }
        let timedOut = inFlight.map { now >= $0.deadline } ?? false
        if timedOut {
            appliedGeneration = generation
            inFlight = nil
        }

        var capture: Int?
        var delay: TimeInterval?
        if let flying = inFlight {
            delay = flying.deadline - now
        } else if let due = nextProbeAt {
            if due <= now {
                generation += 1
                let timeout = offer != nil && !timedOut ? Self.visibleWatchdog : Self.captureWatchdog
                inFlight = (generation, now + timeout)
                capture = generation
                delay = timeout
            } else {
                delay = due - now
            }
        }

        let phase: GamePhase = snapshot == nil ? idlePhase : (offer == nil ? .inGame : .picker)
        if phase != reportedPhase {
            events.append(.phase(from: reportedPhase, to: phase))
            reportedPhase = phase
        }
        defer { events = [] }
        return Output(match: match, phase: phase, snapshot: snapshot, offer: offer, nextProbeDelay: delay, capture: capture, events: events)
    }
}
