// Package relay 实现 relay-v1 客户端核心：二进制帧编解码、流表状态机、
// HMAC-SHA256 挑战应答材料与最小 RFC6455 WebSocket 客户端。
// 协议契约见 docs/proxy-relay-plan.md §4：帧 [streamID u32][flags u8]
// [length u16][payload ≤ 64KiB]；控制帧 OPEN/CLOSE/RESET/ACK，心跳帧独立；
// 心跳 5 秒，15 秒无活动判离线（衔接 R09 在线窗口）。
package relay

import (
	"encoding/binary"
	"fmt"
	"io"
)

// relay-v1 帧标志位，每个帧恰好携带一个标志。
const (
	FlagData      uint8 = 0x01
	FlagOpen      uint8 = 0x02
	FlagClose     uint8 = 0x04
	FlagReset     uint8 = 0x08
	FlagHeartbeat uint8 = 0x10
	FlagAck       uint8 = 0x20
)

const (
	// FrameHeaderSize 是固定帧头大小。
	FrameHeaderSize = 7
	// MaxPayload 是单帧 payload 上限：u16 长度最大值，即契约 64KiB 内。
	MaxPayload = 0xFFFF
)

// Frame 是一个 relay-v1 二进制帧。
type Frame struct {
	StreamID uint32
	Flags    uint8
	Payload  []byte
}

// Marshal 编码一帧。约束：flags 恰好一个已知标志；心跳帧 streamID 必须为
// 0 且无 payload；其余帧 streamID 不得为 0（0 保留给心跳）。
func (f Frame) Marshal() ([]byte, error) {
	if !singleFlag(f.Flags) {
		return nil, fmt.Errorf("非法 flags 0x%02x", f.Flags)
	}
	if len(f.Payload) > MaxPayload {
		return nil, fmt.Errorf("payload %d 字节超过上限 %d", len(f.Payload), MaxPayload)
	}
	if f.Flags == FlagHeartbeat {
		if f.StreamID != 0 || len(f.Payload) != 0 {
			return nil, fmt.Errorf("心跳帧必须 streamID 为 0 且无 payload")
		}
	} else if f.StreamID == 0 {
		return nil, fmt.Errorf("非心跳帧 streamID 不得为 0")
	}
	buf := make([]byte, FrameHeaderSize+len(f.Payload))
	binary.BigEndian.PutUint32(buf[0:4], f.StreamID)
	buf[4] = f.Flags
	binary.BigEndian.PutUint16(buf[5:7], uint16(len(f.Payload)))
	copy(buf[FrameHeaderSize:], f.Payload)
	return buf, nil
}

// ReadFrame 从 r 读取一帧，做与 Marshal 相同的契约校验。
func ReadFrame(r io.Reader) (Frame, error) {
	var header [FrameHeaderSize]byte
	if _, err := io.ReadFull(r, header[:]); err != nil {
		return Frame{}, err
	}
	frame := Frame{
		StreamID: binary.BigEndian.Uint32(header[0:4]),
		Flags:    header[4],
	}
	length := binary.BigEndian.Uint16(header[5:7])
	frame.Payload = make([]byte, length)
	if _, err := io.ReadFull(r, frame.Payload); err != nil {
		return Frame{}, err
	}
	if !singleFlag(frame.Flags) {
		return Frame{}, fmt.Errorf("非法 flags 0x%02x", frame.Flags)
	}
	if frame.Flags == FlagHeartbeat {
		if frame.StreamID != 0 || length != 0 {
			return Frame{}, fmt.Errorf("心跳帧必须 streamID 为 0 且无 payload")
		}
	} else if frame.StreamID == 0 {
		return Frame{}, fmt.Errorf("非心跳帧 streamID 不得为 0")
	}
	return frame, nil
}

// singleFlag 校验 flags 恰好是六个已知标志之一（单比特且不超过 0x20）。
func singleFlag(flags uint8) bool {
	return flags != 0 && flags&(flags-1) == 0 && flags <= FlagAck
}
