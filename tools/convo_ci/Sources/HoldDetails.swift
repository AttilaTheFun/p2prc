// The Mac app with a contact's details held open. In 0.6.1 they looped
// AppKit's layout in a window under about 1,000 points: a core at full, then
// a crash about 10 seconds later. So each width is held well past that, and
// the app must still run and have settled.
//
// It needs a desktop session and no node: the app's own hooks
// (ConvoMacApp's CONVO_DEBUG_PAIRING and CONVO_DEBUG_CONTACT) make a
// throwaway identity and a made-up contact, and open its details. Over ssh,
// run it as `sudo launchctl asuser <uid> …`.
//
// On macOS 27.0.1 the unfixed app crashed at 960 points (the window's old
// default). On 27.3 it didn't crash at all, so the check means something on
// 27.0.1 (Xcode 27.2's machine) alone.
//
// The widths: the default window's, where the details are a pane, then one
// that crashed and the narrowest the window goes, where they are a sheet
// (ChatScreen's besideDetails). One at a time, since a window that another
// covers isn't laid out, and passes whatever it does.
import ArgumentParser
import Foundation

struct HoldDetails: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "hold-details",
        abstract: "Hold the Mac app's details open at each window width: it must stay up and settle.")

    @Option(help: "P2PRC.app, as built.")
    var app: String

    @Option(help: "How long the details stay open at each width, in seconds.")
    var seconds = 60

    @Option(help: "A window width to try, in points; repeat it for more.")
    var width = [1080, 800, 480]

    @Option(help: "The most of a core the app may use once it has settled, in percent.")
    var most = 20.0

    /// The window's width from which the details are a pane (ChatScreen's).
    private static let besideDetails = 1080

    /// When the hook opens the details, after launch.
    private var opensAt: Double { 8 }

    func validate() throws {
        guard seconds >= 10, !width.isEmpty else { throw ValidationError("hold for 10 seconds or more, at one width or more") }
    }

    func run() throws {
        let bundle = URL(fileURLWithPath: app, isDirectory: true)
        var failures: [String] = []
        for width in width {
            let run = try DebugApp(bundle, name: "hold-details-\(width)", environment: ["CONVO_DEBUG_DETAILS": "hold", "CONVO_DEBUG_WIDTH": "\(width)"])
            defer { run.end() }
            // The first 10 seconds with the details open are for opening them.
            Thread.sleep(forTimeInterval: opensAt + 10)
            let before = run.processorSeconds()
            Thread.sleep(forTimeInterval: Double(seconds - 10))
            let said = run.said()
            let result: String
            if let before, let after = run.processorSeconds(), run.process.isRunning {
                let used = (after - before) / Double(max(seconds - 10, 1)) * 100
                result = String(format: "up after %d s, %.1f%% of a core", seconds, used)
                if used > most { failures.append("\(width) points: never settled") }
                let place = width < Self.besideDetails ? "sheet" : "pane"
                if !said.contains("DEBUG details shown: \(place)") { failures.append("\(width) points: the details never opened as a \(place)") }
                if !said.contains("DEBUG window visible") { failures.append("\(width) points: the window couldn't be seen, so nothing was tested") }
            } else {
                result = "gone before \(seconds) s"
                failures.append("\(width) points: crashed")
            }
            let widths = said.components(separatedBy: "\n").compactMap { line in
                line.hasPrefix("DEBUG window: ") ? String(line.dropFirst(14)) : nil
            }
            print("convo_ci: details held at \(width) points: \(result); window \(widths.joined(separator: " → "))")
        }
        guard failures.isEmpty else { throw Failure(failures.joined(separator: "; ")) }
    }
}

/// One copy of the app with a made-up contact, its debug hooks told what to do.
final class DebugApp {
    let process = Process()
    private let log: URL
    private let suite: String

    init(_ bundle: URL, name: String, environment: [String: String]) throws {
        suite = "\(name)-\(ProcessInfo.processInfo.processIdentifier)"
        log = FileManager.default.temporaryDirectory.appendingPathComponent("\(suite).log")
        try Data().write(to: log)
        let output = try FileHandle(forWritingTo: log)
        guard let executable = Bundle(url: bundle)?.executableURL else { throw Failure("no app at \(bundle.path)") }
        process.executableURL = executable
        // Not the window an earlier run left, which may be in full screen.
        process.arguments = ["-ApplePersistenceIgnoreState", "YES"]
        // No node to reach: nothing listens on port 9.
        process.environment = ProcessInfo.processInfo.environment.merging([
            "CONVO_DEBUG_PAIRING": "1", "CONVO_DEBUG_CONTACT": "1",
            "CONVO_DATA_SUITE": suite, "CONVO_SEEDS": "http://127.0.0.1:9",
        ]) { $1 }.merging(environment) { $1 }
        process.standardOutput = output
        process.standardError = output
        try process.run()
    }

    func said() -> String { (try? String(contentsOf: log, encoding: .utf8)) ?? "" }

    /// The processor time it has used, from ps ([[dd-]hh:]mm:ss.cc), or nil once it is gone.
    func processorSeconds() -> Double? {
        guard let ps = try? ConvoCI_run(["/bin/ps", "-o", "cputime=", "-p", "\(process.processIdentifier)"]), ps.status == 0 else { return nil }
        let parts = ps.output.trimmingCharacters(in: .whitespacesAndNewlines).split { $0 == ":" || $0 == "-" }.compactMap { Double($0) }
        guard !parts.isEmpty else { return nil }
        return zip(parts.reversed(), [1.0, 60, 3600, 86400]).reduce(0) { $0 + $1.0 * $1.1 }
    }

    func end() {
        if process.isRunning { process.terminate() }
        try? FileManager.default.removeItem(at: log)
    }
}
