package ui

import (
	"context"
	"sync"

	"snya/internal/network"

	"src.solsynth.dev/islandui/iuf/ui"
)

// asyncVal is one fetched value with loading and error states. Fetches are
// generation-counted so a stale response never overwrites a newer one.
type asyncVal[T any] struct {
	c      *ui.Context
	fn     func(context.Context) (T, error)
	ctx    context.Context
	cancel context.CancelFunc
	mu     sync.Mutex
	gen    int
	Val    *ui.Signal[T]
	Err    *ui.Signal[string]
	Busy   *ui.Signal[bool]
	Loaded *ui.Signal[bool]
}

// newAsync starts fn immediately; initial states are constructor values so
// nothing is written to a signal during view construction.
func newAsync[T any](c *ui.Context, fn func(context.Context) (T, error)) *asyncVal[T] {
	if c == nil {
		c = ui.Current()
	}
	ctx, cancel := context.WithCancel(context.Background())
	if c != nil {
		ui.OnCleanup(cancel)
	}
	a := &asyncVal[T]{
		c: c, fn: fn, ctx: ctx, cancel: cancel,
		Val:    ui.NewSignalFunc(*new(T), nil),
		Err:    ui.NewSignal(""),
		Busy:   ui.NewSignal(true),
		Loaded: ui.NewSignal(false),
	}
	a.start(true)
	return a
}

// newSharedAsync is newAsync that reloads whenever any of tags is invalidated.
func newSharedAsync[T any](c *ui.Context, app *App, tags []string, fn func(context.Context) (T, error)) *asyncVal[T] {
	a := newAsync(c, fn)
	if app != nil && len(tags) > 0 {
		app.watchInvalidation(c, tags, a.reload)
	}
	return a
}

func (a *asyncVal[T]) start(initial bool) {
	a.mu.Lock()
	a.gen++
	gen := a.gen
	a.mu.Unlock()
	go func() {
		v, err := a.fn(a.ctx)
		apply := func() {
			a.mu.Lock()
			stale := gen != a.gen
			a.mu.Unlock()
			if stale {
				return
			}
			a.Busy.Set(false)
			a.Loaded.Set(true)
			if err != nil {
				a.Err.Set(network.ErrorMessage(err))
				return
			}
			a.Err.Set("")
			a.Val.Set(v)
		}
		if a.c != nil {
			a.c.Post(apply)
		} else {
			apply()
		}
	}()
}

// reload starts a fresh fetch; call on the main thread (handlers, posted
// effects and invalidation callbacks).
func (a *asyncVal[T]) reload() {
	if a.ctx.Err() != nil {
		return
	}
	a.Busy.Set(true)
	a.Err.Set("")
	a.start(false)
}

// set replaces the value without fetching.
func (a *asyncVal[T]) set(v T) {
	a.Val.Set(v)
	a.Err.Set("")
	a.Busy.Set(false)
	a.Loaded.Set(true)
}

func (a *asyncVal[T]) value() T { return a.Val.Peek() }
