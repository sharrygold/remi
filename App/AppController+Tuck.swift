import AppKit
import Carbon.HIToolbox

/// While the panel is open, the perched bird can tuck all the way into the edge so the panel sits
/// against it, giving the app beside it the bird's width. Three ways in: drag the bird toward the
/// edge, the panel's tuck button, or the right-click menu and ⌃⌥T. The button and the shortcut
/// bring it back, and so does a click on its head when the pointer at the edge draws it out.
/// Closing the panel always puts the bird back on its perch.
extension AppController {
    static let tuckCombo = HotKeyCombo(keyCode: kVK_ANSI_T, modifiers: controlKey | optionKey, display: "⌃⌥T")
    /// Long enough to read as one movement with the bird's slide, short enough not to wait for.
    static let tuckSeconds: TimeInterval = 0.45

    var isBirdTucked: Bool { perched?.depth == .hidden }

    /// The part of the companion's window the bird still uses, for the panel to sit beside.
    /// Tucked, that's nothing: a sliver at the very edge.
    func visibleCompanionFrame(_ frame: NSRect) -> NSRect {
        guard isBirdTucked else { return frame }
        let onRight = frame.midX > screen(for: frame).visibleFrame.midX
        return NSRect(x: onRight ? frame.maxX : frame.minX, y: frame.minY, width: 0, height: frame.height)
    }

    /// The tuck is offered while the panel is open, and undone when it closes.
    func companionFollowsPanel(open: Bool) {
        let canTuck = open && perched != nil
        if !open { perched?.setDepth(.out) }
        presentation.canTuckBird = canTuck
        presentation.birdTucked = canTuck && isBirdTucked
        if canTuck { registerTuckHotKey() } else { tuckHotKey?.unregister() }
        updateMouseCatching()
    }

    /// Linked to the open panel and sitting on its spot on the edge, with no drag or settle to come.
    var companionAtRest: Bool {
        guard handle.parent === panel, !watchingPanelDrop, !settling else { return false }
        let visible = screen(for: handle.frame).visibleFrame
        let home = WidgetPlacement.nearest(to: handle.frame, prototype: companion.style, on: visible).frame(for: companion.style, on: visible)
        return abs(home.minX - handle.frame.minX) < 1 && abs(home.minY - handle.frame.minY) < 1
    }

    /// Settings > Companion > Panel hugs the edge: the panel opens with the bird already tucked.
    var hugsEdge: Bool { UserDefaults.standard.bool(forKey: SettingsKey.panelHugsEdge) }

    /// Turning the setting on or off with the panel open tucks or brings back the bird straight away.
    /// Only on a real change, so a manual tuck isn't undone by some other preference being saved.
    func applyHugSetting(_ now: Bool? = nil) {
        let now = now ?? hugsEdge
        guard now != lastHugSetting else { return }
        lastHugSetting = now
        if presentation.presented { setBirdTucked(now) }
    }

    func toggleBirdTuck() { setBirdTucked(!isBirdTucked) }

    func setBirdTucked(_ tucked: Bool, retries: Int = 30) {
        guard let perched, presentation.presented, tucked != isBirdTucked, carryOffset == nil else { return }
        // While the bird is still on its way somewhere (opening, settling after a drag, or the last
        // tuck), interrupting would strand it off the edge, so wait for it to land.
        if !companionAtRest, retries > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in self?.setBirdTucked(tucked, retries: retries - 1) }
            return
        }
        lastActivity = Date()
        stopGlide()
        settleToken += 1
        perched.setDepth(tucked ? .hidden : .out)
        presentation.birdTucked = tucked
        detachCompanion()
        let target = panelFrame(beside: handle.frame)
        let finish = { [weak self] in
            guard let self else { return }
            self.settling = false
            self.presentation.anchor = self.panelAnchor(for: self.visibleCompanionFrame(self.handle.frame), panelFrame: target)
            self.attachCompanion()
            self.updateMouseCatching()
        }
        settling = true
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            movingPanel { panel.setFrame(target, display: true) }
            finish()
        } else {
            glide([(panel, target)], seconds: Self.tuckSeconds, curve: Self.smootherStep, completion: finish)
        }
    }

    func registerTuckHotKey() {
        guard !CommandLine.arguments.contains("--no-focus") else { return }
        let key = tuckHotKey ?? HotKey { [weak self] in DispatchQueue.main.async { self?.toggleBirdTuck() } }
        tuckHotKey = key
        if !key.register(Self.tuckCombo) { NSLog("Tuck shortcut \(Self.tuckCombo.display) could not be registered") }
    }

    /// Called when a drag on the bird starts. Toward the edge with the panel open, it tucks the
    /// bird instead of carrying it; on the head drawn out of the edge, it brings the bird back.
    func tucksOnDrag(dx: CGFloat, dy: CGFloat) -> Bool {
        guard let perched, presentation.presented else { return false }
        if perched.depth == .hidden {
            setBirdTucked(false)
            return true
        }
        guard abs(dx) > abs(dy), onLeftEdge ? dx < 0 : dx > 0 else { return false }
        setBirdTucked(true)
        return true
    }

    /// With the bird tucked, the pointer at the edge where it went draws its head out.
    func updateEdgePeek(_ point: NSPoint) {
        guard let perched, perched.depth == .hidden else { return }
        let frame = handle.frame
        let atEdge = onLeftEdge ? point.x <= frame.minX + 4 : point.x >= frame.maxX - 4
        let near = atEdge && point.y >= frame.minY && point.y <= frame.maxY
        // Once out, the head stays while the pointer is over it, so it can be clicked.
        let overHead = perched.isEdgePeeking && frame.contains(point)
            && perched.isHit(CGPoint(x: point.x - frame.minX, y: frame.maxY - point.y))
        perched.setEdgePeeking(near || overHead)
    }

    @objc func toggleBirdTuckFromMenu() { toggleBirdTuck() }

    /// Run with --demo-data --no-focus --edge-tuck-selftest (or =slow to pause 3 s for screenshots
    /// at each step). Drives the tuck from code; never touches the real mouse or keyboard.
    func runEdgeTuckSelfTest(pause: TimeInterval) {
        func f(_ r: NSRect) -> String { "(\(Int(r.minX)),\(Int(r.minY)) \(Int(r.width))x\(Int(r.height)))" }
        func edge() -> String {
            let visible = screen(for: handle.frame).visibleFrame
            return onLeftEdge ? "panel-to-edge=\(Int(panel.frame.minX - visible.minX)) bird-to-edge=\(Int(handle.frame.minX - visible.minX))"
                : "panel-to-edge=\(Int(visible.maxX - panel.frame.maxX)) bird-to-edge=\(Int(visible.maxX - handle.frame.maxX))"
        }
        func state(_ name: String) {
            let centre = CGPoint(x: handle.frame.width / 2, y: handle.frame.height / 2)
            print("\(name.padding(toLength: 9, withPad: " ", startingAt: 0)) bird=\(f(handle.frame)) panel=\(f(panel.frame)) \(edge()) "
                  + "slide=\(Int(perched?.slideReadout ?? -1)) depth=\(perched.map { "\($0.depth)" } ?? "-") child=\(handle.parent === panel) "
                  + "hitCentre=\(perched?.isHit(centre) ?? false) button=\(presentation.canTuckBird)/\(presentation.birdTucked)")
        }
        var steps: [(TimeInterval, () -> Void)] = []
        // Run with `-panelHugsEdge YES` too (a launch argument, so the saved setting is untouched)
        // to check the panel opens hugging the edge, stays so after bringing the bird back and
        // reopening, and lets go when the switch is turned off with the panel open (simulated, nothing is saved).
        if hugsEdge {
            steps.append((1.0, { [self] in showPanel(focus: false); presentation.pinned = true }))
            steps.append((0.9 + pause, { [self] in state("hug-open"); toggleBirdTuck() }))
            steps.append((0.9, { [self] in state("brought"); hidePanel() }))
            steps.append((1.0, { [self] in state("closed"); showPanel(focus: false); presentation.pinned = true }))
            // As if the switch were turned off in Settings while the panel is open.
            steps.append((0.9, { [self] in state("reopened"); applyHugSetting(false) }))
            steps.append((0.9, { state("set-off") }))
            var delay: TimeInterval = 0
            for (wait, work) in steps {
                delay += wait
                DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + delay + 0.3) { NSApp.terminate(nil) }
            return
        }
        steps.append((1.0, { [self] in showPanel(focus: false); presentation.pinned = true }))
        steps.append((0.9, { [self] in state("open"); setBirdTucked(true) }))
        steps.append((0.9 + pause, { [self] in
            state("tucked")
            // The pointer reaches the edge beside where the bird went.
            let frame = handle.frame
            updateEdgePeek(NSPoint(x: onLeftEdge ? frame.minX + 1 : frame.maxX - 1, y: frame.midY))
        }))
        steps.append((0.7 + pause, { [self] in
            state("peeking")
            updateEdgePeek(NSPoint(x: handle.frame.midX + (onLeftEdge ? 300 : -300), y: handle.frame.midY))
        }))
        steps.append((0.7, { [self] in
            state("away")
            // The user drags the panel up by 80; the bird comes along tucked.
            panel.setFrameOrigin(NSPoint(x: panel.frame.minX - 60, y: panel.frame.minY + 80))
        }))
        // Untucked straight after the drop, while the bird is still settling: it should wait, then land on the edge.
        steps.append((0.4, { [self] in state("dropped"); toggleBirdTuck() }))
        steps.append((3.2 + pause, { [self] in state("untucked"); setBirdTucked(true) }))
        steps.append((0.9, { [self] in state("retucked"); hidePanel() }))
        steps.append((1.0, { [self] in state("closed"); showPanel(focus: false) }))
        steps.append((0.9, { state("reopened") }))
        var delay: TimeInterval = 0
        for (wait, work) in steps {
            delay += wait
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay + 0.3) { NSApp.terminate(nil) }
    }
}
