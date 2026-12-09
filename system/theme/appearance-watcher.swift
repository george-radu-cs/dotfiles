// appearance-watcher — run a command whenever macOS switches between light and
// dark mode (System Settings → Appearance, or the automatic schedule).
//
//   appearance-watcher <command> [arguments…]
//
// `theme auto` compiles this into ~/.local/share/dotfiles/appearance-watcher and
// runs it from a launchd agent as: appearance-watcher <repo>/…/theme sync
// It runs the command once at start, then after every appearance change.
//
// The AppleInterfaceThemeChangedNotification alone is not reliable: it can be
// missed (e.g. after sleep) or arrive before the new value is readable. So the
// watcher also reads the setting itself once a second — an in-process
// preferences read, no child process — and runs the command when it changes.
import Foundation

let commandAndArguments = Array(CommandLine.arguments.dropFirst())
guard let commandPath = commandAndArguments.first else {
    FileHandle.standardError.write("usage: appearance-watcher <command> [arguments…]\n".data(using: .utf8)!)
    exit(2)
}

func log(_ message: String) {
    let formatter = DateFormatter()
    formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
    FileHandle.standardError.write("\(formatter.string(from: Date())) \(message)\n".data(using: .utf8)!)
}

// "dark" or "light", read fresh from the global preferences domain.
func currentAppearance() -> String {
    CFPreferencesAppSynchronize(kCFPreferencesAnyApplication)
    let style = CFPreferencesCopyAppValue("AppleInterfaceStyle" as CFString, kCFPreferencesAnyApplication) as? String
    return style == "Dark" ? "dark" : "light"
}

func runCommand() {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: commandPath)
    process.arguments = Array(commandAndArguments.dropFirst())
    do {
        try process.run()
        process.waitUntilExit()
    } catch {
        log("appearance-watcher: could not run \(commandPath): \(error)")
    }
}

var lastAppearance = currentAppearance()
log("appearance-watcher: started, OS is \(lastAppearance)")
runCommand()

func checkAppearance() {
    let appearance = currentAppearance()
    if appearance != lastAppearance {
        log("appearance-watcher: OS changed \(lastAppearance) → \(appearance)")
        lastAppearance = appearance
        runCommand()
    }
}

DistributedNotificationCenter.default().addObserver(
    forName: Notification.Name("AppleInterfaceThemeChangedNotification"),
    object: nil,
    queue: .main
) { _ in
    for delay in [0.3, 1.0, 3.0] {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { checkAppearance() }
    }
}

Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { _ in checkAppearance() }

RunLoop.main.run()
