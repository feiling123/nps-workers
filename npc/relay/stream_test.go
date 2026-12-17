package relay

import "testing"

// TestStreamTableLifecycle 本端发起：opening → ACK → active → 数据 → 关闭。
func TestStreamTableLifecycle(t *testing.T) {
	table := newStreamTable()
	id, err := table.alloc()
	if err != nil || id != 1 {
		t.Fatalf("首个流 ID 应为 1: %v %d", err, id)
	}
	if err := table.markOpening(id); err != nil {
		t.Fatal(err)
	}
	if event, err := table.applyAck(id); err != nil || event.Kind != EventAck || event.StreamID != id {
		t.Fatalf("ACK 应生效: %v %+v", err, event)
	}
	if state, _ := table.state(id); state != StreamActive {
		t.Fatalf("状态应 active: %v", state)
	}
	if event, err := table.applyData(id, []byte("x")); err != nil || event.Kind != EventData {
		t.Fatalf("active 流应接受 DATA: %v %+v", err, event)
	}
	if _, err := table.applyClose(id); err != nil {
		t.Fatalf("CLOSE 应生效: %v", err)
	}
	if state, _ := table.state(id); state != StreamClosed {
		t.Fatalf("状态应 closed: %v", state)
	}
	if _, err := table.applyData(id, nil); err == nil {
		t.Fatal("closed 流不应接受 DATA")
	}
	if _, err := table.applyClose(id); err == nil {
		t.Fatal("重复 CLOSE 应拒绝")
	}
	if _, err := table.applyReset(id); err != nil {
		t.Fatalf("closed 流仍可被 RESET: %v", err)
	}
	if state, _ := table.state(id); state != StreamReset {
		t.Fatalf("状态应 reset: %v", state)
	}
}

// TestStreamTableIncoming 对端发起：OPEN 登记 active，重复 OPEN 拒绝。
func TestStreamTableIncoming(t *testing.T) {
	table := newStreamTable()
	if event, err := table.applyOpen(7); err != nil || event.Kind != EventOpen || event.StreamID != 7 {
		t.Fatalf("对端 OPEN 应登记: %v %+v", err, event)
	}
	if state, _ := table.state(7); state != StreamActive {
		t.Fatalf("状态应 active: %v", state)
	}
	if _, err := table.applyOpen(7); err == nil {
		t.Fatal("重复 OPEN 应拒绝")
	}
	if _, err := table.applyAck(7); err == nil {
		t.Fatal("对未等待确认的流 ACK 应拒绝")
	}
}

// TestStreamTableViolations 未知流的数据/关闭/复位与写入校验。
func TestStreamTableViolations(t *testing.T) {
	table := newStreamTable()
	if _, err := table.applyData(99, nil); err == nil {
		t.Fatal("未知流 DATA 应拒绝")
	}
	if _, err := table.applyClose(99); err == nil {
		t.Fatal("未知流 CLOSE 应拒绝")
	}
	if _, err := table.applyReset(99); err == nil {
		t.Fatal("未知流 RESET 应拒绝")
	}
	if err := table.markOpening(3); err != nil {
		t.Fatal(err)
	}
	if _, err := table.applyData(3, []byte("early")); err != nil {
		t.Fatalf("opening 流应接受对端 DATA（流水线）: %v", err)
	}
	if err := table.canSend(3); err != nil {
		t.Fatalf("opening 流应可写: %v", err)
	}
	if err := table.markClosed(3); err != nil {
		t.Fatal(err)
	}
	if err := table.canSend(3); err == nil {
		t.Fatal("closed 流不可写")
	}
}

// TestStreamTableAllocAndResetAll 流 ID 递增；链路失联全流 RESET。
func TestStreamTableAllocAndResetAll(t *testing.T) {
	table := newStreamTable()
	seen := map[uint32]bool{}
	for i := 0; i < 3; i++ {
		id, err := table.alloc()
		if err != nil || seen[id] {
			t.Fatalf("流 ID 应唯一递增: %v %d", err, id)
		}
		seen[id] = true
		table.markOpening(id)
	}
	table.applyOpen(100)
	table.resetAll()
	for _, id := range []uint32{1, 2, 3, 100} {
		if state, ok := table.state(id); !ok || state != StreamReset {
			t.Fatalf("流 %d 应全部 reset: %v %v", id, state, ok)
		}
	}
}
