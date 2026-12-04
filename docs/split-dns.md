# Native split DNS

`DNSMatchDomains` is an Apple-client extension in the wg-quick-style interface
section. Other clients may reject the directive. For example, with a test
resolver reachable through a peer's allowed IPs:

```ini
[Interface]
# Include the usual private key and tunnel address.
DNS = 192.0.2.53, 3fff:1::53, office.test
DNSMatchDomains = office.test, lab.test
```

Both suffixes use the same server list. A match covers the suffix itself and
its subdomains, on label boundaries. The optional name in `DNS` is a search
suffix for short names. The client sets Apple's `searchDomains` independently
and sets `matchDomainsNoSearch` for explicit matches. To request both kinds of
behavior, list a suffix in both fields. Ensure the routing configuration
reaches every tunnel DNS server.

Match suffixes are ASCII hostname labels of 1–63 characters, up to 253
characters in total without a terminal dot. Use the ASCII IDNA form for an
internationalized name. Case and one terminal dot are normalized. Repeated
properties append in order; duplicates retain their first position. Empty
entries, wildcards, address literals, all-numeric suffixes, invalid labels
and match lists without a DNS server address are rejected. Omit the property
to retain the existing resolver policy. With servers configured, that policy
sets the match list to the empty-string default domain.

Apple documents that a VPN which becomes the default route also becomes the
default resolver, even when it supplies explicit match domains. A single
packet tunnel accepts one DNS settings object. Use conditional forwarding at
a tunnel-accessible DNS server when different suffixes need different
upstream servers. [Apple resolver selection](https://developer.apple.com/documentation/networkextension/nednssettings/matchdomains)
and [tunnel DNS settings](https://developer.apple.com/documentation/networkextension/netunnelnetworksettings/dnssettings).

The configuration and UI integration builds on Frank Riley's work in
[wireguard-apple PR 11](https://github.com/WireGuard/wireguard-apple/pull/11),
based on work by Stephen Larew. This client preserves the pre-existing
default resolver settings when the property is absent.

## Verification

Run `scripts/test-dns.sh` on macOS with Xcode selected. It exercises import,
round-trip export, editor validation, UAPI readback, syntax highlighting and
the actual Apple settings objects without installing a resolver. The same suite runs against the iOS framework in the ordinary iPhone simulator job. To run it on an already booted simulator, pass its UDID to `scripts/test-dns.sh`. Both platforms verify that Apple’s secure archiver preserves the resolver addresses, match domains, search suffixes and search policy.

### Hosted two-resolver test

On a disposable Mac, `make test-network` also runs `TestDarwinSplitDNS`.
It installs a temporary supplemental resolver for a random subdomain of
`.test` and a more specific resolver for the `vpn` child while the test
tunnel is active. The parent represents ordinary DNS within the fixture.
The runner keeps its original default DNS service and default routes.
The child resolver listens inside the remote WireGuard peer. Each server
logs the query name and type. Native `getaddrinfo` lookups use unique
absolute names and the two servers return distinguishable zero-TTL A and
AAAA records. The fixture also issues explicit AAAA requests through Apple's
`DNSServiceQueryRecord` without specifying a server. An IPv6 application lookup
can return an IPv4-mapped answer on macOS. The logs distinguish this from
a DNS AAAA answer and check every query type for wrong-server delivery.
The failure phase silently drops requests at the tunnel
resolver while its peer stays up, then restores replies before disconnect.
The test compares both servers' logs, including for the nonmatching
`notvpn` sibling, across all phases. The dynamic-store entries disappear
when their owning sessions close. The runner log retains the observations.

This exercises macOS resolver selection and the production WireGuard Go bridge.
The fixture publishes its DNS rules directly. Testing the app's own publication
and removal through `setTunnelNetworkSettings` requires its provisioned
packet-tunnel extension.

### Provisioned provider test

To verify resolver selection on a **dedicated test device** with an approved
packet tunnel, use an isolated dual-stack network:

1. Configure two controlled recursive resolvers with query logging, one as the
   device's ordinary DNS service and one behind the test peer. Have both
   answer wildcard A and AAAA for `lab.test`, `office.test`, `notlab.test`
   and `lab.test.example.test`. Return distinguishable answers, for example
   `192.0.2.10` and `3fff:1::10` from the ordinary resolver and
   `192.0.2.20` and `3fff:1::20` from the VPN resolver. Also configure
   wildcard answers under `deep.lab.test` and records at each zone apex.
   Use TTL 0 and fresh query labels each time. Keep other VPNs, encrypted DNS
   profiles and browser DNS overrides out of this fixture.
2. Before activation, record the answers and which resolver received each
   query. On macOS save `scutil --dns` output for comparison. Use the system
   resolver through `socket.getaddrinfo`; direct server queries with `dig`
   bypass resolver selection. The following command takes the phase as its
   argument and queries both address families:

   ```sh
   python3 - baseline <<'PY'
   import secrets, socket, sys
   label = sys.argv[1] + "-" + secrets.token_hex(5)
   for suffix in ("lab.test", "deep.lab.test", "office.test", "notlab.test",
                  "lab.test.example.test"):
       name = f"{label}.{suffix}."
       for family in (socket.AF_INET, socket.AF_INET6):
           replies = socket.getaddrinfo(name, None, family, socket.SOCK_DGRAM)
           print(name, family.name, sorted({record[4][0] for record in replies}))
   PY
   ```

3. Activate the example with split routes to both resolver addresses. Repeat
   the queries with a fresh phase. Require VPN replies for the first three
   suffixes and ordinary replies for the last two. Verify matching A and AAAA
   QNAMEs appear only in the intended resolver's log. Query an apex directly.
   Resolve a fresh unqualified label without a terminal dot. Check the logged
   expansion uses `office.test` and that `lab.test` was not appended by the
   VPN. On iOS, run equivalent `getaddrinfo` queries from a native test client
   on the device and retain the same server-side observations.
4. Change the match list to `office.test`, reapply and repeat. Require the
   previously matched `lab.test` names to use the ordinary resolver. Stop the
   tunnel DNS **service** in the fixture and repeat with fresh names under
   `office.test`. Record elapsed timeout, any successful answer and both query
   logs. A match sent to the ordinary resolver is a leak. Restore the service.
5. On this disposable test network only, repeat with default IPv4 and IPv6
   tunnel routes. Record the actual default resolver on this OS, including
   queries outside the match list. Deactivate, compare resolver settings with
   baseline and repeat with fresh names. Require all queries to return to the
   ordinary resolver and the VPN resolver to receive none. Remove only the
   disposable profile.

These device checks qualify native resolver behavior on the tested OS and
network. Compiling settings and exchanging encrypted packets over utun give
separate evidence.
