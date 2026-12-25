//go:build pingvela_no_whatsapp

package bridge

import (
	"errors"
	"pingvela.local/mobile/core"
)

const hasWhatsApp = false

func newWhatsApp(string, string, []byte, bool) (core.Provider, error) {
	return nil, errors.New("PROVIDER_DISABLED")
}
