// SPDX-License-Identifier: MIT
package main

import (
	"crypto/rand"
	"flag"
	"fmt"
	"net"
	"net/netip"
	"os"
	"os/exec"
	"regexp"
	"strings"
	"testing"
	"time"

	"golang.org/x/sys/unix"
	"golang.zx2c4.com/wireguard/tun"
)

var useUTUN = flag.Bool("utun", false, "create temporary point-to-point interfaces on this isolated Mac")

func TestInvalidFD(t *testing.T) {
	f, err := os.Open(os.DevNull)
	if err != nil {
		t.Fatal(err)
	}
	defer f.Close()
	for i := 0; i < 4; i++ {
		if startFromFD("", int32(f.Fd())) >= 0 {
			t.Fatal("accepted a non-utun descriptor")
		}
		if _, err = f.Stat(); err != nil {
			t.Fatal("bridge closed caller's descriptor")
		}
	}
	if startFromFD("", -1) >= 0 {
		t.Fatal("accepted an invalid descriptor")
	}
}

// Darwin route(8) can print ESRCH and return zero when a family has no default route.
func unusedRoute(data string, err error) bool {
	output := strings.TrimSpace(data)
	switch output {
	case "route: writing to routing socket: not in table", "route: writing to routing socket: Network is unreachable":
		return true
	}
	return err == nil && regexp.MustCompile(`(?m)^\s*destination: default\s*$`).MatchString(output)
}

func TestUnusedRoute(t *testing.T) {
	missing := "route: writing to routing socket: not in table\n"
	defaultRoute := "destination: default\nmask: default\n"
	for _, test := range []struct {
		output string
		err    error
		unused bool
	}{
		{missing, nil, true}, {missing, unix.ESRCH, true}, {defaultRoute, nil, true},
		{defaultRoute, unix.EPERM, false}, {"destination: fd00::\n", nil, false},
		{"", nil, false}, {"route: socket: Operation not permitted", unix.EPERM, false},
	} {
		if unusedRoute(test.output, test.err) != test.unused {
			t.Errorf("unexpected route classification for %q, err=%v", test.output, test.err)
		}
	}
}

// Only assign new point-to-point host addresses when no more-specific route
// exists already. Never run a route add/delete or touch an existing interface.
func checkUnused(t *testing.T, ip netip.Addr) {
	t.Helper()
	family := "-inet"
	if ip.Is6() {
		family = "-inet6"
	}
	data, err := exec.Command("/sbin/route", "-n", "get", family, ip.String()).CombinedOutput()
	if !unusedRoute(string(data), err) {
		t.Fatalf("cannot safely use test address %s (route lookup error %v): %s", ip, err, data)
	}
}

func newTestUTUN(t *testing.T) (int32, string) {
	t.Helper()
	iface, err := tun.CreateTUN("utun", 0)
	if err != nil {
		t.Fatalf("cannot allocate Darwin utun: %v", err)
	}
	name, err := iface.Name()
	if err != nil {
		iface.Close()
		t.Fatal(err)
	}
	// Closing every owning descriptor also tears down the interface
	// and its connected routes on SIGKILL or runner cancellation.
	t.Cleanup(func() {
		if err := iface.Close(); err != nil {
			t.Error(err)
		}
		deadline := time.Now().Add(3 * time.Second)
		for time.Now().Before(deadline) {
			if _, err := net.InterfaceByName(name); err != nil {
				return
			}
			time.Sleep(20 * time.Millisecond)
		}
		t.Errorf("temporary interface %s survived teardown", name)
	})
	fd := int32(iface.File().Fd())
	return fd, name
}

func configureHostRoute(t *testing.T, name, family string, local, remote netip.Addr) {
	t.Helper()
	args := []string{name, family, local.String(), remote.String()}
	if family == "inet" {
		args = append(args, "netmask", "255.255.255.255")
	} else {
		args = append(args, "prefixlen", "128")
	}
	args = append(args, "up")
	if data, err := exec.Command("/sbin/ifconfig", args...).CombinedOutput(); err != nil {
		t.Fatalf("ifconfig: %s: %v", data, err)
	}
	// Darwin IPv6 duplicate address detection may briefly keep a
	// new address tentative. Wait for that flag to clear.
	if family == "inet6" {
		deadline := time.Now().Add(3 * time.Second)
		for {
			data, err := exec.Command("/sbin/ifconfig", name).CombinedOutput()
			if err != nil {
				t.Fatal(err)
			}
			if !strings.Contains(string(data), "tentative") {
				break
			}
			if time.Now().After(deadline) {
				t.Fatal("IPv6 address remained tentative")
			}
			time.Sleep(50 * time.Millisecond)
		}
	}
	// Verify the kernel selected the temporary interface before sending
	// any plaintext probe. Do not fall back to a less specific route.
	route, err := exec.Command("/sbin/route", "-n", "get", "-"+family, remote.String()).CombinedOutput()
	routedHere := regexp.MustCompile(`(?m)^\s*interface: ` + regexp.QuoteMeta(name) + `\s*$`).Match(route)
	if err != nil || !routedHere {
		t.Fatalf("peer host route does not use %s: %s", name, route)
	}
}

func TestDarwinUTUN(t *testing.T) {
	if !*useUTUN {
		t.Skip("requires explicitly selected isolated macOS networking test")
	}
	if os.Geteuid() != 0 {
		t.Fatal("utun qualification requires root")
	}
	if os.Getenv("WG_TUN_NAME_FILE") != "" {
		t.Fatal("unset WG_TUN_NAME_FILE")
	}
	for cycle := 0; cycle < 3; cycle++ {
		t.Run(fmt.Sprintf("cycle-%d", cycle), func(t *testing.T) {
			var suffix [8]byte
			if _, err := rand.Read(suffix[:]); err != nil {
				t.Fatal(err)
			}
			v4 := netip.AddrFrom4([4]byte{198, 18, suffix[0], suffix[1]&0xfc | 1})
			prefix := [16]byte{0xfd}
			copy(prefix[1:9], suffix[:])
			prefix[15] = 1
			v6 := netip.AddrFrom16(prefix)
			local := []netip.Addr{v4, v6}
			remote := []netip.Addr{v4.Next(), v6.Next()}
			for i := range local {
				checkUnused(t, local[i])
				checkUnused(t, remote[i])
			}
			fd, name := newTestUTUN(t)
			if startFromFD("invalid", fd) >= 0 {
				t.Fatal("accepted invalid initial settings")
			}
			if _, err := unix.FcntlInt(uintptr(fd), unix.F_GETFD, 0); err != nil {
				t.Fatal("lost caller's utun descriptor")
			}
			cfg, pub := peerSettings(t)
			native := trackPeer(t, startFromFD(cfg, fd), pub)
			peer, wire := startChannel(t)
			for i, family := range []string{"inet", "inet6"} {
				configureHostRoute(t, name, family, local[i], remote[i])
				configure(t, native, peer, remote[i])
				configure(t, peer, native, local[i])
				if i > 0 {
					rebind(t, native.handle)
				}
				echoDatagram(t, wire, local[i], remote[i])
				if configInt(t, native.handle, "last_handshake_time_sec") == 0 || configInt(t, peer.handle, "last_handshake_time_sec") == 0 {
					t.Fatal("no authenticated handshake")
				}
			}
		})
	}
}
