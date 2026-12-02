// Where the Mac's projector window goes, as plain decisions on display names, so they can be
// tested without a second screen. The app (ProjectorPlacement) carries them out: "cover" is a
// borderless window over the display's whole frame, never macOS's own full screen (see there).

import Foundation

public enum ProjectorRules {
    public enum Action: Equatable, Sendable {
        /// Cover this display (full screen), re-applying the frame and bringing it to the front
        /// even if it looks like it's there already (a swipe between Spaces, a sleeping TV).
        case cover(String)
        /// An ordinary window on this display.
        case window(String)
        /// Take it off screen but keep it, to come back when a display does.
        case hide
        /// Nothing to change.
        case keep
    }

    /// Displays other than the teacher's, in order, the preferred one (Settings ▸ Projector) first when it's connected.
    public static func others(_ displays: [String], teacher: String?, preferred: String? = nil) -> [String] {
        let list = displays.filter { $0 != teacher }
        guard let preferred, let i = list.firstIndex(of: preferred) else { return list }
        return [list[i]] + list.enumerated().filter { $0.offset != i }.map(\.element)
    }

    /// A session or lesson starts (Present, Start, the phone's button, ⇧⌘P): the class view covers
    /// the first other display, every time (no "already there" shortcut). With only the teacher's
    /// screen nothing is taken over.
    public static func forSession(displays: [String], teacher: String?, preferred: String? = nil) -> Action {
        others(displays, teacher: teacher, preferred: preferred).first.map { .cover($0) } ?? .keep
    }

    /// Displays were added, removed or rearranged.
    /// - covering: the display the window covers now, if it's full screen.
    /// - windowOn: the display an ordinary window is on, if it's a window.
    /// - hiddenFrom: the display it covered before that display went away (it's hidden now).
    public static func displaysChanged(covering: String?, windowOn: String?, hiddenFrom: String?,
                                       before: [String], now: [String], teacher: String?) -> Action {
        let others = others(now, teacher: teacher)
        let added = others.filter { !before.contains($0) }
        if let hiddenFrom {
            // A TV that slept, or AirPlay that dropped and came back: straight back onto it (or a new one).
            if others.contains(hiddenFrom) { return .cover(hiddenFrom) }
            return added.first.map { .cover($0) } ?? .keep
        }
        if let covering {
            if now.contains(covering) { return .cover(covering) } // same display: keep covering all of it
            return others.first.map { .cover($0) } ?? .hide       // it went away: another, or off screen
        }
        if let windowOn, windowOn == teacher, let new = added.first { return .cover(new) } // a projector was plugged in
        return .keep
    }
}
