package health

import (
	"testing"
	"time"
)

func TestSimulatedFaults(t *testing.T) {
	stamp := time.Date(2026, 12, 16, 9, 0, 0, 0, time.UTC)
	for _, tc := range []struct {
		name              string
		inject            func(*Input)
		status, save      string
		presence, metrics bool
	}{
		{"offline snapshot", func(i *Input) { i.Connected = false }, "离线", "待核对", false, false},
		{"quota", func(i *Input) { i.QuotaExhausted = true }, "额度耗尽", "待核对", false, false},
		{"D1 offline", func(i *Input) { i.DatabaseWritable = false }, "数据库不可写", "待核对", true, true},
		{"D1 write failure", func(i *Input) { i.WriteFailed = true }, "写入失败", "保存失败", true, true},
		{"DO unavailable", func(i *Input) { i.RealtimeAvailable = false }, "实时状态不可用", "待核对", false, true},
		{"connection restored only", func(i *Input) { i.Confirmed = false }, "等待核对版本", "待核对", false, true},
		{"inconsistent versions", func(i *Input) { i.AppliedVersion = 6 }, "版本不一致", "待核对", true, true},
		{"write failure then offline", func(i *Input) { i.Connected = false; i.WriteFailed = true }, "离线", "保存失败", false, false},
	} {
		t.Run(tc.name, func(t *testing.T) {
			in := Input{Connected: true, RealtimeAvailable: true, DatabaseWritable: true, MetricsAvailable: true, Confirmed: true, SnapshotAt: stamp, RequestedVersion: 5, StoredVersion: 5, AppliedVersion: 5}
			tc.inject(&in)
			want := View{ReadOnly: true, Stale: true, PresenceKnown: tc.presence, MetricsKnown: tc.metrics, SnapshotAt: stamp, Status: tc.status, SaveStatus: tc.save}
			if got := Evaluate(in); got != want {
				t.Errorf("got %+v, want %+v", got, want)
			}
		})
	}
}

func TestReconciledWithoutMetrics(t *testing.T) {
	for _, tc := range []struct {
		name                       string
		requested, stored, applied uint64
		saved, effective           bool
		label                      string
	}{
		{"initial", 0, 0, 0, false, false, "无待保存变更"},
		{"not stored", 5, 4, 4, false, false, "待核对"},
		{"stored", 5, 5, 4, true, false, "已保存，待同步"},
		{"applied", 5, 5, 5, true, true, "已生效"},
		{"superseded", 5, 6, 5, false, false, "已有更新版本"},
	} {
		t.Run(tc.name, func(t *testing.T) {
			got := Evaluate(Input{Connected: true, DatabaseWritable: true, RealtimeAvailable: true, Confirmed: true, RequestedVersion: tc.requested, StoredVersion: tc.stored, AppliedVersion: tc.applied})
			want := View{PresenceKnown: true, Saved: tc.saved, Applied: tc.effective, Status: "可用", SaveStatus: tc.label}
			if got != want {
				t.Errorf("got %+v, want %+v", got, want)
			}
		})
	}
}
