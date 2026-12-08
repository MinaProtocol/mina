package main

import (
	"context"
	"fmt"
	"sync/atomic"
	"testing"
	"time"

	"github.com/libp2p/go-libp2p/core/event"
	"github.com/libp2p/go-libp2p/core/peer"
	"github.com/libp2p/go-libp2p/core/peerstore"
	ma "github.com/multiformats/go-multiaddr"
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
