package bridge

import (
	"pingvela.local/mobile/core"
	"pingvela.local/mobile/maxlocal"
)

func create(source, dir, slot string, key []byte, restored bool) (core.Provider, error) {
	if source == "MAX" {
		if restored {
			return maxlocal.NewRestored(dir, slot, key)
		}
		return maxlocal.New(dir, slot, key)
	}
	return newWhatsApp(dir, slot, key, restored)
}
