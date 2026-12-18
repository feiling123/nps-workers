package relay

import (
	"crypto/hmac"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
)

// 握手采用 JSON 文本消息（对齐 cloud/relay/room.mjs）。BUG-04 严格兼容
// 条件：challenge、response、welcome 三步的 JSON 都必须带字符串
// protocol 且等于 "nps/2"，缺失、错误或旧版本一律拒绝、不降级；denied
// 允许不带 protocol。升级成功后服务器先发
// {"type":"challenge","protocol":"nps/2","challenge":"<base64 32 字节挑战>"}；
// 客户端回 {"type":"response","protocol":"nps/2","response":"<base64
// HMAC-SHA256(密钥材料, 挑战)>"}，密钥材料为 SHA256(设备密钥) 全部 32
// 字节（注册指纹）；服务器回 {"type":"welcome","protocol":"nps/2"} 通过
// 或 {"type":"denied"} 拒绝。握手完成后链路上仅允许二进制 relay-v1 帧。
// device_id（SHA256 前 32 位小写十六进制）不在应答中传输，由连接路径
// 标识。
const challengeSize = 32

// handshakeProtocol 是握手三步消息必须携带的兼容版本（BUG-04）。
const handshakeProtocol = "nps/2"

// 诊断只使用固定文案，不回显远端的 protocol 或 reason。
var (
	ErrVersion = errors.New("协议版本不兼容")
	ErrDenied  = errors.New("服务器拒绝连接")
)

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
	Protocol  string `json:"protocol"`
	Challenge string `json:"challenge"`
}

// responseMessage 是客户端的应答。
type responseMessage struct {
	Type     string `json:"type"`
	Protocol string `json:"protocol"`
	Response string `json:"response"`
}

// verdictMessage 是服务器的裁决，welcome 附带 role 字段（客户端忽略）；
// denied 不要求 protocol，reason 只与固定标记 incompatible 比对，
// 任何远端 reason 文本都不参与输出。
type verdictMessage struct {
	Type     string          `json:"type"`
	Protocol string          `json:"protocol"`
	Role     string          `json:"role"`
	Reason   json.RawMessage `json:"reason,omitempty"`
}

// parseChallenge 解析并校验挑战消息：type 为 challenge、protocol 为
// handshakeProtocol（缺失或错误即版本不兼容），base64 标准带填充解码后
// 恰为 32 字节。
func parseChallenge(text []byte) ([]byte, error) {
	var message challengeMessage
	if err := json.Unmarshal(text, &message); err != nil || message.Type != "challenge" {
		return nil, fmt.Errorf("挑战格式非法")
	}
	if message.Protocol != handshakeProtocol {
		return nil, fmt.Errorf("挑战：%w", ErrVersion)
	}
	challenge, err := base64.StdEncoding.DecodeString(message.Challenge)
	if err != nil || len(challenge) != challengeSize {
		return nil, fmt.Errorf("挑战格式非法")
	}
	return challenge, nil
}

// handshakeResponse 构造 JSON 文本应答（结构固定，marshal 不会失败），
// 应答携带 protocol "nps/2"。
func handshakeResponse(key, challenge []byte) []byte {
	mac := hmac.New(sha256.New, keyMaterial(key))
	mac.Write(challenge)
	response, _ := json.Marshal(responseMessage{
		Type:     "response",
		Protocol: handshakeProtocol,
		Response: base64.StdEncoding.EncodeToString(mac.Sum(nil)),
	})
	return response
}

// parseVerdict 解析握手裁决：welcome 通过（protocol 必须为
// handshakeProtocol），denied 拒绝（允许不带 protocol；reason 为固定
// 标记 incompatible 时返回 ErrVersion，其余返回 false,nil），其余非法。
func parseVerdict(text []byte) (bool, error) {
	var message verdictMessage
	if err := json.Unmarshal(text, &message); err != nil {
		return false, fmt.Errorf("握手结果格式非法")
	}
	switch message.Type {
	case "welcome":
		if message.Protocol != handshakeProtocol {
			return false, fmt.Errorf("裁决：%w", ErrVersion)
		}
		return true, nil
	case "denied":
		// 只识别已知的拒绝标记，忽略其他类型的扩展字段。
		var reason string
		if json.Unmarshal(message.Reason, &reason) == nil && reason == "incompatible" {
			return false, ErrVersion
		}
		return false, nil
	}
	return false, fmt.Errorf("握手结果格式非法")
}

// verifyResponse 供测试服务器核对 JSON 应答：protocol 必须为
// handshakeProtocol（对齐 worker 对版本不符 response 的拒绝），
// HMAC 键为 SHA256(密钥)，常数时间比较（对齐 room.mjs 的
// constantTimeEqual）。
func verifyResponse(key, challenge, message []byte) bool {
	var response responseMessage
	if err := json.Unmarshal(message, &response); err != nil || response.Type != "response" {
		return false
	}
	if response.Protocol != handshakeProtocol {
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
