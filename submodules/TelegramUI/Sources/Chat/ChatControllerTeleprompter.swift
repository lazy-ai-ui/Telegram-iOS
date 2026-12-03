import Foundation
import UIKit
import Display
import TelegramCore
import AccountContext
import ChatPresentationInterfaceState
import TelegramPresentationData

/// A round video recorded with the teleprompter: the composer's text while it is the script, not a draft.
final class ChatTeleprompterSession {
    private enum State {
        /// Asked for; the recorder may still not start (permissions, a call, disk space), so the composer keeps the text.
        case pending
        case recording
        case sent
    }

    let inputState: ChatTextInputState
    let text: String

    private let hapticFeedback = HapticFeedback()
    private var state: State = .pending
    private var islandController: ChatTeleprompterIslandController?

    var isPending: Bool {
        return self.state == .pending
    }

    /// The script has left the composer and returns there unless it is sent.
    var holdsInput: Bool {
        return self.state == .recording
    }

    init(inputState: ChatTextInputState) {
        self.inputState = inputState
        self.text = inputState.inputText.string
        self.hapticFeedback.impact(.medium)
    }

    deinit {
        self.islandController?.dismissAnimated()
    }

    func recordingStarted() {
        self.state = .recording
    }

    func sent() {
        self.state = .sent
        self.dismissIsland()
    }

    func presentIsland(strings: PresentationStrings, present: (ViewController) -> Void) {
        let islandController = ChatTeleprompterIslandController(text: self.text, strings: strings)
        islandController.closed = { [weak self] in
            self?.islandController = nil
        }
        self.islandController = islandController
        present(islandController)
    }

    /// Recording paused or continued: the island returns later at the same place in the script.
    func setIsPaused(_ isPaused: Bool) {
        self.islandController?.setIsCollapsed(isPaused)
    }

    func dismissIsland() {
        self.islandController?.dismissAnimated()
        self.islandController = nil
    }
}

extension ChatControllerImpl {
    var canStartVideoPrompter: Bool {
        let state = self.presentationInterfaceState
        if self.audioRecorderValue != nil || self.videoRecorderValue != nil || state.interfaceState.mediaDraftState != nil {
            return false
        }
        if state.interfaceState.editMessage != nil || state.interfaceState.forwardMessageIds != nil {
            return false
        }
        if case .scheduledMessages = state.subject {
            return false
        }
        if !state.voiceMessagesAvailable || state.interfaceState.composeInputState.content.isEmptyWhitespaceTrimmed {
            return false
        }
        if let channel = state.renderedPeer?.peer as? TelegramChannel, channel.hasBannedPermission(.banSendInstantVideos) != nil {
            return false
        }
        if let group = state.renderedPeer?.peer as? TelegramGroup, group.hasBannedPermission(.banSendInstantVideos) {
            return false
        }
        return true
    }

    func startVideoPrompter() {
        guard self.canStartVideoPrompter else {
            return
        }
        self.teleprompterSession = ChatTeleprompterSession(inputState: self.presentationInterfaceState.interfaceState.composeInputState)
        self.interfaceInteraction?.beginMediaRecording(true)
    }

    /// The recorder is about to start, every check passed: the script leaves the composer and recording starts locked.
    func prepareTeleprompterRecording() {
        guard let session = self.teleprompterSession, session.isPending else {
            return
        }
        guard session.inputState.content == self.presentationInterfaceState.interfaceState.composeInputState.content else {
            // An earlier attempt that never started, and the text has changed since: an ordinary recording.
            self.teleprompterSession = nil
            return
        }
        session.recordingStarted()
        self.lockMediaRecordingRequestId = self.beginMediaRecordingRequestId

        // The round preview needs the room the keyboard takes.
        self.chatDisplayNode.dismissInput()
        self.updateChatPresentationInterfaceState(transition: .immediate, interactive: true, {
            $0.updatedInterfaceState { $0.withUpdatedComposeInputState(ChatTextInputState()) }
        })
        // The recorder takes the input panel's frame once, right after this: lay the emptied panel out now, so the
        // recorder's controls are placed for the one-line panel of an ordinary recording, not for the script.
        self.requestLayout(transition: .immediate)
    }

    /// How far down the expanded island covers the screen during a teleprompter recording, with spacing; 0 without one.
    var teleprompterTopInset: CGFloat {
        guard let session = self.teleprompterSession, session.holdsInput, let layout = self.validLayout else {
            return 0.0
        }
        return ChatTeleprompterIslandGeometry(layout: layout).expandedFrame.maxY + 8.0
    }

    func presentTeleprompterIsland() {
        guard let session = self.teleprompterSession, session.holdsInput else {
            return
        }
        session.presentIsland(strings: self.presentationData.strings, present: { [weak self] controller in
            self?.presentInGlobalOverlay(controller)
        })
    }

    /// The recorder is gone: a script that was not sent returns to the composer.
    func finishTeleprompterRecording() {
        guard let session = self.teleprompterSession, !session.isPending else {
            return
        }
        self.teleprompterSession = nil
        session.dismissIsland()

        if session.holdsInput && self.presentationInterfaceState.interfaceState.composeInputState.isEmpty {
            self.updateChatPresentationInterfaceState(animated: true, interactive: true, {
                $0.updatedInterfaceState { $0.withUpdatedComposeInputState(session.inputState) }
            })
        }
        self.saveInterfaceState(includeScrollState: false)
    }
}
