// appearance-watcher — run a command whenever macOS switches between light and
// dark mode (System Settings → Appearance, or the automatic schedule).
//
//   appearance-watcher <command> [arguments…]
//
// `theme auto` compiles this into ~/.local/share/dotfiles/appearance-watcher and
// runs it from a launchd agent as: appearance-watcher <repo>/…/theme sync
// It runs the command once at start, then after every appearance change.
import Foundation

let commandAndArguments = Array(CommandLine.arguments.dropFirst())
guard let commandPath = commandAndArguments.first else {
    FileHandle.standardError.write("usage: appearance-watcher <command> [arguments…]\n".data(using: .utf8)!)
    exit(2)
}

func runCommand() {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: commandPath)
    process.arguments = Array(commandAndArguments.dropFirst())
    do {
        try process.run()
        process.waitUntilExit()
    } catch {
        FileHandle.standardError.write("appearance-watcher: could not run \(commandPath): \(error)\n".data(using: .utf8)!)
    }
}

runCommand()

// macOS posts this when the appearance changes; the new value is readable a
// moment later, so wait briefly before running the command.
DistributedNotificationCenter.default().addObserver(
    forName: Notification.Name("AppleInterfaceThemeChangedNotification"),
    object: nil,
    queue: .main
) { _ in
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
        runCommand()
    }
}

RunLoop.main.run()
