# WireGuard engine qualification

Modern macOS and both iOS SDKs use Go 1.27.4. Intel Monterey uses Go 1.26.11. The build checks the exact compiler version, disables automatic toolchain switching, and patches a private GOROOT for each profile. The runtime's Darwin nanotime calls use `mach_continuous_time` on both architectures so elapsed time includes suspend. Sleep and handshake recovery require hardware testing. Reassess Monterey when Go 1.26 stops receiving security fixes. [Go platform requirements](https://go.dev/wiki/MinimumRequirements)

The bridge builds the upstream Go module pinned in `Sources/WireGuardKitGo/go.mod`. Both profiles use the same module. The first build downloads modules with Go checksum verification. For a separate Legacy compiler, set `GO_BINARY=/absolute/path/to/go1.26.11/bin/go` when invoking the Legacy build. The build stores regenerable toolchains, modules and Go caches under `.build/wg-go`. Set `WG_GO_CACHE_ROOT` to move them to another volume.

## Loopback tests

Run `make -C Sources/WireGuardKitGo test` on macOS, or run `make test` for the application tests as well. Two instances of the production Go bridge exchange real WireGuard transport over UDP on loopback. Plaintext IP packets enter and leave through upstream's in-memory test interfaces. The tests assert an authenticated handshake, compare the decrypted IPv4 and IPv6 payloads in both directions, change peers' AllowedIPs, rebind sockets, and exercise repeated startup and shutdown. Failure cases cover invalid settings and descriptors, occupied listen ports and calls after shutdown. A C client links the production archive, checks its embedded revision, calls every exported entry point and verifies logger and error behaviour. The suite also runs the upstream device and connection tests.

## Darwin utun tests

Run `make test-network` on an isolated macOS CI worker or disposable macOS VM with Xcode, the Modern Go compiler and noninteractive sudo. The script builds the test binary as the calling user, then invokes that binary with sudo. The test creates ephemeral peer keys in memory and allocates a fresh Darwin utun through upstream's implementation. The production bridge duplicates and attaches to that descriptor using the same startup function as the C entry point. The peer uses an upstream in-memory interface. The kernel sends real UDP datagrams through the utun and receives authenticated responses from the peer over WireGuard.

Each cycle chooses random point-to-point IPv4 and IPv6 addresses and checks for existing routes. The test configures only its own interface, checks that the kernel selected it for the peer address, and exercises IPv4, peer reconfiguration, socket rebinding and IPv6. Connected host routes disappear when the process closes the utun descriptors, including on process termination. The test checks interface removal after each cycle. Allocation, routing, handshake and traffic errors fail this suite.

These tests use no production profile or provisioning credentials. macOS Network Extension startup, native DNS resolver selection, entitlement acceptance and physical-device transitions each require their own qualification.

On macOS a path change rebinds the engine sockets. The adapter resolves peer hostnames on activation. A connected peer whose DNS record changes can require a restart. Periodic or path-triggered hostname refresh needs separate roaming and split-DNS testing to preserve endpoints learned from authenticated traffic.
