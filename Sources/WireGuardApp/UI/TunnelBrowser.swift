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
    @ObservedObject var actions: MobileTunnelActions
    @StateObject private var activityLog = ActivityLogAvailability()
    @State private var importing = false
    @State private var showingAbout = false
    @Environment(\.accessibilityReduceMotion) private var reduceSelectionMotion
    @State private var choosingProfiles = false
    @State private var chosenProfiles = Set<TunnelContainer>()
    @State private var compactShowsDetail = false

    private enum Columns { case automatic, all, detail }

    @State private var columns = Columns.all
    @State private var sidebarOverlaysDetail = false

    private var selection: TunnelContainer? {
        get { actions.selection }
        nonmutating set { actions.selection = newValue }
    }
    #endif

    @State private var draft: Draft?
    @State private var message: String?
    @State private var removalCandidates: [TunnelContainer]?

    private struct Draft: Identifiable {
        let id = UUID()
        let tunnel: TunnelContainer?
        let configuration: TunnelConfiguration
        let editor: ConfigurationEditorDraft

        init(tunnel: TunnelContainer?, configuration: TunnelConfiguration) {
            self.tunnel = tunnel
            self.configuration = configuration
            editor = ConfigurationEditorDraft(configuration, onDemand: tunnel?.onDemandOption ?? .off)
        }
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
        if #available(iOS 17, *) {
            let column = Binding<NavigationSplitViewColumn>(
                get: { compactShowsDetail ? .detail : .sidebar },
                set: { compactShowsDetail = $0 == .detail }
            )
            return AnyView(NavigationSplitView(columnVisibility: sidebarVisibility, preferredCompactColumn: column) { mobileList } detail: { measuredDetail }
                .navigationSplitViewStyle(.balanced))
        }
        if #available(iOS 16, *) {
            return AnyView(NavigationSplitView(columnVisibility: sidebarVisibility) { mobileList } detail: { measuredDetail }.navigationSplitViewStyle(.balanced))
        }
        return AnyView(NavigationView {
            List {
                if compact || choosingProfiles { overview }
                ForEach(manager.tunnels, id: \.self) { tunnel in
                    if choosingProfiles { selectionRow(tunnel) } else {
                        NavigationLink(tag: tunnel, selection: $actions.selection) { profileDetail(tunnel) } label: {
                            TunnelSidebarRow(tunnel: tunnel)
                        }.accessibilityIdentifier("profile-" + tunnel.name)
                    }
                }
            }.disabled(draft?.tunnel != nil).modifier(MobileSidebarStyle(footer: sidebarFooter))
                .navigationTitle(title).toolbar { tools }
            detail
        })
        #endif
    }

    #if os(iOS)
    private var overview: some View {
        ConnectionOverview(manager: manager).listRowBackground(Color.clear).listRowInsets(EdgeInsets())
    }

    private func restoreInspector() {
        if selection == nil, let previous = actions.lastInspected, manager.tunnels.contains(previous) {
            selection = previous
        }
        selectInitialTunnel()
    }

    private var measuredDetail: some View {
        detail.modifier(MobileColumnBounds(column: .detail))
    }

    private func showProfile(_ tunnel: TunnelContainer) {
        selection = tunnel
        compactShowsDetail = true
        columns = !compact && sidebarOverlaysDetail ? .detail : .automatic
    }

    @available(iOS 16, *)
    private var sidebarVisibility: Binding<NavigationSplitViewVisibility> {
        Binding(get: {
            switch columns {
            case .automatic: return .automatic
            case .all: return .all
            case .detail: return .detailOnly
            }
        }, set: { visibility in
            if visibility == .detailOnly { columns = .detail } else if visibility == .automatic { columns = .automatic } else { columns = .all }
        })
    }

    @available(iOS 16, *)
    private var mobileList: some View {
        let listSelection = Binding<TunnelContainer?>(get: { selection }, set: { tunnel in
            // A split-view relayout can send a transient deselection as it rebuilds the list.
            // A compact back navigation still needs to be able to return to the sidebar.
            if tunnel != nil || compact { selection = tunnel }
        })
        return List(selection: choosingProfiles ? nil : listSelection) {
            if compact || choosingProfiles { overview }
            ForEach(manager.tunnels, id: \.self) { tunnel in
                if choosingProfiles { selectionRow(tunnel) } else if !compact {
                    Button { showProfile(tunnel) } label: {
                        TunnelSidebarRow(tunnel: tunnel).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(.plain).tag(tunnel).accessibilityIdentifier("profile-" + tunnel.name)
                } else {
                    NavigationLink(value: tunnel) { TunnelSidebarRow(tunnel: tunnel) }
                        .accessibilityIdentifier("profile-" + tunnel.name)
                }
            }
        }
        .disabled(draft?.tunnel != nil)
        .animation(reduceSelectionMotion ? nil : .easeInOut(duration: 0.2), value: choosingProfiles)
        .modifier(MobileSidebarStyle(footer: sidebarFooter))
        .navigationSplitViewColumnWidth(min: 180, ideal: 220, max: 300)
        .modifier(MobileColumnBounds(column: .sidebar))
        .navigationTitle(title)
        .toolbar { tools }
    }

    private func selectionRow(_ tunnel: TunnelContainer) -> some View {
        Button {
            if chosenProfiles.contains(tunnel) {
                chosenProfiles.remove(tunnel)
            } else {
                chosenProfiles.insert(tunnel)
            }
        } label: {
            HStack {
                Image(systemName: chosenProfiles.contains(tunnel) ? "checkmark.circle.fill" : "circle")
                    .accessibilityHidden(true)
                    .transition(.move(edge: .leading).combined(with: .opacity))
                TunnelSidebarRow(tunnel: tunnel, showsActivity: false)
            }.contentShape(Rectangle())
        }.accessibilityIdentifier("select-profile-" + tunnel.name)
            .accessibilityAddTraits(chosenProfiles.contains(tunnel) ? .isSelected : [])
    }
    #endif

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
        .coordinateSpace(name: MobileColumnBounds.space)
        .onPreferenceChange(MobileColumnBounds.Frames.self) { bounds in
            guard let sidebar = bounds[.sidebar], let detail = bounds[.detail] else { return }
            sidebarOverlaysDetail = sidebar.intersection(detail).width > 1
        }
        .onAppear {
            if !compact { restoreInspector() }
            if selection != nil { compactShowsDetail = true }
            activityLog.start(url: FileManager.logFileURL)
        }
        .onDisappear { activityLog.stop() }
        .onChange(of: compact) { isCompact in
            if !isCompact { restoreInspector() }
        }
        .onChange(of: actions.selection) { tunnel in
            compactShowsDetail = tunnel != nil
            if tunnel == nil { columns = .all }
            if let editing = draft?.tunnel, editing !== tunnel { draft = nil }
        }
        .onChange(of: manager.tunnels) { profiles in
            if let selection, !profiles.contains(selection) { self.selection = nil }
            chosenProfiles.formIntersection(profiles)
            if !compact && selection == nil { restoreInspector() }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: TunnelArchiveFormat.importTypes, allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls): actions.importFiles(urls)
            case .failure(let error):
                if (error as NSError).code != NSUserCancelledError { message = error.localizedDescription }
            }
        }
        .sheet(isPresented: $showingAbout) { MobileAboutView() }
        #endif
        .sheet(item: sheetDraft) { draft in
            ConfigurationEditor(manager: manager, tunnel: draft.tunnel, initial: draft.configuration, draft: draft.editor) { tunnel in
                #if os(iOS)
                showProfile(tunnel)
                #else
                selection = tunnel
                #endif
                self.draft = nil
            }
        }
        .alert(tr("alertSystemErrorOnModifyTunnelTitle"), isPresented: Binding(
            get: { message != nil }, set: { if !$0 { message = nil } }
        )) { Button("OK") {} } message: { Text(message ?? "") }
        #if os(iOS)
        .alert(removalTitle, isPresented: confirmingRemoval, presenting: removalCandidates,
               actions: removalButtons, message: removalMessage)
        #else
        .confirmationDialog(removalTitle, isPresented: confirmingRemoval, titleVisibility: .visible,
                            presenting: removalCandidates, actions: removalButtons, message: removalMessage)
        #endif
    }

    private var removalTitle: String {
        tr(removalCandidates?.count == 1 ? "browserRemoveOne" : "macSettingsConfirmRemove")
    }

    private var confirmingRemoval: Binding<Bool> {
        Binding(get: { removalCandidates != nil }, set: { if !$0 { removalCandidates = nil } })
    }

    private func removalMessage(_ profiles: [TunnelContainer]) -> Text {
        Text(verbatim: profiles.map(\.name).joined(separator: ", "))
    }

    @ViewBuilder private func removalButtons(_ candidates: [TunnelContainer]) -> some View {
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
                chosenProfiles.formIntersection(manager.tunnels)
                if chosenProfiles.isEmpty { choosingProfiles = false }
                #endif
            }
            if remaining.count == 1 {
                manager.remove(tunnel: remaining[0], completionHandler: completed)
            } else {
                manager.removeMultiple(tunnels: remaining, completionHandler: completed)
            }
        }.accessibilityIdentifier("confirm-remove-profile")
        Button(tr("actionCancel"), role: .cancel) {}
    }

    private var sheetDraft: Binding<Draft?> {
        #if os(iOS)
        Binding(get: { draft?.tunnel == nil ? draft : nil },
                set: { value in if draft?.tunnel == nil { draft = value } })
        #else
        $draft
        #endif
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
            .help(tr(activityLog.hasEntries ? "macSettingsLogHint" : "macSettingsLogEmpty"))
            .padding(.horizontal, 12).padding(.vertical, 4)
            previewNotice
        }
        #else
        VStack(spacing: 0) {
            if choosingProfiles {
                HStack {
                    Button(tr("tunnelsListSelectAllButtonTitle")) { chosenProfiles = Set(manager.tunnels) }
                    Spacer()
                    Button(role: .destructive) { requestRemoval(manager.tunnels.filter(chosenProfiles.contains)) } label: {
                        Label(tr(removalButtonTitle), systemImage: "trash")
                    }.disabled(chosenProfiles.isEmpty).accessibilityIdentifier("remove-selected")
                }.padding(.horizontal).frame(minHeight: 44).background(.bar)
            }
            previewNotice
        }
        #endif
    }

    @ViewBuilder private var previewNotice: some View {
        if TunnelsManager.isPreview {
            Label(tr("previewMode"), systemImage: "eye").font(.caption).foregroundStyle(.primary)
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
            #if os(iOS)
            if choosingProfiles {
                Button(tr("actionCancel")) { choosingProfiles = false; chosenProfiles.removeAll() }
            } else {
                Button(action: addTunnel) { Label(tr("tunnelsListCenteredAddTunnelButtonTitle"), systemImage: "plus") }
                    .keyboardShortcut("n")
                Menu {
                    Button { importing = true } label: { Label(tr("macMenuImportTunnels"), systemImage: "square.and.arrow.down") }
                    Button(action: actions.scanCode) { Label(tr("mobileScanCode"), systemImage: "qrcode.viewfinder") }
                    Menu {
                        ForEach(TunnelArchiveFormat.allCases, id: \.self) { format in
                            Button(format.displayName) { actions.exportArchive(format) }
                        }
                    } label: { Label(tr("menuExportTunnels"), systemImage: "square.and.arrow.up") }
                        .disabled(manager.tunnels.isEmpty || actions.exporting)
                    Button { choosingProfiles = true; chosenProfiles.removeAll() } label: {
                        Label(tr("mobileSelectTunnels"), systemImage: "checkmark.circle")
                    }.disabled(manager.tunnels.isEmpty)
                    Divider()
                    Button(action: actions.showLog) { Label(tr("macSettingsActivityLog"), systemImage: "list.bullet.rectangle") }
                        .disabled(!activityLog.hasEntries).accessibilityIdentifier("view-log")
                    Button { showingAbout = true } label: { Label(tr("macMenuAbout"), systemImage: "info.circle") }
                } label: { Label(tr("mobileActions"), systemImage: "ellipsis.circle") }
                    .accessibilityIdentifier("browser-actions")
            }
            #else
            Button(action: addTunnel) { Label(tr("tunnelsListCenteredAddTunnelButtonTitle"), systemImage: "plus") }
            #endif
        }
    }

    @ViewBuilder private var detail: some View {
        if let tunnel = selection, manager.tunnels.contains(tunnel) {
            profileDetail(tunnel)
        } else {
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

    @ViewBuilder private func profileDetail(_ tunnel: TunnelContainer) -> some View {
        #if os(iOS)
        if let draft, draft.tunnel === tunnel {
            ConfigurationEditor(manager: manager, tunnel: tunnel, initial: draft.configuration, draft: draft.editor, onCancel: { self.draft = nil }, saved: { saved in
                self.draft = nil
                selection = saved
            })
            .id(draft.id)
            .navigationBarBackButtonHidden(true)
        } else { inspector(tunnel) }
        #else
        inspector(tunnel)
        #endif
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
    var showsActivity = true
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var status = TunnelStatus.inactive

    var body: some View {
        HStack(spacing: 10) {
            if showsActivity { ConnectionIndicator(status: status) }
            VStack(alignment: .leading, spacing: 3) {
                Text(tunnel.name).font(.body.weight(.medium)).lineLimit(2)
                if let address = tunnel.endpointSummary {
                    Text(address).font(.caption).foregroundStyle(.primary)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                }
            }
            Spacer(minLength: 2)
        }
        .padding(.vertical, 5)
        .accessibilityElement(children: .combine)
        .accessibilityValue(showsActivity ? status.localizedName : "")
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
                    .font(.subheadline).foregroundStyle(.primary)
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
        let inset = min(20, max(16, width / 27))
        let sectionSpacing: CGFloat = 20
        #else
        let inset: CGFloat = 20
        let sectionSpacing: CGFloat = 24
        #endif
        let availableWidth = max(0, min(width, 800) - inset * 2)
        return ScrollView {
            VStack(alignment: .leading, spacing: sectionSpacing) {
                #if os(iOS)
                mobileHeader(width: availableWidth)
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
                        VStack(alignment: .leading, spacing: 8) {
                            Toggle(tr("tunnelSectionTitleOnDemand"), isOn: Binding(get: { onDemandEnabled }, set: { value in
                                manager.setOnDemandEnabled(value, on: tunnel) { if let error = $0 { report(error) } }
                            }))
                            let rules = ActivateOnDemandViewModel(tunnel: tunnel)
                            Text(rules.localizedInterfaceDescription).foregroundStyle(.secondary)
                            if !rules.selectedSSIDs.isEmpty {
                                Text(tr(rules.ssidOption == .onlySpecificSSIDs ? "macSettingsWiFiOnly" : "macSettingsWiFiExcept")).font(.caption)
                                ForEach(rules.selectedSSIDs, id: \.self) { Text(verbatim: $0) }
                            }
                        }.padding(16).modifier(InspectorSurface())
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
            MobilePublicKey(title: tr("tunnelInterfacePublicKey"), value: iface.privateKey.publicKey.base64Key)
        }.padding(16).modifier(InspectorSurface())
        #else
        grid.padding(16).modifier(InspectorSurface())
        #endif
    }

    #if os(iOS)
    private func mobileHeader(width: CGFloat) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 12) {
                Text(tunnel.name).font(.title.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("tunnel-hero-name")
                HStack(spacing: 10) {
                    Text(tr("tunnelStatusActive")).accessibilityHidden(true)
                    Toggle(tr("tunnelStatusActive"), isOn: Binding(
                        get: { connected }, set: { value in if value != connected { tunnel.toggleConnection(using: manager) } }
                    ))
                    .toggleStyle(.switch).labelsHidden().fixedSize()
                    .tint(.green)
                    .background(Capsule().fill(Color(white: 0.44)))
                    .overlay(Capsule().strokeBorder(.white.opacity(0.8), lineWidth: 1).allowsHitTesting(false))
                    .accessibilityIdentifier("connection-active")
                }
                .disabled(!available || (status != .inactive && !connected) || onDemandEnabled)
                if status != .active && status != .inactive { Text(status.localizedName).font(.caption) }
            }.frame(maxWidth: .infinity, alignment: .leading)
            if !typeSize.isAccessibilitySize {
                DragonArtwork(onBrandColor: true)
                    .frame(width: min(118, max(42, width * 0.16)), height: min(142, max(52, width * 0.19)))
            }
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: width)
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
                Text(title).font(.subheadline).foregroundStyle(.primary).accessibilityHidden(true)
                Text(values.joined(separator: ", ")).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                    .accessibilityLabel(title).accessibilityValue(values.joined(separator: ", "))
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
    @Environment(\.dynamicTypeSize) private var typeSize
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
                if peer.preSharedKey != nil { value(tr("tunnelPeerPreSharedKey"), tr("tunnelPeerPresharedKeyEnabled")) }
                if let keepAlive = peer.persistentKeepAlive { value(tr("tunnelPeerPersistentKeepalive"), tr(format: "tunnelPeerPersistentKeepaliveValue (%@)", String(keepAlive))) }
                if let handshake = runtime?.lastHandshakeTime { value(tr("tunnelPeerLastHandshakeTime"), handshake.formatted()) }
                if let rx = runtime?.rxBytes { value(tr("tunnelPeerRxBytes"), ByteCountFormatter.string(fromByteCount: Int64(clamping: rx), countStyle: .binary)) }
                if let tx = runtime?.txBytes { value(tr("tunnelPeerTxBytes"), ByteCountFormatter.string(fromByteCount: Int64(clamping: tx), countStyle: .binary)) }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 10)
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(peer.endpoint?.stringRepresentation ?? String(peer.publicKey.base64Key.prefix(12)) + "…")
                    .font(.system(.body, design: .monospaced))
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                Text(routeSummary).font(.caption)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
            }
            .foregroundStyle(Color.primary)
            .padding(.vertical, 10)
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
            Text(title).font(.caption).foregroundStyle(.primary)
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
                Text(title).font(.subheadline).foregroundStyle(.primary)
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

#if os(iOS)
private struct MobileColumnBounds: ViewModifier {
    enum Column: Hashable { case sidebar, detail }
    struct Frames: PreferenceKey {
        static let defaultValue: [Column: CGRect] = [:]

        static func reduce(value: inout [Column: CGRect], nextValue: () -> [Column: CGRect]) {
            value.merge(nextValue()) { _, newest in newest }
        }
    }

    static let space = "tunnel-browser-columns"
    let column: Column

    func body(content: Content) -> some View {
        content.background(GeometryReader { geometry in
            Color.clear.preference(key: Frames.self, value: [column: geometry.frame(in: .named(Self.space))])
        })
    }
}

private struct MobileSidebarStyle<Footer: View>: ViewModifier {
    let footer: Footer

    func body(content: Content) -> some View {
        content.listStyle(.sidebar).safeAreaInset(edge: .bottom, spacing: 0) { footer }
    }
}

private struct MobileAboutView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationView {
            List {
                Section {
                    Image("WireGuardDragon").resizable().scaledToFit().frame(height: 60)
                        .frame(maxWidth: .infinity).accessibilityHidden(true)
                    versionRow(tr("settingsVersionKeyWireGuardForIOS"),
                               ["CFBundleShortVersionString", "CFBundleVersion"].compactMap { Bundle.main.object(forInfoDictionaryKey: $0) as? String }.joined(separator: " · "))
                    versionRow(tr("settingsVersionKeyWireGuardGoBackend"), WIREGUARD_GO_VERSION)
                }
                Section {
                    Text(verbatim: Bundle.main.object(forInfoDictionaryKey: "NSHumanReadableCopyright") as? String ?? "")
                    Text(tr(format: "macAboutTrademarks", "Jason A. Donenfeld"))
                }.font(.footnote).foregroundStyle(.secondary)
            }
            .navigationTitle(tr("macMenuAbout")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(tr("macAboutDone")) { dismiss() }.accessibilityIdentifier("about-done") } }
        }.navigationViewStyle(.stack)
    }

    private func versionRow(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.subheadline).foregroundStyle(.secondary)
            Text(verbatim: value).textSelection(.enabled)
        }
    }
}
#endif
