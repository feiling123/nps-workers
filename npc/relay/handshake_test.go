package relay

import (
	"bytes"
	"crypto/hmac"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"regexp"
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

// TestParseChallenge 挑战消息解析：合法、类型不符、坏 base64、长度不符。
func TestParseChallenge(t *testing.T) {
	challenge := bytes.Repeat([]byte{0xAB}, challengeSize)
	valid, _ := json.Marshal(map[string]string{
		"type":      "challenge",
		"challenge": base64.StdEncoding.EncodeToString(challenge),
	})
	got, err := parseChallenge(valid)
	if err != nil || !bytes.Equal(got, challenge) {
		t.Fatalf("合法挑战应解析: %v", err)
	}
	for name, text := range map[string]string{
		"类型不符":     `{"type":"response","response":"AAAA"}`,
		"坏 JSON":   `{`,
		"坏 base64": `{"type":"challenge","challenge":"!!!!"}`,
		"无填充":      `{"type":"challenge","challenge":"AAAA"}`,
		"长度不符":     `{"type":"challenge","challenge":"` + base64.StdEncoding.EncodeToString(make([]byte, 16)) + `"}`,
		"空消息":      `{}`,
	} {
		if _, err := parseChallenge([]byte(text)); err == nil {
			t.Fatalf("%s 应报错", name)
		}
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
		Response string `json:"response"`
	}
	if err := json.Unmarshal(response, &message); err != nil || message.Type != "response" {
		t.Fatalf("应答应为 JSON type=response: %s %v", response, err)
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
	for name, text := range map[string]string{
		"非 JSON":   `not-json`,
		"类型不符":     `{"type":"challenge"}`,
		"坏 base64": `{"type":"response","response":"!!!!"}`,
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

// TestParseVerdict 裁决解析：welcome（含 role）、denied、其余非法。
func TestParseVerdict(t *testing.T) {
	accepted, err := parseVerdict([]byte(`{"type":"welcome","role":"npc"}`))
	if err != nil || !accepted {
		t.Fatalf("welcome 应通过: %v %v", accepted, err)
	}
	if accepted, err := parseVerdict([]byte(`{"type":"welcome"}`)); err != nil || !accepted {
		t.Fatalf("无 role 的 welcome 也应通过: %v %v", accepted, err)
	}
	if accepted, err := parseVerdict([]byte(`{"type":"denied"}`)); err != nil || accepted {
		t.Fatalf("denied 应拒绝: %v %v", accepted, err)
	}
	for name, text := range map[string]string{
		"坏 JSON": `{`,
		"未知类型":   `{"type":"error"}`,
		"空消息":    `{}`,
	} {
		if _, err := parseVerdict([]byte(text)); err == nil {
			t.Fatalf("%s 应报错", name)
		}
	}
}
