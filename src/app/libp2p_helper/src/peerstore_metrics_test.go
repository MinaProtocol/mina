package codanet

import (
	"context"
	crand "crypto/rand"
	"testing"
	"time"

	ds "github.com/ipfs/go-datastore"
	"github.com/libp2p/go-libp2p/core/crypto"
	"github.com/libp2p/go-libp2p/core/peerstore"
	ma "github.com/multiformats/go-multiaddr"
	"github.com/prometheus/client_golang/prometheus"
	dto "github.com/prometheus/client_model/go"
	"github.com/stretchr/testify/require"
)

func peerstoreWriteCount(t *testing.T, op string) uint64 {
	t.Helper()
	var m dto.Metric
	require.NoError(t, peerstoreWriteDuration.WithLabelValues(op).(prometheus.Histogram).Write(&m))
	return m.GetHistogram().GetSampleCount()
}

func TestTimedDatastoreMeasuresWrites(t *testing.T) {
	ctx := context.Background()
	inner := ds.NewMapDatastore()
	store := timedDatastore{Batching: inner}
	key := ds.NewKey("/a")
	batchKey := ds.NewKey("/b")

	puts := peerstoreWriteCount(t, "put")
	deletes := peerstoreWriteCount(t, "delete")
	commits := peerstoreWriteCount(t, "batch_commit")

	require.NoError(t, store.Put(ctx, key, []byte("value")))
	value, err := inner.Get(ctx, key)
	require.NoError(t, err)
	require.Equal(t, []byte("value"), value)
	require.Equal(t, puts+1, peerstoreWriteCount(t, "put"))

	require.NoError(t, store.Delete(ctx, key))
	has, err := inner.Has(ctx, key)
	require.NoError(t, err)
	require.False(t, has)
	require.Equal(t, deletes+1, peerstoreWriteCount(t, "delete"))

	batch, err := store.Batch(ctx)
	require.NoError(t, err)
	require.NoError(t, batch.Put(ctx, batchKey, []byte("value")))
	require.Equal(t, commits, peerstoreWriteCount(t, "batch_commit"))
	require.NoError(t, batch.Commit(ctx))
	has, err = inner.Has(ctx, batchKey)
	require.NoError(t, err)
	require.True(t, has)
	require.Equal(t, commits+1, peerstoreWriteCount(t, "batch_commit"))
}

func TestMakeHelperMeasuresPeerstoreWrites(t *testing.T) {
	key, _, err := crypto.GenerateEd25519Key(crand.Reader)
	require.NoError(t, err)
	listenOn := newTestMultiaddr(t, "/ip4/127.0.0.1/tcp/0")
	h, err := MakeHelper(context.Background(), []ma.Multiaddr{listenOn}, nil, t.TempDir(), key, "test", nil,
		&CodaGatingConfig{}, 1, 10, 0.2, time.Second, nil)
	require.NoError(t, err)
	t.Cleanup(func() { require.NoError(t, h.Close()) })

	addr := newTestMultiaddr(t, "/ip4/1.2.3.4/tcp/8302")
	puts := peerstoreWriteCount(t, "put")
	h.Host.Peerstore().AddAddr(newTestPeerID(t), addr, peerstore.ConnectedAddrTTL)
	require.Greater(t, peerstoreWriteCount(t, "put"), puts)
}

func TestTimedDatastoreWriteDelay(t *testing.T) {
	ctx := context.Background()
	store := timedDatastore{Batching: ds.NewMapDatastore(), writeDelay: 50 * time.Millisecond}

	start := time.Now()
	require.NoError(t, store.Put(ctx, ds.NewKey("/a"), []byte("value")))
	require.NoError(t, store.Delete(ctx, ds.NewKey("/a")))
	require.GreaterOrEqual(t, time.Since(start), 100*time.Millisecond)
}
