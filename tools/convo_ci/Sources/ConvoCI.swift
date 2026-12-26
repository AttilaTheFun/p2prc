// CI's own steps for P2PRC (.github/workflows/build.yml), in place of shell:
//
//   convo_ci stamp-version <version>     the version where the apps show it
//   convo_ci proof --pictures <dir> --out <dir> --version <v> [--tests-log <file>]
//   convo_ci team --profiles <file>…     the team, from its signing profiles
//   convo_ci hold-details --app <app>    the Mac app's details held open: no loop, no crash (HoldDetails.swift)
//   convo_ci ring-over --app <app>       a call comes up in front of whatever is open (RingOver.swift)
//
// The version is tools/ci/version_from_tags.sh's (it picks it from the
// releases; tools/ci/stamp_apps.sh runs both); stamp-version writes it into
// the Info.plists' CFBundleShortVersionString, Client.version (Settings'
// Version row on every platform) and the Android app's version_name and
// version_code, in the checkout, never committed.
import ArgumentParser
import Crypto
import Foundation

@main
struct ConvoCI: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "convo_ci",
        abstract: "CI's own steps for Convo.",
        subcommands: [StampVersion.self, Proof.self, Team.self, Replaces.self, HoldDetails.self, RingOver.self])
}

struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

/// The checkout: BUILD_WORKSPACE_DIRECTORY under `bazel run`, else the current directory.
func checkout() -> URL {
    let path = ProcessInfo.processInfo.environment["BUILD_WORKSPACE_DIRECTORY"] ?? FileManager.default.currentDirectoryPath
    return URL(fileURLWithPath: path, isDirectory: true)
}

struct StampVersion: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "stamp-version",
        abstract: "Stamp the release's version into the Info.plists, Client.version and the Android app's version_name and version_code.",
        discussion: "version_code is MAJOR × 1,000,000 + MINOR × 1,000 + N, so each release's is higher than the last's (as the Playground's).")

    @Argument(help: "The version, MAJOR.MINOR.N.")
    var version: String

    @Option(help: "The commit the build is of: ConvoCommit in the Apple apps' Info.plists, which their signatures seal.")
    var commit: String?

    func validate() throws {
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }) else {
            throw ValidationError("\(version) is not MAJOR.MINOR.N")
        }
    }

    func run() throws {
        let root = checkout()
        let plists = ["applications/p2prc_ios/Info.plist", "applications/p2prc_macos/Info.plist"]
        for plist in plists {
            try stamp(root.appendingPathComponent(plist), prefix: "<key>CFBundleShortVersionString</key><string>", closing: "<")
        }
        try stamp(root.appendingPathComponent("libraries/convo_app/Sources/Client.swift"),
                  prefix: "public static let version = \"")
        let android = root.appendingPathComponent("applications/p2prc_android/BUILD.bazel")
        try stamp(android, prefix: "version_name = \"")
        let numbers = version.split(separator: ".").compactMap { Int($0) }
        guard numbers.count == 3, numbers[1] < 1000, numbers[2] < 1000 else {
            throw ValidationError("\(version): MINOR and N must each be under 1000 for its version_code")
        }
        try stamp(android, prefix: "version_code = ", closing: ",", value: String(numbers[0] * 1_000_000 + numbers[1] * 1_000 + numbers[2]))
        if let commit {
            guard commit.count == 40, commit.allSatisfy(\.isHexDigit) else { throw ValidationError("\(commit) is not a commit") }
            for plist in plists {
                let file = root.appendingPathComponent(plist)
                var text = try String(contentsOf: file, encoding: .utf8)
                guard !text.contains("<key>ConvoCommit</key>"), let end = text.range(of: "</dict>", options: .backwards) else {
                    throw Failure("\(plist) has a ConvoCommit already, or no </dict>")
                }
                text.insert(contentsOf: "  <key>ConvoCommit</key><string>\(commit)</string>\n", at: end.lowerBound)
                try text.write(to: file, atomically: true, encoding: .utf8)
            }
        }
        print("convo_ci: \(version) stamped into the Info.plists, Client.version and the Android app's version_name and version_code\(commit == nil ? "" : ", the commit into the Info.plists")")
    }

    /// The one line holding `prefix`: its value, up to `closing`, made the
    /// version (or `value`).
    func stamp(_ file: URL, prefix: String, closing: Character = "\"", value: String? = nil) throws {
        let text = try String(contentsOf: file, encoding: .utf8)
        var lines = text.components(separatedBy: "\n")
        let matches = lines.indices.filter { lines[$0].contains(prefix) }
        guard matches.count == 1, let at = matches.first else {
            throw Failure("\(file.lastPathComponent): expected one line with \(prefix)…\", found \(matches.count)")
        }
        let line = lines[at]
        guard let start = line.range(of: prefix), let end = line[start.upperBound...].firstIndex(of: closing) else {
            throw Failure("\(file.lastPathComponent): \(prefix)… has no closing \(closing)")
        }
        lines[at] = String(line[..<start.upperBound]) + (value ?? version) + String(line[end...])
        try lines.joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)
    }
}

/// Reviews' proof, format 2: proof.json and screens/<id>.png (and logs/).
struct Proof: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Assemble the proof from the verify job's pictures and the tests' log.",
        discussion: """
            Each picture <platform>-<name>.png becomes the item <platform>/<name> (ios-thread.png: ios/thread). \
            Fails when there is no picture, or when the tests' log says they failed.
            """)

    @Option(help: "The folder of pictures (PNG).")
    var pictures: String

    @Option(help: "The proof's folder, made here.")
    var out: String

    @Option(help: "The release's version.")
    var version: String

    @Option(help: "The end-to-end run's log (tools/e2e's pair.log): its result an item of the proof.")
    var testsLog: String?

    @Option(help: "The app the proof is of, as Reviews names it.")
    var app = "P2PRC"

    struct Item: Encodable {
        var id: String
        var kind: String
        var title: String
        var file: String?
        var sha256: String?
        var width: Int?
        var height: Int?
        var result: String?
        var tests: Int?
        var failures: Int?
        var log: String?
    }

    struct Document: Encodable {
        var format = 2
        var app: String
        var version: String
        var repository: String
        var commit: String
        var run: Int?
        var made: String
        var items: [Item]
    }

    func run() throws {
        let files = FileManager.default
        let source = URL(fileURLWithPath: pictures, isDirectory: true)
        let proof = URL(fileURLWithPath: out, isDirectory: true)
        // Hidden files aren't pictures (macOS's "._" AppleDouble files among them).
        let names = try files.contentsOfDirectory(atPath: source.path).filter { $0.hasSuffix(".png") && !$0.hasPrefix(".") }.sorted()
        guard !names.isEmpty else { throw Failure("no pictures in \(pictures)") }
        var items: [Item] = []
        for name in names {
            let stem = String(name.dropLast(4))
            guard let dash = stem.firstIndex(of: "-") else {
                throw Failure("\(name) is not <platform>-<name>.png")
            }
            let platform = String(stem[..<dash])
            let screen = String(stem[stem.index(after: dash)...])
            let id = "\(platform)/\(screen)"
            let file = "screens/\(id).png"
            let target = proof.appendingPathComponent(file)
            try files.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            if files.fileExists(atPath: target.path) { try files.removeItem(at: target) }
            try files.copyItem(at: source.appendingPathComponent(name), to: target)
            let data = try Data(contentsOf: target)
            let (width, height) = try size(of: data, name: name)
            let sha = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            items.append(Item(id: id, kind: "screen", title: title(platform: platform, screen: screen), file: file,
                              sha256: sha, width: width, height: height))
        }
        var failed = false
        if let testsLog {
            let log = try String(contentsOfFile: testsLog, encoding: .utf8)
            try files.createDirectory(at: proof.appendingPathComponent("logs"), withIntermediateDirectories: true)
            try log.write(to: proof.appendingPathComponent("logs/e2e.txt"), atomically: true, encoding: .utf8)
            // tools/e2e/run_pair.sh's log, judged by what happened, not by its retries ("not loaded yet,
            // reopening", a wait that timed out and was tried again): both messages arrived, the one sent after
            // reopening the thread arrived, both peer links went through TURN (relay on both ends), both pictures
            // were taken while the two were connected, no trap, and the run reached its end.
            let lines = log.split(separator: "\n").map(String.init)
            func line(_ prefix: String) -> String? { lines.last { $0.contains(" \(prefix) ") } }
            let checks: [(String, Bool)] = [
                // Each side's last view of the thread: b's, and a's once it reopened it (a's first snapshot can
                // be taken before its own message is drawn).
                ("both messages", ["b thread:", "a after reopen:"].allSatisfy { line($0)?.contains("hello from a") == true && line($0)?.contains("hello from b") == true }),
                ("the message after reopening", line("a after reopen:")?.contains("after reopen") == true),
                ("a relayed link on both ends", ["ice a:", "ice b:"].allSatisfy { line($0)?.contains("connected relay/relay") == true }),
                ("both pictures of a connected pair", line("pictures of a connected pair:")?.hasSuffix(" 2 of 2") == true),
                ("the picture of a second call's prompt", line("second call's prompt:")?.hasSuffix(" pictured") == true),
                ("no trap", line("traps:")?.hasSuffix("traps: 0") == true),
                ("the run's end", lines.contains { $0.hasSuffix(" done") }),
            ]
            let missing = checks.filter { !$0.1 }.map(\.0)
            failed = !missing.isEmpty
            if failed { print("convo_ci: the end-to-end run is missing \(missing.joined(separator: ", "))") }
            items.append(Item(id: "tests/e2e", kind: "tests",
                              title: "End to end: two clients paired and messaging through the p2prc nodes, their link through TURN",
                              result: failed ? "failed" : "passed", tests: checks.count, failures: missing.count,
                              log: "logs/e2e.txt"))
        }
        let environment = ProcessInfo.processInfo.environment
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        let document = Document(
            app: app,
            version: version,
            repository: environment["GITHUB_REPOSITORY"] ?? "AttilaTheFun/p2prc",
            commit: environment["GITHUB_SHA"] ?? "",
            run: environment["GITHUB_RUN_ID"].flatMap(Int.init),
            made: formatter.string(from: Date()),
            items: items)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(document).write(to: proof.appendingPathComponent("proof.json"))
        print("convo_ci: the proof, \(items.count) items, in \(out)")
        if failed { throw Failure("the end-to-end run failed (its log is the proof's logs/e2e.txt)") }
    }

    /// A PNG's width and height, from its IHDR (bytes 16 to 24).
    func size(of data: Data, name: String) throws -> (Int, Int) {
        let bytes = [UInt8](data.prefix(24))
        guard bytes.count == 24, bytes[0 ..< 8] == [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A] else {
            throw Failure("\(name) is not a PNG")
        }
        let int = { (at: Int) in bytes[at ..< at + 4].reduce(0) { $0 << 8 | Int($1) } }
        return (int(16), int(20))
    }

    func title(platform: String, screen: String) -> String {
        let platforms = ["ios": "iPhone", "ipad": "iPad", "macos": "Mac", "android": "Android", "web": "Web"]
        let words = screen.replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ")
        return "\(platforms[platform] ?? platform): \(words.prefix(1).uppercased() + words.dropFirst())"
    }
}

/// The team the app is signed by, read from the signing profiles released
/// to the job (a .tar or .tar.gz of them): the TeamIdentifier of the profile whose application-identifier is
/// <team>.<bundle id>. Printed alone, for the build's settings; no team id
/// is kept in the repository or GitHub.
struct Team: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Print the team of the bundle id's profile in the profiles' archives.")

    @Option(help: "The app's bundle id.")
    var bundleID = "com.LoganShire.P2PRC"

    @Option(parsing: .upToNextOption, help: "The profiles' archives (.tar or .tar.gz).")
    var profiles: [String]

    func run() throws {
        let files = FileManager.default
        let work = files.temporaryDirectory.appendingPathComponent("convo-ci-team-\(UUID().uuidString)")
        try files.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: work) }
        var teams: Set<String> = []
        for (n, archive) in profiles.enumerated() {
            let folder = work.appendingPathComponent("\(n)")
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            let tar = Process()
            tar.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            tar.arguments = ["tar", "-xf", archive, "-C", folder.path]
            try tar.run()
            tar.waitUntilExit()
            guard tar.terminationStatus == 0 else { throw Failure("\(archive) is not a tar of profiles") }
            for case let url as URL in files.enumerator(at: folder, includingPropertiesForKeys: nil) ?? FileManager.DirectoryEnumerator() {
                guard ["mobileprovision", "provisionprofile"].contains(url.pathExtension),
                      let plist = Self.plist(in: try Data(contentsOf: url)),
                      let team = (plist["TeamIdentifier"] as? [String])?.first,
                      let entitlements = plist["Entitlements"] as? [String: Any],
                      let identifier = entitlements["application-identifier"] as? String ?? entitlements["com.apple.application-identifier"] as? String,
                      identifier == "\(team).\(bundleID)" else { continue }
                teams.insert(team)
            }
        }
        guard teams.count == 1, let team = teams.first else {
            throw Failure(teams.isEmpty ? "no profile for \(bundleID) in the archives" : "profiles for \(bundleID) of more than one team")
        }
        print(team)
    }

    /// The property list a profile's CMS envelope carries, as XML.
    static func plist(in data: Data) -> [String: Any]? {
        let bytes = [UInt8](data)
        guard let start = find(Array("<?xml".utf8), in: bytes, from: 0),
              let end = find(Array("</plist>".utf8), in: bytes, from: start) else { return nil }
        let xml = Data(bytes[start ..< end + 8])
        return (try? PropertyListSerialization.propertyList(from: xml, format: nil)) as? [String: Any]
    }

    static func find(_ needle: [UInt8], in haystack: [UInt8], from: Int) -> Int? {
        guard haystack.count >= needle.count, from <= haystack.count - needle.count else { return nil }
        for i in from ... haystack.count - needle.count where haystack[i] == needle[0] && Array(haystack[i ..< i + needle.count]) == needle { return i }
        return nil
    }
}

/// A program's run: its status and output.
@discardableResult
func run(_ arguments: [String], input: String? = nil) throws -> (status: Int32, output: String, error: String) {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    process.arguments = arguments
    let out = Pipe(), err = Pipe()
    process.standardOutput = out
    process.standardError = err
    try process.run()
    let output = out.fileHandleForReading.readDataToEndOfFile()
    let error = err.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return (process.terminationStatus, String(decoding: output, as: UTF8.self), String(decoding: error, as: UTF8.self))
}

/// `run` under a name that the commands' own `run()` doesn't hide.
@discardableResult
func ConvoCI_run(_ arguments: [String]) throws -> (status: Int32, output: String, error: String) { try run(arguments) }

/// Says, in a release's builds.json, which earlier app each build replaces
/// (`"replaces": [<bundle id>]` on its line), so Shireworks' Applications
/// offers the move to someone who has the old one installed: P2PRC's lines
/// replace Convo's. Run after `sign` has written the lines; a line whose
/// bundle id has no mapping is left as it is.
struct Replaces: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Mark builds.json's lines with the bundle ids their apps replace.")

    @Option(help: "builds.json, rewritten in place.")
    var builds: String

    @Option(name: .customLong("map"), help: "<bundle id>=<the bundle id it replaces>, once per pair.")
    var pairs: [String]

    func run() throws {
        var map: [String: String] = [:]
        for pair in pairs {
            let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
            guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { throw ValidationError("\(pair) is not <bundle id>=<replaced bundle id>") }
            map[parts[0]] = parts[1]
        }
        let url = URL(fileURLWithPath: builds)
        guard var lines = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [[String: Any]] else {
            throw Failure("\(builds) is not an array of builds")
        }
        var marked = 0
        for i in lines.indices {
            guard let id = lines[i]["bundleID"] as? String, let old = map[id] else { continue }
            var replaces = lines[i]["replaces"] as? [String] ?? []
            if !replaces.contains(old) { replaces.append(old) }
            lines[i]["replaces"] = replaces
            marked += 1
        }
        // As `sign` writes it: pretty-printed, its keys sorted.
        let data = try JSONSerialization.data(withJSONObject: lines, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try (data + Data("\n".utf8)).write(to: url)
        print("convo_ci: \(marked) of \(lines.count) builds marked with what they replace")
    }
}
