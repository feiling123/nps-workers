// Package health derives a dashboard view from a single offline observation.
// It performs no requests or writes and does not infer recovery from a timer.
package health

import "time"

// Input describes one device and its latest requested change. Version zero
// means no version. Confirmed requires an authoritative read after the latest
// outage or write failure, never just a cached response. Clear WriteFailed
// only after reconciliation or when starting a separate change.
type Input struct {
	Connected         bool
	RealtimeAvailable bool
	DatabaseWritable  bool
	MetricsAvailable  bool
	QuotaExhausted    bool
	WriteFailed       bool
	Confirmed         bool
	SnapshotAt        time.Time
	RequestedVersion  uint64
	StoredVersion     uint64
	AppliedVersion    uint64
}

// View reports the current change only. Saved means persisted and Applied
// means the device confirmed the same version. Neither implies live presence.
type View struct {
	ReadOnly      bool
	Stale         bool
	PresenceKnown bool
	MetricsKnown  bool
	Saved         bool
	Applied       bool
	SnapshotAt    time.Time
	Status        string
	SaveStatus    string
}

// Evaluate conservatively treats unavailable services as read-only. Missing
// metrics alone never imply a service outage or zero resource usage.
func Evaluate(in Input) View {
	live := in.Connected && !in.QuotaExhausted
	v := View{
		SnapshotAt:    in.SnapshotAt,
		MetricsKnown:  live && in.MetricsAvailable,
		PresenceKnown: live && in.RealtimeAvailable && in.Confirmed,
		ReadOnly:      true,
		Stale:         true,
		SaveStatus:    "待核对",
	}
	switch {
	case in.QuotaExhausted:
		v.Status = "额度耗尽"
	case !in.Connected:
		v.Status = "离线"
	case !in.RealtimeAvailable:
		v.Status = "实时状态不可用"
	case !in.DatabaseWritable:
		v.Status = "数据库不可写"
	case in.WriteFailed:
		v.Status = "写入失败"
	case !in.Confirmed:
		v.Status = "等待核对版本"
	case in.AppliedVersion > in.StoredVersion:
		v.Status = "版本不一致"
	default:
		v.ReadOnly = false
		v.Stale = false
		v.Status = "可用"
	}
	switch {
	case in.WriteFailed:
		v.SaveStatus = "保存失败"
	case in.RequestedVersion == 0:
		v.SaveStatus = "无待保存变更"
	case v.Stale:
		// Do not reuse a previous success while the displayed data is stale.
	case in.StoredVersion > in.RequestedVersion:
		v.SaveStatus = "已有更新版本"
	case in.StoredVersion == in.RequestedVersion:
		v.Saved = true
		v.Applied = in.AppliedVersion == in.StoredVersion
		v.SaveStatus = "已保存，待同步"
		if v.Applied {
			v.SaveStatus = "已生效"
		}
	}
	return v
}
