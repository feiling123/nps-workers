package main

import (
	"context"
	"net"
	"sync/atomic"
	"testing"
	"time"

	"nps-workers/npc/relay"
)

type testStreams chan uint32

func (s testStreams) Accept(id uint32) error    { s <- id; return nil }
func (s testStreams) CloseStream(uint32) error  { return nil }
func (s testStreams) ResetStream(uint32) error  { return nil }
func (s testStreams) Send(uint32, []byte) error { return nil }

func TestSlowFixedServiceIsolated(t *testing.T) {
	started, cancelled := make(chan struct{}), make(chan struct{})
	var calls atomic.Int32
	client := make(testStreams, 2)
	local, peer := net.Pipe()
	defer peer.Close()
	group := &localStreams{client: client, dial: func(ctx context.Context, _ string) (net.Conn, error) {
		if calls.Add(1) == 1 {
			close(started)
			<-ctx.Done()
			close(cancelled)
			return nil, ctx.Err()
		}
		return local, nil
	}}
	defer group.stop()
	group.handle(relay.Event{Kind: relay.EventOpen, StreamID: 1, Target: "127.0.0.1:9091"})
	select {
	case <-started:
	case <-time.After(time.Second):
		t.Fatal("first dial not started")
	}
	group.handle(relay.Event{Kind: relay.EventOpen, StreamID: 2, Target: "127.0.0.1:9092"})
	select {
	case id := <-client:
		if id != 2 {
			t.Fatal("wrong stream acknowledged")
		}
	case <-time.After(time.Second):
		t.Fatal("second connection blocked")
	}
	group.handle(relay.Event{Kind: relay.EventReset, StreamID: 1})
	select {
	case <-cancelled:
	case <-time.After(time.Second):
		t.Fatal("first dial not cancelled")
	}
	group.handle(relay.Event{Kind: relay.EventData, StreamID: 2, Data: []byte("A")})
	peer.SetReadDeadline(time.Now().Add(time.Second))
	var b [1]byte
	if _, err := peer.Read(b[:]); err != nil || b[0] != 'A' {
		t.Fatal("second stream interrupted", err)
	}
	group.handle(relay.Event{Kind: relay.EventReset, StreamID: 2})
	if _, err := peer.Read(b[:]); err == nil {
		t.Fatal("reset did not disconnect backend")
	}
}
