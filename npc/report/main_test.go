package main

import (
	"bytes"
	"encoding/json"
	"errors"
	"regexp"
	"runtime"
	"strings"
	"testing"
	"time"
)

// 合同：设备标识为 32 位小写十六进制。
var idPattern = regexp.MustCompile(`^[0-9a-f]{32}$`)

const validID = "0123456789abcdef0123456789abcdef"

func decodeJSON(t *testing.T, b []byte) map[string]any {
	t.Helper()
	var fields map[string]any
	if err := json.Unmarshal(b, &fields); err != nil {
		t.Fatalf("输出不是合法 JSON %q: %v", b, err)
	}
	return fields
}

func TestMinimalObservation(t *testing.T) {
	var first, second bytes.Buffer
	now := time.UnixMilli(12345)
	if err := report(&first, "", now); err != nil {
		t.Fatal(err)
	}
	var fields map[string]any
	if err := json.Unmarshal(first.Bytes(), &fields); err != nil {
		t.Fatal(err)
	}
	if len(fields) != 4 || fields["platform"] != runtime.GOOS || fields["architecture"] != runtime.GOARCH || fields["reported_ms"] != float64(12345) {
		t.Fatal(fields)
	}
	id := fields["device_id"].(string)
	if len(id) != 32 {
		t.Fatal("missing id")
	}
	if err := report(&second, id, now); err != nil || second.String() != first.String() {
		t.Fatal("id not preserved")
	}
	if report(&second, "not-an-id", now) == nil {
		t.Fatal("invalid ID")
	}
}

// TestOutputFieldWhitelist 核对输出为单行 JSON，且只含合同规定的四个字段，
// platform/architecture 取值在共享白名单内。
func TestOutputFieldWhitelist(t *testing.T) {
	var buf bytes.Buffer
	if err := report(&buf, validID, time.UnixMilli(12345)); err != nil {
		t.Fatal(err)
	}
	out := buf.String()
	if !strings.HasSuffix(out, "\n") || strings.Count(out, "\n") != 1 {
		t.Fatalf("输出必须是单行 JSON，得到 %q", out)
	}
	fields := decodeJSON(t, buf.Bytes())
	if len(fields) != 4 {
		t.Fatalf("输出字段数 = %d，要求恰好 4 个: %v", len(fields), fields)
	}
	for _, k := range []string{"device_id", "platform", "architecture", "reported_ms"} {
		if _, ok := fields[k]; !ok {
			t.Fatalf("缺少字段 %q: %v", k, fields)
		}
	}
	switch fields["platform"] {
	case "darwin", "linux", "windows":
	default:
		t.Fatalf("platform %v 不在 darwin/linux/windows 白名单内", fields["platform"])
	}
	switch fields["architecture"] {
	case "arm64", "amd64":
	default:
		t.Fatalf("architecture %v 不在 arm64/amd64 白名单内", fields["architecture"])
	}
}

// TestDefaultIdentifier 缺省标识：每次随机生成新的 32 位小写十六进制。
func TestDefaultIdentifier(t *testing.T) {
	seen := make(map[string]bool)
	for i := 0; i < 32; i++ {
		var buf bytes.Buffer
		if err := report(&buf, "", time.UnixMilli(1)); err != nil {
			t.Fatal(err)
		}
		id, _ := decodeJSON(t, buf.Bytes())["device_id"].(string)
		if !idPattern.MatchString(id) {
			t.Fatalf("缺省标识 %q 不是 32 位小写十六进制", id)
		}
		if seen[id] {
			t.Fatalf("缺省标识重复出现: %q", id)
		}
		seen[id] = true
	}
}

// TestUserIDFormat 用户指定标识：仅接受 32 位小写十六进制，
// 其余格式报错且不写出任何内容。
func TestUserIDFormat(t *testing.T) {
	for _, id := range []string{
		strings.ToUpper(validID), // 全大写
		validID[:31],             // 少一位
		validID + "0",            // 多一位
		validID[:31] + "g",       // 非十六进制字符
		"not-an-id",              // 非十六进制
	} {
		var buf bytes.Buffer
		if err := report(&buf, id, time.UnixMilli(2)); err == nil {
			t.Fatalf("标识 %q 应被拒绝", id)
		}
		if buf.Len() != 0 {
			t.Fatalf("被拒绝的标识 %q 不应产生输出 %q", id, buf.String())
		}
	}
}

// TestReportedMilliseconds 时间精度：UTC 毫秒，亚毫秒截断，与时区无关。
func TestReportedMilliseconds(t *testing.T) {
	zone := time.FixedZone("utc+8", 8*60*60)
	now := time.Date(2024, 5, 6, 7, 8, 9, 123456789, zone)
	var buf bytes.Buffer
	if err := report(&buf, validID, now); err != nil {
		t.Fatal(err)
	}
	got, _ := decodeJSON(t, buf.Bytes())["reported_ms"].(float64)
	want := float64(now.Truncate(time.Millisecond).UnixMilli())
	if got != want {
		t.Fatalf("reported_ms = %v，要求 %v（整毫秒）", got, want)
	}
	var utcBuf bytes.Buffer
	if err := report(&utcBuf, validID, now.UTC()); err != nil {
		t.Fatal(err)
	}
	if got2, _ := decodeJSON(t, utcBuf.Bytes())["reported_ms"].(float64); got2 != want {
		t.Fatalf("reported_ms 随时区变化: %v 对 %v", got2, want)
	}
}

// failWriter 模拟输出失败：写满 remain 字节后返回 err。
type failWriter struct {
	remain int
	err    error
}

func (w *failWriter) Write(p []byte) (int, error) {
	if len(p) <= w.remain {
		w.remain -= len(p)
		return len(p), nil
	}
	n := w.remain
	w.remain = 0
	return n, w.err
}

// sleepNoop 注入的零等待 sleep，供快速单测。
func sleepNoop(time.Duration) {}

// fixedClock 返回恒定时间的注入时钟。
func fixedClock(at time.Time) func() time.Time {
	return func() time.Time { return at }
}

// recordingSleep 记录每次等待时长且不真正等待。
func recordingSleep(sleeps *[]time.Duration) func(time.Duration) {
	return func(d time.Duration) { *sleeps = append(*sleeps, d) }
}

// countFailWriter 前 limit 次整块写入成功，之后返回 err，
// 用于验证写失败立即停：不再等待、不再输出。
type countFailWriter struct {
	writes int
	limit  int
	err    error
}

func (w *countFailWriter) Write(p []byte) (int, error) {
	if w.writes >= w.limit {
		return 0, w.err
	}
	w.writes++
	return len(p), nil
}

// TestOutputFailure 输出失败必须以错误返回，供 main 以非零码退出。
func TestOutputFailure(t *testing.T) {
	diskFull := errors.New("disk full")
	err := report(&failWriter{err: diskFull}, validID, time.UnixMilli(4))
	if err == nil {
		t.Fatal("立即失败的输出必须返回错误")
	}
	if !errors.Is(err, diskFull) {
		t.Fatalf("错误 = %v，要求携带 %v", err, diskFull)
	}
	if err := report(&failWriter{remain: 8, err: diskFull}, validID, time.UnixMilli(4)); err == nil {
		t.Fatal("部分写入后失败必须返回错误")
	}
}

// TestRunNoArgsRandom 无参数仍随机生成 ID：退出码 0，stderr 为空，
// stdout 一行 JSON，两次运行的 device_id 不同。
func TestRunNoArgsRandom(t *testing.T) {
	now := time.UnixMilli(12345)
	ids := make([]string, 2)
	for i := range ids {
		var out, errOut bytes.Buffer
		if code := run(nil, &out, &errOut, fixedClock(now), sleepNoop); code != 0 {
			t.Fatalf("无参数应退出 0，得到 %d", code)
		}
		if errOut.Len() != 0 {
			t.Fatalf("成功时 stderr 应为空，得到 %q", errOut.String())
		}
		if out := out.String(); !strings.HasSuffix(out, "\n") || strings.Count(out, "\n") != 1 {
			t.Fatalf("stdout 必须是单行 JSON，得到 %q", out)
		}
		id, _ := decodeJSON(t, out.Bytes())["device_id"].(string)
		if !idPattern.MatchString(id) {
			t.Fatalf("无参数应随机生成 32 位小写十六进制 ID，得到 %q", id)
		}
		ids[i] = id
	}
	if ids[0] == ids[1] {
		t.Fatalf("两次随机生成的 ID 不应相同: %q", ids[0])
	}
}

// TestRunExplicitID 显式指定 ID：空格、=、--id 三种形式都保留原值，退出码 0。
func TestRunExplicitID(t *testing.T) {
	now := time.UnixMilli(12345)
	for _, args := range [][]string{
		{"-id", validID},
		{"-id=" + validID},
		{"--id", validID},
	} {
		var out, errOut bytes.Buffer
		if code := run(args, &out, &errOut, fixedClock(now), sleepNoop); code != 0 {
			t.Fatalf("%v 应退出 0，得到 %d，stderr %q", args, code, errOut.String())
		}
		if errOut.Len() != 0 {
			t.Fatalf("%v 成功时 stderr 应为空，得到 %q", args, errOut.String())
		}
		if out := out.String(); strings.Count(out, "\n") != 1 {
			t.Fatalf("%v stdout 必须是单行 JSON，得到 %q", args, out)
		}
		fields := decodeJSON(t, out.Bytes())
		if id, _ := fields["device_id"].(string); id != validID {
			t.Fatalf("%v 应保留指定 ID，得到 %q", args, id)
		}
		if len(fields) != 4 {
			t.Fatalf("%v 输出应恰好 4 个字段: %v", args, fields)
		}
	}
}

// TestRunArgFailures 命令行失败路径：退出码非 0，stdout 为空，
// stderr 有错误信息且不回显任何输入值。
func TestRunArgFailures(t *testing.T) {
	cases := []struct {
		name string
		args []string
	}{
		{"嵌套参数", []string{"--id=-id=" + validID}},
		{"缺值", []string{"-id"}},
		{"缺值长格式", []string{"--id"}},
		{"显式空值", []string{"-id", ""}},
		{"显式空值等号", []string{"-id="}},
		{"显式空值长格式", []string{"--id="}},
		{"重复指定", []string{"-id", validID, "-id", validID}},
		{"重复指定混合形式", []string{"-id=" + validID, "--id", validID}},
		{"非法值", []string{"-id", "not-an-id"}},
		{"非法值大写", []string{"-id", strings.ToUpper(validID)}},
		{"非法值过短", []string{"-id", "abc"}},
		{"未知参数", []string{"-verbose"}},
		{"未知参数等号形式", []string{"-mode=x"}},
		{"裸短横线", []string{"-"}},
		{"多余位置参数", []string{"extra"}},
		{"合法ID后多余位置参数", []string{"-id", validID, "extra"}},
	}
	now := time.UnixMilli(12345)
	for _, tc := range cases {
		var out, errOut bytes.Buffer
		code := run(tc.args, &out, &errOut, fixedClock(now), sleepNoop)
		if code == 0 {
			t.Fatalf("%s: %v 应以非零码退出", tc.name, tc.args)
		}
		if out.Len() != 0 {
			t.Fatalf("%s: 失败时 stdout 必须为空，得到 %q", tc.name, out.String())
		}
		msg := errOut.String()
		if msg == "" {
			t.Fatalf("%s: 失败应向 stderr 写错误信息", tc.name)
		}
		if !strings.HasSuffix(msg, "\n") {
			t.Fatalf("%s: stderr 应以换行结束，得到 %q", tc.name, msg)
		}
		// 遮蔽提示中本工具自身的参数名，剩余内容不得包含任何用户输入值。
		masked := strings.ReplaceAll(strings.ReplaceAll(strings.ReplaceAll(msg, "--local-sample", ""), "--id", ""), "-id", "")
		for _, token := range tc.args {
			if token == "" {
				continue
			}
			if strings.Contains(masked, token) {
				t.Fatalf("%s: 错误信息不得回显输入值 %q: %q", tc.name, token, msg)
			}
		}
	}
}

func TestRunHelp(t *testing.T) {
	for _, arg := range []string{"-h", "-help", "--help"} {
		var out, errOut bytes.Buffer
		if run([]string{arg}, &out, &errOut, fixedClock(time.UnixMilli(1)), sleepNoop) != 0 || out.Len() != 0 || !strings.Contains(errOut.String(), "-id") {
			t.Errorf("unexpected help output for %s", arg)
		}
	}
}

// TestLocalSampleContract --local-sample：首条立即、每秒一条共四条，
// 同一随机 ID 贯穿四行，时间戳为各次采样时刻，注入时钟与零等待 sleep。
func TestLocalSampleContract(t *testing.T) {
	base := time.UnixMilli(1720000000000)
	calls := 0
	clock := func() time.Time {
		at := base.Add(time.Duration(calls) * time.Second)
		calls++
		return at
	}
	var sleeps []time.Duration
	var out, errOut bytes.Buffer
	code := run([]string{"--local-sample"}, &out, &errOut, clock, recordingSleep(&sleeps))
	if code != 0 || errOut.Len() != 0 {
		t.Fatalf("应退出 0 且 stderr 为空，code=%d stderr=%q", code, errOut.String())
	}
	lines := strings.Split(strings.TrimSuffix(out.String(), "\n"), "\n")
	if len(lines) != 4 {
		t.Fatalf("应输出 4 行，得到 %d: %q", len(lines), out.String())
	}
	var ids []string
	for k, line := range lines {
		fields := decodeJSON(t, []byte(line))
		if len(fields) != 4 {
			t.Fatalf("第 %d 行字段数 = %d，要求 4", k+1, len(fields))
		}
		id, _ := fields["device_id"].(string)
		if !idPattern.MatchString(id) {
			t.Fatalf("第 %d 行 ID %q 不是 32 位小写十六进制", k+1, id)
		}
		ids = append(ids, id)
		want := base.Add(time.Duration(k) * time.Second).UnixMilli()
		if got, _ := fields["reported_ms"].(float64); got != float64(want) {
			t.Fatalf("第 %d 行 reported_ms = %v，要求 %v", k+1, got, want)
		}
		if fields["platform"] != runtime.GOOS || fields["architecture"] != runtime.GOARCH {
			t.Fatalf("第 %d 行平台架构不符: %v", k+1, fields)
		}
	}
	for _, id := range ids[1:] {
		if id != ids[0] {
			t.Fatalf("四行应共用同一本次运行 ID: %v", ids)
		}
	}
	if len(sleeps) != 3 || sleeps[0] != time.Second || sleeps[1] != time.Second || sleeps[2] != time.Second {
		t.Fatalf("应每秒一条（3 次 1s 等待、首条立即），得到 %v", sleeps)
	}
}

// TestLocalSampleWriteFailureStops 写失败立即停：不再等待、不再输出。
func TestLocalSampleWriteFailureStops(t *testing.T) {
	diskFull := errors.New("disk full")
	for _, limit := range []int{0, 1, 3} {
		writer := &countFailWriter{limit: limit, err: diskFull}
		var sleeps []time.Duration
		err := localSample(writer, fixedClock(time.UnixMilli(5)), recordingSleep(&sleeps))
		if !errors.Is(err, diskFull) {
			t.Fatalf("limit=%d 应返回写失败，得到 %v", limit, err)
		}
		if writer.writes != limit {
			t.Fatalf("limit=%d 应恰好写出 %d 行后停，实际 %d", limit, limit, writer.writes)
		}
		if len(sleeps) != limit {
			t.Fatalf("limit=%d 失败后不应继续等待，实际等待 %v", limit, sleeps)
		}
	}
}

// TestLocalSampleFreshIDPerRun 两次运行各自随机生成新 ID，运行内保持一致。
func TestLocalSampleFreshIDPerRun(t *testing.T) {
	runOnce := func() string {
		var out bytes.Buffer
		if err := localSample(&out, fixedClock(time.UnixMilli(7)), sleepNoop); err != nil {
			t.Fatal(err)
		}
		lines := strings.Split(strings.TrimSuffix(out.String(), "\n"), "\n")
		if len(lines) != 4 {
			t.Fatalf("应输出 4 行，得到 %d", len(lines))
		}
		id, _ := decodeJSON(t, []byte(lines[0]))["device_id"].(string)
		for _, line := range lines[1:] {
			other, _ := decodeJSON(t, []byte(line))["device_id"].(string)
			if other != id {
				t.Fatalf("运行内 ID 应一致: %q 对 %q", id, other)
			}
		}
		return id
	}
	if runOnce() == runOnce() {
		t.Fatal("两次运行应生成不同的随机 ID")
	}
}

// TestRunLocalSampleArgFailures --local-sample 的参数错误：退出码 1，
// stdout 为空，stderr 单行简短且不回显输入值。
func TestRunLocalSampleArgFailures(t *testing.T) {
	cases := []struct {
		name string
		args []string
	}{
		{"与id冲突-前", []string{"--local-sample", "-id", validID}},
		{"与id冲突-后", []string{"-id", validID, "--local-sample"}},
		{"与id等号冲突", []string{"--local-sample", "-id=" + validID}},
		{"重复指定", []string{"--local-sample", "--local-sample"}},
		{"带取值", []string{"--local-sample=1"}},
		{"后随位置参数", []string{"--local-sample", "extra"}},
	}
	for _, tc := range cases {
		var out, errOut bytes.Buffer
		code := run(tc.args, &out, &errOut, fixedClock(time.UnixMilli(3)), sleepNoop)
		if code == 0 {
			t.Fatalf("%s: %v 应以非零码退出", tc.name, tc.args)
		}
		if out.Len() != 0 {
			t.Fatalf("%s: 失败时 stdout 必须为空，得到 %q", tc.name, out.String())
		}
		msg := errOut.String()
		if msg == "" || !strings.HasSuffix(msg, "\n") || strings.Count(msg, "\n") != 1 {
			t.Fatalf("%s: stderr 应为单行简短信息: %q", tc.name, msg)
		}
		// 遮蔽提示中本工具自身的参数名，剩余内容不得包含任何用户输入值。
		masked := strings.ReplaceAll(strings.ReplaceAll(strings.ReplaceAll(msg, "--local-sample", ""), "--id", ""), "-id", "")
		for _, token := range tc.args {
			if token == "" {
				continue
			}
			if strings.Contains(masked, token) {
				t.Fatalf("%s: 错误信息不得回显输入值 %q: %q", tc.name, token, msg)
			}
		}
	}
}
