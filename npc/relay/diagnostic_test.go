package relay

import (
	"bufio"
	"bytes"
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"net"
	"strings"
	"testing"
)

func inMemoryReader(data []byte) *Client {
	return &Client{cfg: DefaultConfig(), ws: &wsConn{conn: &fakeNetConn{}, br: bufio.NewReader(bytes.NewReader(data))}}
}

func TestReadDiagnosticDistinguishesEOF(t *testing.T) {
	for _, tc := range []struct {
		name    string
		wire    []byte
		want    error
		message string
	}{
		{"transport", nil, io.EOF, "未收到 WebSocket 关闭通知"},
		{"short WebSocket header", []byte{0x82}, io.ErrUnexpectedEOF, "数据未读完整"},
		{"empty relay frame", []byte{0x82, 0}, errRelayFrame, "中继数据帧格式无效"},
		{"short relay frame", []byte{0x82, 1, 0}, errRelayFrame, "中继数据帧格式无效"},
	} {
		t.Run(tc.name, func(t *testing.T) {
			_, err := inMemoryReader(tc.wire).Read()
			if !errors.Is(err, tc.want) || !strings.Contains(Diagnostic(err), tc.message) {
				t.Fatalf("unexpected diagnostic: %v", err)
			}
		})
	}
}

func TestCloseDiagnostic(t *testing.T) {
	for code, desc := range map[uint16]string{
		1000: "正常关闭", 1001: "离开", 1011: "内部错误", 1012: "服务重启",
		4000: "空闲超时", 4001: "拒绝认证", 4002: "协议错误", 4003: "撤销", 4555: "中继关闭连接",
	} {
		payload := binary.BigEndian.AppendUint16(nil, code)
		payload = append(payload, "PRIVATE\r\nfake log"...)
		err := closeError(payload)
		line := Diagnostic(err)
		if !errors.Is(err, ErrOffline) || !strings.Contains(line, fmt.Sprint(code)) ||
			!strings.Contains(line, desc) || strings.Contains(line, "PRIVATE") || strings.ContainsAny(line, "\r\n") {
			t.Errorf("code %d: %q", code, line)
		}
	}
	for _, payload := range [][]byte{{0}, {0, 0}, {3, 238}, {3, 232, 255}} {
		if err := closeError(payload); !errors.Is(err, errInvalidClose) || !errors.Is(err, ErrOffline) {
			t.Errorf("invalid close accepted: %v", err)
		}
	}
}

func TestHandshakeCloseDiagnostic(t *testing.T) {
	err := inMemoryReader([]byte{0x88, 2, 0x0f, 0xa3}).handshake()
	var closed *CloseError
	if !errors.Is(err, ErrHandshake) || !errors.As(err, &closed) || closed.Code != 4003 ||
		!strings.Contains(Diagnostic(err), "4003") {
		t.Fatalf("handshake lost close status: %v", err)
	}
}

func TestDiagnosticDoesNotEchoRawErrors(t *testing.T) {
	private := "PRIVATE.invalid:443/path\r\nfake log"
	if !strings.Contains(Diagnostic(upgradeFailure("503")), "HTTP 503") {
		t.Fatal("missing HTTP status")
	}
	for _, err := range []error{
		errors.New(private),
		upgradeFailure(private),
		&net.OpError{Op: "dial", Err: &net.DNSError{Name: private}},
		fmt.Errorf("%w: %s", errTLS, private),
		fmt.Errorf("%w: %s", ErrHandshake, private),
		fmt.Errorf("%w: %s", ErrVersion, private),
		fmt.Errorf("%w: %s", ErrDenied, private),
		fmt.Errorf("%w: %s", io.EOF, private),
	} {
		if line := Diagnostic(err); line == "" || strings.Contains(line, "PRIVATE") || strings.ContainsAny(line, "\r\n") {
			t.Fatalf("unsafe output: %q", line)
		}
	}
}
