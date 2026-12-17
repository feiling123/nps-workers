package relay

import (
	"crypto/hmac"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"fmt"
)

// 握手采用 JSON 文本消息（对齐 cloud/relay/room.mjs）：升级成功后服务器
// 先发 {"type":"challenge","challenge":"<base64 32 字节挑战>"}；客户端回
// {"type":"response","response":"<base64 HMAC-SHA256(密钥材料, 挑战)>"}，
// 密钥材料为 SHA256(设备密钥) 全部 32 字节（注册指纹）；服务器回
// {"type":"welcome"} 通过或 {"type":"denied"} 拒绝。握手完成后链路上
// 仅允许二进制 relay-v1 帧。device_id（SHA256 前 32 位小写十六进制）
// 不在应答中传输，由连接路径标识。
const challengeSize = 32

// DeviceID 返回设备密钥 SHA256 前 16 字节的小写十六进制（32 个字符），
// 与 R09 presence 约定一致。
func DeviceID(key []byte) string {
	sum := sha256.Sum256(key)
	return hex.EncodeToString(sum[:16])
}

// keyMaterial 返回 HMAC 密钥材料：SHA256(设备密钥) 全部 32 字节，
// 即注册接口提交的指纹字节。
func keyMaterial(key []byte) []byte {
	sum := sha256.Sum256(key)
	return sum[:]
}

// challengeMessage 是服务器下发的挑战。
type challengeMessage struct {
	Type      string `json:"type"`
	Challenge string `json:"challenge"`
}

// responseMessage 是客户端的应答。
type responseMessage struct {
	Type     string `json:"type"`
	Response string `json:"response"`
}

// verdictMessage 是服务器的裁决，welcome 附带 role 字段（客户端忽略）。
type verdictMessage struct {
	Type string `json:"type"`
	Role string `json:"role"`
}

// parseChallenge 解析并校验挑战消息：type 为 challenge，base64 标准
// 带填充解码后恰为 32 字节。
func parseChallenge(text []byte) ([]byte, error) {
	var message challengeMessage
	if err := json.Unmarshal(text, &message); err != nil || message.Type != "challenge" {
		return nil, fmt.Errorf("挑战格式非法")
	}
	challenge, err := base64.StdEncoding.DecodeString(message.Challenge)
	if err != nil || len(challenge) != challengeSize {
		return nil, fmt.Errorf("挑战格式非法")
	}
	return challenge, nil
}

// handshakeResponse 构造 JSON 文本应答（结构固定，marshal 不会失败）。
func handshakeResponse(key, challenge []byte) []byte {
	mac := hmac.New(sha256.New, keyMaterial(key))
	mac.Write(challenge)
	response, _ := json.Marshal(responseMessage{
		Type:     "response",
		Response: base64.StdEncoding.EncodeToString(mac.Sum(nil)),
	})
	return response
}

// parseVerdict 解析握手裁决：welcome 通过，denied 拒绝，其余非法。
func parseVerdict(text []byte) (bool, error) {
	var message verdictMessage
	if err := json.Unmarshal(text, &message); err != nil {
		return false, fmt.Errorf("握手结果格式非法")
	}
	switch message.Type {
	case "welcome":
		return true, nil
	case "denied":
		return false, nil
	}
	return false, fmt.Errorf("握手结果格式非法")
}

// verifyResponse 供测试服务器核对 JSON 应答：HMAC 键为 SHA256(密钥)，
// 常数时间比较（对齐 room.mjs 的 constantTimeEqual）。
func verifyResponse(key, challenge, message []byte) bool {
	var response responseMessage
	if err := json.Unmarshal(message, &response); err != nil || response.Type != "response" {
		return false
	}
	answer, err := base64.StdEncoding.DecodeString(response.Response)
	if err != nil {
		return false
	}
	mac := hmac.New(sha256.New, keyMaterial(key))
	mac.Write(challenge)
	return hmac.Equal(answer, mac.Sum(nil))
}
