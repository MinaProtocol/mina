package main

import (
	"context"
	"testing"
	"time"

	"github.com/ipfs/boxo/bitswap"
	bsnet "github.com/ipfs/boxo/bitswap/network"
	"github.com/ipfs/boxo/blockstore"
	blocks "github.com/ipfs/go-block-format"
	"github.com/ipfs/go-cid"
	ds "github.com/ipfs/go-datastore"
	dssync "github.com/ipfs/go-datastore/sync"
	"github.com/libp2p/go-libp2p"
	"github.com/libp2p/go-libp2p/core/host"
	"github.com/libp2p/go-libp2p/core/peer"
	"github.com/stretchr/testify/require"
)

type noProviders struct{}

func (noProviders) Provide(context.Context, cid.Cid, bool) error { return nil }
func (noProviders) FindProvidersAsync(context.Context, cid.Cid, int) <-chan peer.AddrInfo {
	ch := make(chan peer.AddrInfo)
	close(ch)
	return ch
}

// A download keeps getting blocks from connected peers after every peer that
// served it earlier disconnects
func TestBitswapRequesterAfterPeersLeave(t *testing.T) {
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	newNode := func(blks ...blocks.Block) (host.Host, *bitswap.Bitswap) {
		h, err := libp2p.New(libp2p.ListenAddrStrings("/ip4/127.0.0.1/tcp/0"))
		require.NoError(t, err)
		t.Cleanup(func() { h.Close() })
		bstore := blockstore.NewBlockstore(dssync.MutexWrap(ds.NewMapDatastore()))
		require.NoError(t, bstore.PutMany(ctx, blks))
		return h, bitswap.New(ctx, bsnet.NewFromIpfsHost(h, noProviders{}), bstore)
	}
	connect := func(a, b host.Host) {
		require.NoError(t, a.Connect(ctx, peer.AddrInfo{ID: b.ID(), Addrs: b.Addrs()}))
	}
	blk1 := blocks.NewBlock([]byte("first"))
	blk2 := blocks.NewBlock([]byte("second"))
	h1, _ := newNode(blk1, blk2)
	h2, engine := newNode()
	h3, _ := newNode(blk1, blk2)
	sink := make(chan blocks.Block, 2)
	bs := &BitswapCtx{engine: engine, ctx: ctx, blockSink: sink}
	requester, cancelF := bs.NewSession(time.Minute)
	defer cancelF()
	receive := func(expected blocks.Block) {
		select {
		case b := <-sink:
			require.Equal(t, expected.Cid(), b.Cid())
		case <-time.After(20 * time.Second):
			require.FailNow(t, "block not received", expected.Cid().String())
		}
	}

	connect(h2, h1)
	require.NoError(t, requester.RequestBlocks([]cid.Cid{blk1.Cid()}))
	receive(blk1)

	// h3 connects after the first block arrived, then h1, which served it,
	// leaves while nothing is pending
	connect(h2, h3)
	require.NoError(t, h2.Network().ClosePeer(h1.ID()))
	require.Eventually(t, func() bool {
		return len(h2.Network().ConnsToPeer(h1.ID())) == 0
	}, 5*time.Second, 10*time.Millisecond)
	time.Sleep(time.Second)

	require.NoError(t, requester.RequestBlocks([]cid.Cid{blk2.Cid()}))
	receive(blk2)
}
