// R11/M5 npc 侧演示运行器：以指定设备密钥连接本地中继，收到 mac 侧
// OPEN 的流后拨号固定本地目标（假后端）并双向泵数据；后端连接成功
// 才回 ACK、失败回 RESET（R13A 手动确认）。仅本机回环、不联网、
// 不持久化、无配置或控制通道；协议细节由 npc/relay 包实现。
package main

import (
	"context"
	"encoding/hex"
	"flag"
	"fmt"
	"io"
	"net"
	"os"
	"sync"
	"time"

	"nps-workers/npc/relay"
)

const chunkSize = 32 * 1024

// 编译时注入的连接信息（-ldflags "-X main.injectedURL=... -X main.injectedKey=..."），
// URL 形态与 -ws 相同（裸 host:port、ws|http、wss|https，均可带路径）。
// 注入后仍需提供固定服务地址，正常连接时不输出 ready，
// 便于作为零配置客户端分发。
var (
	injectedURL string
	injectedKey string
)

func main() {
	ws := flag.String("ws", "", "中继地址：host:port / ws|http://host[:port][/path/] / wss|https://host[:port][/path/]（未注入时必填）")
	keyHex := flag.String("key", "", "设备密钥 64 位十六进制（未注入时必填）")
	target := flag.String("target", "", "本地假后端 host:port")
	flag.Parse()
	// 命令行优先；未提供时回退到编译期注入值。
	silent := false
	if *ws == "" && injectedURL != "" {
		*ws = injectedURL
		silent = true
	}
	if *keyHex == "" && injectedKey != "" {
		*keyHex = injectedKey
		silent = true
	}
	key, err := hex.DecodeString(*keyHex)
	if err != nil || len(key) != 32 {
		fmt.Fprintln(os.Stderr, "参数错误：-key 应为 64 位十六进制")
		os.Exit(2)
	}
	if *ws == "" || *target == "" {
		fmt.Fprintln(os.Stderr, "参数错误：需要 -ws 与 -target（或编译期注入 URL）")
		os.Exit(2)
	}

	deviceID := relay.DeviceID(key)
	// 手动确认模式（R13A）：对端 OPEN 不自动回 ACK，待固定后端连接
	// 成功后 Accept 回 ACK；失败即 ResetStream 回 RESET。
	cfg := relay.DefaultConfig()
	cfg.ManualAck = true
	client, err := relay.Dial(context.Background(), *ws, "/relay/"+deviceID+"/npc", key, cfg)
	if err != nil {
		fmt.Fprintln(os.Stderr, "中继连接失败：", err)
		os.Exit(1)
	}
	if !silent {
		fmt.Println("ready")
	}

	defer client.Close()
	dialer := net.Dialer{Timeout: 5 * time.Second}
	group := &localStreams{client: client, dial: func(ctx context.Context) (net.Conn, error) {
		return dialer.DialContext(ctx, "tcp", *target)
	}}
	defer group.stop()
	for {
		event, err := client.Read()
		if err != nil {
			fmt.Fprintln(os.Stderr, "中继事件读取结束：", err)
			return
		}
		group.handle(event)
	}
}

// 一个后端阻塞时，另一台 Mac 的数据、心跳、撤销仍由主循环处理。
// 所有流共用启动时指定的同一个固定服务地址。
type streamClient interface {
	Accept(uint32) error
	ResetStream(uint32) error
	CloseStream(uint32) error
	Send(uint32, []byte) error
}

type localStreams struct {
	client streamClient
	dial   func(context.Context) (net.Conn, error)
	active sync.Map // uint32 -> *localStream
}

type localStream struct {
	cancel context.CancelFunc
	writes chan []byte
}

// handle 只由中继读取循环调用，只有该循环向 writes 发送和关闭它。
func (g *localStreams) handle(event relay.Event) {
	id := event.StreamID
	if event.Kind == relay.EventOpen {
		ctx, cancel := context.WithCancel(context.Background())
		stream := &localStream{cancel: cancel, writes: make(chan []byte, 16)}
		g.active.Store(id, stream)
		go g.run(ctx, id, stream)
		return
	}
	value, ok := g.active.Load(id)
	if !ok {
		return
	}
	stream := value.(*localStream)
	switch event.Kind {
	case relay.EventData:
		select {
		case stream.writes <- event.Data:
		default:
			stream.cancel()
			_ = g.client.ResetStream(id)
		}
	case relay.EventClose:
		close(stream.writes)
	case relay.EventReset:
		stream.cancel()
	}
}

func (g *localStreams) stop() {
	g.active.Range(func(_, value any) bool {
		value.(*localStream).cancel()
		return true
	})
}

func (g *localStreams) run(ctx context.Context, id uint32, stream *localStream) {
	defer g.active.CompareAndDelete(id, stream)
	conn, err := g.dial(ctx)
	if err != nil {
		defer stream.cancel()
		if ctx.Err() == nil {
			_ = g.client.ResetStream(id)
		}
		return
	}
	defer conn.Close()
	defer stream.cancel()
	if ctx.Err() != nil || g.client.Accept(id) != nil {
		return
	}
	stopClose := context.AfterFunc(ctx, func() { conn.Close() })
	defer stopClose()
	go func() {
		defer stream.cancel()
		buffer := make([]byte, chunkSize)
		for {
			n, err := conn.Read(buffer)
			if ctx.Err() != nil {
				return
			}
			if n > 0 && g.client.Send(id, buffer[:n]) != nil {
				return
			}
			if err != nil {
				if err == io.EOF {
					_ = g.client.CloseStream(id)
				} else {
					_ = g.client.ResetStream(id)
				}
				return
			}
		}
	}()
	for {
		select {
		case <-ctx.Done():
			return
		case data, ok := <-stream.writes:
			if !ok || ctx.Err() != nil {
				return
			}
			_ = conn.SetWriteDeadline(time.Now().Add(10 * time.Second))
			if _, err := conn.Write(data); err != nil {
				if ctx.Err() == nil {
					_ = g.client.ResetStream(id)
				}
				return
			}
		}
	}
}
