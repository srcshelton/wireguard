# Apple VPN qualification

Use a disposable account and test profiles. Keep private keys out of screenshots, CI output, diagnostic attachments and source control. Record the Git commit, artifact checksum, signing classification, OS build, device, expected result and any failure.

| Test | Evidence it supplies |
| --- | --- |
| Launch the local Mac preview or simulator app | UI, editing and simulated state changes. Preview profiles last for the running process. |
| Run the Go bridge tests | Real WireGuard handshakes and encrypted UDP traffic over loopback with in-memory plaintext interfaces. |
| Run `make test-network` on a disposable macOS runner or VM | Real Darwin utun lifecycle, IPv4/IPv6 traffic and reconfiguration. Requires privilege. |
| Start the provisioned app and provider, inspect peer and DNS results | Platform VPN consent, Keychain sharing, routing, resolver selection and restoration for this OS and signing method. |

## Credential-free packet-tunnel testing

On macOS 27.2 the repository ships an `.appex` containing an `NEPacketTunnelProvider`. Its host uses `NETunnelProviderManager`. The product has no system-extension installation request or system-extension entry point. Apple's packet-provider table specifies App Store distribution for this macOS packaging and supports system-extension packaging for direct distribution. Development builds of this app require a signing identity and profiles granting its capabilities. [Apple TN3134](https://developer.apple.com/documentation/technotes/tn3134-network-extension-provider-deployment) · [Apple’s macOS capability matrix](https://developer.apple.com/help/account/reference/supported-capabilities-macos/)

Apple's debugging guidance applies to system extensions loaded through the system-extension mechanism. Mullvad demonstrates a DNS proxy packaged that way in a guest with reduced security. Neither establishes a supported method for launching this app extension without provisioning. A local signature, successful control-socket lookup or an entry in the extension inventory supplies no evidence of provider launch. The Tailscale action maintainers also distinguish their standalone daemon from the provider whose installation requires consent. A supported, unattended credential-free procedure for this app extension has not been established. [Apple system-extension debugging](https://developer.apple.com/documentation/driverkit/debugging-and-testing-system-extensions) · [Mullvad example](https://github.com/mullvad/app-rust-network-extension) · [Tailscale runner discussion](https://github.com/tailscale/github-action/issues/287)

For a disposable Mac guest with normal security, clone the exact commit, install the specified Go and Xcode versions, then run `make preflight test test-network`. The test configures only temporary point-to-point host addresses. Keep the guest and its networking separate from production VPNs. Native resolver tests require the provisioned provider. A reduced-security guest experiment would need separate user approval and separate evidence for this packaging.

## Provisioned hardware run

1. Verify the archive checksum and signing status. On Mac run `scripts/verify-installed-mac.sh /Applications/WireGuard.app`. For iOS install the development build on the registered device through Xcode. Keep system security enabled. Allow the OS VPN consent prompt interactively.
2. Use a controlled peer with IPv4 and IPv6 addresses and tunnel-accessible DNS. Create unique keys for this run. Configure only the peer host routes and DNS host routes first. With the tunnel inactive, record the baseline default routes, resolver configuration and reachability.
3. Activate the test profile. Confirm a fresh handshake and increasing RX and TX counters at **both peers**. Send traffic in both directions over both address families. Check the exact answer and query path for each private DNS suffix and the public control name using the [split DNS test](split-dns.md). Repeat after changing a peer endpoint, DNS suffix and configuration.
4. Exercise sleep/resume, Wi-Fi to Ethernet or cellular and back, loss and return of the endpoint, on-demand reconnect, and repeated disable/enable. Record time to the first new handshake and successful application traffic. Confirm the expected resolver returns after each disconnect. Test full-tunnel behavior only on hardware expressly set aside for that test.
5. On a Ventura-or-newer Intel test Mac, turn off on-demand, stop the tunnel and quit the app before replacing Modern with the same release of Legacy at the same path. Both artifacts must use the same Apple team, identifiers, application groups and distribution method. Re-run verification, compare the public key, all peers, match domains and on-demand settings, then connect. Reverse the replacement and repeat. Inspect VPN settings for duplicate registrations. Monterey can exercise the Legacy half only.
6. Exercise the same preview-tested editing and navigation with the provisioned build. Test Shortcuts with the device locked and unlocked. Use a disposable profile to verify explicit import/export from the official app if required. Handle exported configurations like passwords.
7. Deactivate, turn off on-demand, verify restoration of baseline routing and DNS, and remove only the profiles created for this run. Release users should review the fork's name, icons and WireGuard trademark permissions before public distribution.

## Physical iPhone preview

On 3 December 2026, the iPhone 17 Pro camera scanned a complete configuration into the 1.1.0 (28) Personal Team preview. After saving, the tester confirmed one peer and both intended DNS match domains. The fixture used documentation addresses and disposable keys. This exercised optical import and profile presentation. Native resolver selection requires the provisioned provider test above.

## iPhone Duo in Device Hub

Duo interface qualification uses the simulator. Record any presentation that Device Hub cannot reproduce as an outstanding simulator check.

Use Xcode 27.2 with an installed iOS 27.1-or-later simulator runtime. Check
`xcrun simctl list runtimes` and select a dedicated iPhone Duo in Device Hub.
Build the isolated app with `make build-simulator SIGNING=adhoc`, then drag
`.build/apple/simulator/WireGuard.app` onto that booted simulator. The
automated interface suite is `python3 scripts/test-simulators.py duo`. It uses its
own disposable device. A runtime skip leaves pose qualification outstanding.

Apple illustrates six physical poses. Rotating the closed device adds a second outer-display layout. Keep the same selected preview profile through all seven checks. Device Hub provides Closed, Partially Open and Open controls, rotation and a hinge-angle slider. Record the active display and orientation for each observation. [Apple’s device poses](https://support.apple.com/guide/iphone/pose-iphone-duo-iphv3p93k1bm/ios) · [Device Hub controls](https://developer.apple.com/documentation/xcode/interacting-with-your-app-in-device-hub)

| Configuration | Action |
| --- | --- |
| Closed, outer portrait | Select a profile and use compact back navigation. |
| Closed, outer landscape | Rotate the closed device. Check controls on both edges. |
| Open, inner portrait | Open flat in the tall orientation. Check selection and detail. |
| Open, inner landscape | Rotate the open device. Check the wider sidebar and detail. |
| Partially open like a book | Keep the inner display in landscape with a vertical fold. Inspect both sides of the fold. |
| Seated | Use the partially folded inner display in portrait. Open the editor and keyboard. |
| Standing like a tent | For the app layout in Device Hub, close the Duo and rotate it to landscape. A physical tent posture and system StandBy are separate device behaviours. |

For system Split View, open the Duo in landscape. Touch and hold the WireGuard icon on the Home Screen, choose **Open in Split View**, then select a second app. To change sides, swipe up from the bottom of WireGuard, pause in the centre and continue dragging across the divider before lifting. Check the controls on both sides. [Apple’s Split View instructions](https://support.apple.com/en-ie/guide/iphone/iphrj13y9uxz/ios)

Repeat the sequence with an unsaved test name and configuration draft. Verify
selection and edits survive folding, rotation and multitasking. Reach Save
and Cancel with the keyboard visible and at a large Dynamic Type size.
Confirm simulated status survives resizing. Record the runtime build and any
clipped or inaccessible controls, with screenshots limited to non-secret
content. The provisioned hardware run covers real VPN traffic on available Macs, iPhones and iPads.

### Recorded simulator checks

Xcode 27.2 (27B52) required the dedicated iOS 27.2 iPhone Duo runtime
`24B91016s`. CoreSimulator rejected the generic iOS 27.2 runtime
`24B8117` for this device type. On preview commit `4547768`, a new unsaved
profile name survived Device Hub’s Closed → Open transition from 466 × 678
to 951 × 669 points. The canonical editor, profile lifecycle and Settings
tests passed on the closed device, including the check that all four
Settings rows clear Done.

During a separate active-profile session, XCTest observed Home, Active and
Deactivate after each host action. The inner app window measured 951 × 669
and 669 × 951 points in both the Open and Partially Open poses. The closed
outer window measured 678 × 466 in landscape. Closed portrait with Home
active was observed separately on preview commit `0834ba1`. The measurement
harness timed out waiting for completion after recording its final sample.
These observations used simulated VPN status. The Split View and outer-display
layout checks are recorded below.

On the closed 27.2 Duo simulator, the revised editor passed New and Edit
with the software keyboard open, address-removal confirmation and Cancel,
source editing, peer disclosures, Wi-Fi network entry and the routing
switch. The profile lifecycle passed rotation and simulated activation.
The Files round trip exported five example profiles in a ZIP and imported
Home alone into a draft with its original address. The mobile log viewer,
unavailable-camera recovery and return from Files also passed.

On 3 December 2026, the unified browser and editor passed the following task
checks on the iOS 27.2 Duo simulator. Selecting a profile dismissed an
overlaid sidebar. Creating a profile, rotating, saving, toggling Active in
both directions and deleting returned to the profile list. Cancelling bulk
removal preserved the profiles. Dismissing the unavailable-camera alert left
zero activity indicators, and the Files picker remained reachable.

On the 669 × 951-point inner display, the new-profile draft retained its
name with the software keyboard visible and both Save and Cancel reachable.
To show the keyboard, focus an editable field. If necessary, use Device Hub’s
**Toggle Software Keyboard** command.

On the landscape inner display, WireGuard occupied the left 469 × 669-point
window in system Split View. After opening Travel and returning to the list,
dragging the divider fully right restored Travel’s inspector and WireGuard
artwork at 951 × 669 points with the sidebar hidden. The user moved the system
divider in Device Hub and XCTest checked the app on both sides of the resize.
With WireGuard on the right at x = 482, the 469 × 669-point pane kept Home’s
title, activation switch and Edit control on screen. Opening the editor exposed
Save and Cancel, and cancelling restored Home.

For the foreground app’s tent layout on iOS 27.2, the closed Duo in landscape
presented WireGuard on its 678 × 466-point outer display. XCTest opened Home,
checked the title, switch and Edit control against the window bounds, and
opened and cancelled the editor. This checks the app’s outer-screen layout.
Physical hinge sensing and the system’s transition to StandBy require separate
observations. [Apple’s Duo app layout guidance](https://developer.apple.com/videos/play/tech-talks/111461/) · [Device Hub layout procedure](https://stackoverflow.com/questions/80014110/iphone-duo-device-hub-how-to-test-when-set-in-tent-mode)

On an iPad Pro 13-inch simulator running iOS 27.2, the source editor accepted
input with the software keyboard visible. Apply and Cancel remained inside
the sheet, Apply rejected an unknown setting, and cancelling returned to the
same profile. All connection changes in these UI checks were simulated.

The earlier six-task suite passed on the Duo’s outer display. Build 28 runs the same mobile suite on iPhone, iPad and Duo, including source editing on all three. The iPad run uses accessibility-large Dynamic Type. The hosted job for each destination records its XCTest counts.

## Storage compatibility

The existing macOS file-based Keychain ACL names the app and its embedded provider. Startup and preference reload keep unreadable profiles intact. A successful explicit profile edit writes a fresh Keychain item before retiring the previous reference. An interrupted operation can leave a recoverable item. The app does not sweep the Keychain at startup. Profiles with a legacy inline configuration retain their stored data. On macOS a legacy inline profile without an owning UID or accessible Keychain reference remains unavailable to the app. Its owner can import a trusted copy of the original configuration.

The proposed data-protection Keychain migration targets MDM account-driven enrollment on macOS. Its author reports a macOS 12 type check but no signed runtime test. Adopting it requires a provisioned app and extension sharing the correct Keychain access group, reads of existing file-based items, and a bidirectional edition-replacement test. The current profiles retain the existing storage convention. [Upstream migration proposal](https://lore-kernel.gnuweeb.org/wireguard/e591acc2-e451-c000-7d85-25d99de77e2f@kilian-ries.de/T/)
