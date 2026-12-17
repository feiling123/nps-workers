package relay

import (
	"bufio"
	"context"
	"crypto/rand"
	"crypto/sha1"
	"crypto/tls"
	"encoding/base64"
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"net"
	"strings"
	"sync"
	"time"
)

// 最小 RFC6455 WebSocket 实现：客户端发送一律掩码、服务器帧一律不掩码，
// 支持 7 位 / 16 位 / 64 位长度、分片数据消息、Ping 自动 Pong 与 Close。
// 仅实现明文 ws://（本机回环开发与测试用）；WSS/TLS 属后续里程碑。
const (
	wsGUID       = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
	wsMaxMessage = 1 << 20 // 单条消息上限 1MiB，对齐中转约束
	writeTimeout = 10 * time.Second
)

const (
	opContinuation byte = 0x0
	opText         byte = 0x1
	opBinary       byte = 0x2
	opClose        byte = 0x8
	opPing         byte = 0x9
	opPong         byte = 0xA
)

var errMaskedServerFrame = errors.New("服务器帧不得掩码")

// wsConn 是完成升级握手后的 WebSocket 连接。
type wsConn struct {
	conn net.Conn
	br   *bufio.Reader
	wmu  sync.Mutex // 串行化本端全部写（数据与控制帧）
}

// resolveAddress 按客户端 URL 契约解析拨号地址，返回主机端口、URL 路径
// 与是否 TLS：
//   - "wss://host[:port][/path/]"、"https://…"（≡wss）：TLS，无端口默认 443；
//   - "ws://host[:port][/path/]"、"http://…"（≡ws）：明文，无端口默认 80，
//     仅用于本机回环联调；
//   - 裸 host:port：明文原样、无路径（与旧版行为完全一致）。
//
// URL 路径容忍尾斜杠并去除（根路径视为空，空表示回落默认 /relay）；
// 携带 scheme 而主机为空视为非法。
func resolveAddress(address string) (hostPort, urlPath string, secure bool, err error) {
	for _, scheme := range []struct {
		prefix string
		port   string
		secure bool
	}{{"wss://", "443", true}, {"https://", "443", true}, {"ws://", "80", false}, {"http://", "80", false}} {
		if strings.HasPrefix(address, scheme.prefix) {
			rest := strings.TrimPrefix(address, scheme.prefix)
			if slash := strings.IndexByte(rest, '/'); slash >= 0 {
				urlPath = strings.TrimRight(rest[slash:], "/")
				rest = rest[:slash]
			}
			if rest == "" {
				return "", "", false, fmt.Errorf("地址缺少主机名: %q", address)
			}
			if _, _, splitErr := net.SplitHostPort(rest); splitErr != nil {
				host := rest
				// 已带方括号的 IPv6 先去括号，JoinHostPort 会重新深加。
				if strings.HasPrefix(host, "[") && strings.HasSuffix(host, "]") {
					host = host[1 : len(host)-1]
				}
				rest = net.JoinHostPort(host, scheme.port)
			}
			return rest, urlPath, scheme.secure, nil
		}
	}
	return address, "", false, nil
}

// relayRequestPath 合成升级请求路径。base path 取地址携带的 URL 路径，
// 未携带时为默认 "/relay"；调用方路径按默认前缀构造（如
// "/relay/<device_id>/<side>"），其开头的 "/relay" 被剥离后拼在 base
// 之后，最终路径即 base + "/<device_id>/<side>"（URL 带路径时为
// URL 路径 + 设备段，与 macOS 端同一拼接规则）。
func relayRequestPath(urlPath, path string) string {
	base := urlPath
	if base == "" {
		base = "/relay"
	}
	suffix := strings.TrimPrefix(path, "/relay")
	if suffix == "" {
		return base
	}
	if !strings.HasPrefix(suffix, "/") {
		suffix = "/" + suffix
	}
	return base + suffix
}

// tlsClient 用 crypto/tls.Client 包装并完成握手：ServerName 取主机名，
// 默认配置 MinVersion TLS1.2 且不跳过校验；注入配置未指定 ServerName
// 时补齐（生产入口 Dial 不传配置，始终严格校验）。
func tlsClient(ctx context.Context, conn net.Conn, hostPort string, conf *tls.Config) (net.Conn, error) {
	host, _, err := net.SplitHostPort(hostPort)
	if err != nil {
		host = hostPort
	}
	if conf == nil {
		conf = &tls.Config{ServerName: host, MinVersion: tls.VersionTLS12}
	} else if conf.ServerName == "" {
		conf = conf.Clone()
		conf.ServerName = host
	}
	secure := tls.Client(conn, conf)
	if err := secure.HandshakeContext(ctx); err != nil {
		conn.Close()
		return nil, fmt.Errorf("TLS 握手失败: %v", err)
	}
	return secure, nil
}

// wsDial 建立传输连接（wss/https 前缀走 TLS，tlsConf 供测试注入 RootCAs）
// 并完成 RFC6455 升级握手，校验 101 与 Accept；升级路径由 URL 路径与
// 调用方路径经 relayRequestPath 合成。
func wsDial(ctx context.Context, address, path string, tlsConf *tls.Config) (*wsConn, error) {
	hostPort, urlPath, secure, err := resolveAddress(address)
	if err != nil {
		return nil, err
	}
	dialer := net.Dialer{}
	conn, err := dialer.DialContext(ctx, "tcp", hostPort)
	if err != nil {
		return nil, fmt.Errorf("无法连接 %s: %v", hostPort, err)
	}
	if secure {
		conn, err = tlsClient(ctx, conn, hostPort, tlsConf)
		if err != nil {
			return nil, err
		}
	}
	w := &wsConn{conn: conn, br: bufio.NewReader(conn)}
	key := make([]byte, 16)
	if _, err := rand.Read(key); err != nil {
		conn.Close()
		return nil, err
	}
	encoded := base64.StdEncoding.EncodeToString(key)
	request := "GET " + relayRequestPath(urlPath, path) + " HTTP/1.1\r\n" +
		"Host: " + hostPort + "\r\n" +
		"Upgrade: websocket\r\n" +
		"Connection: Upgrade\r\n" +
		"Sec-WebSocket-Key: " + encoded + "\r\n" +
		"Sec-WebSocket-Version: 13\r\n\r\n"
	if err := w.writeRaw([]byte(request)); err != nil {
		conn.Close()
		return nil, err
	}
	code, headers, err := w.readResponse()
	if err != nil {
		conn.Close()
		return nil, err
	}
	if code != "101" {
		conn.Close()
		return nil, fmt.Errorf("升级失败：状态 %s", code)
	}
	if headers["sec-websocket-accept"] != wsAccept(encoded) {
		conn.Close()
		return nil, errors.New("升级失败：Sec-WebSocket-Accept 不匹配")
	}
	return w, nil
}

// wsAccept 计算 Sec-WebSocket-Accept。
func wsAccept(key string) string {
	digest := sha1.Sum([]byte(key + wsGUID))
	return base64.StdEncoding.EncodeToString(digest[:])
}

// writeRaw 直写原始字节（仅升级请求阶段使用）。
func (w *wsConn) writeRaw(p []byte) error {
	w.wmu.Lock()
	defer w.wmu.Unlock()
	if err := w.conn.SetWriteDeadline(time.Now().Add(writeTimeout)); err != nil {
		return err
	}
	_, err := w.conn.Write(p)
	return err
}

// readResponse 手工解析升级应答的状态行与头部（小写键名）。
func (w *wsConn) readResponse() (string, map[string]string, error) {
	line, err := w.br.ReadString('\n')
	if err != nil {
		return "", nil, err
	}
	fields := strings.Fields(strings.TrimSpace(line))
	if len(fields) < 2 {
		return "", nil, fmt.Errorf("状态行非法 %q", line)
	}
	code := fields[1]
	headers := make(map[string]string)
	for {
		line, err = w.br.ReadString('\n')
		if err != nil {
			return "", nil, err
		}
		line = strings.TrimRight(line, "\r\n")
		if line == "" {
			return code, headers, nil
		}
		name, value, ok := strings.Cut(line, ":")
		if !ok {
			return "", nil, fmt.Errorf("头部非法 %q", line)
		}
		headers[strings.ToLower(strings.TrimSpace(name))] = strings.TrimSpace(value)
	}
}

// writeMessage 发送一条掩码消息（数据或控制帧通用）。
func (w *wsConn) writeMessage(opcode byte, payload []byte) error {
	w.wmu.Lock()
	defer w.wmu.Unlock()
	if err := w.conn.SetWriteDeadline(time.Now().Add(writeTimeout)); err != nil {
		return err
	}
	return writeWSFrame(w.conn, true, opcode, true, payload)
}

// readMessage 阻塞读取一条完整数据消息：自动应答 Ping、忽略 Pong、
// 拒绝掩码的服务器帧、收到 Close 时返回 opClose。
func (w *wsConn) readMessage() (byte, []byte, error) {
	var first byte
	var message []byte
	for {
		fin, opcode, masked, payload, err := readWSFrame(w.br)
		if err != nil {
			return 0, nil, err
		}
		if masked {
			return 0, nil, errMaskedServerFrame
		}
		if isControl(opcode) {
			switch opcode {
			case opPing:
				if err := w.writeMessage(opPong, payload); err != nil {
					return 0, nil, err
				}
				continue
			case opPong:
				continue
			case opClose:
				return opClose, payload, nil
			default:
				return 0, nil, fmt.Errorf("未知控制 opcode 0x%x", opcode)
			}
		}
		if first == 0 {
			if opcode == opContinuation {
				return 0, nil, errors.New("意外的续帧")
			}
			first = opcode
		} else if opcode != opContinuation {
			return 0, nil, errors.New("数据帧交错")
		}
		message = append(message, payload...)
		if fin {
			return first, message, nil
		}
	}
}

func (w *wsConn) setReadDeadline(at time.Time) error {
	return w.conn.SetReadDeadline(at)
}

// close 尽力发送 Close 帧后关闭底层连接。
func (w *wsConn) close() error {
	w.wmu.Lock()
	w.conn.SetWriteDeadline(time.Now().Add(writeTimeout))
	writeWSFrame(w.conn, true, opClose, true, []byte{0x03, 0xE8}) // 状态码 1000
	w.wmu.Unlock()
	return w.conn.Close()
}

func isControl(opcode byte) bool { return opcode&0x8 != 0 }

// writeWSFrame 编码并整块写出一帧；masked 时生成随机掩码并加解密。
func writeWSFrame(w io.Writer, fin bool, opcode byte, masked bool, payload []byte) error {
	var maskKey [4]byte
	if masked {
		if _, err := rand.Read(maskKey[:]); err != nil {
			return err
		}
	}
	buf := make([]byte, 0, 14+len(payload))
	first := opcode & 0x0f
	if fin {
		first |= 0x80
	}
	buf = append(buf, first)
	flag := byte(0)
	if masked {
		flag = 0x80
	}
	switch n := len(payload); {
	case n <= 125:
		buf = append(buf, flag|byte(n))
	case n <= 0xFFFF:
		buf = append(buf, flag|126)
		var ext [2]byte
		binary.BigEndian.PutUint16(ext[:], uint16(n))
		buf = append(buf, ext[:]...)
	default:
		buf = append(buf, flag|127)
		var ext [8]byte
		binary.BigEndian.PutUint64(ext[:], uint64(n))
		buf = append(buf, ext[:]...)
	}
	if masked {
		buf = append(buf, maskKey[:]...)
		body := make([]byte, len(payload))
		for i := range payload {
			body[i] = payload[i] ^ maskKey[i%4]
		}
		payload = body
	}
	buf = append(buf, payload...)
	_, err := w.Write(buf)
	return err
}

// readWSFrame 读取并解出一帧：校验 RSV 为零、长度上限与控制帧约束
// （控制帧必须 FIN 且 ≤125 字节），masked 时就地解掩码。
func readWSFrame(r io.Reader) (fin bool, opcode byte, masked bool, payload []byte, err error) {
	var head [2]byte
	if _, err = io.ReadFull(r, head[:2]); err != nil {
		return
	}
	fin = head[0]&0x80 != 0
	if head[0]&0x70 != 0 {
		err = errors.New("RSV 位非零")
		return
	}
	opcode = head[0] & 0x0f
	masked = head[1]&0x80 != 0
	length := uint64(head[1] & 0x7f)
	switch length {
	case 126:
		var ext [2]byte
		if _, err = io.ReadFull(r, ext[:]); err != nil {
			return
		}
		length = uint64(binary.BigEndian.Uint16(ext[:]))
	case 127:
		var ext [8]byte
		if _, err = io.ReadFull(r, ext[:]); err != nil {
			return
		}
		length = binary.BigEndian.Uint64(ext[:])
		if length&(1<<63) != 0 {
			err = errors.New("长度高位非零")
			return
		}
	}
	if length > wsMaxMessage {
		err = fmt.Errorf("消息 %d 字节超过上限 %d", length, wsMaxMessage)
		return
	}
	if isControl(opcode) && (!fin || length > 125) {
		err = errors.New("控制帧必须完整且不超过 125 字节")
		return
	}
	var maskKey [4]byte
	if masked {
		if _, err = io.ReadFull(r, maskKey[:]); err != nil {
			return
		}
	}
	payload = make([]byte, length)
	if _, err = io.ReadFull(r, payload); err != nil {
		payload = nil
		return
	}
	if masked {
		for i := range payload {
			payload[i] ^= maskKey[i%4]
		}
	}
	return
}
