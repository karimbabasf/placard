// swift ink/make.swift <base profile>   writes ink/Ink.terminal from one of your Terminal profiles
import AppKit

func color(_ hex: UInt32) -> Data {
    let c = NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    return try! NSKeyedArchiver.archivedData(withRootObject: c, requiringSecureCoding: true)
}
CTFontManagerRegisterFontsForURL(URL(fileURLWithPath: "ink/GeistMono.ttf") as CFURL, .process, nil)
let base = CommandLine.arguments.dropFirst().first ?? "Pro"
let all = UserDefaults(suiteName: "com.apple.Terminal")?.dictionary(forKey: "Window Settings")
var p = all?[base] as? [String: Any] ?? ["type": "Window Settings", "ProfileCurrentVersion": 2.07]
p["name"] = "Ink"
let colors: [String: UInt32] = [
    "BackgroundColor": 0x101113, "TextColor": 0xD9DADB, "TextBoldColor": 0xF1F1F0, "CursorColor": 0xD9DADB, "SelectionColor": 0x34373D,
    "ANSIBlackColor": 0x1E2023, "ANSIRedColor": 0xDD8A82, "ANSIGreenColor": 0x8FBF95, "ANSIYellowColor": 0xD9B877,
    "ANSIBlueColor": 0x8FB0D6, "ANSIMagentaColor": 0xB9A1D3, "ANSICyanColor": 0x86BDBD, "ANSIWhiteColor": 0xC9CACB,
    "ANSIBrightBlackColor": 0x85888D, "ANSIBrightRedColor": 0xEBA49D, "ANSIBrightGreenColor": 0xA9D3AE, "ANSIBrightYellowColor": 0xE8CC95,
    "ANSIBrightBlueColor": 0xABC6E5, "ANSIBrightMagentaColor": 0xCEBBE2, "ANSIBrightCyanColor": 0xA3D1D1, "ANSIBrightWhiteColor": 0xF1F1F0,
]
for (k, v) in colors { p[k] = color(v) }
p["Font"] = try! NSKeyedArchiver.archivedData(withRootObject: NSFont(name: "GeistMono-Regular", size: 11)!, requiringSecureCoding: true)
p["FontHeightSpacing"] = 1.0
p["FontWidthSpacing"] = 1.0
p["FontAntialias"] = true
p["BackgroundBlur"] = 0.0
p["BackgroundSettingsForInactiveWindows"] = false
// The title bar says what the session is on, nothing else.
for k in ["ShowRepresentedURLInTitle", "ShowRepresentedURLPathInTitle", "ShowActiveProcessInTitle", "ShowActiveProcessArgumentsInTitle",
          "ShowDimensionsInTitle", "ShowShellCommandInTitle", "ShowTTYNameInTitle", "ShowWindowSettingsNameInTitle", "ShowCommandKeyInTitle"] { p[k] = false }
p["ShowTerminalTitleInTitle"] = true
try! PropertyListSerialization.data(fromPropertyList: p, format: .xml, options: 0).write(to: URL(fileURLWithPath: "ink/Ink.terminal"))
print("wrote ink/Ink.terminal from \(base), font", NSFont(name: "GeistMono-Regular", size: 11)!.fontName)
