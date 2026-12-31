import CoreGraphics

/// A key with its modifiers, like `alt-shift-h`
nonisolated struct Hotkey: Hashable {
    let key: CGKeyCode
    let modifiers: CGEventFlags.RawValue

    /// Caps Lock and the like don't make another hotkey
    init(key: CGKeyCode, modifiers: CGEventFlags) {
        self.key = key
        self.modifiers = modifiers.intersection([.maskCommand, .maskAlternate, .maskControl, .maskShift]).rawValue
    }

    init(_ text: String) throws(ConfigError) {
        var modifiers = CGEventFlags()
        let words = text.split(separator: "-").map(String.init)
        for word in words.dropLast() {
            switch word {
            case "cmd": modifiers.insert(.maskCommand)
            case "alt": modifiers.insert(.maskAlternate)
            case "ctrl": modifiers.insert(.maskControl)
            case "shift": modifiers.insert(.maskShift)
            default: throw ConfigError("There is no modifier '\(word)'. There are cmd, alt, ctrl and shift")
            }
        }
        guard let key = Self.keys[words.last ?? ""] else { throw ConfigError("There is no key '\(words.last ?? "")'") }
        self.init(key: key, modifiers: modifiers)
    }

    /// The numbers are the places of the keys, named after the US layout
    private static let keys: [String: CGKeyCode] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13, "e": 14,
        "r": 15, "y": 16, "t": 17, "o": 31, "u": 32, "i": 34, "p": 35, "l": 37, "j": 38, "k": 40, "n": 45, "m": 46,
        "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "9": 25, "7": 26, "8": 28, "0": 29,
        "equal": 24, "minus": 27, "rightSquareBracket": 30, "leftSquareBracket": 33, "quote": 39, "semicolon": 41,
        "backslash": 42, "comma": 43, "slash": 44, "period": 47, "backtick": 50,
        "enter": 36, "tab": 48, "space": 49, "backspace": 51, "esc": 53, "forwardDelete": 117,
        "home": 115, "pageUp": 116, "end": 119, "pageDown": 121, "left": 123, "right": 124, "down": 125, "up": 126,
        "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97, "f7": 98, "f8": 100, "f9": 101, "f10": 109,
        "f11": 103, "f12": 111, "f13": 105, "f14": 107, "f15": 113, "f16": 106, "f17": 64, "f18": 79, "f19": 80, "f20": 90,
    ]
}
