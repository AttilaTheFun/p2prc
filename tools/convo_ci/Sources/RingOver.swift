// The Mac app with a call coming in over whatever is open: its window must be
// the one in front where it is shown, and never take the keyboard. As
// HoldDetails.swift: a desktop session, no node, the app's own hooks
// (ConvoMacApp's CONVO_DEBUG_RING), one copy at a time.
import ArgumentParser
import Foundation

struct RingOver: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "ring-over",
        abstract: "Ring a made-up call in the Mac app over each thing that can be open: it must come up in front.")

    @Option(help: "P2PRC.app, as built.")
    var app: String

    @Option(help: "What the call comes in over; repeat it for more. \"call\": another call (End & Accept).")
    var over = ["call", "sheet", "alert", "menu", "settings", "minimised", "closed", "background"]

    @Option(help: "Where the picture of the prompt during a call is written (PNG).")
    var picture: String?

    func run() throws {
        let bundle = URL(fileURLWithPath: app, isDirectory: true)
        var failures: [String] = []
        for over in over {
            var environment = ["CONVO_DEBUG_RING": over]
            // Narrow, the details are a sheet.
            if over == "sheet" { environment.merge(["CONVO_DEBUG_DETAILS": "hold", "CONVO_DEBUG_WIDTH": "800"]) { $1 } }
            if over == "call", let picture { environment["CONVO_DEBUG_PICTURE"] = URL(fileURLWithPath: picture).path }
            let run = try DebugApp(bundle, name: "ring-over-\(over)", environment: environment)
            defer { run.end() }
            // The app says it 16 seconds after its launch.
            var line: String?
            for _ in 0 ..< 40 where line == nil && run.process.isRunning {
                Thread.sleep(forTimeInterval: 1)
                line = run.said().components(separatedBy: "\n").first { $0.hasPrefix("DEBUG ring over ") }
            }
            print("convo_ci: \(line ?? "a call over \(over): the app said nothing")")
            if line?.contains(": in front ") != true { failures.append("over \(over): not in front") }
            if line?.contains("keyboard true") == true { failures.append("over \(over): it took the keyboard") }
            if over == "sheet", line?.contains("(sheet true") != true { failures.append("no sheet was open, so nothing was tested over one") }
            Thread.sleep(forTimeInterval: 1)
        }
        if let picture, over.contains("call"), !FileManager.default.fileExists(atPath: picture) { failures.append("no picture of the prompt") }
        guard failures.isEmpty else { throw Failure(failures.joined(separator: "; ")) }
    }
}
