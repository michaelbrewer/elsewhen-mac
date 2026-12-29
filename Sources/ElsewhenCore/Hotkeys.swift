import Foundation

public enum HotkeyAction: Equatable, Sendable {
    case jumpToCity
    case addCity
    case setHome
    case toggleGlobe
    case moveFocus(Int)          // -1 up, +1 down
    case scrubMinutes(Double)    // ±60m or ±15m with Shift
    case resetScrub
    case zoomGlobe(Double)       // multiplier > 1 zooms in, < 1 zooms out
    case resetGlobeZoom
    case toggleHour24
    case toggleOffsetMode
    case toggleTempUnit
    case inspectCity
    case toggleSettings
    case refreshWeather
    case removeFocusedCity
    case escape
}

/// Pure keyboard-shortcut mapper for Elsewhen's popover (bypassed while typing in any TextField).
public enum HotkeyRouter {
    // Standard macOS virtual key codes
    public static let keyEscape: UInt16 = 53
    public static let keyDelete: UInt16 = 51
    public static let keyForwardDelete: UInt16 = 117
    public static let keySpace: UInt16 = 49
    public static let keyLeftArrow: UInt16 = 123
    public static let keyRightArrow: UInt16 = 124
    public static let keyDownArrow: UInt16 = 125
    public static let keyUpArrow: UInt16 = 126

    public static func action(
        characters: String?,
        keyCode: UInt16,
        shift: Bool = false,
        option: Bool = false,
        command: Bool = false,
        control: Bool = false,
        globeMode: Bool
    ) -> HotkeyAction? {
        // Support standard macOS Cmd+, for Settings; never intercept other Cmd/Ctrl shortcuts (e.g. Cmd+Q, Cmd+C)
        if command && !control && !option && characters == "," {
            return .toggleSettings
        }
        guard !command && !control else { return nil }

        switch keyCode {
        case keyEscape:
            return .escape
        case keyUpArrow:
            return globeMode ? nil : .moveFocus(-1)
        case keyDownArrow:
            return globeMode ? nil : .moveFocus(1)
        case keyLeftArrow:
            return .scrubMinutes(shift ? -15 : -60)
        case keyRightArrow:
            return .scrubMinutes(shift ? 15 : 60)
        case keySpace:
            return .toggleGlobe
        case keyDelete, keyForwardDelete:
            return globeMode ? nil : .removeFocusedCity
        default:
            break
        }

        guard let ch = characters?.lowercased(), ch.count == 1 else { return nil }

        // Option+T toggles temperature units (matches Omarchy Elsewhen), ignore other Option chords
        if option {
            return ch == "t" ? .toggleTempUnit : nil
        }

        switch ch {
        case "j": return .jumpToCity
        case "g": return .toggleGlobe
        case "a": return globeMode ? .jumpToCity : .addCity
        case "/": return globeMode ? .jumpToCity : .addCity
        case "w": return globeMode ? nil : .setHome
        case "t": return .toggleHour24
        case "u": return .toggleOffsetMode
        case "f": return .toggleTempUnit
        case "i": return .inspectCity
        case ",": return .toggleSettings
        case "r": return .refreshWeather
        case "0": return .resetScrub
        case "+", "=": return globeMode ? .zoomGlobe(1.45) : .addCity
        case "-", "_": return globeMode ? .zoomGlobe(1.0 / 1.45) : nil
        case "1": return globeMode ? .resetGlobeZoom : nil
        default: return nil
        }
    }
}
