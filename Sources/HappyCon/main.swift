import AppKit
import GameController
import CoreGraphics
import IOKit.hid

/// Small window for choosing a binding's shortcut by clicking: modifier checkboxes, a key menu,
/// and tap/hold. Nothing is typed, so apps that own a shortcut (e.g. Wispr Flow's ⌃⌥) can't interfere.
final class BindingEditor: NSObject, NSWindowDelegate {
    private var panel: NSPanel?
    private var completion: ((Binding?) -> Void)?
    private var button = ""
    private var boxes: [(Modifiers, NSButton)] = []
    private let keyPopup = NSPopUpButton()
    private var holdRadio = NSButton()
    private var tapRadio = NSButton()
    private let preview = NSTextField(labelWithString: "")
    private var saveButton = NSButton()
    private var behaviourChosen = false

    func edit(button: String, existing: Binding?, completion: @escaping (Binding?) -> Void) {
        finish(nil)
        self.button = button
        self.completion = completion
        behaviourChosen = existing != nil

        let title = NSTextField(labelWithString: "When you press \(button) on the Joy-Con, send:")
        title.font = .boldSystemFont(ofSize: 13)

        boxes = Modifiers.keys.map { key in
            let name = [Modifiers.control: "Control", .option: "Option", .shift: "Shift", .command: "Command", .function: "Fn"][key.modifier] ?? ""
            let box = NSButton(checkboxWithTitle: "\(key.symbol) \(name)", target: self, action: #selector(changed))
            box.state = existing?.shortcut.modifiers.contains(key.modifier) == true ? .on : .off
            return (key.modifier, box)
        }
        let modifierRow = NSStackView(views: boxes.map(\.1))
        modifierRow.spacing = 12

        keyPopup.removeAllItems()
        keyPopup.addItem(withTitle: "No key (modifiers only, e.g. ⌃⌥)")
        keyPopup.lastItem?.tag = -1
        keyPopup.menu?.addItem(.separator())
        for key in Shortcut.pickerKeys {
            keyPopup.addItem(withTitle: key.name)
            keyPopup.lastItem?.tag = Int(key.code)
        }
        keyPopup.selectItem(withTag: existing?.shortcut.keyCode.map(Int.init) ?? -1)
        keyPopup.target = self
        keyPopup.action = #selector(changed)
        let keyRow = NSStackView(views: [NSTextField(labelWithString: "plus key:"), keyPopup])

        holdRadio = NSButton(radioButtonWithTitle: "Hold — keys stay down while the button is held (push-to-talk, e.g. Wispr Flow)", target: self, action: #selector(behaviourClicked))
        tapRadio = NSButton(radioButtonWithTitle: "Tap — one key press each time the button is pressed", target: self, action: #selector(behaviourClicked))
        (existing?.hold ?? true ? holdRadio : tapRadio).state = .on

        preview.font = .systemFont(ofSize: 15, weight: .medium)

        let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancelClicked))
        cancel.keyEquivalent = "\u{1b}"
        saveButton = NSButton(title: "Save", target: self, action: #selector(saveClicked))
        saveButton.keyEquivalent = "\r"
        let buttons = NSStackView(views: [NSView(), cancel, saveButton])

        let stack = NSStackView(views: [title, modifierRow, keyRow, holdRadio, tapRadio, preview, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        stack.setCustomSpacing(20, after: tapRadio)
        buttons.translatesAutoresizingMaskIntoConstraints = false

        let panel = NSPanel(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        panel.title = "HappyCon — Binding for \(button)"
        panel.isReleasedWhenClosed = false
        panel.level = .floating
        panel.delegate = self
        panel.contentView = stack
        buttons.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -40).isActive = true
        panel.setContentSize(stack.fittingSize)
        panel.center()
        self.panel = panel
        changed()
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        panel.orderFrontRegardless()
    }

    private var shortcut: Shortcut {
        var mods: Modifiers = []
        for (modifier, box) in boxes where box.state == .on { mods.insert(modifier) }
        let tag = keyPopup.selectedTag()
        let name = Shortcut.pickerKeys.first { Int($0.code) == tag }?.name
        return Shortcut(modifiers: mods, keyCode: tag >= 0 ? UInt16(tag) : nil, keyName: tag >= 0 ? name : nil)
    }

    @objc private func changed() {
        // Until the user picks tap/hold themselves, suggest hold for modifier-only shortcuts and tap otherwise.
        if !behaviourChosen {
            let hold = keyPopup.selectedTag() < 0
            holdRadio.state = hold ? .on : .off
            tapRadio.state = hold ? .off : .on
        }
        let s = shortcut
        saveButton.isEnabled = !s.isEmpty
        preview.stringValue = s.isEmpty ? "Choose at least one modifier or a key."
            : "\(button) → \(s.description)\(holdRadio.state == .on ? " (hold)" : " (tap)")"
    }

    @objc private func behaviourClicked(_ sender: NSButton) {
        behaviourChosen = true
        holdRadio.state = sender === holdRadio ? .on : .off
        tapRadio.state = sender === tapRadio ? .on : .off
        changed()
    }

    @objc private func saveClicked() {
        let s = shortcut
        guard !s.isEmpty else { return }
        finish(Binding(button: button, shortcut: s, hold: holdRadio.state == .on))
    }

    @objc private func cancelClicked() { finish(nil) }

    private func finish(_ binding: Binding?) {
        let done = completion
        completion = nil
        panel?.delegate = nil
        panel?.close()
        panel = nil
        done?(binding)
    }

    func windowWillClose(_ notification: Notification) { finish(nil) }
}

final class Clicker: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private enum Setup: Equatable {
        case none
        case slides(previous: String?)
        case bindingButton
        case editing(button: String)
    }

    private var status: NSStatusItem!
    private let menu = NSMenu()
    private var controller: GCController?
    private var observers: [NSObjectProtocol] = []
    private var tracker = PressTracker()
    private var profile: Profile?
    private var setup = Setup.none
    private var activeHolds: [String: Shortcut] = [:]
    private let editor = BindingEditor()
    private var hid: IOHIDManager?
    private var hidReadable = true
    private var paused = false
    private var testing = false
    private var lastEvent = "No button pressed yet"
    private let diagnostic = CommandLine.arguments.contains("--diagnose")
    private var model: String { controller?.productCategory ?? "Unknown" }

    func applicationDidFinishLaunching(_ notification: Notification) {
        loadProfile()
        GCController.shouldMonitorBackgroundEvents = true
        for name in [Notification.Name.GCControllerDidConnect, .GCControllerDidDisconnect] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.refreshController()
            })
        }
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            self?.releaseAll()
        })
        if !diagnostic {
            status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            status.button?.title = "◀︎ ▶︎"
            menu.autoenablesItems = false
            status.menu = menu
            menu.delegate = self
        }
        refreshController()
        startHID()
        if diagnostic {
            print("HappyCon diagnostics (5 seconds; no keyboard output)")
            print("Raw Joy-Con reader for R/ZR: \(hidReadable ? "open" : "BLOCKED (Input Monitoring)")")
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

    func applicationWillTerminate(_ notification: Notification) { releaseAll() }

    // MARK: Storage

    private func loadProfile() {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: "profile") {
            profile = try? JSONDecoder().decode(Profile.self, from: data)
        } else if let data = defaults.data(forKey: "mapping"),
                  let legacy = try? JSONDecoder().decode(LegacyMapping.self, from: data) {
            profile = legacy.profile
            saveProfile()
            defaults.removeObject(forKey: "mapping")
        }
    }

    private func saveProfile() {
        if let profile { UserDefaults.standard.set(try? JSONEncoder().encode(profile), forKey: "profile") }
        else { UserDefaults.standard.removeObject(forKey: "profile") }
    }

    private func edit(_ change: (inout Profile) -> Void) {
        var p = profile ?? Profile(model: model, bindings: [])
        change(&p)
        profile = p
        saveProfile()
    }

    // MARK: Controller

    private func refreshController() {
        let candidates = GCController.controllers().filter {
            let name = (($0.vendorName ?? "") + " " + $0.productCategory).lowercased()
            return name.contains("joy-con") || name.contains("joycon")
        }
        let chosen = candidates.first { profile == nil || $0.productCategory == profile?.model }
        if let old = controller, chosen === old { return }
        releaseAll()
        controller?.physicalInputProfile.buttons.values.forEach { $0.pressedChangedHandler = nil }
        controller = chosen
        tracker.reset()
        if setup != .none { lastEvent = "Setup cancelled: controller changed" }
        setup = .none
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

    /// Raw HID reader for the top buttons GameController does not expose (R/ZR, L/ZL).
    /// Reads input only, never writes to the device, and opens it non-exclusively.
    private func startHID() {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let matches = [JoyConHID.leftProduct, JoyConHID.rightProduct].map {
            [kIOHIDVendorIDKey: JoyConHID.vendor, kIOHIDProductIDKey: $0] as CFDictionary
        }
        IOHIDManagerSetDeviceMatchingMultiple(manager, matches as CFArray)
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterInputReportCallback(manager, { context, _, sender, _, reportID, report, length in
            guard let context, let sender else { return }
            let clicker = Unmanaged<Clicker>.fromOpaque(context).takeUnretainedValue()
            let device = Unmanaged<IOHIDDevice>.fromOpaque(sender).takeUnretainedValue()
            let product = IOHIDDeviceGetProperty(device, kIOHIDProductIDKey as CFString) as? Int ?? 0
            let bytes = Array(UnsafeBufferPointer(start: report, count: length))
            clicker.hidReport(product: product, reportID: reportID, bytes: bytes)
        }, context)
        // Common modes, so reports keep flowing while the status menu is open (event-tracking mode).
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        // Opening succeeds even without Input Monitoring, but macOS then silently drops every report.
        let opened = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess
        hidReadable = opened && IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted
        hid = manager
    }

    private func hidReport(product: Int, reportID: UInt32, bytes: [UInt8]) {
        guard let controller,
              let buttons = JoyConHID.topButtons(product: product, reportID: reportID, report: bytes) else { return }
        // Only feed the side that matches the Joy-Con HappyCon is using.
        let usingRight = controller.productCategory.contains("(R)")
        guard usingRight == (product == JoyConHID.rightProduct) else { return }
        for (name, pressed) in buttons { receive(name, pressed: pressed) }
    }

    private func receive(_ button: String, pressed: Bool) {
        guard let edge = tracker.update(button, pressed: pressed) else { return }
        if diagnostic { if edge == .pressed { print("Pressed: \(button)") }; return }
        if edge == .released {
            if let held = activeHolds.removeValue(forKey: button) {
                lastEvent = post(held.releaseStrokes) ? "Released \(held.description)" : "Failed to release \(held.description)"
                rebuildMenu()
            }
            return
        }
        switch setup {
        case .none: break
        case .slides(nil):
            setup = .slides(previous: button)
            lastEvent = "Y saved. Now press A."
            rebuildMenu()
            return
        case .slides(let previous?):
            if button == previous {
                lastEvent = "Press a different button for A."
            } else {
                edit { $0.setSlides(previous: previous, next: button) }
                setup = .none
                lastEvent = "Slide setup complete: Y ← / A →"
            }
            rebuildMenu()
            return
        case .bindingButton:
            editBinding(for: button)
            return
        case .editing:
            return
        }
        guard !paused else {
            lastEvent = "Ignored \(button): HappyCon is paused"
            rebuildMenu()
            return
        }
        guard let binding = profile?.binding(for: button) else {
            lastEvent = "Received \(button): no action mapped"
            rebuildMenu()
            return
        }
        if testing {
            lastEvent = "Test: \(binding.summary)"
        } else if !CGPreflightPostEventAccess() {
            lastEvent = "Allow Accessibility to send keys"
        } else if binding.hold {
            if post(binding.shortcut.pressStrokes) {
                activeHolds[button] = binding.shortcut
                lastEvent = "Holding \(binding.shortcut.description)"
            } else {
                lastEvent = "Failed to create keyboard events"
            }
        } else {
            // Posting has no delivery acknowledgement from the destination app.
            lastEvent = post(binding.shortcut.tapStrokes) ? "Posted: \(binding.shortcut.description)" : "Failed to create keyboard events"
        }
        rebuildMenu()
    }

    /// Creates every event first so a failure never leaves a half-pressed shortcut.
    private func post(_ strokes: [KeyStroke]) -> Bool {
        guard let source = CGEventSource(stateID: .privateState) else { return false }
        var events: [CGEvent] = []
        for s in strokes {
            guard let e = CGEvent(keyboardEventSource: source, virtualKey: s.keyCode, keyDown: s.down) else { return false }
            if s.modifierOnly { e.type = .flagsChanged }
            e.flags = CGEventFlags(rawValue: s.flags)
            events.append(e)
        }
        events.forEach { $0.post(tap: .cghidEventTap) }
        return true
    }

    /// Lets go of every held shortcut. Called whenever holding could otherwise get stuck.
    private func releaseAll() {
        for (_, held) in activeHolds { _ = post(held.releaseStrokes) }
        activeHolds.removeAll()
    }

    private func editBinding(for button: String) {
        releaseAll()
        setup = .editing(button: button)
        lastEvent = "Choosing a shortcut for \(button)…"
        rebuildMenu()
        editor.edit(button: button, existing: profile?.binding(for: button)) { [weak self] binding in
            guard let self else { return }
            self.setup = .none
            if let binding {
                self.edit { $0.set(binding) }
                self.lastEvent = "Saved: \(binding.summary)"
            } else {
                self.lastEvent = "Binding cancelled"
            }
            self.rebuildMenu()
        }
    }

    // MARK: Menu

    func menuWillOpen(_ menu: NSMenu) { rebuildMenu() }

    private func rebuildMenu() {
        guard !diagnostic else { return }
        menu.removeAllItems()
        let allowed = CGPreflightPostEventAccess()
        let inputMonitoring = IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted
        let bindings = profile?.bindings ?? []
        let inSetup = setup != .none
        let readiness = paused ? "Paused" : inSetup ? "Setting up" : controller == nil ? "Disconnected" : bindings.isEmpty ? "Setup needed" : testing ? "Test mode" : !allowed ? "Accessibility required" : "Ready"
        add("HappyCon — \(readiness)")
        add("Keyboard permission: \(allowed ? "Allowed" : "Blocked — allow Accessibility")")
        add(controller.map { $0.vendorName ?? $0.productCategory } ?? "Waiting for Joy-Con…")
        switch setup {
        case .slides(nil): add("Press Y on your Joy-Con…")
        case .slides: add("Now press A on your Joy-Con…")
        case .bindingButton: add("Press the Joy-Con button to bind…")
        case .editing(let button): add("Choose the shortcut for \(button) in the window…")
        case .none: break
        }
        add(lastEvent)

        menu.addItem(.separator())
        add(bindings.isEmpty ? "No bindings yet" : "Bindings")
        for binding in bindings {
            let row = NSMenuItem(title: "   " + binding.summary, action: nil, keyEquivalent: "")
            let sub = NSMenu()
            sub.autoenablesItems = false
            let hold = item(for: "Hold while button is pressed", #selector(toggleHold(_:)), button: binding.button, enabled: !inSetup)
            hold.state = binding.hold ? .on : .off
            sub.addItem(hold)
            sub.addItem(item(for: "Change shortcut…", #selector(changeShortcut(_:)), button: binding.button, enabled: !inSetup))
            sub.addItem(item(for: "Remove", #selector(removeBinding(_:)), button: binding.button, enabled: !inSetup))
            row.submenu = sub
            menu.addItem(row)
        }
        let canSetUp = controller != nil
        add(setup == .bindingButton ? "Cancel binding" : "Add binding…", #selector(addBinding), enabled: canSetUp && (!inSetup || setup == .bindingButton))
        let slidesActive: Bool = { if case .slides = setup { return true }; return false }()
        add(slidesActive ? "Cancel slide setup" : "Set up slide clicker (Y ← / A →)…", #selector(setupSlides), enabled: canSetUp && (!inSetup || slidesActive))

        menu.addItem(.separator())
        add(paused ? "Resume" : "Pause", #selector(togglePause))
        add(testing ? "Turn test mode off" : "Test without sending keys", #selector(toggleTest))
        if !allowed { add("Allow Accessibility…", #selector(permission)) }
        if !hidReadable {
            add(inputMonitoring ? "Input Monitoring allowed — quit and reopen to use R/ZR" : "R and ZR need Input Monitoring")
            if !inputMonitoring { add("Allow Input Monitoring…", #selector(requestInputMonitoring)) }
        }
        menu.addItem(.separator())
        add("Quit HappyCon", #selector(quit))

        let title: String
        switch setup {
        case .slides(nil): title = "Press Y…"
        case .slides: title = "Press A…"
        case .bindingButton: title = "Press button…"
        case .editing: title = "Binding…"
        case .none: title = paused ? "Ⅱ HC" : testing ? "HC Test" : !allowed ? "HC ⚠" : !activeHolds.isEmpty ? "◀︎ ● ▶︎" : "◀︎ ▶︎"
        }
        status.button?.title = title
        status.button?.toolTip = lastEvent
    }

    private func add(_ title: String, _ action: Selector? = nil, enabled: Bool = true) {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.isEnabled = enabled && action != nil
        menu.addItem(item)
    }

    private func item(for title: String, _ action: Selector, button: String, enabled: Bool) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.representedObject = button
        item.isEnabled = enabled
        return item
    }

    @objc private func addBinding() {
        if setup == .bindingButton {
            setup = .none
            lastEvent = "Binding cancelled"
        } else {
            releaseAll()
            setup = .bindingButton
            lastEvent = "Press the Joy-Con button you want to bind (e.g. ZR)."
        }
        rebuildMenu()
    }

    @objc private func setupSlides() {
        if case .slides = setup {
            setup = .none
            lastEvent = "Setup cancelled"
        } else {
            releaseAll()
            setup = .slides(previous: nil)
            lastEvent = "Press Y, then A. No keys sent during setup."
        }
        rebuildMenu()
    }

    @objc private func toggleHold(_ sender: NSMenuItem) {
        guard let button = sender.representedObject as? String, var binding = profile?.binding(for: button) else { return }
        releaseAll()
        binding.hold.toggle()
        edit { $0.set(binding) }
        lastEvent = "Updated: \(binding.summary)"
        rebuildMenu()
    }

    @objc private func changeShortcut(_ sender: NSMenuItem) {
        guard let button = sender.representedObject as? String else { return }
        editBinding(for: button)
    }

    @objc private func removeBinding(_ sender: NSMenuItem) {
        guard let button = sender.representedObject as? String else { return }
        releaseAll()
        edit { $0.remove(button: button) }
        lastEvent = "Removed binding for \(button)"
        rebuildMenu()
    }

    @objc private func togglePause() { releaseAll(); paused.toggle(); rebuildMenu() }
    @objc private func toggleTest() { releaseAll(); testing.toggle(); rebuildMenu() }
    @objc private func permission() {
        _ = CGRequestPostEventAccess()
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
    @objc private func requestInputMonitoring() {
        _ = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")!)
    }
    @objc private func quit() { NSApp.terminate(nil) }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = Clicker()
app.delegate = delegate
app.run()
