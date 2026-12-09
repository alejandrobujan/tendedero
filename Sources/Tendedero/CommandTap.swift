import AppKit
import Carbon
import CoreGraphics
import Foundation

/// Watches aggregate input state because the line does not take keyboard
/// focus. Quartz's event counters also see commands routed to the system or
/// another app, without requiring a key monitor or input permission.
struct CommandTap {
    enum Modifiers {
        case none, command, other

        init(_ flags: CGEventFlags) {
            switch flags.intersection([.maskCommand, .maskShift, .maskControl, .maskAlternate, .maskSecondaryFn]) {
            case []: self = .none
            case .maskCommand: self = .command
            default: self = .other
            }
        }
    }

    private struct Sample {
        let modifiers: Modifiers
        let changes: UInt32
        let mouseMoves: UInt32
        let item: UUID?
    }

    private var previous: Sample?
    private var tap = PressAndRelease()

    mutating func reset() {
        previous = nil
        tap = PressAndRelease()
    }

    mutating func poll(over item: UUID?) -> UUID? {
        let state = CGEventSourceStateID.combinedSessionState
        let changes = CGEventSource.counterForEventType(state, eventType: .flagsChanged)
        let mouseMoves = CGEventSource.counterForEventType(state, eventType: .mouseMoved)
        let previous = self.previous
        let modifiers = previous.flatMap { $0.changes == changes ? $0.modifiers : nil }
            ?? Modifiers(CGEventSource.flagsState(state))
        self.previous = Sample(modifiers: modifiers, changes: changes, mouseMoves: mouseMoves, item: item)

        guard let previous, previous.changes != changes else { return nil }
        guard changes &- previous.changes == 1 else {
            // Several transitions can hide a chord entirely between polls.
            tap = PressAndRelease()
            return nil
        }
        let age = CGEventSource.secondsSinceLastEventType(state, eventType: .flagsChanged)
        let time = ProcessInfo.processInfo.systemUptime - age
        let lastMouseMove = CGEventSource.secondsSinceLastEventType(state, eventType: .mouseMoved)
        let moves = mouseMoves &- previous.mouseMoves
        let target: UUID?
        if lastMouseMove < age {
            // If the only movement was after the transition, use the card
            // before the move. With several moves the old location is unknown.
            target = moves == 1 ? previous.item : nil
        } else {
            // The card can also move under a stationary pointer as the line
            // animates. Ignore an edge whose target is ambiguous.
            target = moves == 0 && item != previous.item ? nil : item
        }

        guard target != nil || tap.isWaiting else { return nil }
        if modifiers == .command && previous.modifiers == .none {
            tap.press(over: target, time: time, activity: Self.activity(),
                      alone: Self.noChord(since: time))
            return nil
        }
        if previous.modifiers == .command && modifiers == .none {
            return tap.release(over: target, time: time, activity: Self.activity())
        }
        tap = PressAndRelease()
        return nil
    }

    // Session counters include synthetic and accessibility input. The HID
    // counters also catch keys before the system handles shortcuts like Cmd-Tab.
    private static let states: [CGEventSourceStateID] = [.combinedSessionState, .hidSystemState]
    private static let chordInputs: [CGEventType] = [
        .keyDown, .keyUp, .leftMouseDown, .leftMouseUp, .rightMouseDown,
        .rightMouseUp, .otherMouseDown, .otherMouseUp, .scrollWheel,
    ]

    private static func activity() -> [UInt32] {
        states.flatMap { state in chordInputs.map { CGEventSource.counterForEventType(state, eventType: $0) } }
    }

    private static func noChord(since time: TimeInterval) -> Bool {
        let state = CGEventSourceStateID.combinedSessionState
        // A key or button could already have been down when Command started.
        // Caps Lock does not modify shortcuts and can stay on across a tap.
        guard NSEvent.pressedMouseButtons == 0, !(0..<128).contains(where: { code in
            code != kVK_Command && code != kVK_RightCommand && code != kVK_CapsLock
                && CGEventSource.keyState(state, key: CGKeyCode(code))
        }) else { return false }
        return states.allSatisfy { state in
            chordInputs.allSatisfy { event in
                let age = CGEventSource.secondsSinceLastEventType(state, eventType: event)
                return ProcessInfo.processInfo.systemUptime - age <= time
            }
        }
    }
}

/// Identifies a short press and matching release after the input source has
/// ruled out interleaved modifiers and estimated the pointer at each edge.
struct PressAndRelease {
    private static let limit: TimeInterval = 0.30
    private var pending: (item: UUID, time: TimeInterval, activity: [UInt32])?

    var isWaiting: Bool { pending != nil }

    mutating func press(over item: UUID?, time: TimeInterval, activity: [UInt32], alone: Bool) {
        pending = nil
        if alone, let item { pending = (item, time, activity) }
    }

    mutating func release(over item: UUID?, time: TimeInterval, activity: [UInt32]) -> UUID? {
        defer { pending = nil }
        guard let pending, pending.item == item, pending.activity == activity,
              (0...Self.limit).contains(time - pending.time) else { return nil }
        return pending.item
    }
}
