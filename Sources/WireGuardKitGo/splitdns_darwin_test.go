// SPDX-License-Identifier: MIT
//go:build splitdns

package main

import (
	"bytes"
	"context"
	"crypto/rand"
	"flag"
	"fmt"
	"net"
	"net/netip"
	"os"
	"os/exec"
	"regexp"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"golang.org/x/net/dns/dnsmessage"
	"golang.zx2c4.com/wireguard/device"
	"golang.zx2c4.com/wireguard/tun/netstack"
)

// Each resolver is authoritative only for this run's private namespace.
// The tunnel server's socket is bound inside the remote peer's userspace stack.
type dnsRecorder struct {
	mu       sync.Mutex
	queries  map[string]int
	drop     atomic.Bool
	lastByte byte
}

func (s *dnsRecorder) counts(name, key string) (int, int) {
	s.mu.Lock()
	defer s.mu.Unlock()
	total := 0
	for question, count := range s.queries {
		if strings.HasPrefix(question, name+" ") {
			total += count
		}
	}
	if key == "" {
		return total, total
	}
	return s.queries[key], total
}

func serveTestDNS(t *testing.T, conn net.PacketConn, label, zone string, lastByte byte) *dnsRecorder {
	t.Helper()
	s := &dnsRecorder{queries: make(map[string]int), lastByte: lastByte}
	done := make(chan struct{})
	go func() {
		defer close(done)
		buf := make([]byte, 4096)
		for {
			n, from, err := conn.ReadFrom(buf)
			if err != nil {
				return
			}
			var msg dnsmessage.Message
			if msg.Unpack(buf[:n]) != nil || msg.Response || len(msg.Questions) != 1 {
				continue
			}
			q := msg.Questions[0]
			name := strings.ToLower(q.Name.String())
			if !strings.HasSuffix(name, "."+zone+".") {
				continue
			}
			key := name + " " + q.Type.String()
			s.mu.Lock()
			s.queries[key]++
			s.mu.Unlock()
			drop := s.drop.Load()
			t.Logf("DNS server=%s query=%s drop=%t", label, key, drop)
			if drop {
				continue
			}
			reply := dnsmessage.Message{Header: dnsmessage.Header{ID: msg.ID, Response: true, Authoritative: true, RecursionDesired: msg.RecursionDesired, RecursionAvailable: true}, Questions: msg.Questions}
			rr := dnsmessage.Resource{Header: dnsmessage.ResourceHeader{Name: q.Name, Class: dnsmessage.ClassINET}}
			switch q.Type {
			case dnsmessage.TypeA:
				rr.Body = &dnsmessage.AResource{A: [4]byte{192, 0, 2, lastByte}}
			case dnsmessage.TypeAAAA:
				rr.Body = &dnsmessage.AAAAResource{AAAA: [16]byte{0x3f, 0xff, 15: lastByte}}
			}
			if rr.Body != nil {
				reply.Answers = []dnsmessage.Resource{rr}
			}
			wire, err := reply.Pack()
			if err == nil {
				_, err = conn.WriteTo(wire, from)
			}
			if err != nil {
				t.Errorf("%s DNS response: %v", label, err)
				return
			}
		}
	}()
	t.Cleanup(func() { conn.Close(); <-done })
	return s
}

// Scope both resolvers to unique .test suffixes. The parent acts as ordinary
// DNS for this experiment without touching the runner's default DNS or routes.
// scutil owns a temporary dynamic-store key: even killing the parent closes
// its stdin, ends its store session and automatically withdraws the rule.
func matchResolver(t *testing.T, domain string, addr net.Addr) {
	t.Helper()
	endpoint, err := netip.ParseAddrPort(addr.String())
	if err != nil {
		t.Fatal(err)
	}
	cmd := exec.Command("/usr/sbin/scutil")
	in, err := cmd.StdinPipe()
	if err != nil {
		t.Fatal(err)
	}
	var diagnostic bytes.Buffer
	cmd.Stdout, cmd.Stderr = &diagnostic, &diagnostic
	if err = cmd.Start(); err != nil {
		t.Fatal(err)
	}
	visible := regexp.MustCompile("(?m)^\\s*domain\\s*:\\s*" + regexp.QuoteMeta(domain) + "\\s*$")
	wait := func(want bool) {
		deadline := time.Now().Add(10 * time.Second)
		for {
			view, err := exec.Command("/usr/sbin/scutil", "--dns").Output()
			if err != nil {
				t.Fatal(err)
			}
			if visible.Match(view) == want {
				return
			}
			if time.Now().After(deadline) {
				t.Fatalf("resolver %s did not reach visible=%t", domain, want)
			}
			time.Sleep(100 * time.Millisecond)
		}
	}
	t.Cleanup(func() {
		in.Close()
		err := cmd.Wait()
		if err != nil || strings.TrimSpace(diagnostic.String()) != "" {
			t.Logf("scutil %s: %v %s", domain, err, diagnostic.String())
		}
		wait(false)
	})
	_, err = fmt.Fprintf(in, "d.init\nd.add ServerAddresses * %s\nd.add ServerPort # %d\nd.add SupplementalMatchDomains * %s\nd.add SupplementalMatchDomainsNoSearch # 1\nadd State:/Network/Service/%s/DNS temporary\n", endpoint.Addr(), endpoint.Port(), domain, domain)
	if err != nil {
		t.Fatal(err)
	}
	wait(true)
}

var recordProbe = flag.String("dns-record-probe", "", "native DNSServiceQueryRecord helper")

const libcProbe = `
import socket, sys
family = {"A": socket.AF_INET, "AAAA": socket.AF_INET6}[sys.argv[2]]
try:
    records = socket.getaddrinfo(sys.argv[1], None, family, socket.SOCK_DGRAM)
except socket.gaierror as err:
    print("gaierror", err.errno)
else:
    print(" ".join(sorted({r[4][0] for r in records})))
`

func TestDarwinSplitDNS(t *testing.T) {
	if !*useUTUN {
		t.Skip("requires explicitly selected isolated macOS networking test")
	}
	if *recordProbe == "" {
		t.Fatal("missing DNSServiceQueryRecord helper")
	}
	if os.Geteuid() != 0 || os.Getenv("WG_TUN_NAME_FILE") != "" {
		t.Fatal("requires root and an unset WG_TUN_NAME_FILE")
	}
	var nonce [8]byte
	if _, err := rand.Read(nonce[:]); err != nil {
		t.Fatal(err)
	}
	zone := fmt.Sprintf("wg-%x.test", nonce)
	local := netip.AddrFrom4([4]byte{198, 18, nonce[0], nonce[1]&0xfc | 1})
	remote := local.Next()
	v6 := [16]byte{0xfd}
	copy(v6[1:9], nonce[:])
	v6[15] = 1
	local6 := netip.AddrFrom16(v6)
	remote6 := local6.Next()
	for _, addr := range []netip.Addr{local, remote, local6, remote6} {
		checkUnused(t, addr)
	}

	socket, err := net.ListenPacket("udp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	ordinary := serveTestDNS(t, socket, "ordinary", zone, 10)
	tun, stack, err := netstack.CreateNetTUN([]netip.Addr{remote, remote6}, nil, 1420)
	if err != nil {
		t.Fatal(err)
	}
	cfg, pub := peerSettings(t)
	peer := trackPeer(t, startDevice(cfg, tun, device.NewLogger(device.LogLevelSilent, "")), pub)
	peerSocket, err := stack.ListenUDPAddrPort(netip.AddrPortFrom(remote, 53))
	if err != nil {
		t.Fatal(err)
	}
	vpn := serveTestDNS(t, peerSocket, "tunnel", zone, 20)

	type observation struct {
		name, key string
		server    *dnsRecorder
	}
	var observations []observation
	var lock sync.Mutex
	probe := func(t *testing.T, phase string, matched *dnsRecorder, failure bool) {
		t.Helper()
		var probes sync.WaitGroup
		for _, suffix := range []string{"vpn", "notvpn"} {
			server := ordinary
			if suffix == "vpn" {
				server = matched
			}
			for _, kind := range []string{"A", "AAAA", "record-AAAA"} {
				probes.Add(1)
				go func() {
					defer probes.Done()
					name := strings.ToLower(phase+"-"+kind) + "." + suffix + "." + zone + "."
					ctx, cancel := context.WithTimeout(context.Background(), 90*time.Second)
					defer cancel()
					method := "getaddrinfo"
					key := name + " Type" + kind
					command := exec.CommandContext(ctx, "/usr/bin/python3", "-I", "-c", libcProbe, name, kind)
					if kind == "record-AAAA" {
						method = "DNSServiceQueryRecord"
						key = name + " TypeAAAA"
						command = exec.CommandContext(ctx, *recordProbe, name)
					}
					data, err := command.CombinedOutput()
					answer := strings.TrimSpace(string(data))
					t.Logf("%s phase=%s name=%s type=%s result=%q", method, phase, name, kind, answer)
					// Darwin can request A for AF_INET6 and return a mapped address.
					// An explicit DNSServiceQueryRecord AAAA must always have a logged AAAA.
					if kind == "AAAA" {
						switch {
						case strings.HasPrefix(answer, "::ffff:"):
							key = name + " TypeA"
						case failure && suffix == "vpn":
							key = "" // At least one type must reach the intended server.
						}
					}
					lock.Lock()
					observations = append(observations, observation{name, key, server})
					lock.Unlock()
					if err != nil {
						t.Errorf("native lookup %s %s: %v (%v)", name, kind, err, ctx.Err())
						return
					}
					if failure && suffix == "vpn" {
						if !strings.HasPrefix(answer, "gaierror ") && !strings.HasPrefix(answer, "dns-error ") {
							t.Errorf("unexpected answer during outage: %s", answer)
						}
					} else {
						want := fmt.Sprintf("192.0.2.%d", server.lastByte)
						if kind != "A" {
							want = fmt.Sprintf("3fff::%x", server.lastByte)
						}
						if kind == "AAAA" && strings.HasPrefix(answer, "::ffff:") {
							want = fmt.Sprintf("::ffff:192.0.2.%d", server.lastByte)
						}
						if answer != want {
							t.Errorf("%s: expected %s, got %s", key, want, answer)
						}
					}
				}()
			}
		}
		probes.Wait()
	}

	matchResolver(t, zone, socket.LocalAddr())
	probe(t, "baseline", ordinary, false)
	t.Run("active tunnel", func(t *testing.T) {
		fd, name := newTestUTUN(t)
		cfg, pub := peerSettings(t)
		native := trackPeer(t, startFromFD(cfg, fd), pub)
		configureHostRoute(t, name, "inet", local, remote)
		configureHostRoute(t, name, "inet6", local6, remote6)
		configure(t, native, peer, remote, remote6)
		configure(t, peer, native, local, local6)
		matchResolver(t, "vpn."+zone, peerSocket.LocalAddr())
		probe(t, "active", vpn, false)
		if configInt(t, native.handle, "last_handshake_time_sec") == 0 || configInt(t, peer.handle, "last_handshake_time_sec") == 0 {
			t.Error("missing authenticated handshake")
		}
		vpn.drop.Store(true)
		probe(t, "failure", vpn, true)
		vpn.drop.Store(false)
		probe(t, "recovery", vpn, false)
	})
	checkUnused(t, remote)
	checkUnused(t, remote6)
	probe(t, "disconnect", ordinary, false)
	for _, o := range observations {
		a, allOrdinary := ordinary.counts(o.name, o.key)
		b, allTunnel := vpn.counts(o.name, o.key)
		t.Logf("name=%s expected_query=%q ordinary=%d tunnel=%d all_types_ordinary=%d all_types_tunnel=%d", o.name, o.key, a, b, allOrdinary, allTunnel)
		if (o.server == ordinary && (a == 0 || allTunnel != 0)) || (o.server == vpn && (b == 0 || allOrdinary != 0)) {
			t.Errorf("wrong resolver logs for %s", o.key)
		}
	}
}
