//go:build !glom_no_whatsapp

package bridge

import (
	"glom.local/mobile/core"
	"glom.local/mobile/walocal"
)

const hasWhatsApp = true

func newWhatsApp(dir, slot string, key []byte, restored bool) (core.Provider, error) {
	if restored {
		return walocal.NewRestored(dir, slot, key)
	}
	return walocal.New(dir, slot, key)
}
