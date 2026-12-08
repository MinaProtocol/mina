package main

import (
	"context"
	"testing"
	"time"

	"github.com/libp2p/go-libp2p/core/peer"
	ma "github.com/multiformats/go-multiaddr"
	"github.com/prometheus/client_golang/prometheus"
	dto "github.com/prometheus/client_model/go"
	"github.com/stretchr/testify/require"
)

func gaugeValue(t *testing.T, g prometheus.Gauge) float64 {
	t.Helper()
	var m dto.Metric
	require.NoError(t, g.Write(&m))
	return m.GetGauge().GetValue()
}

func histogramSampleCount(t *testing.T, o prometheus.Observer) uint64 {
	t.Helper()
	var m dto.Metric
	require.NoError(t, o.(prometheus.Histogram).Write(&m))
	return m.GetHistogram().GetSampleCount()
}

func TestCountDuplicateAddrs(t *testing.T) {
	a := newTestMultiaddr(t, "/ip4/1.2.3.4/tcp/8302")
	b := newTestMultiaddr(t, "/ip4/1.2.3.4/tcp/8303")
	c := newTestMultiaddr(t, "/ip4/10.0.0.1/tcp/8302")

	require.Equal(t, 0, countDuplicateAddrs(nil))
	require.Equal(t, 0, countDuplicateAddrs([]ma.Multiaddr{a, b, c}))
	require.Equal(t, 1, countDuplicateAddrs([]ma.Multiaddr{a, b, c, a}))
	require.Equal(t, 3, countDuplicateAddrs([]ma.Multiaddr{a, a, b, a, b}))
}

func TestConnectionsAndAddrsMetrics(t *testing.T) {
	appA, _ := newTestApp(t, nil, true)
	appB, _ := newTestApp(t, nil, true)

	appA.updateConnectionsAndAddrs()
	require.Equal(t, float64(0), gaugeValue(t, openConnectionsMetric))
	require.Equal(t, float64(len(appA.P2p.Host.Addrs())), gaugeValue(t, localAddrsMetric))
	require.NotZero(t, gaugeValue(t, localAddrsMetric))
	require.Equal(t, float64(0), gaugeValue(t, localAddrsDuplicateMetric))

	appAInfos, err := addrInfos(appA.P2p.Host)
	require.NoError(t, err)
	require.NoError(t, appB.P2p.Host.Connect(appB.Ctx, appAInfos[0]))

	appA.updateConnectionsAndAddrs()
	require.Equal(t, float64(1), gaugeValue(t, openConnectionsMetric))
	require.Equal(t, float64(len(appA.P2p.Host.Addrs())), gaugeValue(t, localAddrsMetric))
	require.NotZero(t, gaugeValue(t, localAddrsMetric))
	require.Equal(t, float64(0), gaugeValue(t, localAddrsDuplicateMetric))
}

// runIdentifyMetrics runs m until the test ends.
func runIdentifyMetrics(t *testing.T, m *identifyMetrics) {
	ctx, cancel := context.WithCancel(context.Background())
	done := make(chan struct{})
	go func() {
		m.run(ctx, 50*time.Millisecond)
		close(done)
	}()
	t.Cleanup(func() {
		cancel()
		<-done
	})
}

func TestIdentifyDurationMetric(t *testing.T) {
	appA, _ := newTestApp(t, nil, true)
	appB, _ := newTestApp(t, nil, true)
	runIdentifyMetrics(t, appA.newIdentifyMetrics())

	completed := identifyDurationMetric.WithLabelValues("completed")
	before := histogramSampleCount(t, completed)

	appAInfos, err := addrInfos(appA.P2p.Host)
	require.NoError(t, err)
	require.NoError(t, appB.P2p.Host.Connect(appB.Ctx, appAInfos[0]))

	require.Eventually(t, func() bool {
		return histogramSampleCount(t, completed) == before+1
	}, testTimeout, 20*time.Millisecond)
}

func TestIdentifyResultWithoutConnection(t *testing.T) {
	app, _ := newTestApp(t, nil, true)
	m := app.newIdentifyMetrics()
	failed := identifyDurationMetric.WithLabelValues("failed")
	before := histogramSampleCount(t, failed)

	m.observe(peer.ID("not-connected"), "failed")

	require.Equal(t, before, histogramSampleCount(t, failed))
}
