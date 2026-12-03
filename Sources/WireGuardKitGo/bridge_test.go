// SPDX-License-Identifier: MIT
package main

import (
	"bytes"
	"crypto/ecdh"
	"crypto/rand"
	"encoding/binary"
	"fmt"
	"net"
	"net/netip"
	"os"
	"strconv"
	"strings"
	"testing"
	"time"

	"golang.zx2c4.com/wireguard/device"
	"golang.zx2c4.com/wireguard/tun/tuntest"
)

type testPeer struct {
	handle int32
	public []byte
	port   int
}

func peerSettings(t *testing.T) (string, []byte) {
	t.Helper()
	key, err := ecdh.X25519().GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	return fmt.Sprintf("private_key=%x\nlisten_port=0\n", key.Bytes()), key.PublicKey().Bytes()
}

func configInt(t *testing.T, handle int32, key string) int {
	t.Helper()
	cfg, ok := getConfig(handle)
	if ok {
		for _, line := range strings.Split(cfg, "\n") {
			if value, found := strings.CutPrefix(line, key+"="); found {
				n, err := strconv.Atoi(value)
				if err == nil {
					return n
				}
			}
		}
	}
	t.Fatalf("missing integer %s for handle %d", key, handle)
	return 0
}

func trackPeer(t *testing.T, handle int32, public []byte) testPeer {
	t.Helper()
	if handle < 0 {
		t.Fatal("could not start test peer")
	}
	t.Cleanup(func() { wgTurnOff(handle) })
	return testPeer{handle, public, configInt(t, handle, "listen_port")}
}

func startChannel(t *testing.T) (testPeer, *tuntest.ChannelTUN) {
	t.Helper()
	cfg, public := peerSettings(t)
	networkInterface := tuntest.NewChannelTUN()
	logger := device.NewLogger(device.LogLevelSilent, "")
	id := startDevice(cfg, networkInterface.TUN(), logger)
	return trackPeer(t, id, public), networkInterface
}

func configure(t *testing.T, local, remote testPeer, allowed ...netip.Addr) {
	t.Helper()
	cfg := fmt.Sprintf("replace_peers=true\npublic_key=%x\nendpoint=127.0.0.1:%d\n", remote.public, remote.port)
	for _, addr := range allowed {
		cfg += fmt.Sprintf("allowed_ip=%s/%d\n", addr, addr.BitLen())
	}
	if result := setConfig(local.handle, cfg); result != 0 {
		t.Fatalf("peer configuration failed: %d", result)
	}
}

func sendPacket(t *testing.T, networkInterface *tuntest.ChannelTUN, packet []byte) {
	t.Helper()
	select {
	case networkInterface.Outbound <- packet:
	case <-time.After(3 * time.Second):
		t.Fatal("timed out submitting packet")
	}
}

func receivePacket(t *testing.T, networkInterface *tuntest.ChannelTUN) []byte {
	t.Helper()
	select {
	case packet := <-networkInterface.Inbound:
		return packet
	case <-time.After(8 * time.Second):
		t.Fatal("timed out receiving decrypted packet")
		return nil
	}
}

func testPacket(src, dst netip.Addr) []byte {
	if src.Is4() {
		return tuntest.Ping(dst, src)
	}
	// No Next Header, with the marker in the traffic class/flow label.
	packet := make([]byte, 40)
	packet[0], packet[3], packet[6], packet[7] = 0x60, 0x13, 59, 64
	copy(packet[8:24], src.AsSlice())
	copy(packet[24:40], dst.AsSlice())
	return packet
}

func rebind(t *testing.T, id int32) {
	t.Helper()
	wgBumpSockets(id)
	limit := time.Now().Add(6 * time.Second)
	for {
		registry.RLock()
		busy := registry.tunnels[id].rebinding
		registry.RUnlock()
		if !busy {
			return
		}
		if time.Now().After(limit) {
			t.Fatal("socket rebind timed out")
		}
		time.Sleep(time.Millisecond)
	}
}

func TestLoopback(t *testing.T) {
	// Both real engine devices use ordinary UDP sockets. Only the plaintext
	// packet interfaces are in memory. This needs no route or VPN permission.
	for cycle := 0; cycle < 3; cycle++ {
		t.Run(strconv.Itoa(cycle), func(t *testing.T) {
			a, ta := startChannel(t)
			b, tb := startChannel(t)
			ipsA := []netip.Addr{netip.MustParseAddr("192.0.2.1"), netip.MustParseAddr("3fff:1::1")}
			ipsB := []netip.Addr{netip.MustParseAddr("192.0.2.2"), netip.MustParseAddr("3fff:1::2")}
			for i := range ipsA {
				if i > 0 {
					rebind(t, a.handle)
				}
				configure(t, a, b, ipsB[i])
				configure(t, b, a, ipsA[i])
				forward, back := testPacket(ipsA[i], ipsB[i]), testPacket(ipsB[i], ipsA[i])
				sendPacket(t, ta, forward)
				if !bytes.Equal(receivePacket(t, tb), forward) {
					t.Fatal("forward packet mismatch")
				}
				sendPacket(t, tb, back)
				if !bytes.Equal(receivePacket(t, ta), back) {
					t.Fatal("return packet mismatch")
				}
				for _, p := range []testPeer{a, b} {
					if configInt(t, p.handle, "last_handshake_time_sec") == 0 {
						t.Fatal("missing authenticated handshake")
					}
				}
			}
		})
	}
}

func TestPeerEndpointChangesAddressFamily(t *testing.T) {
	a, ta := startChannel(t)
	b, tb := startChannel(t)
	left := netip.MustParseAddr("192.0.2.1")
	right := netip.MustParseAddr("192.0.2.2")
	configure(t, a, b, right)
	configure(t, b, a, left)
	exchange := func(from, to *tuntest.ChannelTUN, packet []byte) {
		t.Helper()
		sendPacket(t, from, packet)
		if !bytes.Equal(receivePacket(t, to), packet) {
			t.Fatal("incorrect decrypted payload")
		}
	}
	forward, back := testPacket(left, right), testPacket(right, left)
	exchange(ta, tb, forward)
	exchange(tb, ta, back)
	handshake := configInt(t, a.handle, "last_handshake_time_sec")
	received := configInt(t, a.handle, "rx_bytes")
	// Change just the endpoint of the existing authenticated peer. Its remote
	// side can learn the new path from the next authenticated packet.
	settings := fmt.Sprintf("public_key=%x\nupdate_only=true\nendpoint=[::1]:%d\n", b.public, b.port)
	if code := setConfig(a.handle, settings); code != 0 {
		t.Fatalf("endpoint update failed: %d", code)
	}
	exchange(ta, tb, forward)
	exchange(tb, ta, back)
	if handshake == 0 || configInt(t, a.handle, "last_handshake_time_sec") != handshake || configInt(t, a.handle, "rx_bytes") <= received {
		t.Fatal("endpoint update failed to preserve the active session")
	}
}

// Each pair uses its own authenticated session in the same bridge process.
// Stopping or rebinding one tunnel must leave the other usable.
func TestIndependentTunnelLifetimes(t *testing.T) {
	a, ta := startChannel(t)
	b, tb := startChannel(t)
	c, tc := startChannel(t)
	d, td := startChannel(t)
	left := netip.MustParseAddr("192.0.2.1")
	right := netip.MustParseAddr("192.0.2.2")
	configure(t, a, b, right)
	configure(t, b, a, left)
	configure(t, c, d, right)
	configure(t, d, c, left)

	exchange := func(from, to *tuntest.ChannelTUN, src, dst netip.Addr) {
		t.Helper()
		packet := testPacket(src, dst)
		sendPacket(t, from, packet)
		if !bytes.Equal(receivePacket(t, to), packet) {
			t.Fatal("wrong payload on independent tunnel")
		}
	}
	exchange(ta, tb, left, right)
	exchange(tc, td, left, right)
	rebind(t, a.handle)
	exchange(tb, ta, right, left)
	wgTurnOff(a.handle)
	wgTurnOff(b.handle)
	exchange(td, tc, right, left)
	exchange(tc, td, left, right)
}

func TestCleanup(t *testing.T) {
	// Warm up the runtime's poller before comparing descriptor counts.
	valid, _ := startChannel(t)
	wgTurnOff(valid.handle)
	fdCount := func() int {
		files, err := os.ReadDir("/dev/fd")
		if err != nil {
			t.Fatal(err)
		}
		return len(files)
	}
	before := fdCount()
	for i := 0; i < 4; i++ {
		if setConfig(-1, "") == 0 {
			t.Fatal("accepted unknown handle")
		}
		if id := startDevice("invalid", tuntest.NewChannelTUN().TUN(), device.NewLogger(device.LogLevelSilent, "")); id >= 0 {
			wgTurnOff(id)
			t.Fatal("accepted invalid configuration")
		}
		p, _ := startChannel(t)
		if setConfig(p.handle, "invalid") == 0 {
			t.Fatal("accepted invalid configuration update")
		}
		wgBumpSockets(p.handle)
		wgTurnOff(p.handle)
		if _, ok := getConfig(p.handle); ok {
			t.Fatal("closed handle still usable")
		}
	}
	if after := fdCount(); after > before {
		t.Fatalf("descriptor count grew from %d to %d", before, after)
	}
}

func TestOccupiedListenPort(t *testing.T) {
	held, err := net.ListenUDP("udp4", &net.UDPAddr{IP: net.IPv4zero})
	if err != nil {
		t.Fatal(err)
	}
	defer held.Close()
	cfg := fmt.Sprintf("listen_port=%d\n", held.LocalAddr().(*net.UDPAddr).Port)
	if id := startDevice(cfg, tuntest.NewChannelTUN().TUN(), device.NewLogger(device.LogLevelSilent, "")); id >= 0 {
		wgTurnOff(id)
		t.Fatal("started a tunnel whose UDP socket could not bind")
	}
}

// Capture the real UDP payload sent by the kernel and return a reply with
// source/destination swapped. Exchanging both addresses and ports preserves
// the IPv4 header and UDP pseudo-header checksums.
func echoDatagram(t *testing.T, networkInterface *tuntest.ChannelTUN, local, remote netip.Addr) {
	t.Helper()
	conn, err := net.ListenUDP("udp", &net.UDPAddr{IP: local.AsSlice()})
	if err != nil {
		t.Fatal(err)
	}
	defer conn.Close()
	if err := conn.SetDeadline(time.Now().Add(10 * time.Second)); err != nil {
		t.Fatal(err)
	}
	token := make([]byte, 24)
	if _, err := rand.Read(token); err != nil {
		t.Fatal(err)
	}
	if _, err = conn.WriteToUDP(token, &net.UDPAddr{IP: remote.AsSlice(), Port: 43001}); err != nil {
		t.Fatal(err)
	}
	for {
		packet := receivePacket(t, networkInterface)
		offset, src, dst := 40, 8, 24
		if local.Is4() {
			offset, src, dst = 20, 12, 16
		}
		n := local.BitLen() / 8
		if len(packet) != offset+8+len(token) || !bytes.Equal(packet[offset+8:], token) {
			continue
		}
		if !bytes.Equal(packet[src:src+n], local.AsSlice()) || !bytes.Equal(packet[dst:dst+n], remote.AsSlice()) ||
			binary.BigEndian.Uint16(packet[offset+2:]) != 43001 {
			t.Fatal("unexpected IP/UDP header")
		}
		copy(packet[src:src+n], remote.AsSlice())
		copy(packet[dst:dst+n], local.AsSlice())
		for j := 0; j < 2; j++ {
			packet[offset+j], packet[offset+2+j] = packet[offset+2+j], packet[offset+j]
		}
		sendPacket(t, networkInterface, packet)
		break
	}
	read := make([]byte, 100)
	n, peer, err := conn.ReadFromUDP(read)
	if err != nil {
		t.Fatal(err)
	}
	if !bytes.Equal(read[:n], token) || !peer.IP.Equal(remote.AsSlice()) || peer.Port != 43001 {
		t.Fatal("incorrect UDP reply")
	}
}
