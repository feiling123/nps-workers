package main

import (
	"bytes"
	"encoding/json"
	"net/http"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
)

// TestParseArgs 仅接受单一目录参数，拒绝其他命令、选项与空参数。
func TestParseArgs(t *testing.T) {
	if dir, err := parseArgs([]string{"materials"}); err != nil || dir != "materials" {
		t.Fatalf("单一目录参数应通过: %v %v", dir, err)
	}
	for _, args := range [][]string{
		{},
		{"a", "b"},
		{""},
		{"-v"},
		{"--dir", "x"},
		{"init", "x"},
	} {
		if _, err := parseArgs(args); err == nil {
			t.Fatalf("%v 应报用法错误", args)
		}
	}
}

// TestParseAddress 仅放行回环与 RFC1918 私有 IPv4:端口，
// 拒绝公网、链路本地、越界网段、DNS、URL、IPv6 与非法端口。
func TestParseAddress(t *testing.T) {
	valid := map[string]string{
		"127.0.0.1:8443":       "127.0.0.1:8443",
		"127.255.255.254:1":    "127.255.255.254:1",
		"10.1.2.3:443":         "10.1.2.3:443",
		"172.16.0.9:9000":      "172.16.0.9:9000",
		"172.31.255.254:65535": "172.31.255.254:65535",
		"192.168.0.2:8443":     "192.168.0.2:8443",
	}
	for input, want := range valid {
		got, err := parseAddress(input)
		if err != nil || got != want {
			t.Fatalf("地址 %q 应通过并规范化为 %q: %v %q", input, want, err, got)
		}
	}
	for _, input := range []string{
		"8.8.8.8:443",
		"1.2.3.4:80",
		"0.0.0.0:443",
		"169.254.1.1:443",
		"172.32.0.1:443",
		"192.169.0.1:443",
		"example.com:443",
		"localhost:8443",
		"https://127.0.0.1:8443/presence",
		"http://10.0.0.1:443",
		"127.0.0.1",
		"127.0.0.1:",
		"127.0.0.1:0",
		"127.0.0.1:70000",
		"127.0.0.1:-1",
		"127.0.0.1:8443/presence",
		"[::1]:8443",
		"::1:8443",
		"127.0.0.1:8443 x",
		"127.0.0.1:8443\n10.0.0.1:443",
		"",
	} {
		if got, err := parseAddress(input); err == nil {
			t.Fatalf("地址 %q 应被拒绝，却得到 %q", input, got)
		}
	}
}

// TestPayload 上报体仅 platform 与 architecture 两个字段。
func TestPayload(t *testing.T) {
	body, err := payload()
	if err != nil {
		t.Fatal(err)
	}
	var fields map[string]any
	if err := json.Unmarshal(body, &fields); err != nil {
		t.Fatalf("上报体不是 JSON: %v", err)
	}
	if len(fields) != 2 || fields["platform"] != runtime.GOOS || fields["architecture"] != runtime.GOARCH {
		t.Fatalf("上报体应恰好两字段且取本机值: %v", fields)
	}
}

// TestCheckStatus 仅接受 204。
func TestCheckStatus(t *testing.T) {
	if err := checkStatus(http.StatusNoContent); err != nil {
		t.Fatalf("204 应通过: %v", err)
	}
	for _, code := range []int{200, 201, 301, 400, 404, 500, 503} {
		if err := checkStatus(code); err == nil {
			t.Fatalf("状态 %d 应被拒绝", code)
		}
	}
}

// TestPresenceURL 地址拼接为 https://host:port/presence。
func TestPresenceURL(t *testing.T) {
	if got := presenceURL("127.0.0.1:8443"); got != "https://127.0.0.1:8443/presence" {
		t.Fatalf("URL 应为 https://127.0.0.1:8443/presence: %q", got)
	}
}

// TestLoadSettingsFailures 离线失败路径：缺文件、地址非法、CA 无法解析。
// 不生成证书，仅用占位字节。
func TestLoadSettingsFailures(t *testing.T) {
	folder := t.TempDir()
	if _, err := loadSettings(folder); err == nil {
		t.Fatal("缺材料应报错")
	}
	junk := map[string]string{
		"server-ca.pem": "not-a-certificate",
		"device.pem":    "not-a-certificate",
		"device.key":    "not-a-key",
		"address.txt":   "8.8.8.8:443",
	}
	for name, content := range junk {
		if err := os.WriteFile(filepath.Join(folder, name), []byte(content), 0o600); err != nil {
			t.Fatal(err)
		}
	}
	if _, err := loadSettings(folder); err == nil || !strings.Contains(err.Error(), "私有 IPv4") {
		t.Fatalf("公网地址应被拒绝: %v", err)
	}
	if err := os.WriteFile(filepath.Join(folder, "address.txt"), []byte("127.0.0.1:8443"), 0o600); err != nil {
		t.Fatal(err)
	}
	if _, err := loadSettings(folder); err == nil || !strings.Contains(err.Error(), "server-ca.pem 无法解析") {
		t.Fatalf("垃圾 CA 应报无法解析: %v", err)
	}
}

// TestRunUsageAndMissingDir run 层错误接线：非零退出、stdout 为空、
// stderr 单行简短，全程不触网。
func TestRunUsageAndMissingDir(t *testing.T) {
	folder := t.TempDir()
	cases := [][]string{
		{},
		{"a", "b"},
		{folder},
	}
	for _, args := range cases {
		var out, errOut bytes.Buffer
		if code := run(args, &out, &errOut); code != 1 {
			t.Fatalf("%v 应退出 1，得到 %d", args, code)
		}
		if out.Len() != 0 {
			t.Fatalf("%v 失败时 stdout 必须为空: %q", args, out.String())
		}
		msg := errOut.String()
		if msg == "" || !strings.HasSuffix(msg, "\n") || strings.Count(msg, "\n") != 1 {
			t.Fatalf("%v stderr 应为单行简短信息: %q", args, msg)
		}
	}
}
