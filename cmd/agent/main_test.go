package main

import (
	"bytes"
	"nps-workers/internal/quota"
	"strings"
	"testing"
	"time"
)

func TestRender(t *testing.T) {
	now := time.Date(2026, 12, 16, 10, 0, 0, 0, time.UTC)
	for _, n := range []int{1, 5, 30} {
		var b bytes.Buffer
		if err := render(&b, n, now); err != nil {
			t.Fatal(err)
		}
		s := b.String()
		if strings.Count(s, "<tr data-state=") != n || strings.Count(s, "<article>") != 15 {
			t.Fatal("incomplete preview", n)
		}
		for _, key := range []string{"2026-12-16 10:00 UTC", "离线预览", "未启用", "未知", "估算", "demo-01"} {
			if !strings.Contains(s, key) {
				t.Errorf("missing %s", key)
			}
		}
	}
	// 空清单：无合成设备，资源卡片与页面骨架仍在。
	var b bytes.Buffer
	if err := render(&b, 0, now); err != nil {
		t.Fatal(err)
	}
	s := b.String()
	if strings.Count(s, "<tr data-state=") != 0 || strings.Count(s, "<article>") != 15 || !strings.Contains(s, "0 台设备") {
		t.Fatal("empty preview incomplete")
	}
	if strings.Contains(s, "demo-01") {
		t.Fatal("empty preview still carries demo devices")
	}
}
func TestInvalidCount(t *testing.T) {
	var b bytes.Buffer
	if render(&b, 2, time.Time{}) == nil || b.Len() != 0 {
		t.Fatal("invalid input created output")
	}
}

func TestAuditAndFaultPreview(t *testing.T) {
	var events []auditRow
	for _, bad := range []string{"invalid", strings.Repeat(" ", 65537), "[" + strings.Repeat("{},", 100) + "{}]"} {
		if readDemo(strings.NewReader(bad), &events) == nil {
			t.Error("invalid input accepted")
		}
	}
	events = nil
	if err := readDemo(strings.NewReader(`[{"Action":"<script>bad()</script>","Result":"版本冲突"}]`), &events); err != nil {
		t.Fatal(err)
	}
	var b bytes.Buffer
	if err := dashboard(&b, 5, time.Now(), events); err != nil {
		t.Fatal(err)
	}
	html := b.String()
	if strings.Contains(html, "<script>bad()") || !strings.Contains(html, "版本冲突") {
		t.Error("unsafe or missing event")
	}
	for _, fragment := range []string{"额度耗尽</td><td>待核对", "写入失败</td><td>保存失败", "等待核对版本</td><td>待核对", "已保存，待同步</td><td>允许</td><td>未知", "可用</td><td>已生效"} {
		if !strings.Contains(html, fragment) {
			t.Errorf("missing recovery state %s", fragment)
		}
	}
}

func TestUsagePreview(t *testing.T) {
	now := time.Date(2026, 12, 16, 2, 0, 0, 0, time.UTC)
	data := `{"metrics":[{"name":"Workers 请求","unit":"次","value":73000,"updatedAt":"2026-12-16T01:00:00Z"},{"name":"D1 写入","unit":"行","value":90000,"updatedAt":"2026-12-16T01:00:00Z"}]}`
	ms, err := quota.LoadSnapshot(strings.NewReader(data), now)
	if err != nil {
		t.Fatal(err)
	}
	var b bytes.Buffer
	if err = withMetrics(&b, 5, now, nil, ms); err != nil {
		t.Fatal(err)
	}
	for _, value := range []string{"70% 提醒", "90% 警告", "73000 次", "90000 行", "手工导入", "12-16 01:00 UTC", "业务发送<strong>未启用"} {
		if !strings.Contains(b.String(), value) {
			t.Errorf("missing %q", value)
		}
	}
}
