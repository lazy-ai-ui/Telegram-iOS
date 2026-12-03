import Foundation
import UIKit
import AsyncDisplayKit
import Display
import SwiftSignalKit
import TelegramPresentationData

/// Hosts the teleprompter island in the global overlay, above the round video recorder.
final class ChatTeleprompterIslandController: ViewController, StandalonePresentableController {
    private final class Node: ASDisplayNode {
        let islandNode: ChatTeleprompterIslandNode

        init(islandNode: ChatTeleprompterIslandNode) {
            self.islandNode = islandNode

            super.init()

            self.addSubnode(islandNode)
        }

        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            return self.islandNode.hitTest(self.view.convert(point, to: self.islandNode.view), with: event)
        }
    }

    private let _ready = Promise<Bool>()
    override var ready: Promise<Bool> {
        return self._ready
    }

    private let islandNode: ChatTeleprompterIslandNode
    private var isDismissed: Bool = false
    private var isCollapsed: Bool = false

    /// The user closed the prompter; the recording goes on.
    var closed: (() -> Void)?

    init(text: String, strings: PresentationStrings) {
        self.islandNode = ChatTeleprompterIslandNode(text: text, strings: strings)

        super.init(navigationBarPresentationData: nil)

        self.statusBar.statusBarStyle = .Ignore
        self.supportedOrientations = ViewControllerSupportedOrientations(regularSize: .all, compactSize: .portrait)

        self.islandNode.closePressed = { [weak self] in
            guard let self else {
                return
            }
            self.closed?()
            self.dismissAnimated()
        }
    }

    required init(coder aDecoder: NSCoder) {
        preconditionFailure()
    }

    override func loadDisplayNode() {
        self.displayNode = Node(islandNode: self.islandNode)

        self.displayNodeDidLoad()

        self._ready.set(.single(true))
    }

    override func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)

        transition.updateFrame(node: self.islandNode, frame: CGRect(origin: CGPoint(), size: layout.size))
        self.islandNode.updateLayout(layout: layout, transition: transition)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)

        self.updateIsland()
    }

    /// Returns the surface into the island without removing the controller, or brings it back.
    func setIsCollapsed(_ isCollapsed: Bool) {
        self.isCollapsed = isCollapsed
        self.updateIsland()
    }

    private func updateIsland() {
        if self.isDismissed {
            return
        }
        if self.isCollapsed {
            self.islandNode.collapse(completion: { [weak self] in
                self?.restoreStatusBar()
            })
        } else {
            if self.islandNode.coversStatusBar {
                self.statusBar.updateStatusBarStyle(.Hide, animated: true)
            }
            self.islandNode.expand()
        }
    }

    /// Returns the surface into the island and removes the controller.
    func dismissAnimated() {
        if self.isDismissed {
            return
        }
        self.isDismissed = true
        self.islandNode.collapse(completion: { [weak self] in
            self?.restoreStatusBar()
            self?.presentingViewController?.dismiss(animated: false, completion: nil)
        })
    }

    /// Once the surface has returned into the island: a status bar change relays out every container of the navigation
    /// controller, which at the start of the collapse cost its first frame (measured: 37ms, at every close).
    private func restoreStatusBar() {
        self.statusBar.updateStatusBarStyle(.Ignore, animated: true)
    }
}
