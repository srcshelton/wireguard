// SPDX-License-Identifier: MIT
import UIKit

// Stand-ins for the parser and translations keep the scanner's UIKit prompt
// testable on a simulator without a camera, app bundle or saved profiles.
final class TunnelConfiguration {
    var name: String?

    init(fromWgQuickConfig _: String, called name: String) throws {
        self.name = name
    }
}

func tr(_ key: String) -> String { key }

private final class Scanner: QRScanViewController {
    var prompt: UIAlertController?

    override func present(_ viewControllerToPresent: UIViewController, animated: Bool, completion: (() -> Void)? = nil) {
        prompt = viewControllerToPresent as? UIAlertController
        completion?()
    }
}

@main
private struct ScanNameTests {
    @MainActor static func main() {
        let scanner = Scanner()
        scanner.scanDidComplete(withCode: "accepted configuration")
        guard let prompt = scanner.prompt, let field = prompt.textFields?.first,
              let save = prompt.actions.first(where: { $0.style == .default }), !save.isEnabled else {
            fatalError("Expected a name prompt with Save initially disabled")
        }
        for (name, allowed) in [(" ", false), ("Example", true), ("", false), (" Home ", true)] {
            field.text = name
            field.sendActions(for: .editingChanged)
            precondition(save.isEnabled == allowed, "Save must follow the trimmed profile name")
        }
        print("Scanned profile name validation passed")
    }
}
