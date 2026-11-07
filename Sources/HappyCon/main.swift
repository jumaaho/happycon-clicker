import AppKit
import GameController
import CoreGraphics

final class Clicker: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var status: NSStatusItem!
    private let menu = NSMenu()
    private var controller: GCController?
    private var observers: [NSObjectProtocol] = []
    private var tracker = PressTracker()
    private var mapping: Mapping?
    private var learning = false
    private var learnedPrevious: String?
    private var paused = false
    private var testing = false
    private var lastEvent = "No button pressed yet"
    private let diagnostic = CommandLine.arguments.contains("--diagnose")
    private var model: String { controller?.productCategory ?? "Unknown" }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let data = UserDefaults.standard.data(forKey: "mapping") {
            mapping = try? JSONDecoder().decode(Mapping.self, from: data)
        }
        GCController.shouldMonitorBackgroundEvents = true
        for name in [Notification.Name.GCControllerDidConnect, .GCControllerDidDisconnect] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.refreshController()
            })
        }
        if !diagnostic {
            status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            status.button?.title = "◀︎ ▶︎"
            menu.autoenablesItems = false
            status.menu = menu
            menu.delegate = self
        }
        refreshController()
        if diagnostic {
            print("HappyCon diagnostics (5 seconds; no keyboard output)")
            print("Keyboard output permission: \(CGPreflightPostEventAccess() ? "allowed" : "BLOCKED")")
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
                let controllers = GCController.controllers()
                print("Controllers visible to GameController: \(controllers.count)")
                for c in controllers {
                    print("\(c.vendorName ?? "Unknown") | \(c.productCategory)")
                    for (key, button) in c.physicalInputProfile.buttons.sorted(by: { $0.key < $1.key }) {
                        print("  \(key): \(button.localizedName ?? "?") [\(button.sfSymbolsName ?? "?")]")
                    }
                }
                NSApp.terminate(nil)
            }
        }
    }

    private func refreshController() {
        let candidates = GCController.controllers().filter {
            let name = (($0.vendorName ?? "") + " " + $0.productCategory).lowercased()
            return name.contains("joy-con") || name.contains("joycon")
        }
        let chosen = candidates.first { mapping == nil || $0.productCategory == mapping?.model }
        if let old = controller, chosen === old { return }
        controller?.physicalInputProfile.buttons.values.forEach { $0.pressedChangedHandler = nil }
        controller = chosen
        tracker.reset()
        learning = false
        learnedPrevious = nil
        guard let chosen else { rebuildMenu(); return }
        chosen.handlerQueue = .main
        // Dictionary aliases may reference the same element; attach once using a stable key.
        var seen: Set<ObjectIdentifier> = []
        for (key, button) in chosen.physicalInputProfile.buttons.sorted(by: { $0.key < $1.key }) {
            guard seen.insert(ObjectIdentifier(button)).inserted else { continue }
            _ = tracker.update(key, pressed: button.isPressed)
            button.pressedChangedHandler = { [weak self] _, _, pressed in
                self?.receive(key, pressed: pressed)
            }
        }
        rebuildMenu()
    }

    private func receive(_ button: String, pressed: Bool) {
        guard tracker.update(button, pressed: pressed) else { return }
        if diagnostic { print("Pressed: \(button)"); return }
        if learning {
            if learnedPrevious == nil {
                learnedPrevious = button
                lastEvent = "Y saved. Now press A."
            } else if button == learnedPrevious {
                lastEvent = "Press a different button for A."
            } else {
                let saved = Mapping(model: model, previous: learnedPrevious!, next: button)
                mapping = saved
                UserDefaults.standard.set(try? JSONEncoder().encode(saved), forKey: "mapping")
                learning = false
                lastEvent = "Setup complete: Y ← / A →"
            }
            rebuildMenu()
            return
        }
        guard !paused else {
            lastEvent = "Ignored \(button): HappyCon is paused"
            rebuildMenu()
            return
        }
        guard let action = mapping?.action(for: button) else {
            lastEvent = "Received \(button): no action mapped"
            rebuildMenu()
            return
        }
        if testing {
            lastEvent = "Test: \(action.rawValue) (\(button))"
        } else if CGPreflightPostEventAccess() {
            guard let source = CGEventSource(stateID: .privateState),
                  let down = CGEvent(keyboardEventSource: source, virtualKey: action.keyCode, keyDown: true),
                  let up = CGEvent(keyboardEventSource: source, virtualKey: action.keyCode, keyDown: false) else {
                lastEvent = "Failed to create keyboard events"
                rebuildMenu()
                return
            }
            down.flags = []
            up.flags = []
            down.post(tap: .cghidEventTap)
            up.post(tap: .cghidEventTap)
            // Posting has no delivery acknowledgement from the destination app.
            lastEvent = "Posted: \(action.rawValue)"
        } else {
            lastEvent = "Allow Accessibility to send arrow keys"
        }
        rebuildMenu()
    }

    func menuWillOpen(_ menu: NSMenu) { rebuildMenu() }

    private func rebuildMenu() {
        guard !diagnostic else { return }
        menu.removeAllItems()
        let allowed = CGPreflightPostEventAccess()
        let readiness = paused ? "Paused" : learning ? "Setting up" : controller == nil ? "Disconnected" : mapping == nil ? "Setup needed" : testing ? "Test mode" : !allowed ? "Accessibility required" : "Ready"
        add("HappyCon — \(readiness)")
        add("Keyboard permission: \(allowed ? "Allowed" : "Blocked — allow Accessibility")")
        add(controller.map { $0.vendorName ?? $0.productCategory } ?? "Waiting for Joy-Con…")
        add(mapping == nil ? "Setup needed: learn Y and A below" : "Y → Left Arrow · A → Right Arrow")
        if learning { add(learnedPrevious == nil ? "Press Y on your Joy-Con…" : "Now press A on your Joy-Con…") }
        add(lastEvent)
        menu.addItem(.separator())
        add(learning ? "Cancel setup" : "Set up Y and A…", #selector(setup), enabled: controller != nil)
        add(paused ? "Resume" : "Pause", #selector(togglePause))
        add(testing ? "Turn test mode off" : "Test without sending keys", #selector(toggleTest))
        if !CGPreflightPostEventAccess() { add("Allow Accessibility…", #selector(permission)) }
        menu.addItem(.separator())
        add("Quit HappyCon", #selector(quit))
        status.button?.title = learning ? (learnedPrevious == nil ? "Press Y…" : "Press A…") : paused ? "Ⅱ HC" : testing ? "HC Test" : !allowed ? "HC ⚠" : "◀︎ ▶︎"
        status.button?.toolTip = lastEvent
    }

    private func add(_ title: String, _ action: Selector? = nil, enabled: Bool = true) {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.isEnabled = enabled && action != nil
        menu.addItem(item)
    }
    @objc private func setup() {
        learning.toggle()
        learnedPrevious = nil
        lastEvent = learning ? "Press Y, then A. No keys sent during setup." : "Setup cancelled"
        rebuildMenu()
    }
    @objc private func togglePause() { paused.toggle(); rebuildMenu() }
    @objc private func toggleTest() { testing.toggle(); rebuildMenu() }
    @objc private func permission() {
        _ = CGRequestPostEventAccess()
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
    @objc private func quit() { NSApp.terminate(nil) }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = Clicker()
app.delegate = delegate
app.run()
