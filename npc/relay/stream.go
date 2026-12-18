package relay

import "fmt"

// StreamState 是客户端视角的流状态。
type StreamState uint8

const (
	StreamOpening StreamState = iota + 1 // 已发出 OPEN，等待对端 ACK
	StreamActive                         // 双向数据可用
	StreamClosed                         // 已 CLOSE
	StreamReset                          // 已 RESET
	StreamPending                        // 收到 OPEN，等待本地后端就绪
)

func (s StreamState) String() string {
	switch s {
	case StreamOpening:
		return "opening"
	case StreamActive:
		return "active"
	case StreamClosed:
		return "closed"
	case StreamPending:
		return "pending"
	case StreamReset:
		return "reset"
	}
	return "unknown"
}

// maxTerminalRecords 是终态（关闭/复位）记录的保留上限：只保留最近
// 这么多条供 State 查询，更早的记录被删除，长连接会话多时流状态
// 不会无限积累（R13A 资源回收）。
const maxTerminalRecords = 256

// streamTable 维护流 ID 与状态。本端发起的流由 alloc 递增分配，
// 对端发起的流按收到的 OPEN 登记；同一 ID 冲突即协议违规。
// 并发由 Client 的互斥锁保护，自身不加锁。
type streamTable struct {
	next     uint32
	entries  map[uint32]StreamState
	terminal []uint32
}

func newStreamTable() *streamTable {
	return &streamTable{next: 1, entries: make(map[uint32]StreamState)}
}

// finalize 登记终态并入淘汰队列：保留最近 maxTerminalRecords 条关闭/
// 复位记录（兼容 State 查询），超出的最旧终态记录从表中删除。
func (t *streamTable) finalize(id uint32, state StreamState) {
	previous := t.entries[id]
	t.entries[id] = state
	if previous == StreamClosed || previous == StreamReset {
		return
	}
	t.terminal = append(t.terminal, id)
	for len(t.terminal) > maxTerminalRecords {
		oldest := t.terminal[0]
		t.terminal = t.terminal[1:]
		if entry, ok := t.entries[oldest]; ok && (entry == StreamClosed || entry == StreamReset) {
			delete(t.entries, oldest)
		}
	}
}

// alloc 分配本端发起的新流 ID，从 1 递增。
func (t *streamTable) alloc() (uint32, error) {
	if t.next == 0 {
		return 0, fmt.Errorf("流 ID 耗尽")
	}
	id := t.next
	t.next++
	return id, nil
}

func (t *streamTable) put(id uint32, state StreamState) error {
	if _, exists := t.entries[id]; exists {
		return fmt.Errorf("流 %d 已存在", id)
	}
	t.entries[id] = state
	return nil
}

func (t *streamTable) state(id uint32) (StreamState, bool) {
	state, ok := t.entries[id]
	return state, ok
}

// applyAck：对端确认我方 OPEN，opening → active。
func (t *streamTable) applyAck(id uint32) (Event, error) {
	state, ok := t.entries[id]
	if !ok || state != StreamOpening {
		return Event{}, fmt.Errorf("流 %d 不在等待确认状态", id)
	}
	t.entries[id] = StreamActive
	return Event{Kind: EventAck, StreamID: id}, nil
}

// applyOpen：对端发起的流，登记为 active（自动 ACK 模式）。
func (t *streamTable) applyOpen(id uint32) (Event, error) {
	if _, exists := t.entries[id]; exists {
		return Event{}, fmt.Errorf("流 %d 已存在", id)
	}
	t.entries[id] = StreamActive
	return Event{Kind: EventOpen, StreamID: id}, nil
}

// applyOpenManual：手动确认模式下对端发起的流登记为 pending，等待
// 本端 accept（回 ACK）或 markReset（回 RESET）。
func (t *streamTable) applyOpenManual(id uint32) (Event, error) {
	if _, exists := t.entries[id]; exists {
		return Event{}, fmt.Errorf("流 %d 已存在", id)
	}
	t.entries[id] = StreamPending
	return Event{Kind: EventOpen, StreamID: id}, nil
}

// accept：确认对端流，pending → active。
func (t *streamTable) accept(id uint32) error {
	state, ok := t.entries[id]
	if !ok || state != StreamPending {
		return fmt.Errorf("流 %d 不在待确认状态", id)
	}
	t.entries[id] = StreamActive
	return nil
}

// applyData：对端数据，仅 opening/active 接受。
func (t *streamTable) applyData(id uint32, payload []byte) (Event, error) {
	state, ok := t.entries[id]
	if !ok || (state != StreamOpening && state != StreamActive) {
		return Event{}, fmt.Errorf("流 %d 状态 %v 不接受 DATA", id, state)
	}
	return Event{Kind: EventData, StreamID: id, Data: payload}, nil
}

// applyClose：对端关闭，opening/active → closed。
func (t *streamTable) applyClose(id uint32) (Event, error) {
	state, ok := t.entries[id]
	if !ok || state == StreamClosed || state == StreamReset {
		return Event{}, fmt.Errorf("流 %d 状态 %v 不接受 CLOSE", id, state)
	}
	t.finalize(id, StreamClosed)
	return Event{Kind: EventClose, StreamID: id}, nil
}

// applyReset：对端复位任意已知流。
func (t *streamTable) applyReset(id uint32) (Event, error) {
	if _, ok := t.entries[id]; !ok {
		return Event{}, fmt.Errorf("流 %d 不存在，无法 RESET", id)
	}
	t.finalize(id, StreamReset)
	return Event{Kind: EventReset, StreamID: id}, nil
}

// markOpening：本端发出 OPEN 后登记。
func (t *streamTable) markOpening(id uint32) error {
	return t.put(id, StreamOpening)
}

// canSend：本端可写 DATA 的流。
func (t *streamTable) canSend(id uint32) error {
	state, ok := t.entries[id]
	if !ok || (state != StreamOpening && state != StreamActive) {
		return fmt.Errorf("流 %d 状态 %v 不可写", id, state)
	}
	return nil
}

// markClosed：本端发出 CLOSE 后登记（终态入淘汰队列）。
func (t *streamTable) markClosed(id uint32) error {
	state, ok := t.entries[id]
	if !ok || state == StreamClosed || state == StreamReset {
		return fmt.Errorf("流 %d 状态 %v 不可关闭", id, state)
	}
	t.finalize(id, StreamClosed)
	return nil
}

// markReset：本端发出 RESET 后登记（终态入淘汰队列）。
func (t *streamTable) markReset(id uint32) error {
	if _, ok := t.entries[id]; !ok {
		return fmt.Errorf("流 %d 不存在，无法 RESET", id)
	}
	t.finalize(id, StreamReset)
	return nil
}

// resetAll：链路失联时把全部流标记为 RESET（契约：离线即全流复位）。
func (t *streamTable) resetAll() {
	for id, state := range t.entries {
		if state != StreamReset {
			t.finalize(id, StreamReset)
		}
	}
}
