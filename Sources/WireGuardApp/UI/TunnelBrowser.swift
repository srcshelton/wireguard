// SPDX-License-Identifier: MIT
import SwiftUI
import Combine
import NetworkExtension
#if os(macOS)
import AppKit

/// The active browser handles the same menu selectors as the AppKit tunnel list.
final class BrowserMenuCommands {
    enum Action { case new, edit, toggle, remove }
    let actions = PassthroughSubject<Action, Never>()
    var selection = Set<TunnelContainer>()
    var selected: TunnelContainer? { selection.count == 1 ? selection.first : nil }
}

final class TunnelBrowserHostingController: NSHostingController<TunnelBrowser>, NSMenuItemValidation {
    @objc func handleAddEmptyTunnelAction() { rootView.menu.actions.send(.new) }
    @objc func handleEditTunnelAction() { rootView.menu.actions.send(.edit) }
    @objc func handleToggleActiveStatusAction() { rootView.menu.actions.send(.toggle) }
    @objc func handleRemoveTunnelAction() { rootView.menu.actions.send(.remove) }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(handleToggleActiveStatusAction) {
            switch rootView.menu.selected?.status {
            case .active: item.title = tr("macToggleStatusButtonDeactivate")
            case .inactive, nil: item.title = tr("macToggleStatusButtonActivate")
            case let status?: item.title = status.localizedName
            }
        }
        guard view.window?.isKeyWindow == true, view.window?.attachedSheet == nil else { return false }
        if item.action == #selector(handleAddEmptyTunnelAction) { return true }
        if item.action == #selector(handleRemoveTunnelAction) {
            let selection = rootView.menu.selection
            return !selection.isEmpty && selection.allSatisfy { rootView.manager.tunnels.contains($0) && $0.isTunnelAvailableToUser }
        }
        guard let selected = rootView.menu.selected, rootView.manager.tunnels.contains(selected),
              selected.isTunnelAvailableToUser else { return false }
        if item.action == #selector(handleToggleActiveStatusAction) { return selected.canToggleConnection }
        return item.action == #selector(handleEditTunnelAction)
    }
}
#endif

#if os(macOS)
private let removalButtonTitle = "browserRemoveAction"
#else
private let removalButtonTitle = "tunnelsListDeleteButtonTitle"
#endif

private extension TunnelContainer {
    var canToggleConnection: Bool {
        isTunnelAvailableToUser && !isActivateOnDemandEnabled && (status == .inactive || status == .active)
    }

    func toggleConnection(using manager: TunnelsManager) {
        guard canToggleConnection else { return }
        if status == .inactive { manager.startActivation(of: self) } else { manager.startDeactivation(of: self) }
    }
}

/// Shares the selection and editor across window sizes. Advanced tools use the same manager.
struct TunnelBrowser: View {
    @ObservedObject var manager: TunnelsManager
    #if os(macOS)
    @ObservedObject var activityLog: ActivityLogAvailability
    let showLog: () -> Void
    let menu = BrowserMenuCommands()
    @State private var selectedProfiles = Set<TunnelContainer>()

    private var selection: TunnelContainer? {
        get { selectedProfiles.count == 1 ? selectedProfiles.first : nil }
        nonmutating set { selectedProfiles = newValue.map { [$0] } ?? [] }
    }
    #else
    let showTools: () -> Void
    @State private var selection: TunnelContainer?
    #endif

    @State private var draft: Draft?
    @State private var message: String?
    @State private var removalCandidates: [TunnelContainer]?

    private struct Draft: Identifiable {
        let id = UUID()
        let tunnel: TunnelContainer?
        let configuration: TunnelConfiguration
    }

    // Erase the availability-dependent navigation type at the boundary so
    // Monterey and iOS 15 never instantiate NavigationSplitView metadata.
    private var navigation: AnyView {
        #if os(macOS)
        if #available(macOS 13, *) {
            return AnyView(NavigationSplitView {
                profileList.navigationSplitViewColumnWidth(min: 182, ideal: 220, max: 300)
            } detail: { detail })
        }
        return AnyView(NavigationView {
            profileList
            detail
        })
        #else
        if #available(iOS 16, macOS 13, *) {
            return AnyView(NavigationSplitView {
                List(selection: $selection) {
                    if compact { ConnectionOverview(manager: manager).listRowBackground(Color.clear).listRowInsets(EdgeInsets()) }
                    ForEach(manager.tunnels, id: \.self) { tunnel in
                        NavigationLink(value: tunnel) { TunnelSidebarRow(tunnel: tunnel) }
                            .accessibilityIdentifier("profile-" + tunnel.name)
                    }
                }
                .safeAreaInset(edge: .bottom, spacing: 0) { sidebarFooter }
                .navigationTitle(title)
                .toolbar { tools }
            } detail: { detail })
        }
        return AnyView(NavigationView {
            List(manager.tunnels, id: \.self) { tunnel in
                NavigationLink(tag: tunnel, selection: $selection) {
                    inspector(tunnel)
                } label: { TunnelSidebarRow(tunnel: tunnel) }
                .accessibilityIdentifier("profile-" + tunnel.name)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { sidebarFooter }
            .navigationTitle(title)
            .toolbar { tools }
            emptyDetail
        })
        #endif
    }

    #if os(macOS)
    private var profileList: some View {
        List(manager.tunnels, id: \.self, selection: $selectedProfiles) { tunnel in
            TunnelSidebarRow(tunnel: tunnel).tag(tunnel)
                .accessibilityIdentifier("profile-" + tunnel.name)
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom, spacing: 0) { sidebarFooter }
        .navigationTitle(title)
        .toolbar { tools }
    }

    private var selectedInOrder: [TunnelContainer] { manager.tunnels.filter(selectedProfiles.contains) }
    #endif

    var body: some View {
        navigation
        #if os(macOS)
        .onAppear {
            if selectedProfiles.isEmpty { selectInitialTunnel() }
            menu.selection = selectedProfiles
        }
        .onChange(of: selectedProfiles) { menu.selection = $0 }
        .onChange(of: manager.tunnels) { selectedProfiles.formIntersection($0) }
        .onReceive(menu.actions) { action in
            guard draft == nil, removalCandidates == nil else { return }
            switch action {
            case .new: addTunnel()
            case .edit: if let selection = selection { editTunnel(selection) }
            case .toggle: selection?.toggleConnection(using: manager)
            case .remove: requestRemoval(selectedInOrder)
            }
        }
        #else
        .onAppear { if !compact { selectInitialTunnel() } }
        #endif
        .sheet(item: $draft) { draft in
            ConfigurationEditor(manager: manager, tunnel: draft.tunnel, initial: draft.configuration) { tunnel in
                selection = tunnel
                self.draft = nil
            }
        }
        .alert(tr("alertSystemErrorOnModifyTunnelTitle"), isPresented: Binding(
            get: { message != nil }, set: { if !$0 { message = nil } }
        )) { Button("OK") {} } message: { Text(message ?? "") }
        .confirmationDialog(tr(removalCandidates?.count == 1 ? "browserRemoveOne" : "macSettingsConfirmRemove"), isPresented: Binding(
            get: { removalCandidates != nil }, set: { if !$0 { removalCandidates = nil } }
        ), titleVisibility: .visible, presenting: removalCandidates) { candidates in
            Button(tr(removalButtonTitle), role: .destructive) {
                // Keep the confirmed identities even if the list changes while the prompt is open.
                let remaining = candidates.filter { manager.tunnels.contains($0) && $0.isTunnelAvailableToUser }
                guard !remaining.isEmpty else { return }
                let completed: (TunnelsManagerError?) -> Void = { error in
                    if let error { message = error.alertText.message }
                    #if os(macOS)
                    selectedProfiles.formIntersection(manager.tunnels)
                    #else
                    if let selection, !manager.tunnels.contains(selection) { self.selection = nil }
                    #endif
                }
                if remaining.count == 1 {
                    manager.remove(tunnel: remaining[0], completionHandler: completed)
                } else {
                    manager.removeMultiple(tunnels: remaining, completionHandler: completed)
                }
            }.accessibilityIdentifier("confirm-remove-profile")
            Button(tr("actionCancel"), role: .cancel) {}
        } message: { profiles in Text(verbatim: profiles.map(\.name).joined(separator: ", ")) }
    }

    private func requestRemoval(_ profiles: [TunnelContainer]) {
        guard !profiles.isEmpty, profiles.allSatisfy(\.isTunnelAvailableToUser) else { return }
        removalCandidates = profiles
    }

    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    private var compact: Bool { horizontalSizeClass == .compact }
    #endif

    private var title: String { tr("browserTunnels") }

    private func selectInitialTunnel() {
        guard selection == nil else { return }
        selection = manager.tunnelInOperation() ?? (TunnelsManager.isPreview ? manager.tunnel(named: "Home") : nil) ?? manager.tunnels.first
    }

    @ViewBuilder private var sidebarFooter: some View {
        #if os(macOS)
        VStack(alignment: .leading, spacing: 0) {
            Divider()
            Button(action: showLog) {
                Label(tr("macSettingsActivityLog"), systemImage: "list.bullet.rectangle")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 5).contentShape(Rectangle())
            }
            .buttonStyle(.borderless).disabled(!activityLog.hasEntries)
            .accessibilityIdentifier("view-log")
            .help(tr(activityLog.hasEntries ? "macSettingsLogHint" : (TunnelsManager.isPreview ? "macSettingsPreviewLogEmpty" : "macSettingsLogEmpty")))
            .padding(.horizontal, 12).padding(.vertical, 4)
            previewNotice
        }
        #else
        previewNotice
        #endif
    }

    @ViewBuilder private var previewNotice: some View {
        if TunnelsManager.isPreview {
            Label(tr("previewMode"), systemImage: "eye").font(.caption).foregroundStyle(.secondary)
                .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .background(.bar)
        }
    }

    private var emptyDetail: some View {
        VStack(spacing: 12) {
            Image(systemName: "network").font(.largeTitle).foregroundStyle(.secondary)
            Text(tr("selectTunnel")).font(.title2.weight(.semibold))
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ToolbarContentBuilder private var tools: some ToolbarContent {
        ToolbarItemGroup {
            Button(action: addTunnel) { Label(tr("tunnelsListCenteredAddTunnelButtonTitle"), systemImage: "plus") }
            #if os(iOS)
            .keyboardShortcut("n")
            #endif
            #if os(iOS)
            Button(action: showTools) { Label(tr("tunnelTools"), systemImage: "slider.horizontal.3") }
            #endif
        }
    }

    @ViewBuilder private var detail: some View {
        if let tunnel = selection, manager.tunnels.contains(tunnel) { inspector(tunnel) }
        else {
            #if os(macOS)
            if selectedProfiles.count > 1 {
                Text(tr(format: "browserSelectedProfiles", selectedProfiles.count))
                    .font(.title2).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .toolbar {
                        Button(role: .destructive) { requestRemoval(selectedInOrder) } label: {
                            Label(tr(removalButtonTitle), systemImage: "trash")
                        }.disabled(!selectedProfiles.allSatisfy(\.isTunnelAvailableToUser))
                        .accessibilityIdentifier("remove-profile")
                    }
            } else { emptyDetail }
            #else
            emptyDetail
            #endif
        }
    }

    private func addTunnel() {
        guard let key = PrivateKey.generate() else { message = tr("randomSourceUnavailable"); return }
        draft = Draft(tunnel: nil, configuration: TunnelConfiguration(name: "", interface: InterfaceConfiguration(privateKey: key), peers: []))
    }

    private func editTunnel(_ tunnel: TunnelContainer) {
        guard tunnel.isTunnelAvailableToUser else { return }
        let open = {
            guard let config = tunnel.tunnelConfiguration else { message = tr("configurationUnavailable"); return }
            let snapshot = TunnelConfiguration(name: config.name, interface: config.interface, peers: config.peers)
            draft = Draft(tunnel: tunnel, configuration: snapshot)
        }
        if TunnelsManager.isPreview { open() }
        else {
            #if os(macOS)
            PrivateDataConfirmation.confirmAccess(to: tr("macViewPrivateData"), open)
            #else
            PrivateDataConfirmation.confirmAccess(to: tr("iosViewPrivateData"), open)
            #endif
        }
    }

    private func inspector(_ tunnel: TunnelContainer) -> some View {
        TunnelInspector(manager: manager, tunnel: tunnel, edit: { editTunnel(tunnel) },
                        remove: { requestRemoval([tunnel]) }, report: { message = $0.alertText.message })
        .id(ObjectIdentifier(tunnel))
    }
}

private extension TunnelStatus {
    var localizedName: String { tr("tunnelStatus" + debugDescription.capitalized) }
}

private struct ConnectionIndicator: View {
    let status: TunnelStatus
    var foreground: Color = .secondary
    @ScaledMetric(relativeTo: .body) private var diameter: CGFloat = 13

    var body: some View {
        Group {
            switch status {
            case .active:
                #if os(macOS)
                if let light = NSImage(named: NSImage.statusAvailableName) {
                    // AppKit's 16-point status image includes a transparent margin.
                    Image(nsImage: light).renderingMode(.original).resizable()
                        .frame(width: diameter * 1.6, height: diameter * 1.6)
                } else { activeDot }
                #else
                activeDot
                #endif
            case .inactive:
                Circle().strokeBorder(foreground, lineWidth: diameter / 8)
            default:
                Image(systemName: "ellipsis.circle").resizable().scaledToFit().foregroundStyle(foreground)
            }
        }
        .frame(width: diameter, height: diameter)
        .accessibilityHidden(true)
    }

    private var activeDot: some View {
        Circle().fill(Color.green)
            .overlay(Circle().strokeBorder(.black.opacity(0.18), lineWidth: diameter / 14))
    }
}

private struct TunnelSidebarRow: View {
    let tunnel: TunnelContainer
    @State private var status = TunnelStatus.inactive

    var body: some View {
        HStack(spacing: 10) {
            ConnectionIndicator(status: status)
            VStack(alignment: .leading, spacing: 3) {
                Text(tunnel.name).font(.body.weight(.medium)).lineLimit(2)
                if let address = tunnel.endpointSummary {
                    Text(address).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 2)
        }
        .padding(.vertical, 5)
        .accessibilityElement(children: .combine)
        .accessibilityValue(status.localizedName)
        .onReceive(tunnel.publisher(for: \.status)) { status = $0 }
    }
}

#if os(iOS)
private struct ConnectionOverview: View {
    @ObservedObject var manager: TunnelsManager
    @State private var active: String?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    ConnectionIndicator(status: active == nil ? .inactive : .active)
                    Text(active ?? tr("browserNoActiveTunnel")).font(.headline)
                        .accessibilityValue(active == nil ? "" : TunnelStatus.active.localizedName)
                }
                Text(tr(format: "browserSavedTunnels", manager.tunnels.count))
                    .font(.subheadline).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, alignment: .leading)
            if !typeSize.isAccessibilitySize {
                DragonArtwork(onBrandColor: false).frame(width: 40, height: 46)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onReceive(Publishers.MergeMany(manager.tunnels.map { $0.publisher(for: \.status) })) { _ in
            active = manager.tunnels.first { $0.status == .active }?.name
        }
    }
}
#endif

// The two platforms use the same unmodified dragon silhouette at every scale.
private struct DragonArtwork: View {
    let onBrandColor: Bool

    var body: some View {
        let brandRed = Color(red: 136 / 255, green: 23 / 255, blue: 26 / 255)
        Image("WireGuardDragon").renderingMode(.template)
            .resizable().scaledToFit()
            .foregroundStyle(onBrandColor ? Color.white.opacity(0.92) : brandRed.opacity(0.70))
            .accessibilityHidden(true).allowsHitTesting(false)
    }
}

private struct TunnelInspector: View {
    @ObservedObject var manager: TunnelsManager
    let tunnel: TunnelContainer
    let edit: () -> Void
    let remove: () -> Void
    let report: (TunnelsManagerError) -> Void
    @State private var onDemandEnabled = false
    @State private var status = TunnelStatus.inactive
    @State private var runtime: TunnelConfiguration?
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var windowScheme
    private var available: Bool { tunnel.isTunnelAvailableToUser }
    private var connected: Bool { status == .active }
    private var heroGround: Color {
        Color(red: 0.20, green: 0.045, blue: 0.065)
    }

    var body: some View {
        GeometryReader { viewport in
            inspectorContent(width: viewport.size.width)
        }
        #if os(iOS)
        .navigationTitle(TunnelsManager.isPreview ? tr("previewMode") : tr("tunnelsListTitle"))
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button(action: edit) { Label(tr("macButtonEdit"), systemImage: "pencil") }
                    .keyboardShortcut("e").disabled(!available)
                Button(role: .destructive, action: remove) {
                    Label(tr(removalButtonTitle), systemImage: "trash")
                }.accessibilityIdentifier("remove-profile").disabled(!available)
                    .help(tr(removalButtonTitle))
            }
        }
        .onReceive(tunnel.publisher(for: \.isActivateOnDemandEnabled)) { onDemandEnabled = $0 }
        .onReceive(tunnel.publisher(for: \.status)) { status = $0 }
        .task(id: status) {
            runtime = nil
            guard connected, available, !TunnelsManager.isPreview else { return }
            while !Task.isCancelled {
                let snapshot = await withCheckedContinuation { continuation in
                    tunnel.getRuntimeTunnelConfiguration { continuation.resume(returning: $0) }
                }
                guard !Task.isCancelled else { return }
                runtime = snapshot
                do { try await Task.sleep(nanoseconds: 5_000_000_000) } catch { return }
            }
        }
    }

    private func inspectorContent(width: CGFloat) -> some View {
        #if os(iOS)
        let inset: CGFloat = width < 540 ? 16 : 20
        let sectionSpacing: CGFloat = 20
        #else
        let inset: CGFloat = 20
        let sectionSpacing: CGFloat = 24
        #endif
        let availableWidth = max(0, min(width, 800) - inset * 2)
        return ScrollView {
            VStack(alignment: .leading, spacing: sectionSpacing) {
                #if os(iOS)
                if availableWidth < 500 {
                    compactHeader
                } else {
                    header(width: availableWidth)
                }
                #else
                header(width: availableWidth)
                #endif
                if available, let config = tunnel.tunnelConfiguration {
                    let iface = config.interface
                    VStack(alignment: .leading, spacing: 10) {
                        sectionTitle(tr("tunnelSectionTitleInterface"), symbol: "point.3.connected.trianglepath.dotted")
                        interfaceSurface(iface, width: availableWidth)
                    }
                    if !config.peers.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            sectionTitle(tr("browserPeers"), symbol: "point.3.filled.connected.trianglepath.dotted")
                            VStack(spacing: 0) {
                                ForEach(Array(config.peers.enumerated()), id: \.element.publicKey) { index, peer in
                                    if index > 0 { Divider() }
                                    PeerSummary(peer: peer, runtime: runtime?.peers.first { $0.publicKey == peer.publicKey })
                                }
                            }.padding(.horizontal, 16).modifier(InspectorSurface())
                        }
                    }
                    if tunnel.hasOnDemandRules {
                        Toggle(tr("tunnelSectionTitleOnDemand"), isOn: Binding(get: { onDemandEnabled }, set: { value in
                            manager.setOnDemandEnabled(value, on: tunnel) { if let error = $0 { report(error) } }
                        })).padding(16).modifier(InspectorSurface())
                    }
                } else { Text(tr("configurationUnavailable")).foregroundStyle(.secondary) }
            }
            .padding(inset).frame(maxWidth: 800)
            .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder private func interfaceSurface(_ iface: InterfaceConfiguration, width: CGFloat) -> some View {
        let hasNetworkValues = !iface.addresses.isEmpty || !iface.dns.isEmpty || !iface.dnsSearch.isEmpty || !iface.dnsMatchDomains.isEmpty
        #if os(iOS)
        let singleColumn = typeSize.isAccessibilitySize || width < 440
        #else
        let singleColumn = typeSize.isAccessibilitySize
        #endif
        let columns = [GridItem(singleColumn ? .flexible() : .adaptive(minimum: 156), spacing: 16, alignment: .topLeading)]
        let grid = LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
            datum(tr("tunnelInterfaceAddresses"), values: iface.addresses.map(\.stringRepresentation))
            datum(tr("browserDNSServers"), values: iface.dns.map(\.stringRepresentation))
            datum(tr("browserDNSSearch"), values: iface.dnsSearch)
            datum(tr("tunnelInterfaceDNSMatchDomains"), values: iface.dnsMatchDomains.map(\.stringRepresentation))
            if let port = iface.listenPort { datum(tr("tunnelInterfaceListenPort"), values: [String(port)]) }
            if let mtu = iface.mtu { datum(tr("tunnelInterfaceMTU"), values: [String(mtu)]) }
            #if os(macOS)
            if !hasNetworkValues { datum(tr("tunnelInterfacePublicKey"), values: [iface.privateKey.publicKey.base64Key]) }
            #endif
        }
        #if os(iOS)
        VStack(alignment: .leading, spacing: 12) {
            if hasNetworkValues || iface.listenPort != nil || iface.mtu != nil { grid }
            if !hasNetworkValues { MobilePublicKey(title: tr("tunnelInterfacePublicKey"), value: iface.privateKey.publicKey.base64Key) }
        }.padding(16).modifier(InspectorSurface())
        #else
        grid.padding(16).modifier(InspectorSurface())
        #endif
    }

    #if os(iOS)
    private var compactHeader: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(tunnel.name).font(.title.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("tunnel-hero-name")
            HStack(spacing: 12) {
                connectionButton
                Spacer(minLength: 0)
                if !typeSize.isAccessibilitySize {
                    DragonArtwork(onBrandColor: true).frame(width: 43, height: 52)
                }
            }
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(.white)
        .background(LinearGradient(colors: [heroGround, Color(red: 136 / 255, green: 23 / 255, blue: 26 / 255)],
                                   startPoint: .bottomLeading, endPoint: .topTrailing),
                    in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
    #endif

    private func header(width: CGFloat) -> some View {
        #if os(macOS)
        let minimumArtWidth: CGFloat = 420
        #else
        let minimumArtWidth: CGFloat = 295
        #endif
        let showDragon = width >= minimumArtWidth && !typeSize.isAccessibilitySize
        let inset: CGFloat = width < 300 ? 14 : 22
        return HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                Text(tunnel.name).font(.system(.largeTitle, design: .rounded).weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("tunnel-hero-name")
                connectionButton.padding(.top, 7)
            }
            .padding(inset).frame(maxWidth: .infinity, alignment: .leading)
            if showDragon {
                DragonArtwork(onBrandColor: true)
                    .frame(height: min(148, width * 0.34))
                    .frame(width: min(310, width * 0.36))
            }
        }
        .frame(maxWidth: .infinity, minHeight: showDragon ? 172 : 136, alignment: .leading)
        .background(LinearGradient(colors: [heroGround, Color(red: 136 / 255, green: 23 / 255, blue: 26 / 255)],
                                   startPoint: .bottomLeading, endPoint: .topTrailing))
        .foregroundStyle(.white)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    @ViewBuilder private var connectionButton: some View {
        let title: String = {
            switch status {
            case .active: return tr("macToggleStatusButtonDeactivate")
            case .inactive: return tr("macToggleStatusButtonActivate")
            default: return status.localizedName
            }
        }()
        let button = Button {
            tunnel.toggleConnection(using: manager)
        } label: {
            Label {
                Text(title)
            } icon: {
                ConnectionIndicator(status: status, foreground: .white)
                    .environment(\.colorScheme, windowScheme)
            }.font(.body.weight(.semibold)).padding(.horizontal, 3)
        }.disabled(!available || (status != .inactive && !connected) || onDemandEnabled)
            .accessibilityValue(status.localizedName)
        if #available(macOS 26, iOS 26, *) {
            button.buttonStyle(.glass).controlSize(.large).environment(\.colorScheme, .dark)
        } else {
            button.buttonStyle(.bordered).controlSize(.large).environment(\.colorScheme, .dark)
        }
    }

    private func sectionTitle(_ title: String, symbol: String) -> some View {
        Label(title, systemImage: symbol).font(.headline)
    }

    @ViewBuilder private func datum(_ title: String, values: [String]) -> some View {
        if !values.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.subheadline).foregroundStyle(.secondary)
                Text(values.joined(separator: ", ")).font(.system(.body, design: .monospaced)).textSelection(.enabled)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct InspectorSurface: ViewModifier {
    func body(content: Content) -> some View {
        content.background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

private struct PeerSummary: View {
    let peer: PeerConfiguration
    let runtime: PeerConfiguration?

    var body: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 12) {
                #if os(iOS)
                MobilePublicKey(title: tr("tunnelPeerPublicKey"), value: peer.publicKey.base64Key)
                #else
                value(tr("tunnelPeerPublicKey"), peer.publicKey.base64Key)
                #endif
                if !peer.allowedIPs.isEmpty { value(tr("tunnelPeerAllowedIPs"), peer.allowedIPs.map(\.stringRepresentation).joined(separator: ", ")) }
                if let handshake = runtime?.lastHandshakeTime { value(tr("tunnelPeerLastHandshakeTime"), handshake.formatted()) }
                if let rx = runtime?.rxBytes { value(tr("tunnelPeerRxBytes"), ByteCountFormatter.string(fromByteCount: Int64(clamping: rx), countStyle: .binary)) }
                if let tx = runtime?.txBytes { value(tr("tunnelPeerTxBytes"), ByteCountFormatter.string(fromByteCount: Int64(clamping: tx), countStyle: .binary)) }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 10)
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(peer.endpoint?.stringRepresentation ?? String(peer.publicKey.base64Key.prefix(12)) + "…")
                    .font(.system(.body, design: .monospaced)).lineLimit(2)
                Text(routeSummary).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }.padding(.vertical, 10)
        }
    }

    private var routeSummary: String {
        let routes = peer.allowedIPs.map(\.stringRepresentation)
        let v4 = routes.contains("0.0.0.0/0")
        let v6 = routes.contains("::/0")
        if v4 && v6 { return tr("browserRoutesAll") }
        if routes.count == 1 && v4 { return tr("browserRoutesIPv4") }
        if routes.count == 1 && v6 { return tr("browserRoutesIPv6") }
        return routes.isEmpty ? tr("browserNoRoutes") : routes.joined(separator: ", ")
    }

    private func value(_ title: String, _ content: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(content).font(.system(.body, design: .monospaced)).textSelection(.enabled)
        }
    }
}

#if os(iOS)
private struct MobilePublicKey: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title).font(.subheadline).foregroundStyle(.secondary)
                Spacer()
                Button {
                    UIPasteboard.general.string = value
                } label: {
                    Image(systemName: "doc.on.doc").frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel(tr("macMenuCopy")).accessibilityHint(title)
                .accessibilityIdentifier("copy-public-key")
            }
            Characters(value: value)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("public-key-value")
        }
    }

    // A public key has no word boundaries. Wrap its literal characters without hyphenation.
    private struct Characters: UIViewRepresentable {
        final class Label: UILabel {
            override func layoutSubviews() {
                super.layoutSubviews()
                if bounds.width > 0 && preferredMaxLayoutWidth != bounds.width { preferredMaxLayoutWidth = bounds.width }
            }
        }

        let value: String

        func makeUIView(context: Context) -> Label {
            let label = Label()
            label.font = UIFontMetrics(forTextStyle: .body).scaledFont(for: .monospacedSystemFont(ofSize: 16, weight: .regular))
            label.adjustsFontForContentSizeCategory = true
            label.numberOfLines = 0
            label.lineBreakMode = .byCharWrapping
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            return label
        }

        func updateUIView(_ label: Label, context: Context) { label.text = value }

        @available(iOS 16.0, *)
        func sizeThatFits(_ proposal: ProposedViewSize, uiView: Label, context: Context) -> CGSize? {
            guard let width = proposal.width else { return nil }
            return CGSize(width: width, height: uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height)
        }
    }
}
#endif
