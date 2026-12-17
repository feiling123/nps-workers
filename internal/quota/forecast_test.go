package quota

import "testing"

func TestDesignBaseline(t *testing.T) {
	rows := Forecasts()
	expected := []struct {
		workers      float64
		messages, do int
	}{
		{228, 7200, 428}, {220, 0, 48}, {223.2, 2880, 200}, {328, 43200, 2328},
		{280, 0, 48}, {292.8, 11520, 656}, {585.6, 23040, 1312},
	}
	if len(rows) != len(expected) {
		t.Fatal(len(rows))
	}
	for i, r := range rows {
		e := expected[i]
		if r.Workers != e.workers || r.Messages != e.messages || r.DO != e.do {
			t.Errorf("row %s: %+v", r.ID, r)
		}
	}
}
