// Package ratelimit is a small in-memory fixed-window limiter. Sufficient for a
// single-node deployment; replace with Redis when running multiple replicas.
package ratelimit

import (
	"sync"
	"time"
)

type window struct {
	start time.Time
	count int
}

type Limiter struct {
	mu     sync.Mutex
	limit  int
	period time.Duration
	hits   map[string]*window
	now    func() time.Time
}

func New(limit int, period time.Duration) *Limiter {
	return &Limiter{limit: limit, period: period, hits: map[string]*window{}, now: time.Now}
}

// Allow records a hit for key and reports whether it is within the limit.
func (l *Limiter) Allow(key string) bool {
	l.mu.Lock()
	defer l.mu.Unlock()
	now := l.now()
	w, ok := l.hits[key]
	if !ok || now.Sub(w.start) >= l.period {
		if len(l.hits) > 100_000 { // bound memory
			for k, v := range l.hits {
				if now.Sub(v.start) >= l.period {
					delete(l.hits, k)
				}
			}
		}
		l.hits[key] = &window{start: now, count: 1}
		return true
	}
	w.count++
	return w.count <= l.limit
}
