// Package bridge is the only public gomobile surface. Provider state belongs to one slot.
package bridge

import (
	"crypto/hmac"
	"crypto/sha256"
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"strings"
	"sync"

	"github.com/google/uuid"
)

type provider interface {
	Call(string, map[string]any) (any, error)
	Close() error
}
type Client struct {
	mu       sync.RWMutex
	p        provider
	path     string
	restored bool
}

var openSlots sync.Map

func Open(source, dir, slot string, key []byte) (*Client, error) {
	u, e := uuid.Parse(slot)
	if e != nil || !strings.EqualFold(slot, u.String()) || len(key) != 32 || !filepath.IsAbs(dir) || (source != "MAX" && source != "WhatsApp") {
		return nil, errors.New("INVALID_CONFIG")
	}
	slot = u.String()
	path := filepath.Join(dir, slot)
	if e = os.MkdirAll(path, 0700); e != nil {
		return nil, errors.New("STORAGE_ERROR")
	}
	if path, e = filepath.EvalSymlinks(path); e != nil {
		return nil, errors.New("STORAGE_ERROR")
	}
	if _, loaded := openSlots.LoadOrStore(path, true); loaded {
		return nil, errors.New("BUSY")
	}
	_, markerErr := os.Lstat(filepath.Join(path, ".restored"))
	if markerErr != nil && !errors.Is(markerErr, os.ErrNotExist) {
		openSlots.Delete(path)
		return nil, errors.New("STORAGE_ERROR")
	}
	restored := markerErr == nil
	mac := hmac.New(sha256.New, key)
	mac.Write([]byte("pingvela/mobile/v1/" + source + "/" + slot))
	p, e := create(source, path, slot, mac.Sum(nil), restored)
	if e != nil {
		openSlots.Delete(path)
		return nil, errors.New("OPEN_FAILED")
	}
	return &Client{p: p, path: path, restored: restored}, nil
}
func (c *Client) Call(op, inputJSON string) (string, error) {
	c.mu.RLock()
	defer c.mu.RUnlock()
	if c.p == nil {
		return "", errors.New("CLOSED")
	}
	if c.restored {
		switch op {
		case "chats", "messages", "status", "changes", "search", "draft", "download", "capabilities":
		default:
			return "", errors.New("RESTORED_READ_ONLY")
		}
	}
	var in map[string]any
	if len(inputJSON) > 34<<20 || json.Unmarshal([]byte(inputJSON), &in) != nil || in == nil {
		return "", errors.New("INVALID_INPUT")
	}
	v, e := c.p.Call(op, in)
	if e != nil {
		return "", e
	}
	raw, e := json.Marshal(v)
	return string(raw), e
}
func (c *Client) Close() error {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.p == nil {
		return nil
	}
	err := c.p.Close()
	c.p = nil
	openSlots.Delete(c.path)
	return err
}
