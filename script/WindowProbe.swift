// An isolated manual integration target. This process only owns one disposable
// NSWindow. Never run bulk commands from the fixture or switch focus mid-test.
import AppKit
import Darwin

@MainActor
final class Probe: NSObject, NSApplicationDelegate {
    let name = CommandLine.arguments.dropFirst().first ?? "paneo"
    let output = CommandLine.arguments.dropFirst(2).first
    let window = NSWindow(contentRect:NSRect(x:0,y:0,width:500,height:300),
        styleMask:[.titled,.resizable,.closable,.miniaturizable],backing:.buffered,defer:false)
    var checks = [(String,CGRect)]()
    var lines = [String]()
    var failed = 0
    var target: URL?
    var home = CGRect.zero
    func finish(_ summary:String) {
        lines.append(summary)
        if let output { try? (lines.joined(separator:"\n")+"\n").write(toFile:output,atomically:true,encoding:.utf8) }
        window.orderOut(nil)
        NSApp.terminate(self)
    }
    func applicationDidFinishLaunching(_ note:Notification) {
        let bundle = name == "rectangle" ? "com.knollsoft.Rectangle":"io.github.sholtiee.Paneo"
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier:bundle).first,
              let url = app.bundleURL, let screen = NSScreen.screens.first else { finish("BLOCKED: start \(bundle) first.");return }
        target = url
        window.title = "Paneo · Window placement test"
        window.isReleasedWhenClosed = false
        let box = screen.visibleFrame
        home = CGRect(x:box.midX - 240, y:box.midY - 150, width:480, height:300)
        window.setFrame(home,display:true)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps:true)
        DispatchQueue.main.asyncAfter(deadline:.now()+1.1) { self.prepare() }
    }
    private func prepare() {
        guard let screen = window.screen else { finish("BLOCKED: no display.");return }
        let box = screen.visibleFrame
        let halfW = floor(box.width / 2), halfH = floor(box.height / 2)
        let third = floor(box.width/3)
        checks = [
            ("left-half",CGRect(x:box.minX,y:box.minY,width:halfW,height:box.height)),
            ("right-half",CGRect(x:box.maxX-halfW,y:box.minY,width:halfW,height:box.height)),
            ("top-half",CGRect(x:box.minX,y:box.maxY-halfH,width:box.width,height:halfH)),
            ("bottom-half",CGRect(x:box.minX,y:box.minY,width:box.width,height:halfH)),
            ("top-right",CGRect(x:box.maxX-halfW,y:box.maxY-halfH,width:halfW,height:halfH)),
            ("bottom-left",CGRect(x:box.minX,y:box.minY,width:halfW,height:halfH)),
            ("top-left",CGRect(x:box.minX,y:box.maxY-halfH,width:halfW,height:halfH)),
            ("bottom-right",CGRect(x:box.maxX-halfW,y:box.minY,width:halfW,height:halfH)),
            ("first-third",CGRect(x:box.minX,y:box.minY,width:third,height:box.height)),
            ("center-third",CGRect(x:box.midX-third/2,y:box.minY,width:third,height:box.height)),
            ("last-third",CGRect(x:box.maxX-third,y:box.minY,width:third,height:box.height)),
            ("first-two-thirds",CGRect(x:box.minX,y:box.minY,width:third*2,height:box.height)),
            ("last-two-thirds",CGRect(x:box.maxX-third*2,y:box.minY,width:third*2,height:box.height)),
            ("maximize",box),
            ("restore",home)
        ]
        lines = ["Engine: \(name). Visible frame: \(box). Initial: \(window.frame)"]
        DispatchQueue.main.asyncAfter(deadline:.now()+0.55) { self.step() }
    }
    private func step() {
        guard !checks.isEmpty else { finish(failed == 0 ? "PASS" : "FAIL: \(failed) differences greater than 1 pt");return }
        guard NSApp.isActive, NSApp.keyWindow === window,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid() else {
            finish("BLOCKED: the test window lost focus. No further commands.");return
        }
        let (action,expected) = checks.removeFirst()
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        config.addsToRecentItems = false
        let request = URL(string:"\(name)://execute-action?name=\(action)")!
        NSWorkspace.shared.open([request],withApplicationAt:target!,configuration:config) { _,error in
            DispatchQueue.main.asyncAfter(deadline:.now()+0.60) {
                if let error { self.finish("BLOCKED: \(error.localizedDescription)");return }
                let actual = self.window.frame
                let delta = max(abs(actual.minX-expected.minX),abs(actual.minY-expected.minY),abs(actual.width-expected.width),abs(actual.height-expected.height))
                self.lines.append("\(action) expected \(expected) actual \(actual) max error \(delta) pt")
                if delta > 1 { self.failed += 1 }
                if self.failed == 2 && actual == self.home { self.finish("BLOCKED: no window response; check Accessibility and manager conflicts.");return }
                self.step()
            }
        }
    }
}

MainActor.assumeIsolated {
let app = NSApplication.shared
let delegate = Probe()
app.delegate = delegate
app.setActivationPolicy(.regular)
withExtendedLifetime(delegate) { app.run() }
}
