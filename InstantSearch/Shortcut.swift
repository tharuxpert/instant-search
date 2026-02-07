//
//  Shortcut.swift
//  InstantSearch
//

import Foundation
import Carbon.HIToolbox

struct Shortcut: Equatable {
    var keyCode: UInt32
    var option: Bool
    var command: Bool
    var control: Bool
    var shift: Bool

    static let `default` = Shortcut(keyCode: 49, option: true, command: false, control: false, shift: false) // Option+Space

    var carbonModifiers: UInt32 {
        var modifiers: UInt32 = 0
        if option { modifiers |= UInt32(optionKey) }
        if command { modifiers |= UInt32(cmdKey) }
        if control { modifiers |= UInt32(controlKey) }
        if shift { modifiers |= UInt32(shiftKey) }
        return modifiers
    }

    var displayString: String {
        let mods = [
            control ? "⌃" : "",
            option ? "⌥" : "",
            shift ? "⇧" : "",
            command ? "⌘" : ""
        ].joined()
        return mods + ShortcutKeyOption.name(for: keyCode)
    }
}

enum ShortcutKeyOption: CaseIterable, Identifiable {
    case space
    case a, b, c, d, e, f, g, h, i, j, k, l, m, n, o, p, q, r, s, t, u, v, w, x, y, z
    case one, two, three, four, five, six, seven, eight, nine, zero

    var id: UInt32 { keyCode }

    var keyCode: UInt32 {
        switch self {
        case .space: return 49
        case .a: return 0
        case .b: return 11
        case .c: return 8
        case .d: return 2
        case .e: return 14
        case .f: return 3
        case .g: return 5
        case .h: return 4
        case .i: return 34
        case .j: return 38
        case .k: return 40
        case .l: return 37
        case .m: return 46
        case .n: return 45
        case .o: return 31
        case .p: return 35
        case .q: return 12
        case .r: return 15
        case .s: return 1
        case .t: return 17
        case .u: return 32
        case .v: return 9
        case .w: return 13
        case .x: return 7
        case .y: return 16
        case .z: return 6
        case .one: return 18
        case .two: return 19
        case .three: return 20
        case .four: return 21
        case .five: return 23
        case .six: return 22
        case .seven: return 26
        case .eight: return 28
        case .nine: return 25
        case .zero: return 29
        }
    }

    var title: String {
        switch self {
        case .space: return "Space"
        case .a: return "A"
        case .b: return "B"
        case .c: return "C"
        case .d: return "D"
        case .e: return "E"
        case .f: return "F"
        case .g: return "G"
        case .h: return "H"
        case .i: return "I"
        case .j: return "J"
        case .k: return "K"
        case .l: return "L"
        case .m: return "M"
        case .n: return "N"
        case .o: return "O"
        case .p: return "P"
        case .q: return "Q"
        case .r: return "R"
        case .s: return "S"
        case .t: return "T"
        case .u: return "U"
        case .v: return "V"
        case .w: return "W"
        case .x: return "X"
        case .y: return "Y"
        case .z: return "Z"
        case .one: return "1"
        case .two: return "2"
        case .three: return "3"
        case .four: return "4"
        case .five: return "5"
        case .six: return "6"
        case .seven: return "7"
        case .eight: return "8"
        case .nine: return "9"
        case .zero: return "0"
        }
    }

    static func from(keyCode: UInt32) -> ShortcutKeyOption {
        ShortcutKeyOption.allCases.first(where: { $0.keyCode == keyCode }) ?? .space
    }

    static func name(for keyCode: UInt32) -> String {
        from(keyCode: keyCode).title
    }
}

enum ShortcutStore {
    private static let keyCodeKey = "shortcut.keyCode"
    private static let optionKey = "shortcut.mod.option"
    private static let commandKey = "shortcut.mod.command"
    private static let controlKey = "shortcut.mod.control"
    private static let shiftKey = "shortcut.mod.shift"

    static func load() -> Shortcut {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: keyCodeKey) == nil {
            save(.default)
            return .default
        }

        return Shortcut(
            keyCode: UInt32(defaults.integer(forKey: keyCodeKey)),
            option: defaults.bool(forKey: optionKey),
            command: defaults.bool(forKey: commandKey),
            control: defaults.bool(forKey: controlKey),
            shift: defaults.bool(forKey: shiftKey)
        )
    }

    static func save(_ shortcut: Shortcut) {
        let defaults = UserDefaults.standard
        defaults.set(Int(shortcut.keyCode), forKey: keyCodeKey)
        defaults.set(shortcut.option, forKey: optionKey)
        defaults.set(shortcut.command, forKey: commandKey)
        defaults.set(shortcut.control, forKey: controlKey)
        defaults.set(shortcut.shift, forKey: shiftKey)
    }
}
