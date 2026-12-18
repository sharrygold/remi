import AppKit
import Carbon.HIToolbox
import Combine
import ServiceManagement
import SwiftUI

/// The panel: building it, showing and hiding it, and its keyboard handling.
extension AppController {
    /// List keys while the capture bar has the cursor. Returns nil when the key isn't a list key,
    /// true when it was used, false to let it through after leaving the list (typing resumes capture).
    func handleListKey(_ event: NSEvent, flags: NSEvent.ModifierFlags) -> Bool? {
        // The capture bar normally has the cursor, but a list can take focus when it redraws.
        // Text being edited elsewhere (a note, a task title, search) keeps its keys.
        let editingElsewhere = panel.firstResponder is NSTextView && !capture.isFocused
        guard !editingElsewhere, !search.active, panel.isKeyWindow else { return nil }
        let code = Int(event.keyCode)
        if flags.isEmpty, code == kVK_DownArrow { return nav.move(1) }
        guard nav.isActive else { return nil }
        switch (code, flags) {
        case (kVK_UpArrow, []): nav.move(-1)
        case (kVK_Return, []), (kVK_ANSI_KeypadEnter, []): nav.run(.open)
        case (kVK_Space, []): nav.run(.toggle)
        case (kVK_Escape, []): nav.clear()
        case (kVK_LeftArrow, []), (kVK_RightArrow, []): nav.run(.switchList)
        case (kVK_ANSI_O, [.command]): nav.run(.action)
        case (kVK_Delete, [.command]), (kVK_ForwardDelete, []): nav.run(.delete)
        case (kVK_ANSI_P, [.command]): nav.run(.pin)
        case (kVK_ANSI_R, [.command]): nav.run(.rename)
        case (kVK_ANSI_LeftBracket, [.command, .shift]): nav.run(.moveSpace(-1))
        case (kVK_ANSI_RightBracket, [.command, .shift]): nav.run(.moveSpace(1))
        default:
            // Anything else is typing: hand it back to the capture bar.
            nav.clear()
            return false
        }
        return true
    }

    /// Panel-wide keys:
    /// - ⌘Z with the capture field empty undoes the last change to tasks or notes. While typing,
    ///   or inside a note, it undoes the typing instead.
    /// - ⌘Return in the capture field saves a note.
    /// - ⌘N starts a new note.
    /// - ⌘F searches everything, or finds within the open note when its text has the cursor.
    /// - Tab on a pasted link switches between Saved links and Watch later.
    func installPanelKeys() {
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.panel.isKeyWindow else { return event }
            let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
            if self.handleListKey(event, flags: flags) == true { return nil }
            if event.keyCode == UInt16(kVK_Tab), flags.isEmpty, self.capture.isFocused,
               self.capture.toggleLinkList?() == true {
                return nil
            }
            if self.search.active, self.search.isFocused, flags.isEmpty || flags == .function || flags == [.function, .numericPad] {
                switch Int(event.keyCode) {
                case kVK_DownArrow:
                    self.search.selection = min(self.search.selection + 1, max(self.search.resultCount - 1, 0))
                    return nil
                case kVK_UpArrow:
                    self.search.selection = max(self.search.selection - 1, 0)
                    return nil
                default:
                    break
                }
            }
            guard flags == .command else { return event }
            let inNote = (self.panel.firstResponder as? NSTextView)?.isFieldEditor == false
            switch event.keyCode {
            case UInt16(kVK_Return), UInt16(kVK_ANSI_KeypadEnter):
                guard self.capture.isFocused, let submit = self.capture.submitNote else { return event }
                submit()
                return nil
            case UInt16(kVK_ANSI_F):
                // Inside a note, ⌘F finds in the note; everywhere else it searches everything.
                if let editor = NoteEditorController.current, editor.hasFocus(in: self.panel) {
                    editor.showFind()
                    return nil
                }
                if self.search.notesListShowing, !self.search.active {
                    self.search.noteFilterRequests += 1
                } else {
                    self.search.requests += 1
                }
                return nil
            case UInt16(kVK_ANSI_1), UInt16(kVK_ANSI_2), UInt16(kVK_ANSI_3), UInt16(kVK_ANSI_4):
                let order = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4]
                self.nav.switchTab(order.firstIndex(of: Int(event.keyCode)) ?? 0)
                return nil
            case UInt16(kVK_ANSI_LeftBracket), UInt16(kVK_ANSI_RightBracket):
                guard !(self.panel.firstResponder is NoteTextView) else { return event }
                self.nav.switchSpace(event.keyCode == UInt16(kVK_ANSI_LeftBracket) ? -1 : 1)
                return nil
            case UInt16(kVK_ANSI_Comma):
                self.openSettings()
                return nil
            case UInt16(kVK_ANSI_N):
                self.presentation.newNoteRequests += 1
                return nil
            case UInt16(kVK_ANSI_Z):
                guard !inNote, self.capture.text.isEmpty, self.store.canUndo else { return event }
                self.store.undo()
                return nil
            default:
                return event
            }
        }
    }

    func buildPanel() {
        let rect = NSRect(origin: .zero, size: Tokens.Size.panel)
        panel = PanelWindow(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel, .resizable], backing: .buffered, defer: false)
        panel.contentMinSize = Tokens.Size.panelMin
        panel.contentMaxSize = Tokens.Size.panelMax
        if let saved = UserDefaults.standard.string(forKey: Self.panelSizeKey) {
            let size = NSSizeFromString(saved)
            if size.width >= Tokens.Size.panelMin.width, size.height >= Tokens.Size.panelMin.height { panel.setContentSize(size) }
        }
        NotificationCenter.default.addObserver(forName: NSWindow.didEndLiveResizeNotification, object: panel, queue: .main) { [weak self] _ in
            self?.rememberPanelSize()
        }
        presentation.onResizeEnd = { [weak self] in self?.rememberPanelSize() }
        installPanelFollowing()
        configure(panel)
        panel.keepsFieldFocus = { [weak self] in (self?.capture.isFocused ?? false) || (self?.search.isFocused ?? false) }
        // Esc steps back one layer at a time: the clipboard chip, then search, then the panel.
        panel.onCancel = { [weak self] in
            if let editor = NoteEditorController.current, editor.textView.window != nil, editor.isFindBarVisible {
                editor.hideFind()
                return
            }
            guard let self, self.capture.dismissClipboardOffer?() != true else { return }
            if self.search.active {
                self.search.active = false
                self.search.query = ""
                return
            }
            self.hidePanel()
        }
        // On macOS 27 the system shadow follows the rounded glass cleanly (it drew square corners in the
        // Phase 1 build). It is recomputed once the panel has finished growing and after a resize.
        panel.hasShadow = true
        let hosting = FirstMouseHostingView(rootView: PanelView(density: options.density, presentation: presentation, capture: capture, store: store,
                                                                                search: search, nav: nav, tab: options.tab))
        // The window decides the size, so the edges can be dragged.
        hosting.sizingOptions = []
        let container = PanelContainerView(content: hosting)
        container.onResizeEnd = { [weak self] in self?.rememberPanelSize() }
        panel.contentView = container
        // Lays the panel out once while invisible, so the first real open is as quick as later ones.
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        panel.displayIfNeeded()
        panel.orderOut(nil)
        panel.alphaValue = 1
    }

    func rememberPanelSize() {
        UserDefaults.standard.set(NSStringFromSize(panel.frame.size), forKey: Self.panelSizeKey)
        panel.invalidateShadow()
    }

    /// The panel counts as open only if it can actually be seen. If it ever ends up "open" but invisible,
    /// a click on the companion opens it again rather than closing something nobody can see.
    var panelIsShowing: Bool {
        presentation.presented && panel.isVisible && panel.alphaValue > 0.5
    }

    func togglePanel() {
        panelIsShowing ? hidePanel() : showPanel()
    }

    func hidePanel() {
        lastActivity = Date()
        store.save()
        presentation.presented = false
        surface.setPanelOpen(false)
        companionFollowsPanel(open: false)
        presentation.pinned = false
        // The glass, the list card and the shadow all leave together: the window fades as one
        // while the mask shrinks back into the widget.
        panel.hasShadow = false
        detachCompanion()
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = Tokens.Motion.panelCloseSeconds
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            // Reopened while fading: showPanel has already taken the window back.
            guard let self, !self.presentation.presented else { return }
            self.panel.orderOut(nil)
            self.presentation.shown = false
        })
        if let monitor = outsideClickMonitor {
            NSEvent.removeMonitor(monitor)
            outsideClickMonitor = nil
        }
    }

    /// From Settings: shows the panel without taking the keyboard, at the new size, beside the companion.
    func setPanelSize(_ wanted: CGSize) {
        let room = screen(for: handle.frame).visibleFrame.insetBy(dx: Tokens.Size.handleGap, dy: Tokens.Size.handleGap)
        let size = CGSize(width: min(max(wanted.width, Tokens.Size.panelMin.width), Tokens.Size.panelMax.width, room.width),
                          height: min(max(wanted.height, Tokens.Size.panelMin.height), Tokens.Size.panelMax.height, room.height))
        if !panelIsShowing { showPanel(focus: false) }
        detachCompanion()
        let frame = panelFrame(beside: handle.frame, size: size)
        movingPanel { panel.setFrame(frame, display: true) }
        presentation.anchor = panelAnchor(for: handle.frame, panelFrame: frame)
        attachCompanion()
        rememberPanelSize()
    }

    func showPanel(focus: Bool = true) {
        metadata.fetchMissing()
        // Missed repeating tasks move to their next date rather than piling up as overdue.
        store.rollForwardRepeating()
        perched?.setTucked(false)
        perched?.setDozing(false)
        surface.setPanelOpen(true)
        if !isScratchSession, claimDay("lastStretchDay") { perched?.playMorningStretch() }
        lastActivity = Date()
        // With "Panel hugs the edge", the bird slides into the edge as the panel opens beside it.
        if hugsEdge { perched?.setDepth(.hidden) }
        placePanel(beside: handle.frame)
        // --no-focus shows the panel without taking the keyboard, for screenshots while the user works.
        if !focus || CommandLine.arguments.contains("--no-focus") { panel.orderFrontRegardless() } else { panel.makeKeyAndOrderFront(nil) }
        // A new animation replaces a close that is still fading; setting alphaValue alone could be
        // overtaken by it, leaving an open panel nobody can see.
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            panel.animator().alphaValue = 1
        }
        panel.alphaValue = 1
        presentation.shown = true
        presentation.presented = true
        companionFollowsPanel(open: true)
        // Linked once the panel has finished appearing; see attachCompanion.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.attachCompanion() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self, self.presentation.presented else { return }
            self.panel.hasShadow = true
            self.panel.invalidateShadow()
        }
        // Global monitors only see clicks in other apps, so the handle can still toggle the panel.
        outsideClickMonitor = outsideClickMonitor ?? NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard self?.presentation.pinned == false else { return }
            self?.hidePanel()
        }
    }

    /// The display a window is on, falling back to the one under its centre, then the main display.
    func screen(for frame: NSRect) -> NSScreen {
        let centre = NSPoint(x: frame.midX, y: frame.midY)
        return NSScreen.screens.first { $0.frame.contains(centre) }
            ?? NSScreen.screens.max { $0.frame.intersection(frame).width * $0.frame.intersection(frame).height
                                     < $1.frame.intersection(frame).width * $1.frame.intersection(frame).height }
            ?? NSScreen.screens[0]
    }

    /// Where the panel goes for a companion at `anchor`: beside it, on the side with more room, kept on screen.
    func panelFrame(beside anchor: NSRect, size: NSSize? = nil) -> NSRect {
        let size = size ?? panel.frame.size
        let visible = screen(for: anchor).visibleFrame
        // Tucked into the edge, the bird takes no room and the panel sits against the edge.
        let anchor = visibleCompanionFrame(anchor)
        let gap = Tokens.Size.handleGap
        let bounds = visible.insetBy(dx: gap, dy: gap)
        let x = anchor.midX > visible.midX ? anchor.minX - size.width - gap : anchor.maxX + gap
        let y = anchor.midY - size.height / 2
        return NSRect(x: min(max(x, bounds.minX), bounds.maxX - size.width),
                      y: min(max(y, bounds.minY), bounds.maxY - size.height),
                      width: size.width, height: size.height)
    }

    /// Where the panel grows from, as a point inside it, so the opening and the resize handle follow the companion.
    func panelAnchor(for anchor: NSRect, panelFrame frame: NSRect) -> UnitPoint {
        UnitPoint(x: min(max((anchor.midX - frame.minX) / frame.width, 0), 1),
                  y: min(max(1 - (anchor.midY - frame.minY) / frame.height, 0), 1))
    }

    func placePanel(beside anchor: NSRect) {
        let frame = panelFrame(beside: anchor)
        movingPanel { panel.setFrame(frame, display: true) }
        presentation.anchor = panelAnchor(for: anchor, panelFrame: frame)
    }
}
