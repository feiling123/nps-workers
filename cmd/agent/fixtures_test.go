package main

import (
	"nps-workers/internal/inventory"
	"slices"
	"testing"
	"time"
)

// Simulated readers of a single local snapshot. Faults are per reader.
type testReader struct {
	rows  []inventory.Device
	asOf  time.Time
	stale bool
}

func (r *testReader) refresh(data []inventory.Device, now time.Time, unavailable bool) {
	r.stale = unavailable
	if unavailable {
		return
	}
	r.rows = slices.Clone(data)
	r.asOf = now
}

func TestTwoReadersWithOutage(t *testing.T) {
	for _, n := range []int{1, 5, 30} {
		now := time.Date(2026, 12, 16, 23, 59, 0, 0, time.UTC)
		data := sample(n, now)
		var a, b testReader
		a.refresh(data, now, false)
		b.refresh(data, now, false)
		now = now.Add(2 * time.Minute)
		data[0].Name = "已更名"
		a.refresh(data, now, false)
		b.refresh(data, now, true)
		if !b.stale || a.stale || !b.asOf.Before(a.asOf) || a.rows[0].Name == b.rows[0].Name {
			t.Fatal("stale snapshot not isolated", n)
		}
		b.refresh(data, now, false)
		if b.stale || !slices.Equal(a.rows, b.rows) || a.asOf != b.asOf {
			t.Fatal("snapshots differ after recovery", n)
		}
	}
}
