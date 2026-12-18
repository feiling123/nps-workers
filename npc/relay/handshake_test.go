package relay

import (
	"bytes"
	"crypto/hmac"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"regexp"
	"strings"
	"testing"
)

// TestDeviceID device_id = SHA256(密钥) 前 16 字节小写十六进制，且与
// 密钥材料（全 32 字节指纹）同源。
func TestDeviceID(t *testing.T) {
	key := []byte("device-secret")
	want := sha256.Sum256(key)
	if got := DeviceID(key); got != hex.EncodeToString(want[:16]) {
		t.Fatalf("device_id = %q，要求 %q", got, hex.EncodeToString(want[:16]))
	}
	if !regexp.MustCompile(`^[0-9a-f]{32}$`).MatchString(DeviceID(key)) {
		t.Fatalf("device_id 应为 32 位小写十六进制: %q", DeviceID(key))
	}
	if DeviceID(key) == DeviceID([]byte("other-secret")) {
		t.Fatal("不同密钥应得到不同 device_id")
	}
	wantMaterial := sha256.Sum256(key)
	if !bytes.Equal(keyMaterial(key), wantMaterial[:]) {
		t.Fatal("密钥材料应为 SHA256 全 32 字节指纹")
	}
}

// TestParseChallenge 挑战消息解析：合法、类型不符、坏 base64、长度不符、
// 缺版本或版本错误（BUG-04）。
func TestParseChallenge(t *testing.T) {
	challenge := bytes.Repeat([]byte{0xAB}, challengeSize)
	valid, _ := json.Marshal(map[string]string{
		"type":      "challenge",
		"protocol":  handshakeProtocol,
		"challenge": base64.StdEncoding.EncodeToString(challenge),
	})
	got, err := parseChallenge(valid)
	if err != nil || !bytes.Equal(got, challenge) {
		t.Fatalf("合法挑战应解析: %v", err)
	}
	validChallenge := base64.StdEncoding.EncodeToString(challenge)
	for name, text := range map[string]string{
		"类型不符":          `{"type":"response","response":"AAAA"}`,
		"坏 JSON":        `{`,
		"坏 base64":      `{"type":"challenge","protocol":"nps/2","challenge":"!!!!"}`,
		"无填充":           `{"type":"challenge","protocol":"nps/2","challenge":"AAAA"}`,
		"长度不符":          `{"type":"challenge","protocol":"nps/2","challenge":"` + base64.StdEncoding.EncodeToString(make([]byte, 16)) + `"}`,
		"空消息":           `{}`,
		"缺 protocol":    `{"type":"challenge","challenge":"` + validChallenge + `"}`,
		"旧版本":           `{"type":"challenge","protocol":"nps/1","challenge":"` + validChallenge + `"}`,
		"protocol 非字符串": `{"type":"challenge","protocol":2,"challenge":"` + validChallenge + `"}`,
	} {
		if _, err := parseChallenge([]byte(text)); err == nil {
			t.Fatalf("%s 应报错", name)
		}
	}
	if _, err := parseChallenge([]byte(`{"type":"challenge","challenge":"` + validChallenge + `"}`)); err == nil || !strings.Contains(err.Error(), "不兼容") {
		t.Fatalf("缺 protocol 应报版本不兼容: %v", err)
	}
}

// TestHandshakeResponse 应答为 JSON 文本：response 为标准带填充 Base64
// 的 HMAC-SHA256，键为 SHA256(设备密钥) 全 32 字节。
func TestHandshakeResponse(t *testing.T) {
	key := []byte("device-secret")
	challenge := bytes.Repeat([]byte{0xAB}, challengeSize)
	response := handshakeResponse(key, challenge)

	var message struct {
		Type     string `json:"type"`
		Protocol string `json:"protocol"`
		Response string `json:"response"`
	}
	if err := json.Unmarshal(response, &message); err != nil || message.Type != "response" {
		t.Fatalf("应答应为 JSON type=response: %s %v", response, err)
	}
	if message.Protocol != handshakeProtocol {
		t.Fatalf("应答应携带 protocol %q: %q", handshakeProtocol, message.Protocol)
	}
	answer, err := base64.StdEncoding.DecodeString(message.Response)
	if err != nil || len(answer) != sha256.Size {
		t.Fatalf("response 应为带填充 Base64 的 32 字节 HMAC: %v %d", err, len(answer))
	}
	mac := hmac.New(sha256.New, keyMaterial(key))
	mac.Write(challenge)
	if !hmac.Equal(answer, mac.Sum(nil)) {
		t.Fatal("HMAC 键应为 SHA256(设备密钥) 全 32 字节")
	}
	if !verifyResponse(key, challenge, response) {
		t.Fatal("正确应答应通过校验")
	}
	if verifyResponse([]byte("wrong-key"), challenge, response) {
		t.Fatal("错误密钥校验应失败")
	}
	tampered := append([]byte(nil), response...)
	tampered[len(tampered)-2] ^= 0x01
	if verifyResponse(key, challenge, tampered) {
		t.Fatal("篡改的应答应失败")
	}
	// HMAC 正确但版本缺失或错误：对齐 worker 拒绝不兼容 response。
	correct := base64.StdEncoding.EncodeToString(mac.Sum(nil))
	missingProtocol, _ := json.Marshal(map[string]string{"type": "response", "response": correct})
	if verifyResponse(key, challenge, missingProtocol) {
		t.Fatal("缺 protocol 的应答应校验失败")
	}
	wrongProtocol, _ := json.Marshal(map[string]string{"type": "response", "protocol": "nps/1", "response": correct})
	if verifyResponse(key, challenge, wrongProtocol) {
		t.Fatal("版本错误的应答应校验失败")
	}
	for name, text := range map[string]string{
		"非 JSON":   `not-json`,
		"类型不符":     `{"type":"challenge"}`,
		"坏 base64": `{"type":"response","protocol":"nps/2","response":"!!!!"}`,
		"空消息":      `{}`,
	} {
		if verifyResponse(key, challenge, []byte(text)) {
			t.Fatalf("%s 应校验失败", name)
		}
	}
	if string(handshakeResponse(key, challenge)) != string(response) {
		t.Fatal("同一挑战的应答应确定一致")
	}
}

// TestParseVerdict 裁决解析：welcome（含 role 与 protocol）、denied（可
// 无 protocol；reason=incompatible 返回 ErrVersion）、缺版本或旧版本的
// welcome 报错、其余非法。
func TestParseVerdict(t *testing.T) {
	accepted, err := parseVerdict([]byte(`{"type":"welcome","protocol":"nps/2","role":"npc"}`))
	if err != nil || !accepted {
		t.Fatalf("welcome 应通过: %v %v", accepted, err)
	}
	if accepted, err := parseVerdict([]byte(`{"type":"welcome","protocol":"nps/2"}`)); err != nil || !accepted {
		t.Fatalf("无 role 的 welcome 也应通过: %v %v", accepted, err)
	}
	if accepted, err := parseVerdict([]byte(`{"type":"denied"}`)); err != nil || accepted {
		t.Fatalf("denied 应拒绝: %v %v", accepted, err)
	}
	if accepted, err := parseVerdict([]byte(`{"type":"denied","reason":"incompatible"}`)); accepted || !errors.Is(err, ErrVersion) {
		t.Fatalf("reason=incompatible 的 denied 应返回 ErrVersion: %v %v", accepted, err)
	}
	for name, text := range map[string]string{
		"坏 JSON":                `{`,
		"未知类型":                  `{"type":"error"}`,
		"空消息":                   `{}`,
		"welcome 缺 protocol":    `{"type":"welcome","role":"npc"}`,
		"welcome 旧版本":           `{"type":"welcome","protocol":"nps/1"}`,
		"welcome protocol 非字符串": `{"type":"welcome","protocol":2}`,
	} {
		if _, err := parseVerdict([]byte(text)); err == nil {
			t.Fatalf("%s 应报错", name)
		}
	}
}

// TestVersionSentinels 离线校验哨兵语义：协议版本不兼容一律命中
// ErrVersion；denied 仅固定标记 incompatible 命中、其余保持 false,nil；
// 任何错误文案与返回值都不回显未信任的远端文本。
func TestVersionSentinels(t *testing.T) {
	marker := "UNTRUSTED-REMOTE-MARKER"
	challenge := base64.StdEncoding.EncodeToString(bytes.Repeat([]byte{0xAB}, challengeSize))
	for _, item := range []struct{ name, text string }{
		{"挑战缺协议", `{"type":"challenge","challenge":"` + challenge + `"}`},
		{"挑战旧版本", `{"type":"challenge","protocol":"` + marker + `","challenge":"` + challenge + `"}`},
	} {
		_, err := parseChallenge([]byte(item.text))
		if !errors.Is(err, ErrVersion) {
			t.Fatalf("%s 应命中 ErrVersion: %v", item.name, err)
		}
		if strings.Contains(err.Error(), marker) {
			t.Fatalf("%s 不得回显未信任文本: %v", item.name, err)
		}
	}
	for _, item := range []struct{ name, text string }{
		{"welcome 缺协议", `{"type":"welcome"}`},
		{"welcome 旧版本", `{"type":"welcome","protocol":"` + marker + `"}`},
	} {
		_, err := parseVerdict([]byte(item.text))
		if !errors.Is(err, ErrVersion) {
			t.Fatalf("%s 应命中 ErrVersion: %v", item.name, err)
		}
		if strings.Contains(err.Error(), marker) {
			t.Fatalf("%s 不得回显未信任文本: %v", item.name, err)
		}
	}
	// 格式错误同样只返回固定文案，不回显未信任文本。
	if _, err := parseChallenge([]byte(`{"type":"response","response":"` + marker + `"}`)); err == nil || strings.Contains(err.Error(), marker) {
		t.Fatalf("挑战类型不符应报固定错误且不回显: %v", err)
	}
	if _, err := parseVerdict([]byte(`{"type":"` + marker + `"}`)); err == nil || strings.Contains(err.Error(), marker) {
		t.Fatalf("未知裁决应报固定错误且不回显: %v", err)
	}
	if accepted, err := parseVerdict([]byte(`{"type":"welcome","protocol":"nps/2","reason":{}}`)); !accepted || err != nil {
		t.Fatalf("不相关的扩展字段不得改变原有握手结果: %v %v", accepted, err)
	}
	// denied 的任何 reason 文本都不进入返回值。
	if accepted, err := parseVerdict([]byte(`{"type":"denied","reason":"` + marker + `"}`)); accepted || err != nil {
		t.Fatalf("其它 reason 的 denied 应保持 false,nil: %v %v", accepted, err)
	}
	if ErrVersion.Error() == "" || ErrDenied.Error() == "" ||
		strings.Contains(ErrVersion.Error(), marker) || strings.Contains(ErrDenied.Error(), marker) {
		t.Fatal("哨兵错误应提供不含远端文本的固定文案")
	}
}
