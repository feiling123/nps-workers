package relay

import (
	"bytes"
	"context"
	"crypto/tls"
	"errors"
	"fmt"
	"net"
	"os"
	"sync"
	"time"
)

// Config 是客户端参数；生产使用 DefaultConfig：心跳 5 秒、
// 15 秒无活动判离线，衔接 R09 在线窗口。
type Config struct {
	Heartbeat   time.Duration
	IdleTimeout time.Duration
	// ManualAck 开启手动确认模式（默认 false，维持自动 ACK 兼容）：
	// 对端发起的 OPEN 只上报事件、不自动回 ACK，由调用方在后端就绪
	// 后 Accept（回 ACK）或 ResetStream（回 RESET）。
	ManualAck bool
}

// DefaultConfig 返回生产节奏。
func DefaultConfig() Config {
	return Config{Heartbeat: 5 * time.Second, IdleTimeout: 15 * time.Second}
}

var (
	// ErrOffline 表示链路无活动超时或被对端关闭。
	ErrOffline = errors.New("relay 链路离线")
	// ErrHandshake 表示 HMAC 挑战应答未通过。
	ErrHandshake = errors.New("relay 握手失败")
)

// EventKind 是客户端读到的事件类型。
type EventKind uint8

const (
	EventAck EventKind = iota + 1
	EventData
	EventOpen
	EventClose
	EventReset
	EventHeartbeat
)

// Event 是一次入站事件；Data 仅在 EventData 时有效；Target 仅在
// EventOpen 时有值（OPEN 载荷原文 host:port，空载荷为空串，由调用方
// 决定如何处理）。
type Event struct {
	Kind     EventKind
	StreamID uint32
	Data     []byte
	Target   string
}

const handshakeTimeout = 5 * time.Second

// Client 是 relay-v1 客户端核心：一条 WebSocket、流表、心跳与
// OPEN/CLOSE/DATA/RESET/HEARTBEAT/ACK 状态机。不持久化、不后台、
// 无配置或控制功能。
type Client struct {
	ws               *wsConn
	cfg              Config
	key              []byte
	deviceID         string
	table            *streamTable
	mu               sync.Mutex
	closed           bool
	done             chan struct{}
	heartbeatStopped chan struct{}
}

// Dial 连接中继并完成升级握手与 HMAC 挑战应答。address 按客户端 URL
// 契约解析："wss://host[:port][/path/]" 与 "https://…"（≡wss，TLS 1.2+
// 严格校验，ServerName 取主机名，无端口默认 443）、"ws://host[:port]
// [/path/]" 与 "http://…"（≡ws，明文，无端口默认 80，仅回环联调）、
// 裸 "host:port"（明文原样，无路径）。path 为设备路径（如
// "/relay/<device_id>/<side>"），为空时默认 /relay；地址携带 URL 路径
// 时该路径取代默认前缀，最终升级路径为 URL 路径 + "/<device_id>/<side>"。
// key 为设备密钥，device_id 取其 SHA256 前 32 位小写十六进制。
func Dial(ctx context.Context, address, path string, key []byte, cfg Config) (*Client, error) {
	return DialWithTLS(ctx, address, path, key, cfg, nil)
}

// DialWithTLS 与 Dial 相同，但可注入 *tls.Config（测试用 RootCAs 指向
// 自签 CA 等）；nil 使用严格默认配置。生产入口为 Dial，不注入配置。
func DialWithTLS(ctx context.Context, address, path string, key []byte, cfg Config, tlsConf *tls.Config) (*Client, error) {
	if cfg.Heartbeat <= 0 || cfg.IdleTimeout <= 0 {
		return nil, errors.New("Heartbeat 与 IdleTimeout 必须为正")
	}
	ws, err := wsDial(ctx, address, path, tlsConf)
	if err != nil {
		return nil, err
	}
	c := &Client{
		ws:               ws,
		cfg:              cfg,
		key:              append([]byte(nil), key...),
		deviceID:         DeviceID(key),
		table:            newStreamTable(),
		done:             make(chan struct{}),
		heartbeatStopped: make(chan struct{}),
	}
	if err := c.handshake(); err != nil {
		ws.close()
		return nil, err
	}
	go c.heartbeatLoop()
	return c, nil
}

// DeviceID 返回本连接的设备标识。
func (c *Client) DeviceID() string { return c.deviceID }

// handshake 执行 JSON 文本挑战应答：收 challenge，回 HMAC（键为
// SHA256(设备密钥)全 32 字节），收 welcome/denied。
func (c *Client) handshake() error {
	fail := func(err error) error { return fmt.Errorf("%w: %w", ErrHandshake, err) }
	readText := func() ([]byte, error) {
		if err := c.ws.setReadDeadline(time.Now().Add(handshakeTimeout)); err != nil {
			return nil, err
		}
		opcode, text, err := c.ws.readMessage()
		if err != nil {
			return nil, err
		}
		if opcode == opClose {
			return nil, closeError(text)
		}
		if opcode != opText {
			return nil, fmt.Errorf("握手阶段应为文本消息")
		}
		return text, nil
	}
	challengeText, err := readText()
	if err != nil {
		return fail(err)
	}
	challenge, err := parseChallenge(challengeText)
	if err != nil {
		return fail(err)
	}
	if err := c.ws.writeMessage(opText, handshakeResponse(c.key, challenge)); err != nil {
		return fail(err)
	}
	verdictText, err := readText()
	if err != nil {
		return fail(err)
	}
	accepted, err := parseVerdict(verdictText)
	if err != nil {
		return fail(err)
	}
	if !accepted {
		return fail(ErrDenied)
	}
	return nil
}

// Open 发起一条新流：发送 OPEN 并登记为等待确认，返回流 ID。
func (c *Client) Open() (uint32, error) {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.closed {
		return 0, ErrOffline
	}
	id, err := c.table.alloc()
	if err != nil {
		return 0, err
	}
	if err := c.table.markOpening(id); err != nil {
		return 0, err
	}
	if err := c.writeFrameLocked(Frame{StreamID: id, Flags: FlagOpen}); err != nil {
		return 0, err
	}
	return id, nil
}

// Send 向流写入数据，超过 MaxPayload 自动分帧；空数据发送一个空 DATA 帧。
func (c *Client) Send(id uint32, data []byte) error {
	c.mu.Lock()
	defer c.mu.Unlock()
	if err := c.table.canSend(id); err != nil {
		return err
	}
	if len(data) == 0 {
		return c.writeFrameLocked(Frame{StreamID: id, Flags: FlagData})
	}
	for start := 0; start < len(data); start += MaxPayload {
		end := start + MaxPayload
		if end > len(data) {
			end = len(data)
		}
		if err := c.writeFrameLocked(Frame{StreamID: id, Flags: FlagData, Payload: data[start:end]}); err != nil {
			return err
		}
	}
	return nil
}

// CloseStream 优雅关闭一条流。
func (c *Client) CloseStream(id uint32) error {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.closed {
		return ErrOffline
	}
	if err := c.table.markClosed(id); err != nil {
		return err
	}
	return c.writeFrameLocked(Frame{StreamID: id, Flags: FlagClose})
}

// ResetStream 复位一条流。
func (c *Client) ResetStream(id uint32) error {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.closed {
		return ErrOffline
	}
	if err := c.table.markReset(id); err != nil {
		return err
	}
	return c.writeFrameLocked(Frame{StreamID: id, Flags: FlagReset})
}

// Accept 手动确认模式下接受对端发起的流：发送 ACK 并转入 active
// （R13A 契约：流目标连接成功后才回 ACK）。自动模式下对端流已在
// Read 中自动确认，调用将返回错误。
func (c *Client) Accept(id uint32) error {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.closed {
		return ErrOffline
	}
	if err := c.table.accept(id); err != nil {
		return err
	}
	return c.writeFrameLocked(Frame{StreamID: id, Flags: FlagAck})
}

// acceptOpen 按模式登记对端发起的流（要求已持有 c.mu）：自动模式登记
// active 并立即回 ACK；手动模式登记 pending 仅上报事件。两种模式都把
// OPEN 载荷原文（host:port）放入 Event.Target，空载荷为空串。
func (c *Client) acceptOpen(id uint32, payload []byte) (Event, error) {
	var event Event
	var err error
	if c.cfg.ManualAck {
		event, err = c.table.applyOpenManual(id)
	} else {
		event, err = c.table.applyOpen(id)
		if err == nil {
			err = c.writeFrameLocked(Frame{StreamID: id, Flags: FlagAck})
		}
	}
	if err == nil {
		event.Target = string(payload)
	}
	return event, err
}

// Read 读取下一个事件；IdleTimeout 内无任何入站活动返回 ErrOffline。
// 自动模式收到对端发起的 OPEN 即回 ACK；手动模式（Config.ManualAck）
// 只上报事件，由 Accept 确认。忽略已结束的流上晚到的数据和关闭帧。
func (c *Client) Read() (Event, error) {
	for {
		event, err := c.readOne()
		if err != nil || event.Kind != 0 {
			return event, err
		}
	}
}

func (c *Client) readOne() (Event, error) {
	if err := c.ws.setReadDeadline(time.Now().Add(c.cfg.IdleTimeout)); err != nil {
		return Event{}, err
	}
	opcode, message, err := c.ws.readMessage()
	if err != nil {
		if isTimeout(err) {
			return Event{}, ErrIdle
		}
		return Event{}, err
	}
	if opcode == opClose {
		return Event{}, closeError(message)
	}
	if opcode != opBinary {
		return Event{}, fmt.Errorf("仅接受二进制消息，收到 opcode 0x%x", opcode)
	}
	frame, err := ReadFrame(bytes.NewReader(message))
	if err != nil {
		// 此处 EOF 来自内存中的消息，不代表底层网络已经断开。
		return Event{}, fmt.Errorf("%w: %w", errRelayFrame, err)
	}
	c.mu.Lock()
	defer c.mu.Unlock()
	state, known := c.table.state(frame.StreamID)
	if known && (state == StreamClosed || state == StreamReset) {
		switch frame.Flags {
		case FlagData, FlagClose, FlagReset, FlagAck:
			return Event{}, nil
		}
	}
	// 多个 Mac 共享同一条 NPC 链路。提前发送数据或反向确认只影响所属流。
	if c.cfg.ManualAck && known {
		if frame.Flags == FlagAck && state != StreamOpening {
			return Event{}, nil
		}
		if frame.Flags == FlagData && state == StreamPending {
			event, err := c.table.applyReset(frame.StreamID)
			if err == nil {
				err = c.writeFrameLocked(Frame{StreamID: frame.StreamID, Flags: FlagReset})
			}
			return event, err
		}
	}
	switch frame.Flags {
	case FlagHeartbeat:
		return Event{Kind: EventHeartbeat}, nil
	case FlagAck:
		return c.table.applyAck(frame.StreamID)
	case FlagOpen:
		return c.acceptOpen(frame.StreamID, frame.Payload)
	case FlagData:
		return c.table.applyData(frame.StreamID, frame.Payload)
	case FlagClose:
		return c.table.applyClose(frame.StreamID)
	case FlagReset:
		return c.table.applyReset(frame.StreamID)
	}
	return Event{}, fmt.Errorf("未知 flags 0x%02x", frame.Flags)
}

// State 查询流状态。
func (c *Client) State(id uint32) (StreamState, bool) {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.table.state(id)
}

// Close 停止心跳、发送 WebSocket Close 并断开；按契约全部流标记 RESET。
func (c *Client) Close() error {
	c.mu.Lock()
	if c.closed {
		c.mu.Unlock()
		return nil
	}
	c.closed = true
	c.mu.Unlock()
	close(c.done)
	<-c.heartbeatStopped
	err := c.ws.close()
	c.mu.Lock()
	c.table.resetAll()
	c.mu.Unlock()
	return err
}

// writeFrameLocked 编码并写出一帧，要求已持有 c.mu。
func (c *Client) writeFrameLocked(frame Frame) error {
	encoded, err := frame.Marshal()
	if err != nil {
		return err
	}
	return c.ws.writeMessage(opBinary, encoded)
}

// heartbeatLoop 固定周期发送心跳帧，Close 或写失败时退出。
func (c *Client) heartbeatLoop() {
	defer close(c.heartbeatStopped)
	ticker := time.NewTicker(c.cfg.Heartbeat)
	defer ticker.Stop()
	for {
		select {
		case <-c.done:
			return
		case <-ticker.C:
			c.mu.Lock()
			closed := c.closed
			var err error
			if !closed {
				err = c.writeFrameLocked(Frame{Flags: FlagHeartbeat})
			}
			c.mu.Unlock()
			if err != nil {
				return
			}
		}
	}
}

func isTimeout(err error) bool {
	var netErr net.Error
	if errors.As(err, &netErr) {
		return netErr.Timeout()
	}
	return errors.Is(err, os.ErrDeadlineExceeded)
}
