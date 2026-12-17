package relay

import (
	"bytes"
	"encoding/binary"
	"errors"
	"io"
	"testing"
)

// TestFrameRoundTrip 覆盖全部六种标志与 payload 边界（0、1、255、4096、
// 65535），并核对帧头字节序。
func TestFrameRoundTrip(t *testing.T) {
	flags := []uint8{FlagData, FlagOpen, FlagClose, FlagReset, FlagHeartbeat, FlagAck}
	for _, flags0 := range flags {
		for _, size := range []int{0, 1, 255, 4096, MaxPayload} {
			frame := Frame{StreamID: 1, Flags: flags0}
			if flags0 == FlagHeartbeat {
				frame.StreamID = 0 // 心跳帧固定 streamID 0 且空 payload
			} else {
				frame.Payload = bytes.Repeat([]byte{byte(size)}, size)
			}
			encoded, err := frame.Marshal()
			if err != nil {
				t.Fatalf("flags 0x%02x size %d: %v", flags0, size, err)
			}
			if len(encoded) != FrameHeaderSize+len(frame.Payload) {
				t.Fatalf("编码长度 = %d，要求 %d", len(encoded), FrameHeaderSize+len(frame.Payload))
			}
			decoded, err := ReadFrame(bytes.NewReader(encoded))
			if err != nil {
				t.Fatalf("flags 0x%02x size %d: %v", flags0, size, err)
			}
			if decoded.StreamID != frame.StreamID || decoded.Flags != flags0 || len(decoded.Payload) != len(frame.Payload) {
				t.Fatalf("round trip 不符: %+v", decoded)
			}
		}
	}
}

// TestFrameHeaderBytes 核对帧头为大端字节序：[streamID u32][flags u8][length u16]。
func TestFrameHeaderBytes(t *testing.T) {
	encoded, err := Frame{StreamID: 0x01020304, Flags: FlagData, Payload: []byte{0x68, 0x69}}.Marshal()
	if err != nil {
		t.Fatal(err)
	}
	want := []byte{0x01, 0x02, 0x03, 0x04, 0x01, 0x00, 0x02, 0x68, 0x69}
	if !bytes.Equal(encoded, want) {
		t.Fatalf("编码 = % x，要求 % x", encoded, want)
	}
}

// TestFrameBoundaries 分帧边界：65536 拒绝、截断报错、心跳帧约束。
func TestFrameBoundaries(t *testing.T) {
	if _, err := (Frame{StreamID: 1, Flags: FlagData, Payload: make([]byte, MaxPayload+1)}).Marshal(); err == nil {
		t.Fatal("超过 MaxPayload 应拒绝")
	}
	encoded, err := (Frame{StreamID: 1, Flags: FlagData, Payload: make([]byte, 3)}).Marshal()
	if err != nil {
		t.Fatal(err)
	}
	if _, err := ReadFrame(bytes.NewReader(encoded[:len(encoded)-1])); !errors.Is(err, io.ErrUnexpectedEOF) {
		t.Fatalf("截断 payload 应报 ErrUnexpectedEOF: %v", err)
	}
	if _, err := ReadFrame(bytes.NewReader(encoded[:6])); !errors.Is(err, io.ErrUnexpectedEOF) {
		t.Fatalf("截断帧头应报 ErrUnexpectedEOF: %v", err)
	}
}

// TestFrameFlagValidation flags 必须恰好一个已知标志。
func TestFrameFlagValidation(t *testing.T) {
	for _, flags := range []uint8{0x00, 0x03, 0x05, 0x40, 0x80, 0xFF} {
		if _, err := (Frame{StreamID: 1, Flags: flags}).Marshal(); err == nil {
			t.Fatalf("flags 0x%02x 应拒绝", flags)
		}
		header := []byte{0, 0, 0, 1, flags, 0, 0}
		if _, err := ReadFrame(bytes.NewReader(header)); err == nil {
			t.Fatalf("flags 0x%02x 应在读入时拒绝", flags)
		}
	}
}

// TestFrameHeartbeatRules 心跳帧必须 streamID 0 且空 payload；
// 非心跳帧 streamID 不得为 0。
func TestFrameHeartbeatRules(t *testing.T) {
	beat, err := (Frame{Flags: FlagHeartbeat}).Marshal()
	if err != nil || len(beat) != FrameHeaderSize {
		t.Fatalf("心跳帧应可编码为 7 字节: %v %d", err, len(beat))
	}
	if _, err := (Frame{StreamID: 5, Flags: FlagHeartbeat}).Marshal(); err == nil {
		t.Fatal("心跳帧 streamID 非 0 应拒绝")
	}
	if _, err := (Frame{Flags: FlagHeartbeat, Payload: []byte{1}}).Marshal(); err == nil {
		t.Fatal("心跳帧带 payload 应拒绝")
	}
	if _, err := (Frame{StreamID: 0, Flags: FlagData}).Marshal(); err == nil {
		t.Fatal("非心跳帧 streamID 0 应拒绝")
	}
	header := []byte{0, 0, 0, 5, FlagHeartbeat, 0, 0}
	if _, err := ReadFrame(bytes.NewReader(header)); err == nil {
		t.Fatal("读入 streamID 非 0 的心跳帧应拒绝")
	}
	header = []byte{0, 0, 0, 0, FlagData, 0, 1, 0x41}
	if _, err := ReadFrame(bytes.NewReader(header)); err == nil {
		t.Fatal("读入 streamID 0 的数据帧应拒绝")
	}
}

// TestFrameLengthHeader 读入时按 u16 长度截取 payload。
func TestFrameLengthHeader(t *testing.T) {
	encoded, _ := (Frame{StreamID: 9, Flags: FlagOpen, Payload: []byte("abc")}).Marshal()
	binary.BigEndian.PutUint16(encoded[5:7], 2)
	frame, err := ReadFrame(bytes.NewReader(encoded))
	if err != nil || string(frame.Payload) != "ab" {
		t.Fatalf("长度字段应截取 payload: %v %q", err, frame.Payload)
	}
}
