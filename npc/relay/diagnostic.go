package relay

import (
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"net"
	"strconv"
	"unicode/utf8"
)

type upgradeStatus int

func (s upgradeStatus) Error() string {
	return fmt.Sprintf("WebSocket 升级失败（HTTP %d）", int(s))
}

func upgradeFailure(code string) error {
	if status, err := strconv.Atoi(code); err == nil && len(code) == 3 && status >= 100 && status <= 599 {
		return upgradeStatus(status)
	}
	return errUpgrade
}

var (
	// ErrIdle 表示本机等待入站消息超时，不代表收到中继的关闭通知。
	ErrIdle         = fmt.Errorf("%w: 等待中继消息超时", ErrOffline)
	errInvalidClose = fmt.Errorf("%w: WebSocket 关闭帧无效", ErrOffline)
	errRelayFrame   = errors.New("中继数据帧格式无效")
	errTLS          = errors.New("TLS 握手失败")
	errUpgrade      = errors.New("WebSocket 升级失败")
)

// CloseError 只保留服务端关闭码，不持有不可信的原因文本。零表示未提供。
type CloseError struct{ Code uint16 }

func (e *CloseError) Unwrap() error { return ErrOffline }

func (e *CloseError) Error() string {
	if e.Code == 0 {
		return "中继关闭连接（未提供关闭码）"
	}
	reason := "中继关闭连接"
	switch e.Code {
	case 1000:
		reason = "中继正常关闭连接"
	case 1001:
		reason = "中继离开"
	case 1002, 4002:
		reason = "中继报告协议错误"
	case 1011:
		reason = "中继内部错误"
	case 1012:
		reason = "中继报告服务重启"
	case 4000:
		reason = "中继判定连接空闲超时"
	case 4001:
		reason = "中继拒绝认证"
	case 4003:
		reason = "设备授权已撤销或密钥已轮换"
	}
	return fmt.Sprintf("%s（WebSocket %d）", reason, e.Code)
}

func closeError(payload []byte) error {
	if len(payload) == 0 {
		return &CloseError{}
	}
	if len(payload) < 2 || !utf8.Valid(payload[2:]) {
		return errInvalidClose
	}
	code := binary.BigEndian.Uint16(payload)
	if code < 1000 || code == 1004 || code == 1005 || code == 1006 || code == 1015 || code >= 5000 {
		return errInvalidClose
	}
	return &CloseError{Code: code}
}

// Diagnostic 为终端生成单行提示。底层错误可含主机、路径、响应头或对端文本，
// 仅输出本地固定文案和已解析的关闭码。
func Diagnostic(err error) string {
	var closed *CloseError
	var status upgradeStatus
	var dns *net.DNSError
	var op *net.OpError
	switch {
	case errors.As(err, &closed):
		return closed.Error()
	case errors.Is(err, errInvalidClose):
		return "WebSocket 关闭帧无效"
	case errors.Is(err, ErrVersion):
		return "中继协议版本不兼容"
	case errors.Is(err, ErrDenied):
		return "中继拒绝认证，请检查设备授权和密钥"
	case errors.Is(err, ErrIdle):
		return "等待中继消息超时"
	case errors.Is(err, errRelayFrame):
		return errRelayFrame.Error()
	case errors.Is(err, errTLS):
		return errTLS.Error()
	case errors.As(err, &status):
		return status.Error()
	case errors.Is(err, errUpgrade):
		return errUpgrade.Error()
	case errors.Is(err, io.ErrUnexpectedEOF):
		return "数据未读完整，连接已中断（unexpected EOF）"
	case errors.Is(err, io.EOF):
		return "连接已中断（EOF），未收到 WebSocket 关闭通知"
	case isTimeout(err):
		return "网络操作超时"
	case errors.As(err, &dns):
		return "中继域名解析失败"
	case errors.As(err, &op):
		return "网络连接异常"
	case errors.Is(err, ErrHandshake):
		return "中继握手失败"
	case errors.Is(err, ErrOffline):
		return "中继连接已关闭"
	default:
		return "中继通信异常"
	}
}
