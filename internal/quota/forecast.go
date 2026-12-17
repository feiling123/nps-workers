package quota

// Forecast is a whole-window prediction, never a measurement.
// Inputs and assumptions match TECHNICAL_DESIGN v0.3 section 5.1.
type Forecast struct {
	ID                                  string
	Persistent, Periodic, Agents, Hours int
	Workers                             float64
	Messages, DO                        int
}

func forecast(id string, persistent, periodic, hours int) Forecast {
	const agents = 2
	days := hours / 24
	messages := persistent * hours * 60
	return Forecast{
		ID: id, Persistent: persistent, Periodic: periodic, Agents: agents, Hours: hours,
		Workers:  float64((persistent*4+agents*(4+100))*days) + float64(periodic*hours)/10,
		Messages: messages, DO: (persistent*4+agents*(4+20))*days + messages/20,
	}
}

func Forecasts() []Forecast {
	return []Forecast{
		forecast("C01", 5, 0, 24), forecast("C02", 0, 5, 24), forecast("C03", 2, 3, 24),
		forecast("C04", 30, 0, 24), forecast("C05", 0, 30, 24), forecast("C06", 8, 22, 24),
		forecast("C07", 8, 22, 48),
	}
}
