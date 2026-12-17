package inventory

import (
	"reflect"
	"testing"
	"time"
)

func TestFilterMatchesDeviceFields(t *testing.T) {
	device := Device{
		ID: "npc-246", Name: "家庭 NAS", Group: "私有设备", Platform: "Linux",
		Version: "v3.8", Status: "休眠", LastSync: time.Unix(1700000000, 0),
		Mode: "定时同步", ConfigStatus: "已生效",
	}
	list := []Device{{ID: "npc-001", Name: "Office"}, device}
	for _, query := range []string{" NPC-24 ", "庭 nas", "私有", "LINUX", "V3.", "休眠", "定时", "已生效"} {
		if got := Filter(list, query); len(got) != 1 || got[0] != device {
			t.Errorf("Filter(%q) = %v, want only %v", query, got, device)
		}
	}
	if got := Filter(list, "unknown"); len(got) != 0 {
		t.Errorf("unexpected matches: %v", got)
	}
	if got := Filter(nil, ""); len(got) != 0 {
		t.Errorf("unexpected devices: %v", got)
	}
}

func TestFilterSortsCopy(t *testing.T) {
	list := []Device{{ID: "c", Name: "Beta"}, {ID: "b", Name: "alpha"}, {ID: "a", Name: "ALPHA"}}
	before := append([]Device(nil), list...)
	want := []Device{list[2], list[1], list[0]}
	for _, query := range []string{"", "  \n", "a"} {
		got := Filter(list, query)
		if !reflect.DeepEqual(got, want) {
			t.Fatalf("Filter(%q) = %v, want %v", query, got, want)
		}
		got[0].Name = "changed"
		if !reflect.DeepEqual(list, before) {
			t.Fatalf("input changed: %v", list)
		}
	}
}
