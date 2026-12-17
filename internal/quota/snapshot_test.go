package quota

import (
	"fmt"
	"strings"
	"testing"
	"time"
)

const row = `{"name":"Workers 请求","value":73000,"unit":"次","updatedAt":"2026-12-16T09:00:00+08:00"}`
const sample = `{"metrics":[` + row + `]}`

func TestLocalSnapshot(t *testing.T) {
	now := time.Date(2026, 12, 16, 2, 0, 0, 0, time.UTC)
	rows := []string{row,
		`{"name":"R2 标准存储","value":9.1,"unit":"GB-month","updatedAt":"2026-12-01T00:00:00Z"}`,
		`{"name":"DO 折算请求","value":0.25,"unit":"次","updatedAt":"2026-12-16T01:00:00.123Z"}`,
		`{"name":"D1 读取","value":0,"unit":"行","updatedAt":"2026-12-16T00:00:00Z"}`,
		`{"name":"D1 写入","value":123,"unit":"行","updatedAt":"2026-12-15T23:59:59Z"}`}
	ms, err := LoadSnapshot(strings.NewReader(`{"metrics":[`+strings.Join(rows, ",")+`]}`), now)
	if err != nil || len(ms) != 15 {
		t.Fatalf("load %d metrics: %v", len(ms), err)
	}
	if !ms[0].Known || ms[0].Used != 73000 || ms[0].UpdatedAt.Hour() != 1 || ms[0].Source != "手工导入" {
		t.Fatal(ms[0])
	}
	if !ms[3].Estimated || ms[3].Used != 0.25 || !ms[6].Known || ms[6].Used != 0 || ms[7].Known || ms[7].UpdatedAt.IsZero() {
		t.Fatal(ms)
	}
	if ms[1].Known || ms[8].Disabled || !ms[9].Disabled {
		t.Fatal(ms)
	}
	var a Alerts
	if a.Observe(ms[0], now) != 70 || a.Observe(ms[0], now) != 0 || a.Observe(ms[8], now) != 90 {
		t.Fatal("thresholds")
	}
}

func TestAllMetrics(t *testing.T) {
	now := time.Now().UTC()
	var rows []string
	for _, m := range DefaultMetrics() {
		rows = append(rows, fmt.Sprintf(`{"name":%q,"unit":%q,"value":0,"updatedAt":%q}`, m.Name, m.Unit, now.Format(time.RFC3339Nano)))
	}
	ms, err := LoadSnapshot(strings.NewReader(`{"metrics":[`+strings.Join(rows, ",")+`]}`), now)
	if err != nil {
		t.Fatal(err)
	}
	for _, m := range ms {
		if !m.Known || m.Disabled {
			t.Fatal(m)
		}
	}
}

func TestInvalidSnapshot(t *testing.T) {
	now := time.Date(2026, 12, 16, 2, 0, 0, 0, time.UTC)
	replace := func(old, new string) string { return strings.Replace(sample, old, new, 1) }
	for name, s := range map[string]string{
		"duplicate":  replace(row, row+","+row),
		"key":        replace(`"value":73000`, `"value":1,"value":73000`),
		"unknown":    replace("Workers 请求", "unknown"),
		"case":       replace("updatedAt", "UpdatedAt"),
		"missing":    replace(`"value":73000,`, ""),
		"null":       replace("73000", "null"),
		"units":      replace("次", "bytes"),
		"future":     replace("12-16", "12-17"),
		"invalid":    replace("12-16", "13-16"),
		"offset":     replace("+08:00", "+24:00"),
		"negative":   replace("73000", "-1"),
		"decimal":    replace("73000", "1.5"),
		"overflow":   replace("73000", "9007199254740993"),
		"extra":      replace("73000", `73000,"limit":123`),
		"trailing":   sample + " {}",
		"null array": `{"metrics":null}`,
		"size":       sample + strings.Repeat(" ", snapshotMax),
	} {
		t.Run(name, func(t *testing.T) {
			if ms, err := LoadSnapshot(strings.NewReader(s), now); err == nil || ms != nil {
				t.Fatal("invalid snapshot accepted")
			}
		})
	}
}
