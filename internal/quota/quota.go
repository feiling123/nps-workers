// Package quota models local usage snapshots. It never queries a provider.
package quota

import (
	"math"
	"time"
)

type Period string

const (
	Daily   Period = "UTC 日"
	Monthly Period = "UTC 月"
)

// Start returns the inclusive UTC boundary containing t.
func (p Period) Start(t time.Time) time.Time {
	y, m, d := t.UTC().Date()
	if p == Monthly {
		d = 1
	}
	return time.Date(y, m, d, 0, 0, 0, 0, time.UTC)
}

// Metric holds one series. A zero limit means informational only.
// Unknown readings are distinct from both disabled features and measured zero.
type Metric struct {
	Name      string
	Unit      string
	Limit     int64
	Period    Period
	Disabled  bool
	Source    string
	Estimated bool
	Used      float64
	Known     bool
	UpdatedAt time.Time
}

// DefaultMetrics follows TECHNICAL_DESIGN v0.3, section 5. Neither optional
// R2 storage nor application traffic is enabled in the management preview.
func DefaultMetrics() []Metric {
	return []Metric{
		{Name: "Workers 请求", Limit: 100000, Unit: "次", Period: Daily, Source: "Cloudflare"},
		{Name: "Workers CPU P95", Unit: "ms", Period: Daily, Source: "Cloudflare"},
		{Name: "DO 入站应用消息", Unit: "条", Period: Daily, Source: "本地统计"},
		{Name: "DO 折算请求", Limit: 100000, Unit: "次", Period: Daily, Source: "本地统计", Estimated: true},
		{Name: "DO 计费请求", Limit: 100000, Unit: "次", Period: Daily, Source: "Cloudflare"},
		{Name: "DO 运行时长", Limit: 13000, Unit: "GB-s", Period: Daily, Source: "Cloudflare"},
		{Name: "D1 读取", Limit: 5000000, Unit: "行", Period: Daily, Source: "Cloudflare"},
		{Name: "D1 写入", Limit: 100000, Unit: "行", Period: Daily, Source: "Cloudflare"},
		{Name: "R2 标准存储", Limit: 10, Unit: "GB-month", Period: Monthly, Source: "Cloudflare", Disabled: true},
		{Name: "R2 A 类操作", Limit: 1000000, Unit: "次", Period: Monthly, Source: "Cloudflare", Disabled: true},
		{Name: "R2 B 类操作", Limit: 10000000, Unit: "次", Period: Monthly, Source: "Cloudflare", Disabled: true},
		{Name: "管理接收", Unit: "B", Period: Daily, Source: "本地统计"},
		{Name: "管理发送", Unit: "B", Period: Daily, Source: "本地统计"},
		{Name: "业务接收", Unit: "B", Period: Daily, Source: "本地统计", Disabled: true},
		{Name: "业务发送", Unit: "B", Period: Daily, Source: "本地统计", Disabled: true},
	}
}

// Current retains the last timestamp for diagnostics but never reports a
// previous window's usage as a measurement for the new window.
func (m Metric) Current(now time.Time) Metric {
	if m.Disabled || !m.Known || m.UpdatedAt.IsZero() || m.UpdatedAt.Before(m.Period.Start(now)) || m.UpdatedAt.After(now) ||
		m.Used < 0 || math.IsNaN(m.Used) || math.IsInf(m.Used, 0) {
		m.Known = false
		m.Used = 0
	}
	return m
}

// Alerts tracks the highest notification per series per window.
// Use one instance per account on the dashboard update thread.
type Alerts struct{ last map[string]alert }
type alert struct {
	start   time.Time
	percent int
}

// Observe emits the highest new threshold (70 or 90), or zero for no alert.
// Missing observations and downward corrections do not re-arm an alert.
func (a *Alerts) Observe(m Metric, now time.Time) int {
	m = m.Current(now)
	if !m.Known || m.Limit <= 0 {
		return 0
	}
	percent := 90
	if m.Used < float64(m.Limit)*90/100 {
		percent = 70
	}
	if m.Used < float64(m.Limit)*70/100 {
		return 0
	}
	start := m.Period.Start(now)
	prev := a.last[m.Name]
	if start.Before(prev.start) || start.Equal(prev.start) && percent <= prev.percent {
		return 0
	}
	if a.last == nil {
		a.last = make(map[string]alert)
	}
	a.last[m.Name] = alert{start, percent}
	return percent
}
