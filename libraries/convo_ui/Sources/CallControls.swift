import MessagesUI
import ConvoApp
import ConvoMLS
import SwiftUI
import Isomer

// MARK: - Calls
//
// The call lives in the contact's details, as Messages keeps FaceTime
// there: a row of round buttons under the name. A phone, with no details
// pane beside the chat, gets the same choices from a menu in the bar.

/// The details pane's row: audio and video to start; red to leave a call
/// we are in.
struct CallButtons: View {
    var client: Client
    let convo: Conversation

    var body: some View {
        HStack(spacing: 16) {
            switch convo.callState {
            case .none:
                round("Audio", "phone") { client.startCall(in: convo, video: false) }
                    .disabled(!convo.connected)
                round("Video", "video") { client.startCall(in: convo, video: true) }
                    .disabled(!convo.connected)
            case .outgoingRinging, .incomingRinging, .connecting, .active:
                round("End", "phone.down", role: .destructive) { client.hangUp(in: convo) }
                    .tint(Palette.danger)
            }
        }
    }

    private func round(_ title: String, _ symbol: String, role: ButtonRole? = nil,
                       action: @escaping () -> Void) -> some View {
        Button(title, systemImage: symbol, role: role, action: action)
            .labelStyle(.iconOnly)
            .secondaryButton()
            .buttonBorderShape(.circle)
            .controlSize(.large)
    }
}

/// The phone's bar item: a menu of the same choices while there is no
/// call, the one button that matters while there is.
struct CallMenu: View {
    var client: Client
    let convo: Conversation

    var body: some View {
        switch convo.callState {
        case .none:
            Menu {
                Button("Audio Call", systemImage: "phone") { client.startCall(in: convo, video: false) }
                Button("Video Call", systemImage: "video") { client.startCall(in: convo, video: true) }
            } label: {
                Label("Call", systemImage: "phone")
            }
            .disabled(!convo.connected)
        case .outgoingRinging, .incomingRinging, .connecting, .active:
            // Red by its label's own colour: a bar on the web and Android takes
            // that, not a tint. Not phone.down.fill, which Isomer draws only
            // in part (isomer#742).
            Button(role: .destructive) { client.hangUp(in: convo) } label: {
                Label("End Call", systemImage: "phone.down").foregroundStyle(Palette.danger)
            }
        }
    }
}

extension View {
    /// Ringing out: "Calling…" with Cancel. Ringing in: Accept or Decline.
    /// During another call, accepting ends that one, as FaceTime has it.
    ///
    /// For whichever conversation the call is in, not the one on screen: a
    /// call rings over any page. An alert can't open under a sheet, so each
    /// sheet has these too, and only what is in front (`inFront`) shows them.
    /// The Apple hosts ring by themselves, over everything.
    func callAlerts(client: Client, inFront: Bool = true) -> some View {
        let incoming = inFront && !client.capabilities.ringsOverEverything ? client.incomingCall : nil
        let ringing = incoming?.conversation
        // One alert at a time: a call that comes in while one is placed is asked about first.
        let calling = inFront && incoming == nil && client.currentCall?.callState == .outgoingRinging ? client.currentCall : nil
        let name = (ringing ?? calling).map { client.displayName(for: $0.contactID) } ?? ""
        return self
            .alert("Calling…", isPresented: Binding(
                get: { calling != nil },
                set: { _ in }
            )) {
                Button("Cancel", role: .cancel) { if let calling { client.hangUp(in: calling) } }
            } message: {
                Text(name)
            }
            .alert("Incoming Call", isPresented: Binding(
                get: { ringing != nil },
                set: { _ in }
            )) {
                Button(incoming?.endsCurrent == true ? "End & Accept" : "Accept") { if let ringing { client.acceptCall(in: ringing) } }
                Button("Decline", role: .cancel) { if let ringing { client.declineCall(in: ringing) } }
            } message: {
                Text(name)
            }
    }
}
