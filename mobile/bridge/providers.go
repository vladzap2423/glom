package bridge

import (
	"pingvela.local/mobile/maxlocal"
	"pingvela.local/mobile/walocal"
)

func create(source, dir, slot string, key []byte, restored bool) (provider, error) {
	if source == "MAX" {
		if restored {
			return maxlocal.NewRestored(dir, slot, key)
		}
		return maxlocal.New(dir, slot, key)
	}
	if restored {
		return walocal.NewRestored(dir, slot, key)
	}
	return walocal.New(dir, slot, key)
}
