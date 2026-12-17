// R11/M5 npc 侧演示运行器：以指定设备密钥连接本地中继，收到 mac 侧
// OPEN 的流后拨号固定本地目标（假后端）并双向泵数据。仅本机回环，
// 不联网、不持久化、无配置或控制通道；协议细节由 npc/relay 包实现。
package main

import (
	"bufio"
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
// 注入后无需任何参数即可运行，且不输出任何日志（静默模式），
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
	client, err := relay.Dial(context.Background(), *ws, "/relay/"+deviceID+"/npc", key, relay.DefaultConfig())
	if err != nil {
		fmt.Fprintln(os.Stderr, "中继连接失败：", err)
		os.Exit(1)
	}
	if !silent {
		fmt.Println("ready")
	}

	var mu sync.Mutex
	conns := make(map[uint32]net.Conn)
	defer client.Close()
	for {
		event, err := client.Read()
		if err != nil {
			fmt.Fprintln(os.Stderr, "中继事件读取结束：", err)
			mu.Lock()
			for _, conn := range conns {
				conn.Close()
			}
			mu.Unlock()
			os.Exit(0)
		}
		switch event.Kind {
		case relay.EventOpen:
			conn, dialErr := net.DialTimeout("tcp", *target, 5*time.Second)
			if dialErr != nil {
				fmt.Fprintln(os.Stderr, "假后端拨号失败：", dialErr)
				_ = client.ResetStream(event.StreamID)
				continue
			}
			mu.Lock()
			conns[event.StreamID] = conn
			mu.Unlock()
			go pumpLocalToStream(client, event.StreamID, conn)
		case relay.EventData:
			mu.Lock()
			conn := conns[event.StreamID]
			mu.Unlock()
			if conn == nil {
				_ = client.ResetStream(event.StreamID)
				continue
			}
			if _, writeErr := conn.Write(event.Data); writeErr != nil {
				dropStream(client, &mu, conns, event.StreamID)
			}
		case relay.EventClose, relay.EventReset:
			dropStream(client, &mu, conns, event.StreamID)
		case relay.EventAck, relay.EventHeartbeat:
		}
	}
}

// pumpLocalToStream 把本地连接读到的数据发给中继流；EOF 即关流。
func pumpLocalToStream(client *relay.Client, streamID uint32, conn net.Conn) {
	reader := bufio.NewReaderSize(conn, chunkSize)
	buffer := make([]byte, chunkSize)
	for {
		count, err := reader.Read(buffer)
		if count > 0 {
			if sendErr := client.Send(streamID, buffer[:count]); sendErr != nil {
				conn.Close()
				return
			}
		}
		if err == io.EOF {
			_ = client.CloseStream(streamID)
			conn.Close()
			return
		}
		if err != nil {
			_ = client.ResetStream(streamID)
			conn.Close()
			return
		}
	}
}

func dropStream(client *relay.Client, mu *sync.Mutex, conns map[uint32]net.Conn, streamID uint32) {
	mu.Lock()
	conn := conns[streamID]
	delete(conns, streamID)
	mu.Unlock()
	if conn != nil {
		conn.Close()
	}
}
