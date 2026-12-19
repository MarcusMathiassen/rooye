import Foundation
import CoreGraphics

/// State of the active-time 20-20-20 accommodative rest cycle.
public enum EyeBreakState: Equatable, Sendable {
    case inactive
    case counting(remainingWorkSeconds: Int)
    case breaking(remainingBreakSeconds: Int)
}

/// Pure, deterministic state machine for active-time 20-20-20 eye breaks.
///
/// Only counts active screen use (pauses when the user is idle) and automatically resets
/// when the user naturally steps away for an extended rest.
public struct EyeBreakEngine: Equatable, Sendable {
    public let workIntervalSeconds: Int
    public let breakDurationSeconds: Int
    public let idlePauseThreshold: Double
    public let naturalRestThreshold: Double
    public let snoozeSeconds: Int

    public private(set) var activeSeconds: Int = 0
    public private(set) var remainingBreakSeconds: Int = 0
    public private(set) var isBreaking: Bool = false

    public init(
        workIntervalSeconds: Int = 20 * 60,
        breakDurationSeconds: Int = 20,
        idlePauseThreshold: Double = 45.0,
        naturalRestThreshold: Double = 90.0,
        snoozeSeconds: Int = 5 * 60
    ) {
        self.workIntervalSeconds = max(workIntervalSeconds, 10)
        self.breakDurationSeconds = max(breakDurationSeconds, 5)
        self.idlePauseThreshold = max(idlePauseThreshold, 5.0)
        self.naturalRestThreshold = max(naturalRestThreshold, idlePauseThreshold)
        self.snoozeSeconds = max(snoozeSeconds, 30)
    }

    public func state(enabled: Bool) -> EyeBreakState {
        guard enabled else { return .inactive }
        if isBreaking {
            return .breaking(remainingBreakSeconds: remainingBreakSeconds)
        }
        return .counting(remainingWorkSeconds: max(workIntervalSeconds - activeSeconds, 0))
    }

    /// Advances the timer by `seconds` given current macOS user idle duration.
    public mutating func tick(seconds: Int, enabled: Bool, systemIdleSeconds: Double) {
        let dt = max(seconds, 1)
        guard enabled else {
            isBreaking = false
            remainingBreakSeconds = 0
            return
        }

        if isBreaking {
            remainingBreakSeconds -= dt
            if remainingBreakSeconds <= 0 {
                isBreaking = false
                remainingBreakSeconds = 0
                activeSeconds = 0
            }
            return
        }

        // If user naturally stepped away long enough for real eye rest, silently reset timer.
        if systemIdleSeconds >= naturalRestThreshold {
            activeSeconds = 0
            return
        }

        // Pause active screen counting while idle.
        if systemIdleSeconds >= idlePauseThreshold {
            return
        }

        activeSeconds += dt
        if activeSeconds >= workIntervalSeconds {
            startBreakNow()
        }
    }

    /// Advances the timer by 1 second given current macOS user idle duration.
    public mutating func tickOneSecond(enabled: Bool, systemIdleSeconds: Double) {
        tick(seconds: 1, enabled: enabled, systemIdleSeconds: systemIdleSeconds)
    }

    /// Immediately enters a 20-second eye rest break.
    public mutating func startBreakNow() {
        isBreaking = true
        remainingBreakSeconds = breakDurationSeconds
    }

    /// Dismisses the current break and resets the full 20-minute cycle.
    public mutating func skipBreak() {
        isBreaking = false
        remainingBreakSeconds = 0
        activeSeconds = 0
    }

    /// Dismisses the current break and schedules the next reminder after `snoozeSeconds` (5m).
    public mutating func snoozeBreak() {
        isBreaking = false
        remainingBreakSeconds = 0
        activeSeconds = max(workIntervalSeconds - snoozeSeconds, 0)
    }

    /// Resets progress back to a fresh 20-minute window.
    public mutating func reset() {
        isBreaking = false
        remainingBreakSeconds = 0
        activeSeconds = 0
    }
}

/// Reads macOS HID idle time without requiring Accessibility or Input Monitoring permissions.
public enum SystemIdleTime {
    public static func secondsSinceLastInput() -> Double {
        guard let anyEventType = CGEventType(rawValue: ~0) else { return 0.0 }
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyEventType)
        return max(idle, 0.0)
    }
}

/// Pure-math gentle peripheral blink cue pulse waveform.
///
/// Emits a brief, subconscious raised-cosine ripple around the outer screen perimeter every `periodSeconds`
/// while the user is actively looking at the screen, prompting complete natural blinks without popups.
public struct PeripheralBlinkPulse: Equatable, Sendable {
    public let periodSeconds: Double
    public let pulseDurationSeconds: Double

    public init(
        periodSeconds: Double = 12.0,
        pulseDurationSeconds: Double = 1.3
    ) {
        self.periodSeconds = max(periodSeconds, 4.0)
        self.pulseDurationSeconds = min(max(pulseDurationSeconds, 0.4), periodSeconds * 0.5)
    }

    /// Returns normalized pulse intensity in `[0, 1]` at elapsed time `t` (seconds).
    public func intensity(at elapsedSeconds: Double) -> Double {
        let phase = elapsedSeconds.truncatingRemainder(dividingBy: periodSeconds)
        let normalizedPhase = phase < 0 ? phase + periodSeconds : phase
        guard normalizedPhase < pulseDurationSeconds else { return 0.0 }
        // Raised sine-squared bell curve: silky zero-derivative start, gentle crest, zero-derivative return
        let u = normalizedPhase / pulseDurationSeconds
        let s = sin(.pi * u)
        return s * s
    }

    /// Evaluates a one-shot preview pulse over `[0, pulseDurationSeconds]`.
    public func oneShotIntensity(at elapsedSinceTrigger: Double) -> Double {
        guard elapsedSinceTrigger >= 0, elapsedSinceTrigger < pulseDurationSeconds else { return 0.0 }
        let u = elapsedSinceTrigger / pulseDurationSeconds
        let s = sin(.pi * u)
        return s * s
    }

    /// Returns seconds remaining until the start of the next pulse (0 if currently inside an active pulse).
    public func secondsUntilNextPulse(at elapsedSeconds: Double) -> Double {
        let phase = elapsedSeconds.truncatingRemainder(dividingBy: periodSeconds)
        let normalizedPhase = phase < 0 ? phase + periodSeconds : phase
        if normalizedPhase < pulseDurationSeconds {
            return 0.0
        }
        return max(periodSeconds - normalizedPhase, 0.01)
    }
}
