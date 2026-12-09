package main

import (
	"bytes"
	"context"
	"fmt"
	"regexp"
	"runtime/pprof"
	"strconv"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"codanet"

	"github.com/libp2p/go-libp2p/core/event"
	"github.com/libp2p/go-libp2p/core/peer"
	"github.com/libp2p/go-libp2p/core/peerstore"
	ma "github.com/multiformats/go-multiaddr"
	"github.com/prometheus/client_golang/prometheus"
	dto "github.com/prometheus/client_model/go"
	"github.com/stretchr/testify/require"
)

// newIdentifyTestApp makes a node. With externalIsListenAddr the external
// address of the node is also one of its listen addresses, as on a node that
// has its public IP on a network interface.
func newIdentifyTestApp(t *testing.T, maxConns int, externalIsListenAddr bool) *app {
	port := nextPort()
	var externalAddr ma.Multiaddr
	if externalIsListenAddr {
		externalAddr = newTestMultiaddr(t, fmt.Sprintf("/ip4/127.0.0.1/tcp/%d", port))
	}
	return newTestAppWithExternalAddr(t, newTestKey(t), nil, true, 1, maxConns, .2, port, context.Background(), 10*time.Second, externalAddr)
}

func loopbackAddrInfo(t *testing.T, node *app) peer.AddrInfo {
	for _, addr := range node.P2p.Host.Network().ListenAddresses() {
		portStr, err := addr.ValueForProtocol(ma.P_TCP)
		require.NoError(t, err)
		loopback := newTestMultiaddr(t, "/ip4/127.0.0.1/tcp/"+portStr)
		return peer.AddrInfo{ID: node.P2p.Host.ID(), Addrs: []ma.Multiaddr{loopback}}
	}
	t.Fatal("node has no listen address")
	return peer.AddrInfo{}
}

// countAddressUpdates counts the reports of a change of the local addresses.
func countAddressUpdates(t *testing.T, node *app) *int32 {
	sub, err := node.P2p.Host.EventBus().Subscribe(new(event.EvtLocalAddressesUpdated))
	require.NoError(t, err)
	t.Cleanup(func() { sub.Close() })
	var count int32
	go func() {
		for range sub.Out() {
			atomic.AddInt32(&count, 1)
		}
	}()
	return &count
}

// recordSeq returns the sequence number of the signed address record of p
// that node holds, or 0 when node holds none.
func recordSeq(t *testing.T, node *app, p peer.ID) uint64 {
	cab, ok := peerstore.GetCertifiedAddrBook(node.P2p.Host.Peerstore())
	require.True(t, ok)
	env := cab.GetPeerRecord(p)
	if env == nil {
		return 0
	}
	rec, err := env.Record()
	require.NoError(t, err)
	return rec.(*peer.PeerRecord).Seq
}

// A node whose external address is also one of its listen addresses must not
// report a change of its addresses when they did not change: each report sends
// an identify push to all the peers of the node.
func TestStableAddressesSendNoIdentifyPush(t *testing.T) {
	node := newIdentifyTestApp(t, 50, true)
	observer := newIdentifyTestApp(t, 50, false)
	updates := countAddressUpdates(t, node)

	require.NoError(t, observer.P2p.Host.Connect(context.Background(), loopbackAddrInfo(t, node)))
	require.Eventually(t, func() bool {
		return recordSeq(t, observer, node.P2p.Host.ID()) != 0
	}, 5*time.Second, 50*time.Millisecond)

	addrs := node.P2p.Host.Addrs()
	t.Logf("advertised addresses: %v (duplicates: %d)", addrs, countDuplicateAddrs(addrs))

	updatesBefore := atomic.LoadInt32(updates)
	seqBefore := recordSeq(t, observer, node.P2p.Host.ID())
	// go-libp2p compares the addresses every 5 seconds
	time.Sleep(12 * time.Second)
	newUpdates := atomic.LoadInt32(updates) - updatesBefore
	seqAfter := recordSeq(t, observer, node.P2p.Host.ID())
	t.Logf("in 12 s: %d reports of an address change; the address record that the peer holds changed: %v",
		newUpdates, seqAfter != seqBefore)

	require.Zero(t, countDuplicateAddrs(addrs), "the node advertises an address two times")
	require.Zero(t, newUpdates, "the node reported a change of addresses that did not change")
	require.Equal(t, seqBefore, seqAfter, "the peer got a new address record")
}

var goroutineCountRegexp = regexp.MustCompile(`^(\d+) @`)

// goroutinesIn returns the number of goroutines whose stack contains all the
// given function names.
func goroutinesIn(t *testing.T, functions ...string) int {
	var buf bytes.Buffer
	require.NoError(t, pprof.Lookup("goroutine").WriteTo(&buf, 1))
	total := 0
	for _, block := range strings.Split(buf.String(), "\n\n") {
		block = strings.TrimPrefix(block, "goroutine profile:")
		if i := strings.Index(block, "\n"); strings.HasPrefix(block, " total") && i >= 0 {
			block = block[i+1:]
		}
		m := goroutineCountRegexp.FindStringSubmatch(block)
		if m == nil {
			continue
		}
		all := true
		for _, f := range functions {
			all = all && strings.Contains(block, f)
		}
		if all {
			n, err := strconv.Atoi(m[1])
			require.NoError(t, err)
			total += n
		}
	}
	return total
}

func histogramOf(t *testing.T, o prometheus.Observer) *dto.Histogram {
	var m dto.Metric
	require.NoError(t, o.(prometheus.Histogram).Write(&m))
	return m.GetHistogram()
}

// When connections close, the connection manager must learn it without a long
// delay, also when the disk of the peerstore is slow. Before the connection
// manager learns it, it counts the closed connections against its limit.
func TestClosedConnectionsLeaveConnectionManager(t *testing.T) {
	const numPeers = 12
	const numClosed = 6

	// Only the seed gets the slow peerstore.
	codanet.PeerstoreWriteDelay = 200 * time.Millisecond
	defer func() { codanet.PeerstoreWriteDelay = 0 }()
	seed := newIdentifyTestApp(t, 200, true)
	codanet.PeerstoreWriteDelay = 0
	runIdentifyMetrics(t, seed.newIdentifyMetrics())
	seedInfo := loopbackAddrInfo(t, seed)

	peers := make([]*app, numPeers)
	for i := range peers {
		peers[i] = newIdentifyTestApp(t, 50, true)
	}
	completedBefore := histogramOf(t, identifyDurationMetric.WithLabelValues("completed"))
	for _, p := range peers {
		require.NoError(t, p.P2p.Host.Connect(context.Background(), seedInfo))
	}

	connCount := func() int { return seed.P2p.ConnectionManager.GetInfo().ConnCount }
	openConns := func() int { return len(seed.P2p.Host.Network().Conns()) }
	lockWaiters := func() int {
		return goroutinesIn(t, "identify.(*idService).consumeMessage", "sync.(*Mutex).Lock") +
			goroutinesIn(t, "identify.(*netNotifiee).Disconnected", "sync.(*Mutex).Lock")
	}
	report := func(label string) {
		t.Logf("%-22s connection manager=%2d  open=%2d  goroutines that wait for the identify lock=%d",
			label, connCount(), openConns(), lockWaiters())
	}

	for i := 0; i <= 15; i += 5 {
		report(fmt.Sprintf("t=%2ds", i))
		time.Sleep(5 * time.Second)
	}

	for _, p := range peers[:numClosed] {
		require.NoError(t, p.P2p.Host.Close())
	}
	require.Eventually(t, func() bool { return openConns() == numPeers-numClosed }, 5*time.Second, 50*time.Millisecond)
	closedAt := time.Now()
	report("peers closed")

	staleFor := time.Duration(0)
	for time.Since(closedAt) < 60*time.Second {
		if connCount() <= openConns() {
			break
		}
		time.Sleep(250 * time.Millisecond)
		staleFor = time.Since(closedAt)
	}
	report(fmt.Sprintf("after %.1fs", time.Since(closedAt).Seconds()))

	completed := histogramOf(t, identifyDurationMetric.WithLabelValues("completed"))
	n := completed.GetSampleCount() - completedBefore.GetSampleCount()
	if n > 0 {
		t.Logf("identify exchanges completed on the seed: %d, mean duration %.2fs", n,
			(completed.GetSampleSum()-completedBefore.GetSampleSum())/float64(n))
	}
	require.Less(t, staleFor, 5*time.Second,
		"the connection manager counted closed connections for %s", staleFor)
}
