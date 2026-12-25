// The signed NSIS package supplies this helper and its patch. Reconstruct only
// the listed target files in an empty staging directory. Never patch in place.
package main

import (
	"bytes"
	"crypto/sha256"
	"encoding/binary"
	"errors"
	"io"
	"os"
	"path/filepath"
)

const block = 65536

var invalid = errors.New("invalid delta")

func apply(src, dir, patch string) error {
	old, e := os.OpenRoot(src)
	if e != nil {
		return e
	}
	defer old.Close()
	dst, e := os.OpenRoot(dir)
	if e != nil {
		return e
	}
	defer dst.Close()
	f, e := os.Open(patch)
	if e != nil {
		return e
	}
	defer f.Close()
	var magic [4]byte
	if _, e = io.ReadFull(f, magic[:]); e != nil || string(magic[:]) != "PVD1" {
		return invalid
	}
	var count uint32
	if binary.Read(f, binary.LittleEndian, &count) != nil || count == 0 || count > 4096 {
		return invalid
	}
	buf := make([]byte, block)
	for i := uint32(0); i < count; i++ {
		if e := file(old, dst, f, buf); e != nil {
			return e
		}
	}
	if _, e = f.Read(buf[:1]); e != io.EOF {
		return invalid
	}
	return nil
}
func file(old, dst *os.Root, f io.Reader, buf []byte) error {
	var h struct {
		Length uint16
		Size   uint32
		Hash   [32]byte
	}
	if binary.Read(f, binary.LittleEndian, &h) != nil || h.Length == 0 || h.Length > 512 || h.Size > 1<<30 {
		return invalid
	}
	if _, e := io.ReadFull(f, buf[:h.Length]); e != nil {
		return e
	}
	name := string(buf[:h.Length])
	if !filepath.IsLocal(name) || filepath.Clean(name) != filepath.FromSlash(name) {
		return invalid
	}
	if e := dst.MkdirAll(filepath.Dir(name), 0755); e != nil {
		return e
	}
	out, e := dst.OpenFile(name, os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0644)
	if e != nil {
		return e
	}
	defer out.Close()
	var src *os.File
	sum := sha256.New()
	for offset := 0; offset < int(h.Size); offset += block {
		b := buf[:min(block, int(h.Size)-offset)]
		var mode [1]byte
		if _, e = io.ReadFull(f, mode[:]); e != nil {
			return e
		}
		switch mode[0] {
		case 0:
			if src == nil {
				src, e = old.Open(name)
				if e != nil {
					return e
				}
				defer src.Close()
			}
			_, e = src.ReadAt(b, int64(offset))
		case 1:
			_, e = io.ReadFull(f, b)
		default:
			return invalid
		}
		if e != nil {
			return e
		}
		sum.Write(b)
		if _, e = out.Write(b); e != nil {
			return e
		}
	}
	if !bytes.Equal(h.Hash[:], sum.Sum(nil)) {
		return invalid
	}
	return out.Close()
}
func main() {
	if len(os.Args) != 4 || apply(os.Args[1], os.Args[2], os.Args[3]) != nil {
		os.Exit(1)
	}
}
