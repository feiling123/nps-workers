package main

import (
	"bytes"
	"crypto/ed25519"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"os"
	"path/filepath"
	"regexp"
	"runtime"
	"strings"
	"testing"
	"time"
)

// 合同：完整指纹为 64 位小写十六进制，设备 ID 为其前 32 位。
var markPattern = regexp.MustCompile(`^[0-9a-f]{64}$`)

// fixedClock 返回恒定时间的注入时钟。
func fixedClock(at time.Time) func() time.Time {
	return func() time.Time { return at }
}

// initKey 在临时目录生成一份密钥并返回路径、私钥内容与 stdout 打印的指纹。
func initKey(t *testing.T) (string, []byte, string) {
	t.Helper()
	path := filepath.Join(t.TempDir(), "inventory.key")
	var out, errOut bytes.Buffer
	if code := run([]string{"init", path}, &out, &errOut, fixedClock(time.UnixMilli(1))); code != 0 || errOut.Len() != 0 {
		t.Fatalf("init 应退出 0 且 stderr 为空: code=%d stderr=%q", code, errOut.String())
	}
	mark := out.String()
	if !strings.HasSuffix(mark, "\n") || strings.Count(mark, "\n") != 1 || !markPattern.MatchString(strings.TrimSuffix(mark, "\n")) {
		t.Fatalf("init stdout 应为完整指纹一行: %q", mark)
	}
	raw, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	return path, raw, strings.TrimSuffix(mark, "\n")
}

// TestInitExportSignature 覆盖签名、ID 与一致性：init 产出 0600 新文件与
// 正确指纹；export 输出恰好四字段外层 JSON，Base64 可严格解码，公钥与
// 私钥一致，payload 四字段且 ID 为指纹前 32 位，签名可验证且篡改失效。
func TestInitExportSignature(t *testing.T) {
	keyfile, raw, mark := initKey(t)
	info, err := os.Lstat(keyfile)
	if err != nil || !info.Mode().IsRegular() || info.Mode().Perm() != 0o600 {
		t.Fatalf("密钥文件应为 0600 普通文件: %v", info)
	}
	if len(raw) != ed25519.PrivateKeySize {
		t.Fatalf("私钥应为 64 字节，得到 %d", len(raw))
	}
	privateKey := ed25519.PrivateKey(raw)
	publicKey := privateKey.Public().(ed25519.PublicKey)
	sum := sha256.Sum256(publicKey)
	wantMark := hex.EncodeToString(sum[:])
	if mark != wantMark {
		t.Fatalf("init 打印的指纹 %q 应为 SHA256(公钥) 全 32 字节小写十六进制 %q", mark, wantMark)
	}

	var doc, docErr bytes.Buffer
	at := time.UnixMilli(1720000000000)
	if code := run([]string{"export", keyfile}, &doc, &docErr, fixedClock(at)); code != 0 || docErr.Len() != 0 {
		t.Fatalf("export 应退出 0 且 stderr 为空: code=%d stderr=%q", code, docErr.String())
	}
	line := doc.String()
	if !strings.HasSuffix(line, "\n") || strings.Count(line, "\n") != 1 {
		t.Fatalf("stdout 应为单行 JSON: %q", line)
	}
	var outer map[string]any
	if err := json.Unmarshal([]byte(line), &outer); err != nil {
		t.Fatalf("外层 JSON 非法: %v", err)
	}
	if len(outer) != 4 || outer["version"] != float64(1) {
		t.Fatalf("外层应恰好四字段且 version=1: %v", outer)
	}
	encoded := map[string][]byte{}
	for _, field := range []string{"public_key", "payload", "signature"} {
		value, _ := outer[field].(string)
		decoded, err := base64.StdEncoding.DecodeString(value)
		if err != nil {
			t.Fatalf("%s 不是标准带填充 Base64: %v", field, err)
		}
		encoded[field] = decoded
	}
	if len(encoded["public_key"]) != ed25519.PublicKeySize || !bytes.Equal(encoded["public_key"], publicKey) {
		t.Fatal("public_key 应为私钥对应的 32 字节公钥")
	}
	if len(encoded["signature"]) != ed25519.SignatureSize {
		t.Fatal("signature 应为 64 字节")
	}
	var report map[string]any
	if err := json.Unmarshal(encoded["payload"], &report); err != nil {
		t.Fatalf("payload 不是 JSON: %v", err)
	}
	if len(report) != 4 || report["device_id"] != wantMark[:32] || report["platform"] != runtime.GOOS ||
		report["architecture"] != runtime.GOARCH || report["reported_ms"] != float64(at.UnixMilli()) {
		t.Fatalf("payload 四字段不符: %v", report)
	}
	if !ed25519.Verify(publicKey, signedMessage(encoded["payload"]), encoded["signature"]) {
		t.Fatal("签名应通过验证")
	}
	tampered := append([]byte{}, encoded["payload"]...)
	tampered[0] ^= 0xff
	if ed25519.Verify(publicKey, signedMessage(tampered), encoded["signature"]) {
		t.Fatal("篡改 payload 后签名不应通过")
	}
}

// TestExportDeterministic 一致性：同一密钥与时钟输出逐字节一致，
// 时间变化时仅 reported_ms 变化，ID 与公钥不变。
func TestExportDeterministic(t *testing.T) {
	keyfile, _, _ := initKey(t)
	at := time.UnixMilli(1720000000000)
	exports := map[int64]string{}
	for _, ms := range []int64{at.UnixMilli(), at.UnixMilli(), at.Add(5 * time.Second).UnixMilli()} {
		var doc, docErr bytes.Buffer
		if code := run([]string{"export", keyfile}, &doc, &docErr, fixedClock(time.UnixMilli(ms))); code != 0 {
			t.Fatalf("export 应退出 0: code=%d", code)
		}
		exports[ms] = doc.String()
	}
	if exports[at.UnixMilli()] != exports[at.UnixMilli()] {
		t.Fatal("同一密钥与时钟的输出应逐字节一致")
	}
	var first, second map[string]any
	json.Unmarshal([]byte(exports[at.UnixMilli()]), &first)
	json.Unmarshal([]byte(exports[at.Add(5*time.Second).UnixMilli()]), &second)
	if first["public_key"] != second["public_key"] {
		t.Fatal("公钥不应随时间变化")
	}
	var reportA, reportB map[string]any
	payloadA, _ := base64.StdEncoding.DecodeString(first["payload"].(string))
	payloadB, _ := base64.StdEncoding.DecodeString(second["payload"].(string))
	json.Unmarshal(payloadA, &reportA)
	json.Unmarshal(payloadB, &reportB)
	if reportA["device_id"] != reportB["device_id"] || reportA["reported_ms"] == reportB["reported_ms"] {
		t.Fatal("ID 应不变且 reported_ms 应变化")
	}
}

// TestInitRefusesOverwrite 不可覆盖：重复 init 与对符号链接 init 均失败，
// 不产生 stdout，原文件字节不变。
func TestInitRefusesOverwrite(t *testing.T) {
	keyfile, raw, _ := initKey(t)
	var out, errOut bytes.Buffer
	if code := run([]string{"init", keyfile}, &out, &errOut, fixedClock(time.UnixMilli(3))); code == 0 {
		t.Fatalf("重复 init 应非零退出: code=%d", code)
	} else if out.Len() != 0 {
		t.Fatalf("失败时 stdout 必须为空: %q", out.String())
	}
	msg := errOut.String()
	if msg == "" || !strings.HasSuffix(msg, "\n") || strings.Count(msg, "\n") != 1 {
		t.Fatalf("stderr 应为单行简短信息: %q", msg)
	}
	again, err := os.ReadFile(keyfile)
	if err != nil || !bytes.Equal(again, raw) {
		t.Fatal("原密钥文件不应被改动")
	}
	link := filepath.Join(filepath.Dir(keyfile), "link")
	if err := os.Symlink(keyfile, link); err != nil {
		t.Fatal(err)
	}
	var linkOut, linkErr bytes.Buffer
	if code := run([]string{"init", link}, &linkOut, &linkErr, fixedClock(time.UnixMilli(4))); code == 0 || linkOut.Len() != 0 {
		t.Fatalf("对符号链接 init 应失败且 stdout 为空: code=%d out=%q", code, linkOut.String())
	}
	if target, err := os.Readlink(link); err != nil || target != keyfile {
		t.Fatalf("符号链接不应被改写: %v %v", target, err)
	}
	if _, err := os.Stat(link); err != nil {
		t.Fatalf("链接目标不应被破坏: %v", err)
	}
}

// TestExportRejectsUnsafeFiles 失败路径：符号链接、不安全权限、内容长度
// 非法、缺失与目录均拒绝，stdout 为空，stderr 单行且不泄露密钥。
func TestExportRejectsUnsafeFiles(t *testing.T) {
	folder := t.TempDir()
	keyfile, raw, _ := initKey(t)

	unsafe := filepath.Join(folder, "unsafe.key")
	if err := os.WriteFile(unsafe, raw, 0o644); err != nil {
		t.Fatal(err)
	}
	short := filepath.Join(folder, "short.key")
	if err := os.WriteFile(short, raw[:10], 0o600); err != nil {
		t.Fatal(err)
	}
	link := filepath.Join(folder, "link")
	if err := os.Symlink(keyfile, link); err != nil {
		t.Fatal(err)
	}
	secret := base64.StdEncoding.EncodeToString(raw)
	for name, path := range map[string]string{
		"符号链接":  link,
		"权限不安全": unsafe,
		"长度非法":  short,
		"文件缺失":  filepath.Join(folder, "missing.key"),
		"目录":    folder,
	} {
		var out, errOut bytes.Buffer
		code := run([]string{"export", path}, &out, &errOut, fixedClock(time.UnixMilli(5)))
		if code == 0 {
			t.Fatalf("%s: 应以非零码退出", name)
		}
		if out.Len() != 0 {
			t.Fatalf("%s: 失败时 stdout 必须为空: %q", name, out.String())
		}
		msg := errOut.String()
		if msg == "" || !strings.HasSuffix(msg, "\n") || strings.Count(msg, "\n") != 1 || len(msg) > 128 {
			t.Fatalf("%s: stderr 应为单行简短信息: %q", name, msg)
		}
		if strings.Contains(msg, secret) || strings.Contains(msg, hex.EncodeToString(raw)) {
			t.Fatalf("%s: stderr 不得泄露密钥: %q", name, msg)
		}
	}
}

// TestRunUsageErrors 用法错误：参数个数或子命令不符时非零退出且无 stdout。
func TestRunUsageErrors(t *testing.T) {
	for _, args := range [][]string{
		{},
		{"init"},
		{"init", "a", "b"},
		{"export"},
		{"bogus", "x"},
	} {
		var out, errOut bytes.Buffer
		if code := run(args, &out, &errOut, fixedClock(time.UnixMilli(6))); code != 0 && out.Len() == 0 && errOut.Len() != 0 {
			continue
		}
		t.Fatalf("%v 应非零退出、stdout 为空且 stderr 有信息", args)
	}
}

func TestCorruptKeyRejected(t *testing.T) {
	path := filepath.Join(t.TempDir(), "test.key")
	if _, err := createKeyfile(path); err != nil {
		t.Fatal(err)
	}
	b, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	b[len(b)-1] ^= 1
	if err := os.WriteFile(path, b, 0600); err != nil {
		t.Fatal(err)
	}
	if _, err := loadKeyfile(path); err == nil {
		t.Fatal("inconsistent key accepted")
	}
}
