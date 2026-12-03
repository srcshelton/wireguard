# Building, testing and signing

Use an Apple silicon development Mac with Xcode 27.2 (27B52), its macOS and iOS SDKs, Python 3 and a Go compiler matching [the toolchain pins](../scripts/go-bridge/versions.json). Install the matching iOS simulator runtime in Xcode for UI tests. The iPhone Duo requires iOS 27.1 or later. Set `DEVELOPER_DIR` when Xcode is installed outside its usual path. The checked runner image has Xcode 27.2 at `/Applications/Xcode_27.2.app/Contents/Developer`. [GitHub runner inventory](https://github.com/actions/runner-images/blob/main/images/macos/xcode-27-arm64-Readme.md)

```sh
make preflight
make lint
make test
make build-preview
make build-modern
make build-legacy-preview GO_BINARY=/path/to/go1.26.11/bin/go
make build-legacy GO_BINARY=/path/to/go1.26.11/bin/go
make build-ios
make build-simulator
make test-ui
```

`make lint` uses the same macOS checks locally and in qualification CI. It checks tracked Swift, C and Objective-C, public and bridging headers, Python, shell, Go formatting, YAML and GitHub workflows, strict JSON, property lists, strings, Xcode projects and XML assets. Clang analyzes owned C and Objective-C sources for defects. It checks headers with both macOS and iOS SDKs. Third-party implementation sources, generated build products, patches, artwork binaries and prose are outside the source-lint pass. The Go tests and vet checks cover the engine separately.

The first run downloads official SwiftLint, ShellCheck, actionlint and Ruff archives and hash-pinned yamllint wheels into `.build/lint-downloads/`. Each archive is pinned and verified by SHA-256 before extraction. Subsequent runs reuse the verified downloads. The other checks use Xcode, Go and CPython 3.10–3.15 with pip. Existing SwiftLint findings are recorded in `scripts/lint/swiftlint-baseline.json`. New findings fail the check. Run `make test-lint` to exercise the gate against malformed files and code with known defects.

| Profile | Executable and deployment |
| --- | --- |
| preview | Native host architecture, macOS 13+, isolated simulated backend |
| modern | Universal arm64 and x86_64, macOS 13+ |
| legacy-preview | Intel x86_64, macOS 12+, isolated simulated backend for Monterey UI evaluation |
| legacy | Intel x86_64, macOS 12+, same product identity as Modern |
| ios | arm64 iPhone/iPad, iOS 15+ |
| simulator | arm64 and x86_64 iOS Simulator, iOS 15+, isolated simulated backend |

`make build PROFILE=<profile> SIGNING=<mode>` puts the app and a machine-readable signing receipt in `.build/apple/<profile>/`. Open `.build/apple/preview/WireGuard.app` to use the macOS preview. Credential-free production builds compile the provider and retain its requested entitlements. They require Apple provisioning before physical-device VPN use. Only the preview and simulator packages omit the provider and use isolated mock profiles. The host SDK, patched compiler, deployment target and profile determine the build inputs. Keep the local Go module cache between builds. Reassess Legacy when the 1.26 series ceases receiving security fixes or an engine update requires a newer Go compiler.

`make test` runs the signing policy, key generation, profile-storage, split-DNS, archive interoperability and engine tests. The independent archive check uses Python with the standard library’s `compression.zstd` module (3.14 or later), or a `zstd` executable on PATH for older Pythons. `make test-ui` builds the two previews and runs the XCUITests on macOS and disposable iPhone, iPad and available Duo simulators. Use `python3 scripts/test-simulators.py iphone|ipad|duo` to select one family after building the simulator preview. Each mobile destination runs the QR naming and native split-DNS settings checks once, followed by the full interface suite. If a requested runtime is unavailable, the simulator driver identifies the family and exits with status 77. Hosted qualification gives each platform its own job and reports its XCTest pass, failure and skip counts. Extended CI also runs the cross-built Legacy preview on a hosted Intel Mac with macOS 15. Run `scripts/test-interface.sh macos-legacy` after building the Legacy preview to exercise its Intel executable on an Intel Mac or under Rosetta. Monterey runtime qualification uses the physical Intel Mac. `make test-network` exercises actual utun interfaces on an isolated, explicitly designated macOS worker with passwordless sudo. Run `make test-extended` on such a worker for all suites. [Hardware and resolver qualification](hardware-testing.md)

## Apple credentials

A push to a branch under `qualification/` runs the full credential-free matrix, including the Intel and simulator UI jobs. This allows an exact candidate to be tested on the fork without opening a pull request, changing the default branch or invoking the separate signing workflow. Ordinary development branch pushes run the builds and network checks.

`SIGNING=auto` selects Apple signing when the signing environment below is configured. Without those inputs it verifies local signatures and records an advisory. Setting any subset selects credential validation and incomplete inputs fail. `SIGNING=adhoc` explicitly selects local signing. `SIGNING=required` fails unless the requested Apple signing and nested provisioning checks pass. A local ad-hoc signature confers no Apple Network Extension authorization. Distribution with an Apple Ad Hoc profile is a separate operation.

After enrolment, choose a bundle ID you control. Register it and the exact `.network-extension` ID for the provider. On macOS also register the `.login-item-helper` ID. Enable packet tunnel Network Extensions and app groups on the app and provider. Use the iOS `group.<app ID>` group on both targets and enable Access Wi-Fi Information on the iOS app. The Mac targets share `<Team ID>.group.<app ID>`. Sign the Modern and Legacy builds with the same IDs, team and group.

Create an Apple Development certificate with its private key in the local Keychain, register your test devices and generate matching development profiles. For store submission, create an Apple Distribution identity and a separate matching set of App Store profiles. Install the profiles in Xcode. Set these environment variables in the shell:

```sh
export WG_TEAM_ID='your team ID'
export WG_APP_ID='your registered app ID'
export WG_SIGN_IDENTITY='Apple Development'
export WG_APP_PROFILE='app profile name or UUID'
export WG_EXTENSION_PROFILE='provider profile name or UUID'
export WG_HELPER_PROFILE='login helper profile name or UUID'  # macOS only, optional
make build PROFILE=modern SIGNING=required
```

No automatic developer-account updates are requested. For physical iOS development installation, choose the registered device in Xcode's Devices and Simulators or Device Hub and install the verified app. On Mac replace the same signed installation in `/Applications` with tunnels and on-demand rules disabled. A fork with a different signing identity requires explicit configuration import to migrate from the official app.

## Physical iPhone preview with a Personal Team

`make build-device-preview` compiles a locally signed arm64 iOS UI preview. To run it on your own device, sign in with your Apple Account in Xcode Settings → Apple Accounts, connect and pair the device, enable Developer Mode and unlock it. Use the ten-character Personal Team ID and the physical device UDID shown by `xcrun devicectl list devices`.

```sh
make install-device-preview DEVICE=<device-UDID> PREVIEW_TEAM=<team-ID> PROVISION=1
```

The `PROVISION=1` option authorizes Xcode to register this preview ID and device and create or refresh its development profile. Omit it to use existing local provisioning. Free Personal Team profiles expire after seven days. Run the same command again to renew. If Xcode reports that the saved login was rejected, authenticate the account in Xcode and rerun. A device trust prompt may require confirmation on the iPhone. [Apple development-account comparison](https://developer.apple.com/help/account/basics/about-your-developer-account/)

The generated Xcode project under `.build/apple/device-preview/` takes its source and resource memberships from the regular iOS app. Its only target is **WireGuard Preview**, with a team-specific bundle ID, isolated in-memory profiles and simulated tunnel activation. The production app and VPN settings keep their own identity and storage. Before installation, the script checks the device, developer certificate, signed entitlements, expiry, arm64 deployment target and absence of embedded providers. `development-status.json` records the verified signature, installation and launch. The simulator and local device builds need no account access.

## Trusted signing in Actions

Configure protected environments named `apple-{development,app-store}-{ios,macos}`. Restrict deployments to the default branch and require release reviewer approval. Add environment variables `WG_TEAM_ID` and `WG_APP_ID`. Export the identity and private key as a password-protected PKCS#12 file using Keychain Access. Store the following in the matching environment through standard input:

```sh
envname=apple-development-macos
base64 < development.p12 | tr -d '\n' | gh secret set APPLE_CERTIFICATE_BASE64 --env "$envname"
gh secret set APPLE_CERTIFICATE_PASSWORD --env "$envname"
base64 < app.provisionprofile | tr -d '\n' | gh secret set APPLE_APP_PROFILE_BASE64 --env "$envname"
base64 < provider.provisionprofile | tr -d '\n' | gh secret set APPLE_EXTENSION_PROFILE_BASE64 --env "$envname"
base64 < helper.provisionprofile | tr -d '\n' | gh secret set APPLE_HELPER_PROFILE_BASE64 --env "$envname"
```

The macOS helper can use its team-prefixed group without a profile. Supply the helper profile only if the chosen signing configuration uses one. Use iOS `.mobileprovision` files and omit the helper secret from iOS environments. If a profile exceeds GitHub's secret size limit, reduce its device list, or use a separately reviewed external secret store. Keep signing inputs out of the workspace and caches. Dispatch **Provisioned Apple builds** on the trusted default branch, selecting the profile and purpose. The workflow runs qualification, installs credentials in an ephemeral runner keychain, signs the checked-out revision, verifies nested signatures, app groups, profiles and platform metadata, then removes its credentials. Public repositories retain development builds locally only, because the embedded profiles identify devices. [GitHub's Xcode signing guide](https://docs.github.com/en/actions/how-tos/deploy/deploy-to-third-party-platforms/sign-xcode-applications)

For a local App Store submission archive use a clean checkout, distribution profiles and `WG_SIGN_IDENTITY='Apple Distribution' make release PROFILE=modern`. `scripts/package-artifact.sh modern` checks the signed product against its build receipt and packages it with a copy of that receipt and the licence. `SHA256SUMS` covers the ZIP, external receipt and licence as one set. Repackage after a rebuild to refresh the set. The workflow produces submission candidates. Uploading to Apple and publishing releases are separate, authorized operations. Recheck the signature with `codesign --verify --deep --strict <app>`, inspect the status JSON and compare the package checksum with `shasum -a 256 -c SHA256SUMS` in the artifact directory.

The macOS provider is packaged as an app extension. Apple supports App Store distribution for this variant. Direct Developer ID distribution would require a system-extension product, its own provisioning, activation and approval flow, Developer ID signing and notarization. That distribution channel is unavailable in this project. The signing code rejects a Developer ID identity. [Apple TN3134](https://developer.apple.com/documentation/technotes/tn3134-network-extension-provider-deployment)

## macOS update checks

In local and preview builds, **WireGuard → Check for Updates…** asks GitHub for the latest stable release of `srcshelton/wireguard`. The check compares its numeric marketing version and build number, then resolves its tag to a commit. A clean build with matching version and source can be identified even when several development builds share a version number. No stable release, a failed request and a modified checkout each produce a distinct result. The check contacts GitHub only when selected and opens release details on request. [GitHub Releases API](https://docs.github.com/en/rest/releases/releases#get-the-latest-release)

For an authorised fork release, set `VERSION_NAME` and `VERSION_ID` in `Version.xcconfig`, use the corresponding `<version>-<build>` Git tag and run `make verify-update-tag RELEASE_TAG=<version>-<build>` on the clean tagged revision. Publish a stable GitHub Release for that tag and describe the editions and supported installation channels in its notes. A tag, prerelease or CI artifact alone does not advertise a stable release.

Mac App Store builds route the menu command to the App Store, where the user selects **Updates**. The current packet-tunnel app extension supports that distribution channel. Sparkle's direct updates require a separately supported distributable product, a signed update feed, signed application packages and sandbox installer integration. Adding a Sparkle installer to this App Store product would conflict with Apple’s update rules. [Apple’s App Store update instructions](https://support.apple.com/guide/app-store/fir9b01adda3/mac) · [App Review Guidelines §2.4.5](https://developer.apple.com/app-store/review/guidelines/#hardware-compatibility) · [Sparkle publishing](https://sparkle-project.org/documentation/publishing/) · [Sparkle sandbox integration](https://sparkle-project.org/documentation/sandboxing/)
