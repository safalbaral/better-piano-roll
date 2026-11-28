// axdump — dump a host app's Accessibility tree for reverse-mapping (read-only).
import AppKit
import ApplicationServices
import Foundation
import LogicBridge

let usage = """
usage: axdump [--app logic|garageband|<bundle id>|<pid>] [root] [limits] [output]

target (default: frontmost of Logic Pro / GarageBand, else any running one):
  --app WHAT          logic | garageband | <bundle id> | <pid>
  --list              list running supported hosts and exit

root (default: the application element; its AXMenuBar is not expanded unless --menus):
  --window-only       focused window (falls back to main window, then first window)
  --focused           the app's focused UI element
  --at X,Y            element at global screen point (top-left origin, points)
  --mouse [SECS]      element under the mouse pointer after SECS (default 3) seconds
  --up N              with --focused/--at/--mouse: start N ancestors higher
  --menus             also expand the menu bar

limits:
  --depth N           max depth below root (default 60)
  --max-nodes N       max nodes captured (default 20000)
  --max-children N    max children fetched per node (default 500; the rest are counted)
  --time SECS         capture time budget (default 30)
  --ax-timeout SECS   per-call AX messaging timeout (default 1.0)
  --extra             also capture every other simple attribute, action names, parameterised
                      attribute names (slower: several extra round trips per node)

output (default: JSON to stdout, outline preview + summary to stderr):
  -o FILE             write JSON to FILE instead of stdout
  --outline           print the full indented outline to stdout (instead of JSON unless -o)
  --outline-lines N   lines of outline preview on stderr (default 200; 0 = none)
  --roles             print a role/subrole/roleDescription histogram with examples
  --find TEXT         print paths of every element whose title/description/value/
                      identifier/roleDescription contains TEXT (case-insensitive)
  --quiet             no stderr preview
  --from-json FILE    analyse a previous dump instead of a live app (no permission needed)
  --watch SECS        after capturing, print AX notifications from the app for SECS seconds
  --prompt            ask macOS to show the Accessibility permission prompt if not trusted

examples:
  axdump --app logic --window-only -o logic-window.json
  axdump --app logic --roles
  axdump --app logic --find "piano roll"
  axdump --mouse 5 --up 2 --extra --outline
  axdump --from-json logic-window.json --find "scale"
"""

struct Options {
    var app: String?
    var list = false
    var windowOnly = false
    var focused = false
    var at: CGPoint?
    var mouseDelay: Double?
    var up = 0
    var menus = false
    var limits = AXCaptureLimits(maxDepth: 60, maxNodes: 20_000, maxChildrenPerNode: 500, timeBudget: 30)
    var axTimeout: Float = 1.0
    var output: String?
    var outline = false
    var outlineLines = 200
    var roles = false
    var find: String?
    var quiet = false
    var fromJSON: String?
    var watch: Double?
    var prompt = false
}

func fail(_ msg: String, code: Int32) -> Never {
    FileHandle.standardError.write(Data(("axdump: " + msg + "\n").utf8))
    exit(code)
}

func err(_ s: String) { FileHandle.standardError.write(Data((s + "\n").utf8)) }

func parse(_ args: [String]) -> Options {
    var o = Options()
    var i = 0
    func next(_ flag: String) -> String {
        i += 1
        guard i < args.count else { fail("\(flag) needs a value\n\n\(usage)", code: 1) }
        return args[i]
    }
    func int(_ flag: String) -> Int {
        guard let v = Int(next(flag)), v >= 0 else { fail("\(flag) needs a non-negative integer", code: 1) }
        return v
    }
    func dbl(_ flag: String) -> Double {
        guard let v = Double(next(flag)), v >= 0 else { fail("\(flag) needs a non-negative number", code: 1) }
        return v
    }
    while i < args.count {
        let a = args[i]
        switch a {
        case "-h", "--help": print(usage); exit(0)
        case "--app": o.app = next(a)
        case "--list": o.list = true
        case "--window-only": o.windowOnly = true
        case "--focused": o.focused = true
        case "--at":
            let parts = next(a).split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            guard parts.count == 2 else { fail("--at needs X,Y", code: 1) }
            o.at = CGPoint(x: parts[0], y: parts[1])
        case "--mouse":
            if i + 1 < args.count, let d = Double(args[i + 1]) { o.mouseDelay = d; i += 1 } else { o.mouseDelay = 3 }
        case "--up": o.up = int(a)
        case "--menus": o.menus = true
        case "--depth": o.limits.maxDepth = int(a)
        case "--max-nodes": o.limits.maxNodes = max(1, int(a))
        case "--max-children": o.limits.maxChildrenPerNode = int(a)
        case "--time": o.limits.timeBudget = dbl(a)
        case "--ax-timeout": o.axTimeout = Float(dbl(a))
        case "--extra": o.limits.includeExtraAttributes = true
        case "-o", "--output": o.output = next(a)
        case "--outline": o.outline = true
        case "--outline-lines": o.outlineLines = int(a)
        case "--roles": o.roles = true
        case "--find": o.find = next(a)
        case "--quiet", "-q": o.quiet = true
        case "--from-json": o.fromJSON = next(a)
        case "--watch": o.watch = dbl(a)
        case "--prompt": o.prompt = true
        default: fail("unknown argument \(a)\n\n\(usage)", code: 1)
        }
        i += 1
    }
    let roots = [o.windowOnly, o.focused, o.at != nil, o.mouseDelay != nil].filter { $0 }.count
    if roots > 1 { fail("choose at most one of --window-only, --focused, --at, --mouse", code: 1) }
    return o
}

// MARK: Permission diagnostics

func parentPID(of pid: pid_t) -> pid_t? {
    var info = kinfo_proc()
    var size = MemoryLayout<kinfo_proc>.stride
    var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
    guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
    let pp = info.kp_eproc.e_ppid
    return pp > 0 ? pp : nil
}

/// The GUI app that launched us (Terminal, iTerm, VS Code, …) — that is what TCC attributes access to.
func responsibleApp() -> (name: String, path: String?) {
    var pid = getpid()
    for _ in 0..<32 {
        guard let pp = parentPID(of: pid) else { break }
        if let app = NSRunningApplication(processIdentifier: pp), app.bundleURL != nil, app.activationPolicy != .prohibited {
            return (app.localizedName ?? app.bundleIdentifier ?? "pid \(pp)", app.bundleURL?.path)
        }
        pid = pp
    }
    let term = ProcessInfo.processInfo.environment["TERM_PROGRAM"]
    let names = ["Apple_Terminal": "Terminal", "iTerm.app": "iTerm", "vscode": "Visual Studio Code", "WezTerm": "WezTerm"]
    return (term.flatMap { names[$0] ?? $0 } ?? "the terminal app you ran this from", nil)
}

func requireTrust(prompt: Bool) {
    if SystemAccessibilityTrust().isTrusted(prompt: prompt) { return }
    let (name, path) = responsibleApp()
    fail("""
    Accessibility access is not granted, so the host's UI tree cannot be read.
      Enable:  System Settings > Privacy & Security > Accessibility > "\(name)"
               \(path.map { "(\($0)) — add it with the + button if it is not listed" } ?? "(add it with the + button if it is not listed)")
      Then quit and relaunch \(name) and run axdump again.
      (Access is granted to the app that launched axdump, not to axdump itself.\(prompt ? "" : " Run with --prompt to have macOS show its request dialog."))
    """, code: 3)
}

// MARK: Target

func listHosts() {
    let hosts = WorkspaceHostDiscovery.runningHosts()
    if hosts.isEmpty { print("no supported host running (\(HostCatalog.supportedBundleIDs.joined(separator: ", ")))") }
    for h in hosts {
        print("\(h.pid)\t\(h.bundleID)\t\(h.name ?? "?")\(h.isActive ? "\t(frontmost)" : "")")
    }
}

func resolveTarget(_ query: String?) -> NSRunningApplication {
    let running = NSWorkspace.shared.runningApplications
    if let q = query, let pid = pid_t(q) {
        guard let app = NSRunningApplication(processIdentifier: pid) else { fail("no running process with pid \(pid)", code: 2) }
        return app
    }
    let ids = query.map(HostCatalog.bundleIDs(forQuery:)) ?? HostCatalog.supportedBundleIDs
    let candidates = running.filter { $0.bundleIdentifier.map(ids.contains) ?? false }
    if let front = candidates.first(where: \.isActive) { return front }
    for id in ids { if let a = candidates.first(where: { $0.bundleIdentifier == id }) { return a } }
    fail("\(query ?? "Logic Pro / GarageBand") is not running (looked for \(ids.joined(separator: ", ")))", code: 2)
}

// MARK: Output

func emit(_ result: AXCaptureResult, _ o: Options) {
    let enc = JSONEncoder()
    enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    if o.roles {
        print(AXTreeReport.formatHistogram(AXTreeReport.roleHistogram(result.root)))
    }
    if let q = o.find {
        if o.roles { print("") }
        print(AXTreeReport.formatFound(AXTreeReport.find(q, in: result.root), query: q))
    }
    let reportOnly = o.roles || o.find != nil
    if let path = o.output {
        do {
            try enc.encode(result).write(to: URL(fileURLWithPath: path))
            err("axdump: wrote \(path)")
        } catch { fail("cannot write \(path): \(error)", code: 1) }
        if o.outline { print(AXTreeReport.outline(result.root)) }
    } else if o.outline {
        print(AXTreeReport.outline(result.root))
    } else if !reportOnly {
        guard let data = try? enc.encode(result) else { fail("JSON encoding failed", code: 1) }
        FileHandle.standardOutput.write(data)
        FileHandle.standardOutput.write(Data("\n".utf8))
    }
    if !o.quiet {
        if !o.outline, o.outlineLines > 0, !reportOnly {
            err(AXTreeReport.outline(result.root, maxLines: o.outlineLines))
        }
        err("axdump: " + AXTreeReport.summary(result))
    }
}

// MARK: Watch

func watch(app: AXElement, pid: pid_t, root: AXElement, seconds: Double) {
    guard let session = try? AXObserverSession(pid: pid, application: app) else { fail("could not create AXObserver", code: 4) }
    var all: [AXNotificationName] = []
    for n in AXNotificationName.defaultApplicationLevel + [.valueChanged, .moved, .resized, .uiElementDestroyed, .created,
                                                           .titleChanged, .selectedRowsChanged, .rowCountChanged, .selectedChildrenMoved]
    where !all.contains(n) { all.append(n) }
    let failed = session.subscribe(all)
    if !failed.isEmpty { err("axdump: not supported app-wide: \(failed.keys.map(\.rawValue).sorted().joined(separator: ", "))") }
    if root != app { session.subscribe(AXNotificationName.defaultElementLevel, on: root) }
    let start = Date()
    var batches = 0
    session.onEvents = { events in
        batches += 1
        let t = String(format: "%7.3f", Date().timeIntervalSince(start))
        for e in events {
            let n = AXNode(fields: e.element.readFields(includeExtra: false))
            print("\(t) #\(batches) \(e.notification.rawValue.padding(toLength: 26, withPad: " ", startingAt: 0)) \(AXTreeReport.label(n))")
        }
        fflush(stdout)
    }
    session.onTerminate = { err("axdump: host quit"); exit(0) }
    err("axdump: watching pid \(pid) for \(seconds)s (Ctrl-C to stop)…")
    CFRunLoopRunInMode(.defaultMode, seconds, false)
    session.invalidate()
    err("axdump: \(batches) coalesced batch(es)")
}

// MARK: Main

let opts = parse(Array(CommandLine.arguments.dropFirst()))

if let path = opts.fromJSON {
    guard let data = FileManager.default.contents(atPath: path) else { fail("cannot read \(path)", code: 1) }
    let dec = JSONDecoder()
    let result: AXCaptureResult
    if let r = try? dec.decode(AXCaptureResult.self, from: data) { result = r }
    else if let n = try? dec.decode(AXNode.self, from: data) {
        result = AXCaptureResult(root: n, nodeCount: n.subtreeNodeCount, truncationReasons: [], elapsedSeconds: 0, limits: opts.limits)
    } else { fail("\(path) is not an axdump JSON file", code: 1) }
    var o = opts
    if o.output == path { o.output = nil }
    emit(result, o)
    exit(0)
}

if opts.list { listHosts(); exit(0) }

requireTrust(prompt: opts.prompt)
AXElement.setGlobalMessagingTimeout(opts.axTimeout)

var root: AXElement
var rootKind: String
var targetApp: NSRunningApplication
var ancestorsText: String?

if opts.at != nil || opts.mouseDelay != nil {
    var point = opts.at ?? .zero
    if let d = opts.mouseDelay {
        err("axdump: hover the pointer over the element; capturing in \(d)s…")
        Thread.sleep(forTimeInterval: d)
        point = CGEvent(source: nil)?.location ?? .zero
    }
    let hit: AXElement?
    if let q = opts.app {
        targetApp = resolveTarget(q)
        hit = try? AXElement.application(pid: targetApp.processIdentifier, messagingTimeout: opts.axTimeout).element(at: point)
    } else {
        hit = try? AXElement.systemWide.element(at: point)
        guard let pid = hit?.pid, let app = NSRunningApplication(processIdentifier: pid) else {
            fail("no accessible element at (\(point.x), \(point.y))", code: 4)
        }
        targetApp = app
    }
    guard let h = hit else { fail("no accessible element at (\(point.x), \(point.y))", code: 4) }
    root = h
    rootKind = "element at (\(AXValueFormatting.format(number: point.x)), \(AXValueFormatting.format(number: point.y)))"
} else {
    targetApp = resolveTarget(opts.app)
    let app = AXElement.application(pid: targetApp.processIdentifier, messagingTimeout: opts.axTimeout)
    if opts.windowOnly {
        guard let w = app.focusedWindow ?? app.mainWindow ?? app.windows.first else {
            fail("\(targetApp.localizedName ?? "app") has no accessible window", code: 4)
        }
        root = w; rootKind = "focused window"
    } else if opts.focused {
        guard let f = app.focusedUIElement else { fail("\(targetApp.localizedName ?? "app") reports no focused element", code: 4) }
        root = f; rootKind = "focused element"
    } else {
        root = app; rootKind = "application"
    }
}

let pid = targetApp.processIdentifier
let appElement = AXElement.application(pid: pid, messagingTimeout: opts.axTimeout)

if opts.up > 0 || rootKind.hasPrefix("element") || opts.focused {
    let chain = root.ancestors(maxDepth: 64)
    let lines = chain.reversed().map { AXTreeReport.label(AXNode(fields: $0.readFields(includeExtra: false))) }
    ancestorsText = lines.enumerated().map { String(repeating: "  ", count: $0.offset) + $0.element }.joined(separator: "\n")
    if !opts.quiet, !lines.isEmpty { err("axdump: ancestors of the start element (outermost first):\n" + ancestorsText!) }
    if opts.up > 0 {
        guard chain.count >= opts.up else { fail("--up \(opts.up): element has only \(chain.count) ancestors", code: 1) }
        root = chain[opts.up - 1]
        rootKind += " ↑\(opts.up)"
    }
}

switch Result(catching: { try root.readRole() }) {
case .failure(AXReadError.notTrusted): requireTrust(prompt: opts.prompt)
case .failure(AXReadError.hostUnresponsive):
    fail("\(targetApp.localizedName ?? "host") did not answer within \(opts.axTimeout)s (busy or hung). Try again or raise --ax-timeout.", code: 4)
case .failure(let e): fail("cannot read the root element: \(e)", code: 4)
case .success: break
}

var limits = opts.limits
if !opts.menus { limits.skipChildrenOfRoles.insert("AXMenuBar") }
var result = AXCapture.capture(root, limits: limits)
let iso = ISO8601DateFormatter()
result.metadata = [
    "app": targetApp.localizedName ?? "",
    "bundleID": targetApp.bundleIdentifier ?? "",
    "pid": String(pid),
    "appVersion": targetApp.bundleURL.flatMap { Bundle(url: $0)?.infoDictionary?["CFBundleShortVersionString"] as? String } ?? "",
    "root": rootKind,
    "capturedAt": iso.string(from: Date()),
    "coordinates": "global screen points, top-left origin",
]
if let a = ancestorsText { result.metadata["ancestors"] = a }

emit(result, opts)

if let secs = opts.watch { watch(app: appElement, pid: pid, root: root, seconds: secs) }
