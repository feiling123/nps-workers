// Command agent renders an offline inventory preview using synthetic data only.
package main

import (
	_ "embed"
	"encoding/json"
	"flag"
	"fmt"
	"html/template"
	"io"
	"nps-workers/internal/inventory"
	"nps-workers/internal/quota"
	"os"
	"time"
)

//go:embed dashboard.html
var page string

//go:embed account.html
var account string

func sample(n int, now time.Time) []inventory.Device {
	rows := make([]inventory.Device, n)
	for i := range rows {
		d := inventory.Device{ID: fmt.Sprintf("demo-%02d", i+1), Name: fmt.Sprintf("%s %02d", []string{"工作站", "家庭存储", "笔记本", "测试机", "备用机"}[i%5], i+1), Group: []string{"办公", "家庭", "实验室"}[i%3], Platform: []string{"macOS arm64", "Linux x64", "Windows x64"}[i%3], Version: "demo", Authorization: "有效", Status: "在线", Mode: "长连接", ConfigStatus: "已生效", LastSync: now.Add(-time.Duration(i+1) * time.Minute)}
		switch i % 5 {
		case 1:
			d.Status = "休眠"
			d.Mode = "定时同步"
			d.LastSync = now.Add(-2 * time.Hour)
		case 2:
			d.ConfigStatus = "待同步"
		case 3:
			d.Status = "逾期"
			d.Mode = "定时同步"
			d.LastSync = now.Add(-12 * time.Hour)
			d.ConfigStatus = "待同步"
		case 4:
			d.Status = "未知"
			d.LastSync = time.Time{}
			d.ConfigStatus = "未知"
		}
		switch i {
		case 9:
			d.Authorization = "待注册"
		case 14:
			d.Authorization = "禁用"
			d.Status = "离线"
		case 19:
			d.Authorization = "撤销"
			d.Status = "离线"
		case 26:
			d.ConfigStatus = "应用失败"
		}
		rows[i] = d
	}
	return rows
}

type auditRow struct{ Action, Result, Time, Device, Actor string }

func render(w io.Writer, n int, now time.Time) error {
	return dashboard(w, n, now, nil)
}

func dashboard(w io.Writer, n int, now time.Time, events []auditRow) error {
	return withMetrics(w, n, now, events, quota.DefaultMetrics())
}

type card struct {
	quota.Metric
	Alert int
}

func withMetrics(w io.Writer, n int, now time.Time, events []auditRow, metrics []quota.Metric) error {
	var cards []card
	var alerts quota.Alerts
	for _, m := range metrics {
		cards = append(cards, card{m.Current(now), alerts.Observe(m, now)})
	}
	// 0 为空清单：真实部署时烘入应用的管理首页不再携带合成设备。
	if n != 0 && n != 1 && n != 5 && n != 30 {
		return fmt.Errorf("设备数必须为 0、1、5 或 30")
	}
	t, err := template.New("dashboard").Funcs(template.FuncMap{"stamp": func(v time.Time) string {
		if v.IsZero() {
			return "未知"
		}
		return v.UTC().Format("01-02 15:04")
	}}).Parse(page + "\n" + account + "</html>")
	if err != nil {
		return err
	}
	return t.Execute(w, struct {
		Rows      []inventory.Device
		Metrics   []card
		Date      string
		Events    []auditRow
		Scenarios []scenario
		Forecasts []quota.Forecast
	}{inventory.Filter(sample(n, now), ""), cards, now.UTC().Format("2006-01-02 15:04 UTC"), events, scenarios(), quota.Forecasts()})
}
func main() {
	n := flag.Int("devices", 5, "模拟设备数 (0=空清单, 1, 5, 30)")
	audit := flag.Bool("demo-audit", false, "从标准输入读取合成审计摘要")
	usage := flag.String("usage", "", "可选本地用量 JSON")
	flag.Parse()
	now := time.Now()
	metrics := quota.DefaultMetrics()
	if *usage != "" {
		f, err := os.Open(*usage)
		if err != nil {
			fmt.Fprintln(os.Stderr, "无法打开用量快照")
			os.Exit(1)
		}
		metrics, err = quota.LoadSnapshot(f, now)
		f.Close()
		if err != nil {
			fmt.Fprintln(os.Stderr, err)
			os.Exit(1)
		}
	}
	var events []auditRow
	if *audit {
		if err := readDemo(os.Stdin, &events); err != nil {
			fmt.Fprintln(os.Stderr, "模拟审计数据格式无效")
			os.Exit(1)
		}
	}
	if err := withMetrics(os.Stdout, *n, now, events, metrics); err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
}

func readDemo(r io.Reader, out *[]auditRow) error {
	data, err := io.ReadAll(io.LimitReader(r, 65537))
	if err != nil {
		return err
	}
	if len(data) > 65536 {
		return fmt.Errorf("audit preview too large")
	}
	if err = json.Unmarshal(data, out); err != nil {
		return err
	}
	if len(*out) > 100 {
		return fmt.Errorf("too many events")
	}
	return nil
}
