/* SPDX-License-Identifier: MIT
 *
 * Copyright (C) 2018-2019 Jason A. Donenfeld <Jason@zx2c4.com>. All Rights Reserved.
 */

package main

// #include <stdlib.h>
// #include <sys/types.h>
// static void callLogger(void *func, void *ctx, int level, const char *msg)
// {
// 	((void(*)(void *, int, const char *))func)(ctx, level, msg);
// }
import "C"

import (
	"fmt"
	"math"
	"os"
	"os/signal"
	"runtime"
	"runtime/debug"
	"strings"
	"sync"
	"time"
	"unsafe"

	"golang.org/x/sys/unix"
	"golang.zx2c4.com/wireguard/conn"
	"golang.zx2c4.com/wireguard/device"
	"golang.zx2c4.com/wireguard/tun"
)

var callback struct {
	sync.RWMutex
	function, context unsafe.Pointer
}

type CLogger int

func cstring(s string) *C.char {
	b, err := unix.BytePtrFromString(s)
	if err != nil {
		b := [1]C.char{}
		return &b[0]
	}
	return (*C.char)(unsafe.Pointer(b))
}

func (l CLogger) Printf(format string, args ...interface{}) {
	callback.RLock()
	defer callback.RUnlock()
	if callback.function != nil {
		C.callLogger(callback.function, callback.context, C.int(l), cstring(fmt.Sprintf(format, args...)))
	}
}

type tunnelHandle struct {
	*device.Device
	*device.Logger
	rebinding bool
	stopped   chan struct{}
	workers   sync.WaitGroup
}

var registry = struct {
	sync.RWMutex
	next    int32
	tunnels map[int32]*tunnelHandle
}{tunnels: make(map[int32]*tunnelHandle)}

func init() {
	signals := make(chan os.Signal, 1)
	signal.Notify(signals, unix.SIGUSR2)
	go func() {
		buf := make([]byte, os.Getpagesize())
		for range signals {
			n := runtime.Stack(buf, true)
			CLogger(0).Printf("%s", buf[:n])
		}
	}()
}

//export wgSetLogger
func wgSetLogger(context, loggerFn unsafe.Pointer) {
	callback.Lock()
	defer callback.Unlock()
	callback.context = context
	callback.function = loggerFn
}

//export wgTurnOn
func wgTurnOn(settings *C.char, tunFd int32) int32 {
	return startFromFD(C.GoString(settings), tunFd)
}

func startFromFD(settings string, tunFd int32) int32 {
	logger := &device.Logger{Verbosef: CLogger(0).Printf, Errorf: func(format string, args ...interface{}) {
		// IpcSet logs its own error, which can quote an entire malformed line.
		for _, arg := range args {
			if _, ok := arg.(*device.IPCError); ok {
				CLogger(1).Printf("Unable to process tunnel configuration")
				return
			}
		}
		CLogger(1).Printf(format, args...)
	}}
	fd, err := unix.FcntlInt(uintptr(tunFd), unix.F_DUPFD_CLOEXEC, 0)
	if err != nil {
		logger.Errorf("Unable to duplicate tunnel descriptor: %v", err)
		return -1
	}
	if err = unix.SetNonblock(fd, true); err != nil {
		unix.Close(fd)
		logger.Errorf("Unable to set tunnel nonblocking: %v", err)
		return -1
	}
	// Darwin CreateTUNFromFile takes ownership even when it returns an error.
	networkInterface, err := tun.CreateTUNFromFile(os.NewFile(uintptr(fd), "/dev/tun"), 0)
	if err != nil {
		logger.Errorf("Unable to attach tunnel: %v", err)
		return -1
	}
	return startDevice(settings, networkInterface, logger)
}

// NewDevice starts an event reader immediately. Serialize its first EventUp
// after IpcSet and the checked Up call: a concurrent failed bind clears the
// configured listen port, allowing another Up to silently pick a random port.
type startingInterface struct {
	tun.Device
	configured <-chan struct{}
}

func (iface startingInterface) Events() <-chan tun.Event {
	<-iface.configured
	return iface.Device.Events()
}

func startDevice(settings string, networkInterface tun.Device, logger *device.Logger) int32 {
	configured := make(chan struct{})
	defer close(configured)
	dev := device.NewDevice(startingInterface{networkInterface, configured}, conn.NewDefaultBind(), logger)
	if err := dev.IpcSet(settings); err != nil {
		// IPCError can contain the value of an invalid key.
		logger.Errorf("Unable to configure tunnel")
		dev.Close()
		return -1
	}
	if err := dev.Up(); err != nil {
		logger.Errorf("Unable to bring up tunnel: %v", err)
		dev.Close()
		return -1
	}
	registry.Lock()
	defer registry.Unlock()
	for attempts := 0; attempts < math.MaxInt32; attempts++ {
		id := registry.next
		registry.next = (id + 1) % math.MaxInt32
		if registry.tunnels[id] == nil {
			registry.tunnels[id] = &tunnelHandle{Device: dev, Logger: logger, stopped: make(chan struct{})}
			return id
		}
	}
	dev.Close()
	return -1
}

//export wgTurnOff
func wgTurnOff(id int32) {
	registry.Lock()
	tunnel := registry.tunnels[id]
	delete(registry.tunnels, id)
	if tunnel != nil {
		close(tunnel.stopped)
	}
	registry.Unlock()
	if tunnel != nil {
		tunnel.workers.Wait()
		tunnel.Close()
	}
}

//export wgSetConfig
func wgSetConfig(id int32, settings *C.char) int64 {
	return setConfig(id, C.GoString(settings))
}

func setConfig(id int32, settings string) int64 {
	registry.RLock()
	defer registry.RUnlock()
	dev := registry.tunnels[id]
	if dev == nil {
		return -1
	}
	if err := dev.IpcSet(settings); err != nil {
		dev.Errorf("Unable to update tunnel configuration")
		if ipcErr, ok := err.(*device.IPCError); ok {
			return ipcErr.ErrorCode()
		}
		return -1
	}
	return 0
}

//export wgGetConfig
func wgGetConfig(id int32) *C.char {
	settings, ok := getConfig(id)
	if !ok {
		return nil
	}
	return C.CString(settings)
}

func getConfig(id int32) (string, bool) {
	registry.RLock()
	defer registry.RUnlock()
	dev := registry.tunnels[id]
	if dev == nil {
		return "", false
	}
	settings, err := dev.IpcGet()
	return settings, err == nil
}

//export wgBumpSockets
func wgBumpSockets(id int32) {
	registry.Lock()
	defer registry.Unlock()
	dev := registry.tunnels[id]
	if dev == nil || dev.rebinding {
		return
	}
	dev.rebinding = true
	dev.workers.Add(1)
	go func() {
		defer dev.workers.Done()
		defer func() {
			registry.Lock()
			dev.rebinding = false
			registry.Unlock()
		}()
		for i := 0; i < 10; i++ {
			if err := dev.BindUpdate(); err == nil {
				dev.SendKeepalivesToPeersWithCurrentKeypair()
				return
			} else {
				dev.Errorf("Unable to update bind, try %d: %v", i+1, err)
			}
			select {
			case <-dev.stopped:
				return
			case <-time.After(time.Second / 2):
			}
		}
		dev.Errorf("Unable to rebind tunnel sockets")
	}()
}

//export wgDisableSomeRoamingForBrokenMobileSemantics
func wgDisableSomeRoamingForBrokenMobileSemantics(id int32) {
	registry.RLock()
	defer registry.RUnlock()
	if dev := registry.tunnels[id]; dev != nil {
		dev.DisableSomeRoamingForBrokenMobileSemantics()
	}
}

// Set by the verified Apple build after applying the revision-specific engine patch.
var enginePatchID string

//export wgVersion
func wgVersion() *C.char {
	info, ok := debug.ReadBuildInfo()
	if !ok {
		return C.CString("unknown")
	}
	for _, dep := range info.Deps {
		if dep.Path == "golang.zx2c4.com/wireguard" {
			parts := strings.Split(dep.Version, "-")
			if len(parts) == 3 && len(parts[2]) == 12 {
				revision := parts[2][:7]
				if enginePatchID != "" {
					revision += "+" + enginePatchID
				}
				return C.CString(revision)
			}
			return C.CString(dep.Version)
		}
	}
	return C.CString("unknown")
}

func main() {}
