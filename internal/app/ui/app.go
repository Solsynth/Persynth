// Package ui is Snya's native UI: the gate, the conversation, Settings and
// their sheets, built on IUF's router and the IslandUI blueprint.
package ui

import (
	"context"
	"os"
	"path/filepath"
	"runtime"
	"slices"
	"strings"
	"sync"
	"time"

	"snya/internal/app/store"
	"snya/internal/network"
	"snya/internal/personad"
	"snya/internal/plugins"

	"src.solsynth.dev/islandui/iuf"
	"src.solsynth.dev/islandui/iuf/blueprints/iui"
	"src.solsynth.dev/islandui/iuf/ui"
)

// Route paths, matching the Flutter app's auto_route table.
const (
	pathGate         = "/"
	pathConversation = "/conversation"
	pathSettings     = "/settings"
)

// AuthStatus is what the stored session says right now.
type AuthStatus int

const (
	AuthChecking AuthStatus = iota
	AuthSigningIn
	AuthSignedIn
	AuthSignedOut
)

// AuthState is the app-wide sign-in state.
type AuthState struct {
	Status     AuthStatus
	User       network.User
	DeviceCode *network.DeviceAuthorization
}

// AuthService is the Solar Network sign-in service (network.AuthService in
// production; a stub in tests).
type AuthService interface {
	SignIn(ctx context.Context) (network.User, error)
	SignOut() error
	CurrentUser(ctx context.Context) (network.User, bool, error)
	AccessToken(ctx context.Context) (string, error)
	ForceRefresh(ctx context.Context) (string, error)
	MarkSignedOut()
}

// Options wires an App.
type Options struct {
	Version     string
	Server      string
	Client      *network.Client
	Auth        AuthService
	Preferences *store.PreferencesStore
}

// App is the window's model and composition root.
type App struct {
	version      string
	auth         AuthService
	client       *network.Client
	prefs        *store.PreferencesStore
	router       *ui.Router
	win          *iuf.Window
	postMu       sync.Mutex
	uiCtx        *ui.Context
	pendingPosts []func()

	mu          sync.Mutex
	authSig     *ui.Signal[AuthState]
	authErr     *ui.Signal[string]
	authStarted bool
	// signedInGen changes on each sign-in/sign-out so session-scoped data can
	// be dropped without keeping the previous account's answers.
	authGen *ui.Signal[int]

	// Personad daemon state.
	personadSig        *ui.Signal[*personad.Probe]
	personadLoading    *ui.Signal[bool]
	personadStarted    bool
	personadRefreshing bool
	proxyMu            sync.RWMutex
	proxyBase          string
	proxyToken         string

	// Plugins and MCP.
	mcp         *plugins.MCPManager
	scriptHost  *plugins.ScriptHost
	dynPlugins  *ui.Signal[[]plugins.Plugin]
	activePlugs *ui.Signal[map[string]bool]

	// Notices and shared sheets.
	notices       *ui.Signal[[]iui.Notice]
	noticeSeq     int
	inboxOpen     *ui.Signal[bool]
	confirmOpen   *ui.Signal[bool]
	confirmReq    *confirmRequest
	askOpen       *ui.Signal[bool]
	askReq        *askRequest
	aiAuthOpen    *ui.Signal[bool]
	aiAuthReq     *aiAuthRequest
	runSetOpen    *ui.Signal[bool]
	ctxOpen       *ui.Signal[bool]
	lightbox      *ui.Signal[*iui.LightboxState]
	updateOpen    *ui.Signal[bool]
	updateRelease *updateInfo
	updateChecked bool

	// Resource invalidation revisions.
	revMu sync.Mutex
	revs  map[string]*ui.Signal[int]

	chat *chatController
}

type confirmRequest struct {
	Title, Body, Action, CancelLabel string
	Tone                             iui.Tone
	OnConfirm                        func()
	OnCancel                         func()
}

type askRequest struct {
	Title     string
	Questions []network.AskUserQuestion
	OnSubmit  func([]network.AskUserAnswer) error
}

type aiAuthRequest struct {
	Reason       string
	TermsURL     string
	TermsVersion string
	Message      string
}

type gatewayReq struct {
	title string
}

// NewApp builds the app around the Solar Network client and auth service.
func NewApp(o Options) *App {
	if o.Server == "" && o.Client != nil {
		o.Server = o.Client.Server
	}
	if o.Server == "" {
		o.Server = network.DefaultServer
	}
	if o.Client == nil {
		o.Client = network.NewClient(o.Server)
	}
	if o.Auth == nil {
		o.Auth = network.NewAuthService(o.Server)
	}
	if o.Preferences == nil {
		o.Preferences = store.NewPreferencesStore(o.Server)
	}
	a := &App{
		version:         o.Version,
		auth:            o.Auth,
		client:          o.Client,
		prefs:           o.Preferences,
		authSig:         ui.NewSignalFunc(AuthState{Status: AuthChecking}, func(a, b AuthState) bool { return false }),
		authErr:         ui.NewSignal(""),
		authGen:         ui.NewSignal(0),
		personadSig:     ui.NewSignal[*personad.Probe](nil),
		personadLoading: ui.NewSignal(false),
		dynPlugins:      ui.NewSignalFunc([]plugins.Plugin(nil), func(a, b []plugins.Plugin) bool { return false }),
		activePlugs:     ui.NewSignalFunc(map[string]bool{}, nil),
		notices:         ui.NewSignalFunc([]iui.Notice(nil), func(a, b []iui.Notice) bool { return slices.Equal(a, b) }),
		inboxOpen:       ui.NewSignal(false),
		confirmOpen:     ui.NewSignal(false),
		askOpen:         ui.NewSignal(false),
		aiAuthOpen:      ui.NewSignal(false),
		runSetOpen:      ui.NewSignal(false),
		ctxOpen:         ui.NewSignal(false),
		lightbox:        ui.NewSignal[*iui.LightboxState](nil),
		updateOpen:      ui.NewSignal(false),
		revs:            map[string]*ui.Signal[int]{},
	}
	a.router = ui.NewRouter(pathGate)
	a.router.Transition = ui.PageSlideFade
	a.router.BeforeNavigate = a.beforeNavigate
	a.client.SetAuth(o.Auth)
	if authSvc, ok := o.Auth.(*network.AuthService); ok {
		authSvc.OnAuthExpired = func() {
			a.post(func() {
				if a.authSig.Peek().Status == AuthSignedIn {
					a.authSig.Set(AuthState{Status: AuthSignedOut})
					a.resetSessionData()
					a.notify(iui.ToneWarning, loc("sessionExpired"))
					if pathOf(a.router.Path()) != pathGate {
						a.router.Reset(pathGate)
					}
				}
			})
		}
	}
	currentDriveImageURL = func(id string) string { return a.client.DriveFileURL(id) }
	if o.Version != "" {
		o.Client.UserAgent = "Snya/" + o.Version + " (" + runtime.GOOS + ")"
	}

	tokens := plugins.SecureMCPTokens{FallbackDir: pluginsDir()}
	a.mcp = plugins.NewMCPManager(tokens)
	a.scriptHost = plugins.NewScriptHost(plugins.PluginsDir())
	a.chat = newChatController(a)
	a.prefs.Applier = func(tag string) {
		if a.win != nil {
			iuf.App.SetLocale(tag)
		}
	}
	// A daemon proxy, when paired, takes /persona traffic first. The client
	// reads this from request goroutines, so it stays behind a lock rather
	// than peeking the UI signal.
	a.client.SetProxy(func() (string, string) {
		a.proxyMu.RLock()
		defer a.proxyMu.RUnlock()
		return a.proxyBase, a.proxyToken
	})
	a.mcp.SetServers(a.prefs.Peek().MCPServers)
	a.loadDynamicPlugins()
	return a
}

// setPersonadProxy publishes the paired daemon's proxy address to the network
// client; call on the main thread.
func (a *App) setPersonadProxy(probe *personad.Probe) {
	a.proxyMu.Lock()
	defer a.proxyMu.Unlock()
	if probe != nil && probe.Status.Paired {
		a.proxyBase = probe.BaseURL()
		a.proxyToken = probe.Token
		return
	}
	a.proxyBase, a.proxyToken = "", ""
}

func pluginsDir() string {
	dir, err := os.UserConfigDir()
	if err != nil || strings.TrimSpace(dir) == "" {
		return ""
	}
	return filepath.Join(dir, "Snya")
}

// EnablePreferencesPersistence loads and saves preferences at path.
func (a *App) EnablePreferencesPersistence(path string) {
	a.prefs.EnablePersistence(path)
	// A saved server URL overrides the built-in default, unless the user
	// explicitly passed -server/SNYA_SERVER (handled by main).
	if server := strings.TrimSpace(a.prefs.Peek().Server); server != "" && a.client.Server == network.DefaultServer {
		a.client.Server = server
		if authSvc, ok := a.auth.(*network.AuthService); ok {
			authSvc.BaseURL = server
		}
	}
	a.mcp.SetServers(a.prefs.Peek().MCPServers)
	a.loadDynamicPlugins()
}

// EnableSessionPersistence keeps the OAuth session securely, with file
// fallback at path.
func (a *App) EnableSessionPersistence(path string) {
	if setter, ok := a.auth.(interface{ EnableSessionPersistence(string) }); ok {
		setter.EnableSessionPersistence(path)
	}
}

// HandleOpenURL feeds a snya:// deep link to the auth callback.
func (a *App) HandleOpenURL(raw string) {
	if h, ok := a.auth.(interface{ HandleCallbackURL(string) }); ok {
		h.HandleCallbackURL(raw)
	}
}

// SetWindow records the app window (for locale and title updates).
func (a *App) SetWindow(win *iuf.Window) { a.win = win }

// ApplyLocale tells IUF the saved interface language; main calls it before the
// window mounts.
func (a *App) ApplyLocale() {
	iuf.App.SetLocale(a.prefs.Peek().Language)
}

func (a *App) openModal(sig *ui.Signal[bool], build func(open *ui.Signal[bool])) {
	openModal(sig, build)
}

func (a *App) post(fn func()) {
	if fn == nil {
		return
	}
	a.postMu.Lock()
	c := a.uiCtx
	if c == nil {
		// Before the window's view mounts, hold main-thread work until it does.
		a.pendingPosts = append(a.pendingPosts, fn)
		a.postMu.Unlock()
		return
	}
	a.postMu.Unlock()
	c.Post(fn)
}

func (a *App) attachUIContext(c *ui.Context) {
	a.postMu.Lock()
	a.uiCtx = c
	pending := a.pendingPosts
	a.pendingPosts = nil
	a.postMu.Unlock()
	for _, fn := range pending {
		fn := fn
		c.Post(fn)
	}
}

func (a *App) detachUIContext(c *ui.Context) {
	a.postMu.Lock()
	if a.uiCtx == c {
		a.uiCtx = nil
	}
	a.postMu.Unlock()
}

func (a *App) currentUIContext() *ui.Context {
	a.postMu.Lock()
	defer a.postMu.Unlock()
	return a.uiCtx
}

func (a *App) authenticated() bool {
	st := a.authSig.Peek()
	if st.Status == AuthSignedIn {
		return true
	}
	if p := a.personadSig.Peek(); p != nil && p.Status.Paired {
		return true
	}
	return false
}

func pathOf(location string) string {
	if i := strings.IndexByte(location, '?'); i >= 0 {
		return location[:i]
	}
	return location
}

func (a *App) beforeNavigate(ev ui.NavigationEvent) bool {
	to := pathOf(ev.To)
	if to == pathGate {
		return true
	}
	if a.authenticated() {
		return true
	}
	// Not signed in: the gate is the only page reachable.
	a.router.Replace(pathGate)
	return false
}

func (a *App) ensureAuthChecked() {
	a.mu.Lock()
	if a.authStarted {
		a.mu.Unlock()
		return
	}
	a.authStarted = true
	a.mu.Unlock()
	go func() {
		ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
		defer cancel()
		user, ok, err := a.auth.CurrentUser(ctx)
		a.post(func() {
			if err != nil || !ok {
				a.authSig.Set(AuthState{Status: AuthSignedOut})
				return
			}
			a.authSig.Set(AuthState{Status: AuthSignedIn, User: user})
		})
	}()
}

// signIn runs the Solar OAuth flow.
func (a *App) signIn(c *ui.Context) {
	if a.authSig.Peek().Status == AuthSigningIn {
		return
	}
	a.authErr.Set("")
	a.authSig.Set(AuthState{Status: AuthSigningIn})
	if auth, ok := a.auth.(*network.AuthService); ok {
		auth.OnDeviceCode = func(dev network.DeviceAuthorization) {
			a.post(func() {
				cur := a.authSig.Peek()
				if cur.Status != AuthSigningIn {
					return
				}
				a.authSig.Set(AuthState{Status: AuthSigningIn, DeviceCode: &dev})
			})
		}
	}
	go func() {
		user, err := a.auth.SignIn(context.Background())
		a.post(func() {
			if err != nil {
				a.authSig.Set(AuthState{Status: AuthSignedOut})
				if !network.IsAuthCanceled(err) {
					a.authErr.Set(network.ErrorMessage(err))
				}
				return
			}
			a.onSignedIn(user)
		})
	}()
}

func (a *App) onSignedIn(user network.User) {
	a.authSig.Set(AuthState{Status: AuthSignedIn, User: user})
	a.authErr.Set("")
	a.resetSessionData()
	if pathOf(a.router.Path()) == pathGate {
		a.router.Reset(pathConversation)
	}
}

func (a *App) signOut() {
	st := a.authSig.Peek()
	if st.Status != AuthSignedIn {
		return
	}
	go func() {
		_ = a.auth.SignOut()
		a.post(func() {
			a.authSig.Set(AuthState{Status: AuthSignedOut})
			a.resetSessionData()
			if pathOf(a.router.Path()) != pathGate {
				a.router.Reset(pathGate)
			}
		})
	}()
}

func (a *App) resetSessionData() {
	a.chat.resetSession()
	a.activePlugs.Set(map[string]bool{})
	a.authGen.Set(a.authGen.Peek() + 1)
	for _, tag := range []string{"agents", "conversations", "conversation_groups", "inbox", "knowledge_bases", "providers", "models", "byok", "credentials", "billing", "personalization", "connectors", "oauth", "approval", "notification_prefs", "search"} {
		a.invalidate(tag)
	}
}

// --- notices ---

func (a *App) notify(tone iui.Tone, message string) {
	if strings.TrimSpace(message) == "" {
		return
	}
	a.noticeSeq++
	next := append(slices.Clone(a.notices.Peek()), iui.Notice{
		ID: "notice-" + itoa(a.noticeSeq), Message: message, Tone: tone,
	})
	if len(next) > 3 {
		next = next[len(next)-3:]
	}
	a.notices.Set(next)
	id := next[len(next)-1].ID
	if c := a.currentUIContext(); c != nil {
		c.After(4*time.Second, func() { a.dismissNotice(id) })
	}
}

func (a *App) dismissNotice(id string) {
	cur := a.notices.Peek()
	out := make([]iui.Notice, 0, len(cur))
	for _, n := range cur {
		if n.ID != id {
			out = append(out, n)
		}
	}
	a.notices.Set(out)
}

// notifyFrom posts a notice to the main thread.
func (a *App) notifyFrom(tone iui.Tone, message string) {
	a.post(func() { a.notify(tone, message) })
}

// --- confirm, ask, AI authorization modals ---

func (a *App) askConfirm(title, body, action, cancel string, tone iui.Tone, onConfirm, onCancel func()) {
	a.confirmReq = &confirmRequest{Title: title, Body: body, Action: action, CancelLabel: cancel, Tone: tone, OnConfirm: onConfirm, OnCancel: onCancel}
	a.confirmOpen.Set(true)
}

func (a *App) askQuestions(title string, questions []network.AskUserQuestion, onSubmit func([]network.AskUserAnswer) error) {
	a.askReq = &askRequest{Title: title, Questions: questions, OnSubmit: onSubmit}
	a.askOpen.Set(true)
}

func (a *App) promptAIAuthorization(req aiAuthRequest) {
	if a.prefs.Peek().AIAuthPromptDismissed {
		return
	}
	a.showAIAuthorization(req)
}

// promptAIAuthorizationForced opens the authorization sheet even after the
// user dismissed an automatic prompt (an explicit "Connect" click).
func (a *App) promptAIAuthorizationForced(req aiAuthRequest) {
	a.showAIAuthorization(req)
}

func (a *App) showAIAuthorization(req aiAuthRequest) {
	if a.aiAuthOpen.Peek() {
		return
	}
	a.aiAuthReq = &req
	a.aiAuthOpen.Set(true)
}

// --- resource invalidation ---

func (a *App) revision(tag string) *ui.Signal[int] {
	a.revMu.Lock()
	defer a.revMu.Unlock()
	sig, ok := a.revs[tag]
	if !ok {
		sig = ui.NewSignal(0)
		a.revs[tag] = sig
	}
	return sig
}

// invalidate tells resources tagged tag to reload. Safe on the main thread;
// from another goroutine use invalidateFrom.
func (a *App) invalidate(tag string) {
	sig := a.revision(tag)
	sig.Set(sig.Peek() + 1)
}

func (a *App) invalidateFrom(tag string) {
	a.post(func() { a.invalidate(tag) })
}

// watchInvalidation reloads fn when any tag changes.
func (a *App) watchInvalidation(c *ui.Context, tags []string, reload func()) {
	if len(tags) == 0 {
		return
	}
	ui.Effect(func() {
		for _, tag := range tags {
			a.revision(tag).Get()
		}
		if c != nil {
			c.Post(reload)
		}
	})
}

// --- plugins ---

func (a *App) loadDynamicPlugins() {
	a.scriptHost.Discover()
	a.syncDynamicPlugins()
	a.mcp.ProbeAllAsync(context.Background(), func() {
		a.post(func() { a.syncDynamicPlugins() })
	})
}

func (a *App) syncDynamicPlugins() {
	list := append(a.scriptHost.Plugins(), a.mcp.Plugins()...)
	a.dynPlugins.Set(list)
	a.invalidate("plugins")
}

func (a *App) allPlugins() []plugins.Plugin {
	out := append([]plugins.Plugin(nil), a.scriptHost.Plugins()...)
	out = append(out, a.mcp.Plugins()...)
	return out
}

func (a *App) enabledPlugins() map[string]bool {
	prefs := a.prefs.Peek()
	out := map[string]bool{}
	for _, p := range a.allPlugins() {
		if v, ok := prefs.PluginEnabled[p.StoreKey()]; ok {
			out[p.ID()] = v
		} else {
			out[p.ID()] = p.EnabledByDefault()
		}
	}
	return out
}

func (a *App) isPluginEnabled(p plugins.Plugin) bool {
	return a.enabledPlugins()[p.ID()]
}

func (a *App) setPluginEnabled(p plugins.Plugin, enabled bool) {
	a.prefs.Update(func(prefs *store.Preferences) {
		if prefs.PluginEnabled == nil {
			prefs.PluginEnabled = map[string]bool{}
		}
		prefs.PluginEnabled[p.StoreKey()] = enabled
	})
	if !enabled {
		a.activePlugs.Update(func(cur map[string]bool) map[string]bool {
			next := map[string]bool{}
			for k, v := range cur {
				if k != p.ID() {
					next[k] = v
				}
			}
			return next
		})
	} else if plugins.MCPServerIDOfPlugin(p.ID()) != "" {
		go func() {
			a.mcp.Probe(context.Background(), plugins.MCPServerIDOfPlugin(p.ID()))
			a.post(func() { a.syncDynamicPlugins() })
		}()
	}
	a.invalidate("plugins")
}

func (a *App) pluginContext() plugins.Context {
	return plugins.Context{
		Client: a.client,
		Activate: func(id string) {
			a.post(func() {
				a.activePlugs.Update(func(cur map[string]bool) map[string]bool {
					next := map[string]bool{}
					for k, v := range cur {
						next[k] = v
					}
					next[id] = true
					return next
				})
			})
		},
	}
}

func (a *App) pluginPlan() plugins.Plan {
	return plugins.Resolve(a.allPlugins(), a.enabledPlugins(), a.activePlugs.Peek(), a.pluginContext())
}

// --- View ---

// View is the window's root view.
func (a *App) View() {
	c := ui.Current()
	a.attachUIContext(c)
	a.installImageClient()
	if !a.updateChecked {
		a.updateChecked = true
		if a.prefs.Peek().UpdateChecks {
			a.checkForUpdates()
		}
	}
	applySnyaTheme(c)
	a.router.BeforeNavigate = a.beforeNavigate
	a.chat.attach(c)
	ui.OnCleanup(func() {
		a.chat.detach()
		a.detachUIContext(c)
	})

	// Keep the window title's language in step when the locale changes.
	iui.Frame(iui.FrameOptions{
		Title: "Snya",
		Wide:  func() bool { return false },
		Content: func() {
			a.router.View(func(r *ui.Route) {
				switch {
				case r.Match(pathGate):
					r.Title("Snya")
					a.gatePage(r)
				case r.Match(pathConversation):
					r.Title("Snya")
					a.conversationPage(r)
				case r.Match(pathSettings):
					r.Title("Snya")
					a.settingsPage(r)
				default:
					a.notFoundPage(r)
				}
			})
		},
	})
	a.overlays(c)
}

func itoa(n int) string {
	if n == 0 {
		return "0"
	}
	neg := n < 0
	if neg {
		n = -n
	}
	var buf [20]byte
	i := len(buf)
	for n > 0 {
		i--
		buf[i] = byte('0' + n%10)
		n /= 10
	}
	if neg {
		i--
		buf[i] = '-'
	}
	return string(buf[i:])
}

// DefaultPreferencesPath is the preference file beside the session.
func DefaultPreferencesPath() string { return store.DefaultPreferencesPath() }

// DefaultSessionPath is the session file fallback.
func DefaultSessionPath() string { return store.DefaultSessionPath() }
