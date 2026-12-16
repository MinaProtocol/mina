package codanet

import (
	"context"
	crand "crypto/rand"
	"testing"
	"time"

	"github.com/libp2p/go-libp2p/core/crypto"
	"github.com/libp2p/go-libp2p/core/network"
	peer "github.com/libp2p/go-libp2p/core/peer"
	ma "github.com/multiformats/go-multiaddr"

	"github.com/stretchr/testify/require"
)

// defaultGatingState builds a CodaGatingState the way production does: the
// trusted and known-private filters both default-deny every address (as
// readGatingConfig and MakeHelper build them), with no trusted/banned peers.
func defaultGatingState() *CodaGatingState {
	initPrivateIpFilter()
	return NewCodaGatingState(
		&CodaGatingConfig{TrustedAddrFilters: NewDenyAllFilters()},
		NewDenyAllFilters(),
	)
}

// TestLoopbackGateTable pins the default dial decision for loopback, the other
// non-routable ranges, and public addresses, over both IPv4 and IPv6. Every
// private/loopback address must be denied; public addresses must be allowed.
func TestLoopbackGateTable(t *testing.T) {
	cases := []struct {
		addr      string
		wantAllow bool
	}{
		// loopback, the address family this fix is about
		{"/ip4/127.0.0.1/tcp/8302", false},
		{"/ip4/127.8.9.10/tcp/8302", false},
		{"/ip6/::1/tcp/8302", false},
		{"/ip6/::ffff:127.0.0.1/tcp/8302", false},
		// the unspecified address, a second way to reach the local host
		{"/ip4/0.0.0.0/tcp/8302", false},
		{"/ip6/::/tcp/8302", false},
		// other non-routable ranges, for consistency across v4 and v6
		{"/ip4/10.0.0.1/tcp/8302", false},
		{"/ip4/192.168.1.1/tcp/8302", false},
		{"/ip4/169.254.1.1/tcp/8302", false},
		{"/ip6/fd00::1/tcp/8302", false}, // unique local (ULA)
		{"/ip6/fe80::1/tcp/8302", false}, // link-local
		// public addresses must still be dialable
		{"/ip4/1.2.3.4/tcp/8302", true},
		{"/ip6/2001:db8::1/tcp/8302", true},
	}

	gs := defaultGatingState()
	for _, c := range cases {
		c := c
		t.Run(c.addr, func(t *testing.T) {
			addr := newTestMultiaddr(t, c.addr)
			// a fresh, untrusted, unbanned peer: only the address decides.
			got := gs.InterceptAddrDial(newTestPeerID(t), addr)
			require.Equalf(t, c.wantAllow, got,
				"InterceptAddrDial(%s) = %v, want %v", c.addr, got, c.wantAllow)
		})
	}
}

// TestLoopbackGateEscapeHatches shows the two supported ways to re-permit a
// private/loopback dial: marking the range known-private (what the loopback
// opt-in and --client-trustlist do) and trusting the peer id.
func TestLoopbackGateEscapeHatches(t *testing.T) {
	loopback := newTestMultiaddr(t, "/ip4/127.0.0.1/tcp/8302")
	v6loopback := newTestMultiaddr(t, "/ip6/::1/tcp/8302")

	t.Run("known-private range is dialable", func(t *testing.T) {
		initPrivateIpFilter()
		known := NewDenyAllFilters()
		known.AddFilter(parseCIDR("127.0.0.0/8"), ma.ActionAccept)
		known.AddFilter(parseCIDR("::1/128"), ma.ActionAccept)
		gs := NewCodaGatingState(&CodaGatingConfig{TrustedAddrFilters: NewDenyAllFilters()}, known)
		require.True(t, gs.InterceptAddrDial(newTestPeerID(t), loopback))
		require.True(t, gs.InterceptAddrDial(newTestPeerID(t), v6loopback))
	})

	t.Run("trusted peer overrides the address gate", func(t *testing.T) {
		gs := defaultGatingState()
		pid := newTestPeerID(t)
		require.False(t, gs.InterceptAddrDial(pid, loopback))
		gs.TrustPeer(pid)
		require.True(t, gs.InterceptAddrDial(pid, loopback))
		require.True(t, gs.InterceptAddrDial(pid, v6loopback))
	})
}

// newLoopbackHelper starts a real libp2p host listening on an ephemeral
// loopback port, with the production default-deny trusted filter.
func newLoopbackHelper(t *testing.T) *Helper {
	t.Helper()
	key, _, err := crypto.GenerateEd25519Key(crand.Reader)
	require.NoError(t, err)
	listenOn := newTestMultiaddr(t, "/ip4/127.0.0.1/tcp/0")
	gc := &CodaGatingConfig{TrustedAddrFilters: NewDenyAllFilters()}
	h, err := MakeHelper(context.Background(), []ma.Multiaddr{listenOn}, nil,
		t.TempDir(), key, "test", nil, gc, 1, 16, 0.2, time.Second, nil)
	require.NoError(t, err)
	t.Cleanup(func() { _ = h.Close() })
	return h
}

// dialOverLoopback has dialer connect to listener using only listener's bound
// (loopback) addresses.
func dialOverLoopback(t *testing.T, dialer, listener *Helper) error {
	t.Helper()
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	return dialer.Host.Connect(ctx, peer.AddrInfo{
		ID:    listener.Me,
		Addrs: listener.Host.Network().ListenAddresses(),
	})
}

// TestMakeHelperLoopbackDialDeniedByDefault is the end-to-end check through
// MakeHelper: a real host cannot dial another host over loopback by default,
// so the dial fails and no connection is established.
func TestMakeHelperLoopbackDialDeniedByDefault(t *testing.T) {
	listener := newLoopbackHelper(t)
	dialer := newLoopbackHelper(t)

	err := dialOverLoopback(t, dialer, listener)
	require.Error(t, err)
	require.Equal(t, network.NotConnected,
		dialer.Host.Network().Connectedness(listener.Me))
}
