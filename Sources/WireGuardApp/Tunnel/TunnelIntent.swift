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
        guard let tunnel = manager.tunnel(named: name), tunnel.tunnelConfiguration != nil else {
            throw TunnelsManagerError.configurationUnavailable
        }
        #if os(macOS)
        guard tunnel.isTunnelAvailableToUser else { throw TunnelsManagerError.configurationUnavailable }
        #endif
        let target: TunnelStatus = active ? .active : .inactive
        guard tunnel.status != target else { return .result() }
        guard !tunnel.isActivateOnDemandEnabled,
              tunnel.status == (active ? .inactive : .active),
              manager.tunnelInOperation().map({ $0 === tunnel }) ?? true else {
            throw TunnelsManagerError.configurationBusy
        }
        try await requestConfirmation()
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
