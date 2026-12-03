# [WireGuard](https://www.wireguard.com/) for iOS and macOS

This project contains an application for iOS and for macOS, as well as many components shared between the two of them. You may toggle between the two platforms by selecting the target from within Xcode.

## Building

Use Xcode 27.2 and the [pinned Go compilers](scripts/go-bridge/versions.json).
Run `make build-preview` for the isolated macOS configuration preview,
`make build-modern` for the universal macOS application, and `make test` for
the ordinary qualification suite. [Build profiles, signing and CI instructions](docs/build-signing.md)

## Importing and exporting configurations

To move tunnels from the official WireGuard app, choose **Import from Official WireGuard…** in the Mac File menu or the mobile tunnel list’s actions menu. This opens instructions for exporting a ZIP in the official app, then lets you select it here. The ZIP carries tunnel configurations and private keys. Set up any on-demand activation rules again after importing.

In **New Configuration**, import a single `.conf`, `.txt`, or `.b64` profile or choose a tunnel from an archive. **Edit Configuration** can export the current draft as a `.conf`, including unsaved edits. To transfer several tunnels together, use **Export Tunnels…** on macOS or **Export tunnels…** in iOS and iPadOS Settings. Choose ZIP, tar, or tar compressed with gzip, bzip2, XZ or Zstandard. The bulk importer reads the same formats, including compound filenames such as `.tar.gz` and short forms such as `.tgz`.

Loose and archived `.conf` or `.txt` files accept UTF-8 WireGuard text or one layer of standard Base64 encoding of the complete profile. A `.b64` file requires the encoded form. The filename provides the profile name, so `Office.B64` imports as `Office`. UTF-8 byte-order marks and wrapped Base64 lines are supported. Unrelated `.txt` documents in an archive are ignored. Base64 provides no confidentiality. Exports use ordinary UTF-8 `.conf` files.

Each archived tunnel is a standard WireGuard `.conf` containing its private key. Anyone who can read the archive can read those keys. The importer accepts up to 1,024 entries, 1 MiB per configuration, 16 MiB of member data and 32 MiB for the archive and its decoded tar stream.

## Domain-based DNS

Set `DNSMatchDomains` in the interface section to send matching domain suffixes to the configured tunnel DNS servers. The Apple resolver applies these rules on a split-route tunnel. Profiles without the property retain the original resolver behavior. [Configuration examples, limitations and resolver tests](docs/split-dns.md)

## Testing on hardware

The preview builds support configuration editing and simulated tunnel activity without Developer Program membership. The standalone integration tests exercise the WireGuard engine with real encrypted traffic. The packet-tunnel app extension requires Apple provisioning for device testing. [Network integration tests](docs/go-network-tests.md) · [Installation and hardware qualification](docs/hardware-testing.md)

## WireGuardKit integration

1. In Xcode, use **Add Package Dependencies → Add Local** and select this checkout.
   For a published fork, select its repository and pin the same revision used for the Go bridge.

2. `WireGuardKit` links against `wireguard-go-bridge` library, but it cannot build it automatically
   due to Swift package manager limitations. So it needs a little help from a developer. 
   Please follow the instructions below to create a build target(s) for `wireguard-go-bridge`.
   
   - In Xcode, click File -> New -> Target. Switch to "Other" tab and choose "External Build 
     System".
   - Type in `WireGuardGoBridge<PLATFORM>` under the "Product name", replacing the `<PLATFORM>` 
     placeholder with the name of the platform. For example, when targeting macOS use `macOS`, or 
     when targeting iOS use `iOS`.
     Make sure the build tool is set to: `/usr/bin/make` (default).
   - Under External Build Tool Configuration, set Directory to `Sources/WireGuardKitGo` in the matching checkout. Retain the checkout's `scripts/go-bridge` directory alongside its `Sources` directory.

   - Switch to "Build Settings" and find `SDKROOT`.
     Type in `macosx` if you target macOS, or type in `iphoneos` if you target iOS.
   
3. Go to Xcode project settings and locate your network extension target and switch to 
   "Build Phases" tab.
   
   - Locate "Dependencies" section and hit "+" to add `WireGuardGoBridge<PLATFORM>` replacing 
     the `<PLATFORM>` placeholder with the name of platform matching the network extension 
     deployment target (i.e macOS or iOS).
     
   - Locate the "Link with binary libraries" section and hit "+" to add `WireGuardKit`.
   
4. In Xcode project settings, locate your main bundle app and switch to "Build Phases" tab. 
   Locate the "Link with binary libraries" section and hit "+" to add `WireGuardKit`.
   
5. iOS only: Locate Bitcode settings under your application target, Build settings -> Enable Bitcode, 
   change the corresponding value to "No".
   
Note that if you ship your app for both iOS and macOS, make sure to repeat the steps 2-4 twice, 
once per platform.

## Trademark

“WireGuard” and the “WireGuard” logo are registered trademarks of Jason A. Donenfeld. The dragon artwork in this development fork is derived from the upstream vector. Public use of the fork’s branding requires review under the project’s trademark policy. [WireGuard](https://www.wireguard.com/) · [Trademark policy and permission requests](https://www.wireguard.com/trademark-policy/)

## MIT License

Permission is hereby granted, free of charge, to any person obtaining a copy of
this software and associated documentation files (the "Software"), to deal in
the Software without restriction, including without limitation the rights to
use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies
of the Software, and to permit persons to whom the Software is furnished to do
so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
