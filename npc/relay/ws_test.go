package relay

import (
	"bufio"
	"bytes"
	"context"
	"errors"
	"io"
	"net"
	"strings"
	"testing"
	"time"
)

// TestWSFrameRoundTrip 覆盖三种长度路径与掩码开关。
func TestWSFrameRoundTrip(t *testing.T) {
	for _, size := range []int{0, 1, 125, 126, 65535, 65536, wsMaxMessage} {
		payload := bytes.Repeat([]byte{byte(size)}, size)
		for _, masked := range []bool{true, false} {
			var buf bytes.Buffer
			if err := writeWSFrame(&buf, true, opBinary, masked, payload); err != nil {
				t.Fatalf("size %d masked %v: %v", size, masked, err)
			}
			fin, opcode, gotMask, got, err := readWSFrame(bufio.NewReader(&buf))
			if err != nil || !fin || opcode != opBinary || gotMask != masked || !bytes.Equal(got, payload) {
				t.Fatalf("size %d masked %v round trip 失败: %v", size, masked, err)
			}
		}
	}
}

// TestWSFrameExactBytes 小帧字节形态：FIN+opcode、长度与掩码位。
func TestWSFrameExactBytes(t *testing.T) {
	var buf bytes.Buffer
	if err := writeWSFrame(&buf, true, opText, false, []byte("hi")); err != nil {
		t.Fatal(err)
	}
	if !bytes.Equal(buf.Bytes(), []byte{0x81, 0x02, 'h', 'i'}) {
		t.Fatalf("未掩码小帧字节不符: % x", buf.Bytes())
	}
	buf.Reset()
	if err := writeWSFrame(&buf, false, opBinary, true, nil); err != nil {
		t.Fatal(err)
	}
	if buf.Bytes()[0] != 0x02 || buf.Bytes()[1] != 0x80 || buf.Len() != 6 {
		t.Fatalf("未 FIN 掩码空帧形态不符: % x", buf.Bytes())
	}
	_, _, masked, payload, err := readWSFrame(bufio.NewReader(&buf))
	if err != nil || !masked || len(payload) != 0 {
		t.Fatalf("掩码空帧应可读回: %v", err)
	}
}

// TestReadWSFrameMalformed RSV 非零、控制帧超长/分片、长度超上限、截断。
func TestReadWSFrameMalformed(t *testing.T) {
	cases := map[string][]byte{
		"RSV 位非零":    {0x92, 0x00},
		"控制帧超长":      {0x89, 0x7E, 0x00, 0x80},
		"控制帧分片":      {0x09, 0x01, 0x41},
		"长度超上限":      {0x82, 0x7F, 0, 0, 0, 0, 0, 0x10, 0, 0},
		"截断帧头":       {0x82},
		"截断扩展长度":     {0x82, 0x7E, 0x01},
		"截断 payload": {0x82, 0x05, 'a', 'b'},
		"截断掩码":       {0x82, 0x81, 0x01, 0x02},
	}
	for name, raw := range cases {
		if _, _, _, _, err := readWSFrame(bytes.NewReader(raw)); err == nil {
			t.Fatalf("%s 应报错", name)
		}
	}
}

// TestReadWSFrameUnmask 掩码应就地解除。
func TestReadWSFrameUnmask(t *testing.T) {
	raw := []byte{0x82, 0x83, 0x01, 0x02, 0x03, 0x04, 'a' ^ 0x01, 'b' ^ 0x02, 'c' ^ 0x03}
	_, _, masked, payload, err := readWSFrame(bytes.NewReader(raw))
	if err != nil || !masked || string(payload) != "abc" {
		t.Fatalf("解掩码失败: %v %q", err, payload)
	}
}

// TestWSReadMessageRejectsMaskedServerFrame 服务器帧不得掩码。
func TestWSReadMessageRejectsMaskedServerFrame(t *testing.T) {
	var buf bytes.Buffer
	writeWSFrame(&buf, true, opBinary, true, []byte("sneaky"))
	w := &wsConn{conn: &fakeNetConn{}, br: bufio.NewReader(&buf)}
	if _, _, err := w.readMessage(); !errors.Is(err, errMaskedServerFrame) {
		t.Fatalf("应拒绝掩码服务器帧: %v", err)
	}
}

// TestWSReadMessageFragmentation 数据消息分片重组。
func TestWSReadMessageFragmentation(t *testing.T) {
	var buf bytes.Buffer
	writeWSFrame(&buf, false, opText, false, []byte("he"))
	writeWSFrame(&buf, false, opContinuation, false, []byte("ll"))
	writeWSFrame(&buf, true, opContinuation, false, []byte("o"))
	w := &wsConn{conn: &fakeNetConn{}, br: bufio.NewReader(&buf)}
	opcode, message, err := w.readMessage()
	if err != nil || opcode != opText || string(message) != "hello" {
		t.Fatalf("分片重组失败: %v %q", err, message)
	}
}

// TestWSReadMessageUnexpectedContinuation 无起始帧的续帧应报错。
func TestWSReadMessageUnexpectedContinuation(t *testing.T) {
	var buf bytes.Buffer
	writeWSFrame(&buf, true, opContinuation, false, []byte("x"))
	w := &wsConn{conn: &fakeNetConn{}, br: bufio.NewReader(&buf)}
	if _, _, err := w.readMessage(); err == nil || !strings.Contains(err.Error(), "续帧") {
		t.Fatalf("孤立续帧应报错: %v", err)
	}
}

// TestWSDialRejectsNon101 升级应答非 101 时失败。
func TestWSDialRejectsNon101(t *testing.T) {
	address := cannedListener(t, "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\n\r\n")
	if _, err := wsDial(context.Background(), address, "/relay", nil); err == nil || !strings.Contains(err.Error(), "升级失败") {
		t.Fatalf("非 101 应报升级失败: %v", err)
	}
}

// TestWSDialRejectsBadAccept Sec-WebSocket-Accept 不匹配时失败。
func TestWSDialRejectsBadAccept(t *testing.T) {
	address := cannedListener(t, "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: QUJD\r\n\r\n")
	if _, err := wsDial(context.Background(), address, "/relay", nil); err == nil || !strings.Contains(err.Error(), "Accept") {
		t.Fatalf("错误 Accept 应报错: %v", err)
	}
}

// cannedListener 起一个回环监听，写入固定应答后保持连接至测试结束。
func cannedListener(t *testing.T, response string) string {
	t.Helper()
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { listener.Close() })
	go func() {
		conn, err := listener.Accept()
		if err != nil {
			return
		}
		defer conn.Close()
		if _, err := conn.Write([]byte(response)); err != nil {
			return
		}
		conn.SetReadDeadline(time.Now().Add(5 * time.Second))
		io.CopyN(io.Discard, conn, 1<<20)
	}()
	return listener.Addr().String()
}

// fakeNetConn 提供可丢弃的 net.Conn，供纯内存 wsConn 测试。
type fakeNetConn struct{}

func (c *fakeNetConn) Read(b []byte) (int, error)       { return 0, io.EOF }
func (c *fakeNetConn) Write(b []byte) (int, error)      { return len(b), nil }
func (c *fakeNetConn) Close() error                     { return nil }
func (c *fakeNetConn) LocalAddr() net.Addr              { return nil }
func (c *fakeNetConn) RemoteAddr() net.Addr             { return nil }
func (c *fakeNetConn) SetDeadline(time.Time) error      { return nil }
func (c *fakeNetConn) SetReadDeadline(time.Time) error  { return nil }
func (c *fakeNetConn) SetWriteDeadline(time.Time) error { return nil }
