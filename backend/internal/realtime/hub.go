// Package realtime keeps one WebSocket per online device and delivers events
// (pairing, session lifecycle) and relays opaque WebRTC signaling messages.
//
// The hub is in-memory (single node). For multiple replicas, route Send through
// Redis pub/sub keyed by device ID — the interface stays the same.
package realtime

import (
	"context"
	"encoding/json"
	"log/slog"
	"sync"
	"time"

	"github.com/coder/websocket"
)

// Envelope is the JSON shape of every message in both directions.
type Envelope struct {
	Type      string          `json:"type"`
	SessionID string          `json:"session_id,omitempty"`
	From      string          `json:"from,omitempty"`
	Data      json.RawMessage `json:"data,omitempty"`
}

// Handler processes a message received from a device.
type Handler func(ctx context.Context, deviceID string, msg Envelope)

type conn struct {
	ws   *websocket.Conn
	out  chan []byte
	done chan struct{}
}

type Hub struct {
	mu    sync.RWMutex
	conns map[string]map[*conn]struct{}
}

func NewHub() *Hub { return &Hub{conns: map[string]map[*conn]struct{}{}} }

// Online reports whether a device has at least one live connection.
func (h *Hub) Online(deviceID string) bool {
	h.mu.RLock()
	defer h.mu.RUnlock()
	return len(h.conns[deviceID]) > 0
}

// Send delivers an event to every connection of deviceID. Returns false if offline.
func (h *Hub) Send(deviceID string, env Envelope) bool {
	b, err := json.Marshal(env)
	if err != nil {
		return false
	}
	h.mu.RLock()
	defer h.mu.RUnlock()
	cs := h.conns[deviceID]
	for c := range cs {
		select {
		case c.out <- b:
		default: // slow consumer: drop rather than block the hub
			slog.Warn("realtime: dropping message for slow connection", "device", deviceID)
		}
	}
	return len(cs) > 0
}

// Disconnect closes every connection of a device (e.g. after revocation).
func (h *Hub) Disconnect(deviceID string) {
	h.mu.RLock()
	defer h.mu.RUnlock()
	for c := range h.conns[deviceID] {
		c.ws.Close(websocket.StatusPolicyViolation, "access revoked")
	}
}

func (h *Hub) add(id string, c *conn) {
	h.mu.Lock()
	defer h.mu.Unlock()
	if h.conns[id] == nil {
		h.conns[id] = map[*conn]struct{}{}
	}
	h.conns[id][c] = struct{}{}
}

func (h *Hub) remove(id string, c *conn) {
	h.mu.Lock()
	defer h.mu.Unlock()
	delete(h.conns[id], c)
	if len(h.conns[id]) == 0 {
		delete(h.conns, id)
	}
}

// Serve runs a connection until it closes. The caller has already authenticated deviceID.
func (h *Hub) Serve(ctx context.Context, ws *websocket.Conn, deviceID string, handle Handler) {
	ws.SetReadLimit(64 * 1024)
	c := &conn{ws: ws, out: make(chan []byte, 64), done: make(chan struct{})}
	h.add(deviceID, c)
	defer h.remove(deviceID, c)

	ctx, cancel := context.WithCancel(ctx)
	defer cancel()

	// Writer + keepalive.
	go func() {
		ping := time.NewTicker(25 * time.Second)
		defer ping.Stop()
		for {
			select {
			case <-ctx.Done():
				return
			case b := <-c.out:
				wctx, wc := context.WithTimeout(ctx, 10*time.Second)
				err := ws.Write(wctx, websocket.MessageText, b)
				wc()
				if err != nil {
					cancel()
					return
				}
			case <-ping.C:
				pctx, pc := context.WithTimeout(ctx, 10*time.Second)
				err := ws.Ping(pctx)
				pc()
				if err != nil {
					cancel()
					return
				}
			}
		}
	}()

	for {
		_, data, err := ws.Read(ctx)
		if err != nil {
			return
		}
		var env Envelope
		if err := json.Unmarshal(data, &env); err != nil || env.Type == "" {
			continue
		}
		handle(ctx, deviceID, env)
	}
}
