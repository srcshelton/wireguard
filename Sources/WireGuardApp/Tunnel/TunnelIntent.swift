// SPDX-License-Identifier: MIT
import AppIntents
import Foundation

#if !WG_PREVIEW && !targetEnvironment(simulator)
@available(iOS 16, macOS 13, *)
struct SetTunnelState: AppIntent {
    static let title: LocalizedStringResource = "Set Tunnel Activity"
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    @Parameter(title: "Tunnel name") var name: String
    @Parameter(title: "Activate") var active: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Set \(\.$name) active to \(\.$active)")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        let manager: TunnelsManager = try await withCheckedThrowingContinuation { continuation in
            TunnelsManager.create { continuation.resume(with: $0) }
        }
        guard let tunnel = manager.tunnel(named: name), tunnel.isTunnelAvailableToUser,
              let original = tunnel.tunnelConfiguration else {
            throw TunnelsManagerError.configurationUnavailable
        }
        let target: TunnelStatus = active ? .active : .inactive
        guard tunnel.status != target else { return .result() }
        try await requestConfirmation()
        // Consent may outlive a profile edit or a change of the active VPN.
        guard manager.tunnel(named: name) === tunnel, tunnel.isTunnelAvailableToUser,
              tunnel.tunnelConfiguration == original else { throw TunnelsManagerError.configurationUnavailable }
        manager.refreshStatuses()
        guard tunnel.status != target else { return .result() }
        guard !tunnel.isActivateOnDemandEnabled,
              tunnel.status == (active ? .inactive : .active),
              manager.tunnelInOperation().map({ $0 === tunnel }) ?? true else {
            throw TunnelsManagerError.configurationBusy
        }
        if active { manager.startActivation(of: tunnel) } else { manager.startDeactivation(of: tunnel) }
        // Return success only after Network Extension reports the requested state.
        for _ in 0..<100 {
            try await Task.sleep(nanoseconds: 100_000_000)
            manager.refreshStatuses()
            if tunnel.status == target { return .result() }
        }
        throw TunnelsManagerError.configurationUnavailable
    }
}
#endif
