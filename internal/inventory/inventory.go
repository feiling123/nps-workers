// Package inventory provides local device search over a snapshot of the device list.
package inventory

import (
	"sort"
	"strings"
	"time"
)

// Device is a local display record. ID remains stable when Name changes.
// An empty field or zero LastSync means the information is unknown.
type Device struct {
	ID            string
	Name          string
	Group         string
	Platform      string
	Version       string
	Status        string // Connection state, independent of authorization.
	LastSync      time.Time
	Mode          string
	ConfigStatus  string
	Authorization string
}

// Filter returns an independent list sorted by case-insensitive name, then ID.
// A blank query includes all devices. Otherwise any text field may match.
func Filter(devices []Device, query string) []Device {
	query = strings.ToLower(strings.TrimSpace(query))
	result := make([]Device, 0, len(devices))
	for _, d := range devices {
		if query == "" || d.matches(query) {
			result = append(result, d)
		}
	}
	sort.SliceStable(result, func(i, j int) bool {
		a, b := result[i], result[j]
		x, y := strings.ToLower(a.Name), strings.ToLower(b.Name)
		if x == y {
			return a.ID < b.ID
		}
		return x < y
	})
	return result
}

func (d Device) matches(query string) bool {
	for _, value := range [...]string{d.ID, d.Name, d.Group, d.Platform, d.Version, d.Status, d.Mode, d.ConfigStatus, d.Authorization} {
		if strings.Contains(strings.ToLower(value), query) {
			return true
		}
	}
	return false
}
