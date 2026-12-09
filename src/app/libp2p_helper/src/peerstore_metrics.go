package codanet

import (
	"context"
	"time"

	ds "github.com/ipfs/go-datastore"
	"github.com/prometheus/client_golang/prometheus"
)

// peerstoreWriteDuration is the time of each write to the datastore of the
// peerstore. The identify protocol of go-libp2p makes its address writes while
// it holds one lock for all peers. Other parts of the host also write to the
// peerstore, so the sum of this histogram per second is an upper limit of the
// time for which that lock is held.
var peerstoreWriteDuration = prometheus.NewHistogramVec(prometheus.HistogramOpts{
	Name:    "Mina_libp2p_peerstore_write_duration_seconds",
	Help:    "Duration of a write to the peerstore datastore",
	Buckets: prometheus.ExponentialBuckets(0.0001, 4, 9), // 100us .. 6.5s
}, []string{"op"})

func init() {
	prometheus.MustRegister(peerstoreWriteDuration)
}

// timedDatastore measures the writes of the datastore that it wraps.
type timedDatastore struct {
	ds.Batching
	// writeDelay is the test option PeerstoreWriteDelay
	writeDelay time.Duration
}

func (d timedDatastore) Put(ctx context.Context, key ds.Key, value []byte) error {
	start := time.Now()
	time.Sleep(d.writeDelay)
	err := d.Batching.Put(ctx, key, value)
	peerstoreWriteDuration.WithLabelValues("put").Observe(time.Since(start).Seconds())
	return err
}

func (d timedDatastore) Delete(ctx context.Context, key ds.Key) error {
	start := time.Now()
	time.Sleep(d.writeDelay)
	err := d.Batching.Delete(ctx, key)
	peerstoreWriteDuration.WithLabelValues("delete").Observe(time.Since(start).Seconds())
	return err
}

func (d timedDatastore) Batch(ctx context.Context) (ds.Batch, error) {
	b, err := d.Batching.Batch(ctx)
	if err != nil {
		return nil, err
	}
	return timedBatch{b}, nil
}

type timedBatch struct {
	ds.Batch
}

func (b timedBatch) Commit(ctx context.Context) error {
	start := time.Now()
	err := b.Batch.Commit(ctx)
	peerstoreWriteDuration.WithLabelValues("batch_commit").Observe(time.Since(start).Seconds())
	return err
}
