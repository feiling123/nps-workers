package relay

import (
	"bufio"
	"bytes"
	"context"
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"errors"
	"net"
	"net/http"
	"strings"
	"sync"
	"testing"
	"time"
)

// testServer 是测试内实现的回环 WebSocket 中继服务器：完成升级握手、
// HMAC 挑战应答核对，并转发收到的 relay 帧。全程仅本机回环。
type testServer struct {
	t        *testing.T
	key      []byte
	listener net.Listener
	conn     net.Conn
	br       *bufio.Reader
	mu       sync.Mutex
	frames   chan Frame
	pongs    chan []byte
	path     string // 期望的升级请求路径（默认 /relay）
	// 握手消息携带的 protocol 值（默认 handshakeProtocol；空串省略字段，
	// 用于 BUG-04 缺版本或错版本场景）。
	challengeProtocol string
	welcomeProtocol   string
}

func startRelayServer(t *testing.T, key []byte) *testServer {
	t.Helper()
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	return newRelayServer(t, key, listener)
}

// startRelayServerAt 在回环启动期望指定升级路径的测试中继（自定义
// RELAY_PATH 场景）。
func startRelayServerAt(t *testing.T, key []byte, path string) *testServer {
	t.Helper()
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	return newRelayServerAt(t, key, listener, path)
}

// newRelayServer 在给定监听器（可为 tls.NewListener 包装）上启动
// 测试中继服务器，逻辑与明文版完全一致（期望路径 /relay）。
func newRelayServer(t *testing.T, key []byte, listener net.Listener) *testServer {
	t.Helper()
	return newRelayServerAt(t, key, listener, "/relay")
}

// startRelayServerVersion 在回环启动指定握手协议版本的中继（BUG-04：
// 空串表示省略 protocol 字段，模拟缺版本或错版本端）。
func startRelayServerVersion(t *testing.T, key []byte, challengeProtocol, welcomeProtocol string) *testServer {
	t.Helper()
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	return newRelayServerVersion(t, key, listener, "/relay", challengeProtocol, welcomeProtocol)
}

// newRelayServerAt 在给定监听器上启动期望指定升级路径的测试中继；
// 握手协议版本取默认 handshakeProtocol。
func newRelayServerAt(t *testing.T, key []byte, listener net.Listener, path string) *testServer {
	t.Helper()
	return newRelayServerVersion(t, key, listener, path, handshakeProtocol, handshakeProtocol)
}

// newRelayServerVersion 与 newRelayServerAt 相同，但可指定 challenge 与
// welcome 携带的 protocol 值（空串省略字段）。
func newRelayServerVersion(t *testing.T, key []byte, listener net.Listener, path, challengeProtocol, welcomeProtocol string) *testServer {
	t.Helper()
	server := &testServer{
		t:                 t,
		key:               key,
		listener:          listener,
		frames:            make(chan Frame, 256),
		pongs:             make(chan []byte, 8),
		path:              path,
		challengeProtocol: challengeProtocol,
		welcomeProtocol:   welcomeProtocol,
	}
	t.Cleanup(func() {
		listener.Close()
		if server.conn != nil {
			server.conn.Close()
		}
	})
	go server.accept()
	return server
}

func (s *testServer) address() string { return s.listener.Addr().String() }

func (s *testServer) accept() {
	conn, err := s.listener.Accept()
	if err != nil {
		return
	}
	s.conn = conn
	s.br = bufio.NewReader(conn)
	s.serve()
}

func (s *testServer) serve() {
	// 1. 校验升级请求（客户端可能在 TLS 校验失败后直接断开，读失败即退出）。
	request, err := http.ReadRequest(s.br)
	if err != nil {
		return
	}
	if request.Method != http.MethodGet || request.URL.Path != s.path {
		s.t.Errorf("升级请求应为 GET %s，得到 %s %s", s.path, request.Method, request.URL.Path)
	}
	if !strings.EqualFold(request.Header.Get("Upgrade"), "websocket") ||
		!strings.Contains(strings.ToLower(request.Header.Get("Connection")), "upgrade") ||
		request.Header.Get("Sec-WebSocket-Key") == "" ||
		request.Header.Get("Sec-WebSocket-Version") != "13" {
		s.t.Errorf("升级请求头部不符: %v", request.Header)
	}
	// 2. 应答 101。
	response := "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: " +
		wsAccept(request.Header.Get("Sec-WebSocket-Key")) + "\r\n\r\n"
	if err := s.writeRaw([]byte(response)); err != nil {
		s.t.Errorf("写升级应答失败: %v", err)
		return
	}
	// 3. JSON 文本挑战应答（对齐 cloud/relay/room.mjs）。
	nonce := make([]byte, challengeSize)
	if _, err := rand.Read(nonce); err != nil {
		s.t.Errorf("生成挑战失败: %v", err)
		return
	}
	challenge := map[string]string{
		"type":      "challenge",
		"challenge": base64.StdEncoding.EncodeToString(nonce),
	}
	if s.challengeProtocol != "" {
		challenge["protocol"] = s.challengeProtocol
	}
	challengeJSON, _ := json.Marshal(challenge)
	if err := s.writeFrame(true, opText, false, challengeJSON); err != nil {
		s.t.Errorf("发送挑战失败: %v", err)
		return
	}
	_, opcode, masked, answer, err := readWSFrame(s.br)
	if err != nil || !masked || opcode != opText || !verifyResponse(s.key, nonce, answer) {
		s.writeFrame(true, opText, false, []byte(`{"type":"denied"}`))
		s.conn.Close()
		return
	}
	welcome := map[string]string{"type": "welcome", "role": "npc"}
	if s.welcomeProtocol != "" {
		welcome["protocol"] = s.welcomeProtocol
	}
	welcomeJSON, _ := json.Marshal(welcome)
	if err := s.writeFrame(true, opText, false, welcomeJSON); err != nil {
		s.t.Errorf("发送握手结果失败: %v", err)
		return
	}
	// 4. 转发循环。
	for {
		_, opcode, masked, payload, err := readWSFrame(s.br)
		if err != nil {
			return
		}
		if !masked {
			s.t.Errorf("客户端帧必须掩码")
			return
		}
		switch opcode {
		case opBinary:
			frame, err := ReadFrame(bytes.NewReader(payload))
			if err != nil {
				s.t.Errorf("非法 relay 帧: %v", err)
				return
			}
			select {
			case s.frames <- frame:
			default:
				s.t.Error("帧通道溢出")
			}
		case opText:
			s.t.Errorf("握手后不应出现文本帧")
			return
		case opPong:
			select {
			case s.pongs <- payload:
			default:
			}
		case opClose:
			s.writeFrame(true, opClose, false, nil)
			s.conn.Close()
			return
		}
	}
}

func (s *testServer) writeRaw(p []byte) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	_, err := s.conn.Write(p)
	return err
}

func (s *testServer) writeFrame(fin bool, opcode byte, masked bool, payload []byte) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	return writeWSFrame(s.conn, fin, opcode, masked, payload)
}

// send 向客户端发送一个 relay 帧。
func (s *testServer) send(frame Frame) error {
	encoded, err := frame.Marshal()
	if err != nil {
		return err
	}
	return s.writeFrame(true, opBinary, false, encoded)
}

// nextFrame 等待指定 flags 的帧，跳过心跳等无关帧。
func (s *testServer) nextFrame(t *testing.T, timeout time.Duration, flags uint8) Frame {
	t.Helper()
	deadline := time.After(timeout)
	for {
		select {
		case frame := <-s.frames:
			if frame.Flags == flags {
				return frame
			}
		case <-deadline:
			t.Fatalf("等待 flags 0x%02x 帧超时", flags)
		}
	}
}

// readEvent 在超时内读取一次客户端事件（含错误）。
func readEvent(t *testing.T, client *Client, timeout time.Duration) (Event, error) {
	t.Helper()
	type outcome struct {
		event Event
		err   error
	}
	channel := make(chan outcome, 1)
	go func() {
		event, err := client.Read()
		channel <- outcome{event, err}
	}()
	select {
	case got := <-channel:
		return got.event, got.err
	case <-time.After(timeout):
		t.Fatal("客户端读取事件超时")
		return Event{}, nil
	}
}

// expectEvent 等待指定类型的事件，跳过心跳。
func expectEvent(t *testing.T, client *Client, timeout time.Duration, kinds ...EventKind) Event {
	t.Helper()
	deadline := time.Now().Add(timeout)
	for {
		event, err := readEvent(t, client, time.Until(deadline))
		if err != nil {
			t.Fatalf("读取事件出错: %v", err)
		}
		for _, kind := range kinds {
			if event.Kind == kind {
				return event
			}
		}
	}
}

// TestClientStreamsOverLoopback 完整流生命周期：本端 OPEN → 对端 ACK →
// 双向 DATA → CLOSE；对端 OPEN 自动回 ACK。
func TestClientStreamsOverLoopback(t *testing.T) {
	key := []byte("loopback-device-key")
	server := startRelayServer(t, key)
	client, err := Dial(context.Background(), server.address(), "", key,
		Config{Heartbeat: 40 * time.Millisecond, IdleTimeout: 2 * time.Second})
	if err != nil {
		t.Fatalf("Dial: %v", err)
	}
	defer client.Close()
	if client.DeviceID() != DeviceID(key) {
		t.Fatal("DeviceID 不符")
	}

	id, err := client.Open()
	if err != nil {
		t.Fatal(err)
	}
	if state, ok := client.State(id); !ok || state != StreamOpening {
		t.Fatalf("新流应 opening: %v %v", state, ok)
	}
	if open := server.nextFrame(t, 500*time.Millisecond, FlagOpen); open.StreamID != id {
		t.Fatalf("服务器应收到 OPEN: %+v", open)
	}

	server.send(Frame{StreamID: id, Flags: FlagAck})
	if event := expectEvent(t, client, 500*time.Millisecond, EventAck); event.StreamID != id {
		t.Fatalf("应收到 ACK: %+v", event)
	}
	if state, _ := client.State(id); state != StreamActive {
		t.Fatalf("确认后应 active: %v", state)
	}

	if err := client.Send(id, []byte("hello relay")); err != nil {
		t.Fatal(err)
	}
	if data := server.nextFrame(t, 500*time.Millisecond, FlagData); data.StreamID != id || string(data.Payload) != "hello relay" {
		t.Fatalf("服务器应收到 DATA: %+v", data)
	}

	server.send(Frame{StreamID: id, Flags: FlagData, Payload: []byte("server says")})
	event := expectEvent(t, client, 500*time.Millisecond, EventData)
	if event.StreamID != id || string(event.Data) != "server says" {
		t.Fatalf("客户端应收到 DATA: %+v", event)
	}

	server.send(Frame{StreamID: id, Flags: FlagClose})
	expectEvent(t, client, 500*time.Millisecond, EventClose)
	if state, _ := client.State(id); state != StreamClosed {
		t.Fatalf("关闭后应 closed: %v", state)
	}

	server.send(Frame{StreamID: 77, Flags: FlagOpen, Payload: []byte("10.0.0.9:80")})
	if event := expectEvent(t, client, 500*time.Millisecond, EventOpen); event.StreamID != 77 {
		t.Fatalf("对端 OPEN 应成为事件: %+v", event)
	}
	if state, _ := client.State(77); state != StreamActive {
		t.Fatalf("对端流应 active: %v", state)
	}
	if ack := server.nextFrame(t, 500*time.Millisecond, FlagAck); ack.StreamID != 77 {
		t.Fatalf("客户端应自动回 ACK: %+v", ack)
	}
}

// TestClientSplitData 超过 MaxPayload 的发送自动分帧（分帧边界）。
func TestClientSplitData(t *testing.T) {
	key := []byte("split-key")
	server := startRelayServer(t, key)
	client, err := Dial(context.Background(), server.address(), "", key,
		Config{Heartbeat: 40 * time.Millisecond, IdleTimeout: 2 * time.Second})
	if err != nil {
		t.Fatal(err)
	}
	defer client.Close()
	id, _ := client.Open()
	server.nextFrame(t, 500*time.Millisecond, FlagOpen)
	server.send(Frame{StreamID: id, Flags: FlagAck})
	expectEvent(t, client, 500*time.Millisecond, EventAck)

	data := make([]byte, MaxPayload+34465)
	for i := range data {
		data[i] = byte(i % 251)
	}
	if err := client.Send(id, data); err != nil {
		t.Fatal(err)
	}
	first := server.nextFrame(t, 500*time.Millisecond, FlagData)
	second := server.nextFrame(t, 500*time.Millisecond, FlagData)
	if first.StreamID != id || second.StreamID != id ||
		len(first.Payload) != MaxPayload || len(second.Payload) != 34465 ||
		!bytes.Equal(append(append([]byte{}, first.Payload...), second.Payload...), data) {
		t.Fatalf("分帧不符: %d + %d", len(first.Payload), len(second.Payload))
	}
}

// TestClientMaxFrameOverWire 65535 字节边界帧经真实回环收发。
func TestClientMaxFrameOverWire(t *testing.T) {
	key := []byte("boundary-key")
	server := startRelayServer(t, key)
	client, err := Dial(context.Background(), server.address(), "", key,
		Config{Heartbeat: 40 * time.Millisecond, IdleTimeout: 2 * time.Second})
	if err != nil {
		t.Fatal(err)
	}
	defer client.Close()
	id, _ := client.Open()
	server.nextFrame(t, 500*time.Millisecond, FlagOpen)
	server.send(Frame{StreamID: id, Flags: FlagAck})
	expectEvent(t, client, 500*time.Millisecond, EventAck)

	payload := bytes.Repeat([]byte{0x5A}, MaxPayload)
	server.send(Frame{StreamID: id, Flags: FlagData, Payload: payload})
	event := expectEvent(t, client, 2*time.Second, EventData)
	if len(event.Data) != MaxPayload || !bytes.Equal(event.Data, payload) {
		t.Fatalf("大帧接收不符: %d", len(event.Data))
	}
	if err := client.Send(id, payload); err != nil {
		t.Fatal(err)
	}
	if data := server.nextFrame(t, 2*time.Second, FlagData); !bytes.Equal(data.Payload, payload) {
		t.Fatalf("大帧发送不符: %d", len(data.Payload))
	}
}

// TestClientHeartbeat 固定周期发送心跳帧（streamID 0）。
func TestClientHeartbeat(t *testing.T) {
	key := []byte("heartbeat-key")
	server := startRelayServer(t, key)
	client, err := Dial(context.Background(), server.address(), "", key,
		Config{Heartbeat: 25 * time.Millisecond, IdleTimeout: 3 * time.Second})
	if err != nil {
		t.Fatal(err)
	}
	defer client.Close()
	for i := 0; i < 3; i++ {
		beat := server.nextFrame(t, time.Second, FlagHeartbeat)
		if beat.StreamID != 0 || len(beat.Payload) != 0 {
			t.Fatalf("心跳帧应 streamID 0 且空: %+v", beat)
		}
	}
}

// TestClientIdleTimeout 断流：服务器静默，IdleTimeout 内无入站即判离线，
// 报 ErrIdle 且兼容旧哨兵 ErrOffline。
func TestClientIdleTimeout(t *testing.T) {
	key := []byte("idle-key")
	server := startRelayServer(t, key)
	client, err := Dial(context.Background(), server.address(), "", key,
		Config{Heartbeat: 5 * time.Second, IdleTimeout: 200 * time.Millisecond})
	if err != nil {
		t.Fatal(err)
	}
	defer client.Close()
	_, err = readEvent(t, client, 2*time.Second)
	if !errors.Is(err, ErrIdle) {
		t.Fatalf("静默服务器应报 ErrIdle: %v", err)
	}
	if !errors.Is(err, ErrOffline) {
		t.Fatalf("ErrIdle 应兼容旧哨兵 ErrOffline: %v", err)
	}
}

// TestClientServerClose 断流：对端发送空 WebSocket Close（无状态码）
// 应得到 Code=0 的 *CloseError（未提供），并兼容 ErrOffline 哨兵。
func TestClientServerClose(t *testing.T) {
	key := []byte("close-key")
	server := startRelayServer(t, key)
	client, err := Dial(context.Background(), server.address(), "", key,
		Config{Heartbeat: 5 * time.Second, IdleTimeout: 3 * time.Second})
	if err != nil {
		t.Fatal(err)
	}
	defer client.Close()
	server.writeFrame(true, opClose, false, nil)
	_, err = readEvent(t, client, 2*time.Second)
	var closed *CloseError
	if !errors.As(err, &closed) {
		t.Fatalf("空 Close 帧应为 *CloseError: %v", err)
	}
	if closed.Code != 0 {
		t.Fatalf("空 Close 帧状态码应为 0（未提供）: %d", closed.Code)
	}
	if !errors.Is(err, ErrOffline) {
		t.Fatalf("服务器关闭应判离线: %v", err)
	}
}

// TestClientServerCloseCode 断流诊断：Close 帧携带状态码 4003 与不可信
// 原因文本时，应得到 Code=4003 的 *CloseError，兼容 ErrOffline；错误文本
// 只含白名单文案与数字码，不回显远端自由文本。
func TestClientServerCloseCode(t *testing.T) {
	key := []byte("close-code-key")
	server := startRelayServer(t, key)
	client, err := Dial(context.Background(), server.address(), "", key,
		Config{Heartbeat: 5 * time.Second, IdleTimeout: 3 * time.Second})
	if err != nil {
		t.Fatalf("Dial: %v", err)
	}
	defer client.Close()
	// Close 载荷 = 2 字节大端状态码 + 不可信自由文本。
	payload := append([]byte{0x0F, 0xA3}, []byte("untrusted reason\x00secret")...)
	server.writeFrame(true, opClose, false, payload)
	_, err = readEvent(t, client, 2*time.Second)
	if err == nil {
		t.Fatal("携带状态码的关闭应报错")
	}
	var closed *CloseError
	if !errors.As(err, &closed) {
		t.Fatalf("应为 *CloseError: %v", err)
	}
	if closed.Code != 4003 {
		t.Fatalf("状态码应为 4003: %d", closed.Code)
	}
	if !errors.Is(err, ErrOffline) {
		t.Fatalf("CloseError 应兼容 ErrOffline: %v", err)
	}
	if !strings.Contains(err.Error(), "4003") {
		t.Fatalf("错误文本应含数字码 4003: %v", err)
	}
	if strings.Contains(err.Error(), "untrusted") || strings.Contains(err.Error(), "secret") {
		t.Fatalf("错误文本不得回显远端自由文本: %v", err)
	}
}

// TestClientHandshakeRejected 握手失败：密钥不符被服务器拒绝，报
// ErrDenied 且兼容握手阶段旧哨兵 ErrHandshake。
func TestClientHandshakeRejected(t *testing.T) {
	server := startRelayServer(t, []byte("server-side-key"))
	_, err := Dial(context.Background(), server.address(), "", []byte("device-key"),
		Config{Heartbeat: 40 * time.Millisecond, IdleTimeout: time.Second})
	if !errors.Is(err, ErrDenied) {
		t.Fatalf("错误密钥应报 ErrDenied: %v", err)
	}
	if !errors.Is(err, ErrHandshake) {
		t.Fatalf("ErrDenied 应兼容旧哨兵 ErrHandshake: %v", err)
	}
}

// TestClientCloseResetsAllStreams 关闭链路后全部流按契约标记 RESET。
func TestClientCloseResetsAllStreams(t *testing.T) {
	key := []byte("reset-key")
	server := startRelayServer(t, key)
	client, err := Dial(context.Background(), server.address(), "", key,
		Config{Heartbeat: 40 * time.Millisecond, IdleTimeout: 2 * time.Second})
	if err != nil {
		t.Fatal(err)
	}
	first, _ := client.Open()
	second, _ := client.Open()
	if err := client.Close(); err != nil {
		t.Fatal(err)
	}
	for _, id := range []uint32{first, second} {
		if state, ok := client.State(id); !ok || state != StreamReset {
			t.Fatalf("关闭后流 %d 应 reset: %v %v", id, state, ok)
		}
	}
}

// TestClientPingPong 服务器 Ping 应自动 Pong。
func TestClientPingPong(t *testing.T) {
	key := []byte("ping-key")
	server := startRelayServer(t, key)
	client, err := Dial(context.Background(), server.address(), "", key,
		Config{Heartbeat: 40 * time.Millisecond, IdleTimeout: 3 * time.Second})
	if err != nil {
		t.Fatal(err)
	}
	defer client.Close()
	go client.Read() // 自动 Pong 发生在读循环内，保持一个活跃读取者
	server.writeFrame(true, opPing, false, []byte("hb"))
	select {
	case payload := <-server.pongs:
		if string(payload) != "hb" {
			t.Fatalf("Pong 载荷不符: %q", payload)
		}
	case <-time.After(2 * time.Second):
		t.Fatal("未收到自动 Pong")
	}
}

// TestClientRejectsMaskedServerFrame 协议违规：掩码的服务器帧被拒绝。
func TestClientRejectsMaskedServerFrame(t *testing.T) {
	key := []byte("mask-key")
	server := startRelayServer(t, key)
	client, err := Dial(context.Background(), server.address(), "", key,
		Config{Heartbeat: 40 * time.Millisecond, IdleTimeout: 3 * time.Second})
	if err != nil {
		t.Fatal(err)
	}
	defer client.Close()
	server.writeFrame(true, opBinary, true, []byte("sneaky"))
	_, err = readEvent(t, client, 2*time.Second)
	if !errors.Is(err, errMaskedServerFrame) {
		t.Fatalf("应拒绝掩码服务器帧: %v", err)
	}
}

// TestClientResetStream 本端复位：发送 RESET 并转状态。
func TestClientResetStream(t *testing.T) {
	key := []byte("reset-stream-key")
	server := startRelayServer(t, key)
	client, err := Dial(context.Background(), server.address(), "", key,
		Config{Heartbeat: 40 * time.Millisecond, IdleTimeout: 2 * time.Second})
	if err != nil {
		t.Fatal(err)
	}
	defer client.Close()
	id, _ := client.Open()
	server.nextFrame(t, 500*time.Millisecond, FlagOpen)
	server.send(Frame{StreamID: id, Flags: FlagAck})
	expectEvent(t, client, 500*time.Millisecond, EventAck)

	if err := client.ResetStream(id); err != nil {
		t.Fatal(err)
	}
	if reset := server.nextFrame(t, 500*time.Millisecond, FlagReset); reset.StreamID != id {
		t.Fatalf("服务器应收到 RESET: %+v", reset)
	}
	if state, _ := client.State(id); state != StreamReset {
		t.Fatalf("复位后应 reset: %v", state)
	}
	if err := client.Send(id, []byte("x")); err == nil {
		t.Fatal("复位后的流不可写")
	}
}

// TestClientURLPathPrefix 地址携带路径（尾斜杠归一）时升级路径为
// URL 路径 + /<device_id>/<side>，对应服务端自定义 RELAY_PATH。
func TestClientURLPathPrefix(t *testing.T) {
	key := []byte("url-path-key")
	devicePath := "/relay/" + DeviceID(key) + "/npc"
	server := startRelayServerAt(t, key, "/api/"+DeviceID(key)+"/npc")
	client, err := Dial(context.Background(), "ws://"+server.address()+"/api/", devicePath, key,
		Config{Heartbeat: 40 * time.Millisecond, IdleTimeout: 2 * time.Second})
	if err != nil {
		t.Fatalf("Dial: %v", err)
	}
	defer client.Close()
	if client.DeviceID() != DeviceID(key) {
		t.Fatal("DeviceID 不符")
	}
}

// TestClientBareAddressDevicePath 裸 host:port 行为不变：升级路径仍为
// 默认 /relay 前缀 + 设备段（与 relaydemo 的调用方式一致）。
func TestClientBareAddressDevicePath(t *testing.T) {
	key := []byte("bare-device-path-key")
	devicePath := "/relay/" + DeviceID(key) + "/npc"
	server := startRelayServerAt(t, key, devicePath)
	client, err := Dial(context.Background(), server.address(), devicePath, key,
		Config{Heartbeat: 40 * time.Millisecond, IdleTimeout: 2 * time.Second})
	if err != nil {
		t.Fatalf("Dial: %v", err)
	}
	defer client.Close()
	if client.DeviceID() != DeviceID(key) {
		t.Fatal("DeviceID 不符")
	}
}

// waitNoAck 断言窗口内没有 ACK 帧到达（忽略心跳等无关帧）。
func waitNoAck(t *testing.T, frames <-chan Frame, window time.Duration) {
	t.Helper()
	deadline := time.After(window)
	for {
		select {
		case frame := <-frames:
			if frame.Flags == FlagAck {
				t.Fatalf("手动模式不应自动回 ACK: %+v", frame)
			}
		case <-deadline:
			return
		}
	}
}

// TestClientManualAck 手动确认模式：对端 OPEN 只上报事件不自动回 ACK，
// Accept 后才回 ACK 并转 active；失败路径 ResetStream 回 RESET；刚
// RESET 流上的迟到 DATA/CLOSE 被丢弃且链路继续可用。
func TestClientManualAck(t *testing.T) {
	key := []byte("manual-ack-key")
	server := startRelayServer(t, key)
	client, err := Dial(context.Background(), server.address(), "", key,
		Config{Heartbeat: 40 * time.Millisecond, IdleTimeout: 3 * time.Second, ManualAck: true})
	if err != nil {
		t.Fatalf("Dial: %v", err)
	}
	defer client.Close()

	server.send(Frame{StreamID: 9, Flags: FlagOpen})
	if event := expectEvent(t, client, 500*time.Millisecond, EventOpen); event.StreamID != 9 {
		t.Fatalf("应收到对端 OPEN: %+v", event)
	}
	if state, ok := client.State(9); !ok || state != StreamPending {
		t.Fatalf("待确认流应为 pending: %v %v", state, ok)
	}
	waitNoAck(t, server.frames, 250*time.Millisecond)

	if err := client.Accept(9); err != nil {
		t.Fatalf("Accept: %v", err)
	}
	if ack := server.nextFrame(t, 500*time.Millisecond, FlagAck); ack.StreamID != 9 {
		t.Fatalf("服务器应收到 ACK: %+v", ack)
	}
	if state, _ := client.State(9); state != StreamActive {
		t.Fatalf("确认后应 active: %v", state)
	}
	server.send(Frame{StreamID: 9, Flags: FlagData, Payload: []byte("backend ready")})
	if event := expectEvent(t, client, 500*time.Millisecond, EventData); event.StreamID != 9 || string(event.Data) != "backend ready" {
		t.Fatalf("确认后应收到 DATA: %+v", event)
	}

	// 失败路径：第二条流复位（对应后端拨号失败）。
	server.send(Frame{StreamID: 10, Flags: FlagOpen})
	if event := expectEvent(t, client, 500*time.Millisecond, EventOpen); event.StreamID != 10 {
		t.Fatalf("应收到第二条 OPEN: %+v", event)
	}
	if err := client.ResetStream(10); err != nil {
		t.Fatalf("ResetStream: %v", err)
	}
	if reset := server.nextFrame(t, 500*time.Millisecond, FlagReset); reset.StreamID != 10 {
		t.Fatalf("服务器应收到 RESET: %+v", reset)
	}

	// 一个客户端提前发送数据，不能影响另一条已确认的流。
	server.send(Frame{StreamID: 11, Flags: FlagOpen})
	expectEvent(t, client, 500*time.Millisecond, EventOpen)
	server.send(Frame{StreamID: 11, Flags: FlagData, Payload: []byte("early")})
	if event := expectEvent(t, client, 500*time.Millisecond, EventReset); event.StreamID != 11 {
		t.Fatalf("只应复位未确认的流: %+v", event)
	}
	if reset := server.nextFrame(t, 500*time.Millisecond, FlagReset); reset.StreamID != 11 {
		t.Fatalf("错误的 RESET: %+v", reset)
	}
	server.send(Frame{StreamID: 9, Flags: FlagAck})
	server.send(Frame{StreamID: 9, Flags: FlagData, Payload: []byte("ok")})
	if event := expectEvent(t, client, 500*time.Millisecond, EventData); event.StreamID != 9 {
		t.Fatalf("已确认流应继续收发: %+v", event)
	}

	// 刚 RESET 后迟到 DATA/CLOSE 丢弃，心跳证明链路仍存活。
	server.send(Frame{StreamID: 10, Flags: FlagData, Payload: []byte("late")})
	server.send(Frame{StreamID: 10, Flags: FlagClose})
	server.send(Frame{Flags: FlagHeartbeat})
	expectEvent(t, client, 500*time.Millisecond, EventHeartbeat)
}

// TestClientLateFramesTolerated 自动模式同样丢弃终态流上的迟到
// DATA/CLOSE/RESET：不报错、不中断链路（单流失败不终止进程）。
func TestClientLateFramesTolerated(t *testing.T) {
	key := []byte("late-frame-key")
	server := startRelayServer(t, key)
	client, err := Dial(context.Background(), server.address(), "", key,
		Config{Heartbeat: 40 * time.Millisecond, IdleTimeout: 3 * time.Second})
	if err != nil {
		t.Fatalf("Dial: %v", err)
	}
	defer client.Close()

	server.send(Frame{StreamID: 5, Flags: FlagOpen})
	if event := expectEvent(t, client, 500*time.Millisecond, EventOpen); event.StreamID != 5 {
		t.Fatalf("应收到 OPEN: %+v", event)
	}
	if ack := server.nextFrame(t, 500*time.Millisecond, FlagAck); ack.StreamID != 5 {
		t.Fatalf("自动模式应回 ACK: %+v", ack)
	}
	server.send(Frame{StreamID: 5, Flags: FlagReset})
	if event := expectEvent(t, client, 500*time.Millisecond, EventReset); event.StreamID != 5 {
		t.Fatalf("应收到 RESET: %+v", event)
	}
	server.send(Frame{StreamID: 5, Flags: FlagData, Payload: []byte("late")})
	server.send(Frame{StreamID: 5, Flags: FlagClose})
	server.send(Frame{StreamID: 5, Flags: FlagReset})
	server.send(Frame{Flags: FlagHeartbeat})
	expectEvent(t, client, 500*time.Millisecond, EventHeartbeat)
}

// TestStreamTableTerminalHistory 终态记录只保留最近 maxTerminalRecords
// 条：活跃流不淘汰，最旧关闭记录按 FIFO 淘汰（State 查询兼容）。
func TestStreamTableTerminalHistory(t *testing.T) {
	table := newStreamTable()
	for i := 0; i < 10; i++ {
		if err := table.markOpening(uint32(100 + i)); err != nil {
			t.Fatal(err)
		}
	}
	for i := 0; i < maxTerminalRecords+20; i++ {
		id := uint32(1000 + i)
		if err := table.markOpening(id); err != nil {
			t.Fatal(err)
		}
		if err := table.markClosed(id); err != nil {
			t.Fatal(err)
		}
	}
	if _, ok := table.state(100); !ok {
		t.Fatal("opening 流不应被淘汰")
	}
	if _, ok := table.state(uint32(1000 + 19)); ok {
		t.Fatal("超出保留上限的最旧关闭记录应被淘汰")
	}
	if state, ok := table.state(uint32(1000 + 20)); !ok || state != StreamClosed {
		t.Fatalf("保留窗口内最早的关闭记录应存在: %v %v", state, ok)
	}
	if len(table.entries) != 10+maxTerminalRecords {
		t.Fatalf("表大小应为 10+%d，实际 %d", maxTerminalRecords, len(table.entries))
	}
}

// TestClientOpenTarget EventOpen.Target 携带 OPEN 载荷原文（IPv4、域名、
// 带括号 IPv6、空载荷），其余事件 Target 为空。
func TestClientOpenTarget(t *testing.T) {
	key := []byte("open-target-key")
	server := startRelayServer(t, key)
	client, err := Dial(context.Background(), server.address(), "", key,
		Config{Heartbeat: 40 * time.Millisecond, IdleTimeout: 3 * time.Second, ManualAck: true})
	if err != nil {
		t.Fatalf("Dial: %v", err)
	}
	defer client.Close()

	for i, target := range []string{"127.0.0.1:8080", "api.example.com:443", "[2001:db8::1]:443", ""} {
		id := uint32(20 + i)
		server.send(Frame{StreamID: id, Flags: FlagOpen, Payload: []byte(target)})
		event := expectEvent(t, client, 500*time.Millisecond, EventOpen)
		if event.StreamID != id || event.Target != target {
			t.Fatalf("流 %d 应携带目标 %q，实际 %q", id, target, event.Target)
		}
	}
	// 确认第一条流后，非 OPEN 事件 Target 为空。
	if err := client.Accept(20); err != nil {
		t.Fatalf("Accept: %v", err)
	}
	server.send(Frame{StreamID: 20, Flags: FlagData, Payload: []byte("payload")})
	if event := expectEvent(t, client, 500*time.Millisecond, EventData); event.Target != "" {
		t.Fatalf("非 OPEN 事件 Target 应为空: %q", event.Target)
	}
}

// TestClientHandshakeProtocolVersion BUG-04：challenge 或 welcome 缺少
// protocol 或版本不为 nps/2 时，握手以明确的版本不兼容错误失败，报
// ErrVersion 且兼容握手阶段旧哨兵 ErrHandshake。
func TestClientHandshakeProtocolVersion(t *testing.T) {
	cases := []struct {
		name             string
		challengeVersion string
		welcomeVersion   string
	}{
		{"challenge 缺 protocol", "", handshakeProtocol},
		{"challenge 旧版本", "nps/1", handshakeProtocol},
		{"welcome 缺 protocol", handshakeProtocol, ""},
		{"welcome 旧版本", handshakeProtocol, "nps/1"},
	}
	for _, c := range cases {
		server := startRelayServerVersion(t, []byte("version-key"), c.challengeVersion, c.welcomeVersion)
		_, err := Dial(context.Background(), server.address(), "", []byte("version-key"),
			Config{Heartbeat: 40 * time.Millisecond, IdleTimeout: time.Second})
		if err == nil || !errors.Is(err, ErrVersion) || !errors.Is(err, ErrHandshake) ||
			!strings.Contains(err.Error(), "不兼容") {
			t.Fatalf("%s：应报 ErrVersion 且兼容 ErrHandshake 的版本不兼容错误，得到 %v", c.name, err)
		}
	}
}
