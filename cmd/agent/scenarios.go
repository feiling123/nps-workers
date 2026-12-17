package main

import "nps-workers/internal/health"

type scenario struct {
	Label string
	View  health.View
}

// These are independent examples, never live state or actions.
func scenarios() []scenario {
	in := health.Input{Connected: true, DatabaseWritable: true, RealtimeAvailable: true, Confirmed: true, MetricsAvailable: true, RequestedVersion: 2, StoredVersion: 1, AppliedVersion: 1}
	var all []scenario
	add := func(label string) { all = append(all, scenario{label, health.Evaluate(in)}) }
	in.QuotaExhausted = true
	add("当日额度耗尽")
	in.QuotaExhausted = false
	in.RealtimeAvailable = false
	add("DO 不可用")
	in.RealtimeAvailable = true
	in.WriteFailed = true
	add("D1 保存失败")
	in.WriteFailed = false
	in.Confirmed = false
	add("网络恢复，尚未复核")
	in.Confirmed = true
	in.StoredVersion = 2
	in.MetricsAvailable = false
	add("已复核，指标缺失")
	in.AppliedVersion = 2
	in.MetricsAvailable = true
	add("版本已确认")
	return all
}
