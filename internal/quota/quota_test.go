package quota

import (
	"math"
	"testing"
	"time"
)

func TestDefaults(t *testing.T) {
	seen := map[string]bool{}
	for _, m := range DefaultMetrics() {
		if m.Name == "" || seen[m.Name] || m.Known || m.Unit == "" || m.Source == "" || m.Period != Daily && m.Period != Monthly {
			t.Fatalf("unexpected metric: %+v", m)
		}
		seen[m.Name] = true
	}
}

func TestAlertCrossings(t *testing.T) {
	var a Alerts
	now := time.Date(2026, 12, 16, 7, 59, 0, 0, time.FixedZone("Perth", 8*3600))
	m := Metric{Name: "requests", Period: Daily, Limit: 100, Known: true, UpdatedAt: now}
	for _, step := range []struct {
		used float64
		want int
	}{{69.99, 0}, {70, 70}, {89, 0}, {90, 90}, {105, 0}, {63, 0}, {92, 0}} {
		m.Used = step.used
		if got := a.Observe(m, now); got != step.want {
			t.Fatalf("usage %v: got %d, want %d", m.Used, got, step.want)
		}
	}
	m.Name = "other"
	if a.Observe(m, now) != 90 {
		t.Fatal("independent series")
	}
	now = now.Add(time.Minute)
	if m.Current(now).Known || a.Observe(m, now) != 0 {
		t.Fatal("previous day must be unknown")
	}
	m.UpdatedAt = now
	if a.Observe(m, now) != 90 {
		t.Fatal("expected reset at UTC midnight")
	}
}

func TestMonthlyBoundary(t *testing.T) {
	now := time.Date(2026, 12, 30, 0, 0, 0, 0, time.UTC)
	m := Metric{Name: "storage", Period: Monthly, Limit: 10, Used: 7, Known: true, UpdatedAt: now}
	var a Alerts
	if a.Observe(m, now) != 70 || !m.Current(now.Add(24*time.Hour)).Known || a.Observe(m, now.Add(24*time.Hour)) != 0 {
		t.Fatal("daily boundary reset monthly usage")
	}
	next := now.Add(48 * time.Hour)
	if m.Current(next).Known {
		t.Fatal("previous month still known")
	}
	m.UpdatedAt = next
	if a.Observe(m, next) != 70 {
		t.Fatal("month rollover")
	}
}

func TestUnavailable(t *testing.T) {
	now := time.Now()
	m := Metric{Name: "test", Period: Daily, Limit: 100, Known: true, UpdatedAt: now}
	if !m.Current(now).Known {
		t.Fatal("measured zero hidden")
	}
	for _, v := range []float64{-1, math.NaN(), math.Inf(1)} {
		m.Used = v
		if m.Current(now).Known {
			t.Fatal("invalid measurement")
		}
	}
	m.Used = 99
	var a Alerts
	m.Disabled = true
	if m.Current(now).Known || a.Observe(m, now) != 0 {
		t.Fatal("disabled metric visible")
	}
	m.Disabled = false
	m.Known = false
	if a.Observe(m, now) != 0 {
		t.Fatal("alert on missing data")
	}
	m.Known = true
	if a.Observe(m, now) != 90 {
		t.Fatal("expected first real alert")
	}
}
