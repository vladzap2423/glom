# Direct MAX mobile provider

This provider connects to MAX directly from the app. It implements the MAX WebSocket framing, phone verification and QR flow used by the vendored PyMax client, with optional password verification. The local session file is sealed with a per-slot AES-GCM key. The shared mobile history store preserves messages for offline use.

The provider supports text and replies, read marks, reactions, editing, forwarding, pinning and deletion. It can fetch avatars and attachments and upload JPEG or PNG photos, MP4 video, OGG/Opus voice, and documents. Voice uploads require a duration in seconds. Music files use the provider's document upload. Sticker and GIF-style animation uploads are unsupported.

Run `go test ./maxlocal` from `mobile` for offline verification. Set `PINGVELA_TEST_MAX_LIVE_QR=1` and run `go test -run '^TestLiveFreshQR$' ./maxlocal` to verify the current MAX handshake and request a fresh QR code in memory. That test ends before scanning, login, or session persistence.
