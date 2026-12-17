package quota

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"regexp"
	"time"
	"unicode/utf8"
)

const snapshotMax = 64 << 10

var timestampFormat = regexp.MustCompile(`^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]{1,9})?(Z|[+-]([01][0-9]|2[0-3]):[0-5][0-9])$`)

// LoadSnapshot reads a bounded local snapshot, never merging it with previous
// data. Errors invalidate the whole file. The schema is in docs/usage-snapshot.md.
func LoadSnapshot(r io.Reader, now time.Time) ([]Metric, error) {
	if r == nil || now.IsZero() {
		return nil, errors.New("缺少用量快照或参考时间")
	}
	data, err := io.ReadAll(io.LimitReader(r, snapshotMax+1))
	if err != nil {
		return nil, fmt.Errorf("读取用量快照失败: %w", err)
	}
	if len(data) > snapshotMax || !utf8.Valid(data) || !json.Valid(data) {
		return nil, errors.New("用量快照必须为不超过 64 KiB 的单个 UTF-8 JSON 对象")
	}
	root, err := strictObject(data, 1)
	if err != nil || root["metrics"] == nil {
		return nil, errors.New("用量快照仅允许 metrics 数组")
	}
	metrics := DefaultMetrics()
	byName := make(map[string]*Metric, len(metrics))
	for i := range metrics {
		byName[metrics[i].Name] = &metrics[i]
	}
	var rows []json.RawMessage
	if json.Unmarshal(root["metrics"], &rows) != nil || rows == nil || len(rows) > len(metrics) {
		return nil, errors.New("metrics 必须为不超过 15 项的数组")
	}
	for i, row := range rows {
		if err := readMetric(row, byName, now); err != nil {
			return nil, fmt.Errorf("metrics[%d]: %w", i, err)
		}
	}
	return metrics, nil
}

// Check exact field names via map lookup and reject duplicate JSON keys rather
// than allowing the decoder's default last-value-wins behavior.
func strictObject(data []byte, size int) (map[string]json.RawMessage, error) {
	d := json.NewDecoder(bytes.NewReader(data))
	token, err := d.Token()
	invalid := errors.New("字段缺失、重复或格式有误")
	if err != nil || token != json.Delim('{') {
		return nil, invalid
	}
	fields := make(map[string]json.RawMessage, size)
	for d.More() {
		k, err := d.Token()
		key, ok := k.(string)
		if err != nil || !ok || fields[key] != nil || len(fields) >= size {
			return nil, invalid
		}
		var value json.RawMessage
		if d.Decode(&value) != nil || string(value) == "null" {
			return nil, invalid
		}
		fields[key] = value
	}
	if len(fields) != size {
		return nil, invalid
	}
	return fields, nil
}

func readMetric(data []byte, byName map[string]*Metric, now time.Time) error {
	fields, err := strictObject(data, 4)
	if err != nil {
		return err
	}
	var name, unit, date string
	if json.Unmarshal(fields["name"], &name) != nil || byName[name] == nil {
		return errors.New("指标名称未知")
	}
	m := byName[name]
	if !m.UpdatedAt.IsZero() {
		return errors.New("指标重复")
	}
	if json.Unmarshal(fields["unit"], &unit) != nil || unit != m.Unit {
		return fmt.Errorf("单位必须为 %s", m.Unit)
	}
	if json.Unmarshal(fields["updatedAt"], &date) != nil || !timestampFormat.MatchString(date) {
		return errors.New("updatedAt 必须为带时区的 RFC3339 时间")
	}
	t, err := time.Parse(time.RFC3339Nano, date)
	if err != nil || t.Year() < 1 || t.IsZero() || t.After(now) {
		return errors.New("updatedAt 无效或晚于参考时间")
	}
	switch {
	case m.Estimated, unit == "ms", unit == "GB-s", unit == "GB-month":
		if json.Unmarshal(fields["value"], &m.Used) != nil || m.Used < 0 {
			return errors.New("value 必须为非负数")
		}
	default:
		var n uint64
		if json.Unmarshal(fields["value"], &n) != nil || n > 1<<53-1 {
			return errors.New("value 必须为可精确表示的非负整数")
		}
		m.Used = float64(n)
	}
	m.Source = "手工导入"
	m.Disabled = false
	m.Known = true
	m.UpdatedAt = t.UTC()
	*m = m.Current(now)
	return nil
}
