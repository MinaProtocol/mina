package main

import (
	"context"
	"time"

	"github.com/libp2p/go-libp2p/core/event"
	net "github.com/libp2p/go-libp2p/core/network"
	peer "github.com/libp2p/go-libp2p/core/peer"
	"github.com/libp2p/go-libp2p/p2p/host/eventbus"
	ma "github.com/multiformats/go-multiaddr"
	"github.com/prometheus/client_golang/prometheus"
)

// The metrics of this file measure the load that the identify protocol puts on
// the helper. Identify is the libp2p protocol with which two peers exchange
// their addresses and protocols: one time when a connection opens, and again
// each time that a peer reports a change of its addresses.

// openConnectionsMetric is the number of connections that the swarm has open.
// Mina_libp2p_connections_total and Mina_libp2p_connected_peer_count show the
// number that the connection manager counts. The connection manager decreases
// its number only after the disconnect notification of a connection, so the
// difference is the number of closed connections that wait for that
// notification.
var openConnectionsMetric = prometheus.NewGauge(prometheus.GaugeOpts{
	Name: "Mina_libp2p_open_connections",
	Help: "Number of open connections, according to the libp2p swarm",
})

var localAddrsMetric = prometheus.NewGauge(prometheus.GaugeOpts{
	Name: "Mina_libp2p_local_addrs",
	Help: "Number of addresses that the host advertises to its peers",
})

// A duplicate makes go-libp2p report a change of the local addresses at each
// check (every 5 seconds), and each report sends an identify push to all
// connections.
var localAddrsDuplicateMetric = prometheus.NewGauge(prometheus.GaugeOpts{
	Name: "Mina_libp2p_local_addrs_duplicate",
	Help: "Number of advertised addresses that repeat an earlier advertised address",
})

var identifyDurationMetric = prometheus.NewHistogramVec(prometheus.HistogramOpts{
	Name:    "Mina_libp2p_identify_duration_seconds",
	Help:    "Time from the connection to a peer until the identify exchange with it completed or failed",
	Buckets: prometheus.ExponentialBuckets(0.01, 4, 8), // 10ms .. 164s; identify times out after 60s
}, []string{"result"})

func init() {
	prometheus.MustRegister(openConnectionsMetric)
	prometheus.MustRegister(localAddrsMetric)
	prometheus.MustRegister(localAddrsDuplicateMetric)
	prometheus.MustRegister(identifyDurationMetric)
}

// countDuplicateAddrs returns the number of addresses that repeat an earlier
// address of the list.
func countDuplicateAddrs(addrs []ma.Multiaddr) int {
	seen := make(map[string]struct{}, len(addrs))
	duplicates := 0
	for _, addr := range addrs {
		key := string(addr.Bytes())
		if _, ok := seen[key]; ok {
			duplicates++
		}
		seen[key] = struct{}{}
	}
	return duplicates
}

func (app *app) updateConnectionsAndAddrs() {
	conns := app.P2p.Host.Network().Conns()
	openConnectionsMetric.Set(float64(len(conns)))

	addrs := app.P2p.Host.Addrs()
	localAddrsMetric.Set(float64(len(addrs)))
	localAddrsDuplicateMetric.Set(float64(countDuplicateAddrs(addrs)))
}

// identifyDuration returns the time since the newest connection to p opened,
// or false when no connection to p is open. go-libp2p reports one identify
// result per connection, but the result names only the peer. With one
// connection to the peer, this is the time of its identify exchange.
func identifyDuration(n net.Network, p peer.ID, now time.Time) (time.Duration, bool) {
	var newest time.Time
	for _, c := range n.ConnsToPeer(p) {
		if opened := c.Stat().Opened; opened.After(newest) {
			newest = opened
		}
	}
	if newest.IsZero() {
		return 0, false
	}
	return now.Sub(newest), true
}

// identifyMetrics updates the metrics of this file: the gauges at each
// refresh, and the identify duration at each identify result.
type identifyMetrics struct {
	app *app
	// results is nil when the subscription to the identify results failed
	results event.Subscription
}

func (app *app) newIdentifyMetrics() *identifyMetrics {
	m := &identifyMetrics{app: app}
	sub, err := app.P2p.Host.EventBus().Subscribe(
		[]interface{}{
			new(event.EvtPeerIdentificationCompleted),
			new(event.EvtPeerIdentificationFailed),
		},
		eventbus.BufSize(1024),
		eventbus.Name("mina identify duration"),
	)
	if err != nil {
		app.P2p.Logger.Errorf("identify duration is not measured: %s", err)
		return m
	}
	m.results = sub
	return m
}

// observe records the identify duration of p. A result for a peer without an
// open connection is not recorded, for example a failure because the
// connection closed.
func (m *identifyMetrics) observe(p peer.ID, result string) {
	if d, ok := identifyDuration(m.app.P2p.Host.Network(), p, time.Now()); ok {
		identifyDurationMetric.WithLabelValues(result).Observe(d.Seconds())
	}
}

// run updates the metrics until ctx ends.
func (m *identifyMetrics) run(ctx context.Context, refreshTime time.Duration) {
	var results <-chan interface{}
	if m.results != nil {
		defer m.results.Close()
		results = m.results.Out()
	}
	ticker := time.NewTicker(refreshTime)
	defer ticker.Stop()

	m.app.updateConnectionsAndAddrs()
	for {
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
			m.app.updateConnectionsAndAddrs()
		case e, ok := <-results:
			if !ok {
				results = nil
				continue
			}
			switch evt := e.(type) {
			case event.EvtPeerIdentificationCompleted:
				m.observe(evt.Peer, "completed")
			case event.EvtPeerIdentificationFailed:
				m.observe(evt.Peer, "failed")
			}
		}
	}
}

func (app *app) collectIdentifyMetrics() {
	app.newIdentifyMetrics().run(app.Ctx, app.MetricsRefreshTime)
}
