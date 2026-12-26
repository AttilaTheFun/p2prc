import ConvoApp
import SwiftUI
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// An incoming call, over whatever is open: a window of its own rather than
/// an alert of the chat's, which can't open under a sheet or another alert,
/// nor (on the Mac) with its window minimised, closed or behind other apps.
/// The host says it does this (`ringsOverEverything`), so the shared UI
/// leaves the ringing to it. Follows the client, as VideoCallPresenter does.
@MainActor
final class IncomingCallPresenter {
    static let shared = IncomingCallPresenter()

    private var shown: Shown?
    private struct Shown: Equatable { let contactID: String; let endsCurrent: Bool }
    #if canImport(AppKit)
    private(set) var window: NSPanel?
    #else
    private var window: UIWindow?
    #endif

    func install() {
        Client.shared.observe { [weak self] in MainActor.assumeIsolated { self?.reconcile() } }
    }

    private func reconcile() {
        let incoming = Client.shared.incomingCall
        // Shown again when the call it would end is over: Accept alone.
        let now = incoming.map { Shown(contactID: $0.conversation.contactID, endsCurrent: $0.endsCurrent) }
        guard now != shown else { return }
        if shown != nil { dismiss() }
        shown = now
        if let incoming {
            show(incoming.conversation, name: Client.shared.displayName(for: incoming.conversation.contactID),
                 accept: incoming.endsCurrent ? "End & Accept" : "Accept")
        }
    }

    #if canImport(AppKit)
    private func show(_ convo: Conversation, name: String, accept acceptTitle: String) {
        let panel = NSPanel(contentRect: .zero, styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.title = "Incoming Call"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isReleasedWhenClosed = false
        panel.isMovableByWindowBackground = true
        // Over the app's sheets, alerts and menus, and over other apps, in
        // whichever Space is in front.
        panel.level = .popUpMenu
        panel.hidesOnDeactivate = false
        // Never the keyboard's: a Return typed elsewhere can't accept a call.
        panel.becomesKeyOnlyIfNeeded = true
        panel.worksWhenModal = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let content = NSHostingView(rootView: IncomingCallPanel(
            name: name, video: convo.callVideo, acceptTitle: acceptTitle,
            accept: { [weak self] in Client.shared.acceptCall(in: convo); self?.bringAppForward() },
            decline: { Client.shared.declineCall(in: convo) }
        ))
        // Its title bar is only there to round the window: no room kept for it.
        content.safeAreaRegions = []
        panel.contentView = content
        panel.setContentSize(content.fittingSize)
        if let screen = NSScreen.main?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: screen.midX - panel.frame.width / 2, y: screen.maxY - panel.frame.height - 60))
        }
        // A hidden app's windows are hidden with it.
        if NSApp.isHidden { NSApp.unhideWithoutActivation() }
        panel.orderFrontRegardless()
        window = panel
    }

    /// The call's controls are in the chat: its window again if it was
    /// minimised, or made anew (as a click on the Dock icon does) if closed.
    private func bringAppForward() {
        let chat = NSApp.windows.filter { !($0 is NSPanel) && $0.canBecomeMain }
        if let minimised = chat.first(where: \.isMiniaturized) {
            minimised.deminiaturize(nil)
        } else if !chat.contains(where: \.isVisible) {
            NSWorkspace.shared.open(Bundle.main.bundleURL)
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    private func dismiss() {
        window?.close()
        window = nil
    }
    #else
    private func show(_ convo: Conversation, name: String, accept acceptTitle: String) {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first else { return }
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        window.backgroundColor = .clear
        let root = UIViewController()
        window.rootViewController = root
        // Shown, not key: the chat's window stays the one others present from.
        window.isHidden = false
        self.window = window
        let alert = UIAlertController(title: "Incoming Call", message: name, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Decline", style: .cancel) { _ in Client.shared.declineCall(in: convo) })
        let accept = UIAlertAction(title: acceptTitle, style: .default) { _ in Client.shared.acceptCall(in: convo) }
        alert.addAction(accept)
        alert.preferredAction = accept
        root.present(alert, animated: true)
    }

    private func dismiss() {
        window?.isHidden = true
        window = nil
    }
    #endif
}

#if canImport(AppKit)
/// What the alert said, in the Mac's floating window.
private struct IncomingCallPanel: View {
    let name: String
    let video: Bool
    let acceptTitle: String
    let accept: () -> Void
    let decline: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: video ? "video.fill" : "phone.fill").font(.title2).foregroundColor(.secondary)
            VStack(spacing: 2) {
                Text("Incoming Call").font(.headline)
                Text(name).foregroundColor(.secondary).lineLimit(1)
            }
            HStack(spacing: 12) {
                Button("Decline", role: .cancel, action: decline)
                Button(acceptTitle, action: accept).buttonStyle(.borderedProminent)
            }
            .controlSize(.large)
        }
        .padding(20)
        .frame(width: 280)
    }
}
#endif
