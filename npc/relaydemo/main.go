// R12G npc 侧演示运行器：以指定设备密钥连接本地中继，收到 mac 侧 OPEN
// 的流后按载荷中的目标地址（host:port）拨号并双向泵数据；目标合法且
// 连接成功才回 ACK、失败回 RESET（R13A 手动确认）。目标随流提供，
// 访问范围为本机实际可达网络；不持久化、无配置或控制通道；协议细节
// 由 npc/relay 包实现。
package main

import (
	"context"
	"encoding/hex"
	"flag"
	"fmt"
	"io"
	"net"
	"os"
	"strconv"
	"sync"
	"time"

	"nps-workers/npc/relay"
)

const chunkSize = 32 * 1024

// 编译时注入的连接信息（-ldflags "-X main.injectedURL=... -X main.injectedKey=..."），
// URL 形态与 -ws 相同（裸 host:port、ws|http、wss|https，均可带路径）。
// 注入后无需任何参数即可运行，正常连接时不输出 ready，
// 便于作为零配置客户端分发。
var (
	injectedURL string
	injectedKey string
)

func main() {
	ws := flag.String("ws", "", "中继地址：host:port / ws|http://host[:port][/path/] / wss|https://host[:port][/path/]（未注入时必填）")
	keyHex := flag.String("key", "", "设备密钥 64 位十六进制（未注入时必填）")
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
	if *ws == "" {
		fmt.Fprintln(os.Stderr, "参数错误：需要 -ws（或编译期注入 URL）")
		os.Exit(2)
	}

	deviceID := relay.DeviceID(key)
	// 手动确认模式（R13A）：对端 OPEN 不自动回 ACK，待流目标连接
	// 成功后 Accept 回 ACK；失败即 ResetStream 回 RESET。
	cfg := relay.DefaultConfig()
	cfg.ManualAck = true
	client, err := relay.Dial(context.Background(), *ws, "/relay/"+deviceID+"/npc", key, cfg)
	if err != nil {
		fmt.Fprintln(os.Stderr, "中继连接失败：", relay.Diagnostic(err))
		os.Exit(1)
	}
	if !silent {
		fmt.Println("ready")
	}

	defer client.Close()
	dialer := net.Dialer{Timeout: 5 * time.Second}
	group := &localStreams{client: client, dial: func(ctx context.Context, target string) (net.Conn, error) {
		return dialer.DialContext(ctx, "tcp", target)
	}}
	defer group.stop()
	for {
		event, err := client.Read()
		if err != nil {
			fmt.Fprintln(os.Stderr, "中继事件读取结束：", relay.Diagnostic(err))
			return
		}
		group.handle(event)
	}
}

// 一个后端阻塞时，另一台 Mac 的数据、心跳、撤销仍由主循环处理。
// 每条流按 OPEN 载荷携带的目标地址（host:port）各自拨号。
type streamClient interface {
	Accept(uint32) error
	ResetStream(uint32) error
	CloseStream(uint32) error
	Send(uint32, []byte) error
}

type localStreams struct {
	client streamClient
	dial   func(context.Context, string) (net.Conn, error)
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
		// 目标地址来自 OPEN 载荷：空载荷、解析失败或端口 0 回 RESET。
		_, portText, splitErr := net.SplitHostPort(event.Target)
		port, portErr := strconv.Atoi(portText)
		if splitErr != nil || portErr != nil || port == 0 {
			fmt.Fprintln(os.Stderr, "流目标格式无效")
			_ = g.client.ResetStream(id)
			return
		}
		ctx, cancel := context.WithCancel(context.Background())
		stream := &localStream{cancel: cancel, writes: make(chan []byte, 16)}
		g.active.Store(id, stream)
		go g.run(ctx, id, event.Target, stream)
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

func (g *localStreams) run(ctx context.Context, id uint32, target string, stream *localStream) {
	defer g.active.CompareAndDelete(id, stream)
	conn, err := g.dial(ctx, target)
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
