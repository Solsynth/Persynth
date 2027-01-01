package ui

import (
	"context"
	"encoding/json"
	"strconv"
	"strings"
	"sync"
	"time"

	"snya/internal/app/store"
	"snya/internal/network"

	"src.solsynth.dev/islandui/iuf/blueprints/iui"
	"src.solsynth.dev/islandui/iuf/icons"
	s "src.solsynth.dev/islandui/iuf/style"
	"src.solsynth.dev/islandui/iuf/ui"
)

const wideConversationWidth float32 = 768

type conversationUI struct {
	app  *App
	c    *ui.Context
	chat *chatController
	dir  *conversationDirectory

	composer   *ui.Signal[string]
	mobileChat *ui.Signal[bool]
	collapsed  *ui.Signal[bool]
	dirSheet   *ui.Signal[bool]
	searchMode *ui.Signal[bool]
	scroll     *ui.ScrollState

	// Composer sheets.
	attachSheet   *ui.Signal[bool]
	drivePicker   *ui.Signal[bool]
	driveQuery    *ui.Signal[string]
	textEdit      *ui.Signal[bool]
	textEditIdx   *ui.Signal[int]
	textEditBody  *ui.Signal[string]
	readTextOpen  *ui.Signal[bool]
	readTextTitle *ui.Signal[string]
	readTextBody  *ui.Signal[string]
	linkID        *ui.Signal[string]
	driveFiles    *asyncVal[[]network.DriveFile]
	imageCache    map[string]*ui.Bitmap
}

func newConversationUI(c *ui.Context, app *App) *conversationUI {
	u := &conversationUI{
		app: app, c: c, chat: app.chat,
		composer:      ui.NewSignal(""),
		mobileChat:    ui.NewSignal(false),
		collapsed:     ui.NewSignal(false),
		dirSheet:      ui.NewSignal(false),
		searchMode:    ui.NewSignal(false),
		scroll:        ui.NewScrollState(),
		attachSheet:   ui.NewSignal(false),
		drivePicker:   ui.NewSignal(false),
		driveQuery:    ui.NewSignal(""),
		textEdit:      ui.NewSignal(false),
		textEditIdx:   ui.NewSignal(-1),
		textEditBody:  ui.NewSignal(""),
		readTextOpen:  ui.NewSignal(false),
		readTextTitle: ui.NewSignal(""),
		readTextBody:  ui.NewSignal(""),
		linkID:        ui.NewSignal(""),
		imageCache:    map[string]*ui.Bitmap{},
	}
	u.dir = newDirectory(c, app, directoryCallbacks{
		activeAgent:   func() string { return app.chat.state.Get().AgentID },
		activeConv:    func() string { return app.chat.state.Get().ConversationID },
		busy:          func() bool { return app.chat.state.Get().Busy },
		onSelectAgent: func(id string) { u.openAgentMain(id) },
		onSelectConv: func(conv network.Conversation) {
			u.mobileChat.Set(true)
			app.chat.openConversation(conv.ID, conv.AgentID)
		},
		onInbox:    func() { app.inboxOpen.Set(true) },
		onSettings: func() { app.router.Push(pathSettings) },
		onOpenConvID: func(id, agentID string) {
			u.mobileChat.Set(true)
			app.chat.openConversation(id, agentID)
		},
	})
	var driveMu sync.Mutex
	driveQueryText := ""
	u.driveFiles = newAsync(c, func(ctx context.Context) ([]network.DriveFile, error) {
		driveMu.Lock()
		q := driveQueryText
		driveMu.Unlock()
		files, err := app.client.ListDriveFiles(ctx, q, 0, 60)
		if err != nil {
			return nil, err
		}
		var out []network.DriveFile
		for _, f := range files {
			if f.IsImage() {
				out = append(out, f)
			}
		}
		return out, nil
	})
	watchChange(u.driveQuery, func(now, prev string) {
		driveMu.Lock()
		driveQueryText = now
		driveMu.Unlock()
		u.driveFiles.reload()
	})
	return u
}

// conversationPage is the conversation route.
func (a *App) conversationPage(r *ui.Route) {
	c := ui.Current()
	u := newConversationUI(c, a)
	chat := a.chat

	// Auto-scroll the thread to the newest message.
	prevCount, prevLen := 0, 0
	ui.Effect(func() {
		state := chat.state.Get()
		count, textLen := len(state.Bubbles), 0
		for _, b := range state.Bubbles {
			textLen += len(b.Text)
		}
		if count == 0 {
			prevCount, prevLen = 0, 0
			return
		}
		if count > prevCount || textLen > prevLen {
			u.scroll.ScrollTo(0, 1<<20, ui.Animation{Duration: 160 * time.Millisecond, Ease: ui.EaseOutCubic})
		}
		prevCount, prevLen = count, textLen
	})

	// Opening a thread from the inbox (or a fork) brings the chat forward on
	// narrow windows too.
	lastConv := ""
	ui.Effect(func() {
		id := chat.state.Get().ConversationID
		if id != "" && id != lastConv {
			u.mobileChat.Set(true)
		}
		lastConv = id
	})

	// On wide layouts the first agent's main thread opens automatically.
	autoOpened := false
	ui.Effect(func() {
		auth := a.authSig.Get()
		agents := u.dir.agents.Val.Get()
		probe := a.personadSig.Get()
		authenticated := auth.Status == AuthSignedIn || (probe != nil && probe.Status.Paired)
		if !authenticated {
			autoOpened = false
			return
		}
		if autoOpened || c.Size().Get().Width < wideConversationWidth || len(agents) == 0 {
			return
		}
		snap := ui.Untrack(func() *chatState { return chat.state.Peek() })
		if snap.Busy || snap.ConversationID != "" || snap.LoadingConversation || snap.Unauthorized {
			return
		}
		agentID := snap.AgentID
		if agentID == "" {
			agentID = agents[0].ID
		}
		autoOpened = true
		c.Post(func() {
			if chat.state.Peek().ConversationID == "" && !chat.state.Peek().LoadingConversation {
				chat.selectAgent(agentID)
				chat.ensureMainConversation(agentID)
			}
		})
	})

	u.rootModals()
	ui.DynamicOn(u.rootKey, func(string) { u.root() })
}

func (u *conversationUI) rootModals() {
	u.dir.modals()
	u.openModal(u.dirSheet, func(open *ui.Signal[bool]) {
		iui.SheetScaffold(open, iui.SheetScaffoldOptions{Title: loc("conversations"), HeightFactor: 0.8}, func() {
			ui.Column().Style(s.Of(s.Width(s.Fill), s.Height(s.Fill))).Children(func() {
				u.dir.view(true, snyaSurfaceLow)
			})
		})
	})
	u.attachmentModals()
}

func (u *conversationUI) openModal(sig *ui.Signal[bool], build func(open *ui.Signal[bool])) {
	u.app.openModal(sig, build)
}

func (u *conversationUI) rootKey() string {
	auth := u.app.authSig.Get()
	state := u.chat.state.Get()
	unauthorized := auth.Status != AuthSignedIn && !u.app.authenticated()
	if state.Unauthorized {
		unauthorized = true
	}
	if unauthorized {
		return "unauthorized|" + itoa(int(auth.Status)) + "|" + strconv.FormatBool(state.Unauthorized)
	}
	wide := u.c.Size().Get().Width >= wideConversationWidth
	if wide {
		// Collapsed state is left out so the sidebar stays mounted and its
		// width morphs; resizing still rebuilds the split layout.
		return "wide|" + itoa(int(float64(u.c.Size().Peek().Width)))
	}
	if u.mobileChat.Get() {
		return "thread"
	}
	return "hub|" + strconv.FormatBool(u.searchMode.Get())
}

func (u *conversationUI) root() {
	box := ui.Box().Style(s.Of(s.Width(s.Fill), s.Height(s.Fill), s.Background(snyaSurfaceLow)))
	box.Children(func() {
		auth := u.app.authSig.Get()
		unauthorized := auth.Status != AuthSignedIn && !u.app.authenticated()
		state := u.chat.state.Get()
		if !unauthorized && state.Unauthorized {
			unauthorized = true
		}
		if unauthorized {
			agentName := u.activeAgentName()
			onRetry := func() {}
			if state.Unauthorized {
				onRetry = func() {
					u.chat.clearUnauthorized()
					if id := u.activeAgentID(); id != "" {
						u.chat.ensureMainConversation(id)
					}
				}
			}
			u.app.unauthorizedView(agentName, onRetry)
			return
		}
		wide := u.c.Size().Get().Width >= wideConversationWidth
		switch {
		case wide:
			ui.Row().Style(s.Of(
				s.Width(s.Fill), s.Height(s.Fill), s.Direction(s.Horizontal), s.Background(snyaSurface),
			)).Children(func() {
				u.sidebar()
				u.thread(false)
			})
		case u.mobileChat.Get():
			u.thread(true)
		default:
			u.hub()
		}
	})
}

func (a *App) unauthorizedView(agentName string, onRetry func()) ui.Element {
	box := ui.Box().Style(s.Of(s.Width(s.Fill), s.Height(s.Fill), s.Background(snyaSurfaceLow), s.Align(s.Center), s.Justify(s.Center), s.Padding(24)))
	box.Children(func() {
		ui.Dynamic(func() {
			col := ui.Column().Style(s.Of(s.Width(s.Fill), s.MaxWidth(420), s.Gap(12), s.Align(s.Center)))
			col.Children(func() {
				iui.GlyphIcon(icons.MaterialLock).Element(44).Style(s.TextColor(snyaOnVariant))
				ui.Text(loc("unauthorized")).Style(s.Of(titleStyle(18), s.TextAlign(s.Center)))
				signedOut := a.authSig.Get().Status != AuthSignedIn && !a.authenticated()
				key := "solarNetworkRefusedSignInAgain"
				if signedOut {
					key = "sessionEndedSignInToTalk"
				}
				ui.Text(locf(key, map[string]any{"name": agentName})).Style(s.Of(smallStyle(), s.TextAlign(s.Center)))
				a.signInPanel(ui.Current())
				if onRetry != nil {
					iui.ButtonQuiet(loc("tryAgain"), iui.ButtonOptions{OnClick: onRetry})
				}
			})
		})
	})
	return box
}

const (
	sidebarWidth     float32 = 292
	sidebarRailWidth float32 = 68
)

func (u *conversationUI) sidebar() {
	// One column that morphs between the full directory and the icon rail.
	// Both contents are fixed-width layers in a start-aligned stack: the
	// outer width animates and clips them, while the leaving layer fades out
	// and the entering one fades in. The rail is the deepest surface, with
	// the reading pane and its cards one tone above it.
	side := ui.Box().Style(s.Of(
		s.Width(func() float32 {
			if u.collapsed.Get() {
				return sidebarRailWidth
			}
			return sidebarWidth
		}),
		s.Height(s.Fill), s.NoShrink(true), s.Overflow(s.Clip),
		s.Background(snyaSurface),
		iui.PaneMotion,
	))
	side.Children(func() {
		ui.ZStack().Style(s.Of(
			s.Width(s.Fill), s.Height(s.Fill),
			s.Align(s.Start), s.Justify(s.Start), s.Overflow(s.Clip),
		)).Children(func() {
			ui.Show(func() bool { return !u.collapsed.Get() }, func() {
				expanded := ui.Column().Style(s.Of(
					s.Width(sidebarWidth), s.Height(s.Fill), s.Padding(10, 8), s.Gap(4),
					iui.ContentMotion, s.Enter(s.Opacity(0)), s.Exit(s.Opacity(0)),
				))
				expanded.Children(func() {
					ui.Dynamic(func() {
						busy := u.chat.state.Get().Busy
						ui.Row().Style(s.Of(s.Width(s.Fill), s.Direction(s.Horizontal), s.Align(s.Center), s.Justify(s.SpaceBetween), s.Padding(6, 4, 2, 6))).Children(func() {
							newBtn := ui.ButtonBase().Label(loc("newChat")).Style(s.Of(
								s.Direction(s.Horizontal), s.Align(s.Center), s.Justify(s.Center), s.Gap(6),
								s.Width(s.Fit), s.NoShrink(true), s.MinHeight(36), s.Padding(6, 10),
								s.Radius(iui.RadiusCapsule),
								s.Font(iui.FontSans), s.FontSize(12.5), s.FontWeight(s.Semibold), s.LineHeight(1.3),
								s.Background(s.Transparent), s.TextColor(iui.Dim),
								s.Hover(s.Background(iui.PillBg), s.TextColor(iui.BaseContent)),
								s.Pressed(s.Background(iui.PillBg), s.Y(1)),
								s.Disabled(s.Opacity(0.5)),
								iui.ButtonMotion,
							))
							newBtn.OnClick(u.newChat)
							if busy {
								newBtn.Disabled(true)
							}
							newBtn.Children(func() {
								iui.GlyphIcon(icons.MaterialEditSquare).Element(16).Style(s.Of(s.Width(16), s.Height(16), s.NoShrink(true)))
								ui.Text(loc("newChat")).Style(s.Of(s.SingleLine(true)))
							})
							iui.IconButton(loc("collapseSidebar"), iui.GlyphIcon(icons.MaterialMenuOpen), iui.ButtonOptions{
								Kind: iui.KindQuiet, Size: iui.SizeSmall, OnClick: func() { u.collapsed.Set(true) },
							})
						})
					})
					u.dir.view(true, snyaSurface)
					ui.Dynamic(func() {
						ui.Column().Style(s.Of(s.Width(s.Fill), s.Padding(4, 4, 4, 4), s.Gap(2))).Children(func() {
							u.sidebarFooter()
						})
					})
				})
			})
			ui.Show(func() bool { return u.collapsed.Get() }, func() {
				rail := ui.Column().Style(s.Of(
					s.Width(sidebarRailWidth), s.Height(s.Fill), s.Padding(10, 6), s.Gap(8), s.Align(s.Center),
					iui.ContentMotion, s.Enter(s.Opacity(0)), s.Exit(s.Opacity(0)),
				))
				rail.Children(func() {
					ui.Dynamic(func() {
						iui.IconButton(loc("expandSidebar"), iui.GlyphIcon(icons.MaterialChevronRight), iui.ButtonOptions{
							Kind: iui.KindQuiet, OnClick: func() { u.collapsed.Set(false) },
						})
						state := u.chat.state.Get()
						iui.IconButton(loc("newChat"), iui.GlyphIcon(icons.MaterialEditSquare), iui.ButtonOptions{
							Kind: iui.KindQuiet, Disabled: state.Busy, OnClick: u.newChat,
						})
						for _, a := range u.dir.agents.Val.Get() {
							agent := a
							selected := agent.ID == state.AgentID
							btn := ui.ButtonBase().Label(mustAgentName(agent)).Style(s.Of(
								s.Width(44), s.Height(44), s.Radius(14), s.Align(s.Center), s.Justify(s.Center),
								s.Dynamic(func() s.Attr {
									if agent.ID == u.chat.state.Get().AgentID {
										return s.Of(s.Background(snyaSecondaryCont.Alpha(0.7)))
									}
									return s.Of(s.Background(s.Transparent), s.Hover(s.Background(snyaSurfaceHigh)))
								}),
							))
							btn.OnClick(func() { u.openAgentMain(agent.ID) })
							btn.Children(func() { agentAvatar(agent.ID, 34, state.Busy && selected, selected, false) })
						}
						ui.Box().Style(s.Of(s.Height(s.Fill)))
					})
				})
			})
		})
	})
}

func (u *conversationUI) sidebarFooter() {
	app := u.app
	inboxCount := len(u.dir.inbox.Val.Get().Items)
	row := ui.ButtonBase().Label(loc("inbox")).Style(s.Of(
		s.Width(s.Fill), s.Direction(s.Horizontal), s.Align(s.Center), s.Gap(10),
		s.Padding(8, 10), s.Radius(14), s.Background(s.Transparent), s.Hover(s.Background(snyaSurfaceHigh)),
	))
	row.OnClick(func() { app.inboxOpen.Set(true) })
	row.Children(func() {
		iui.GlyphIcon(icons.MaterialInbox).Element(18).Style(s.TextColor(snyaOnVariant))
		ui.Text(loc("inbox")).Style(s.Of(bodyStyle(), s.FontWeight(s.Semibold), s.Grow(1)))
		if inboxCount > 0 {
			ui.Text(itoa(inboxCount)).Style(s.Of(smallStyle(), s.Background(snyaPrimaryCont), s.TextColor(snyaOnPrimaryCont), s.Padding(2, 8), s.Radius(10)))
		}
	})
	user := app.authUser()
	acct := ui.ButtonBase().Label(loc("settings")).Style(s.Of(
		s.Width(s.Fill), s.Direction(s.Horizontal), s.Align(s.Center), s.Gap(10),
		s.Padding(8, 10), s.Radius(14), s.Background(s.Transparent), s.Hover(s.Background(snyaSurfaceHigh)),
	))
	acct.OnClick(func() { app.router.Push(pathSettings) })
	acct.Children(func() {
		accountAvatar(user, 26)
		ui.Text(func() string {
			if user != nil && trimSpace(user.Name) != "" {
				return trimSpace(user.Name)
			}
			return loc("settings")
		}).Style(s.Of(bodyStyle(), s.FontWeight(s.Semibold), s.Grow(1), s.MinWidth(0), s.SingleLine(true)))
		iui.GlyphIcon(icons.MaterialTune).Element(16).Style(s.TextColor(snyaOnVariant))
	})
}

func (u *conversationUI) hubKey() string {
	st := u.chat.state.Get()
	auth := u.app.authSig.Get()
	inbox := len(u.dir.inbox.Val.Get().Items)
	return strconv.FormatBool(u.searchMode.Get()) + "|" + strconv.FormatBool(st.Busy) + "|" + itoa(inbox) + "|" + auth.User.Name + "|" + auth.User.PictureID
}

func (u *conversationUI) hub() {
	root := ui.Column().Style(s.Of(s.Width(s.Fill), s.Height(s.Fill), s.Background(snyaSurfaceLow)))
	root.Children(func() {
		ui.DynamicOn(u.hubKey, func(string) { u.hubHeader() })
		u.dir.view(false, snyaSurfaceLow)
	})
}

// hubHeader is the main screen's split pill header: the account leading
// circle, the app capsule (or search capsule while searching), and the
// trailing actions capsule.
func (u *conversationUI) hubHeader() {
	app := u.app
	opts := iui.PillHeaderOptions{
		Leading: func() {
			acct := ui.ButtonBase().Label(loc("settings")).Tooltip(loc("settings")).Style(s.Of(
				s.Width(s.Fill), s.Height(s.Fill), s.Radius(iui.RadiusCapsule),
				s.Align(s.Center), s.Justify(s.Center),
				s.Background(s.Transparent), s.Hover(s.Background(iui.PillBg)),
				iui.ButtonMotion,
			))
			acct.OnClick(func() { app.router.Push(pathSettings) })
			acct.Children(func() { accountAvatar(app.authUser(), 34) })
		},
	}
	if u.searchMode.Get() {
		opts.Content = func() {
			ui.Row().Style(s.Of(
				s.Direction(s.Horizontal), s.Height(s.Fill), s.MinWidth(0),
				s.Align(s.Center), s.Gap(8), s.Padding(0, 12),
				s.Width(func() float32 {
					w := u.c.Size().Get().Width - 136
					if w > 320 {
						w = 320
					}
					if w < 120 {
						w = 120
					}
					return w
				}),
			)).Children(func() {
				iui.GlyphIcon(icons.MaterialSearch).Element(18).Style(s.Of(
					s.Width(18), s.Height(18), s.NoShrink(true), s.TextColor(iui.Dim),
				))
				in := ui.TextInputBase(u.dir.search)
				in.CaretGlide(iui.CaretGlideDuration)
				in.Label(loc("actionSearch"))
				in.Placeholder(loc("actionSearch"))
				in.Search()
				in.FocusRing(false)
				in.BaseStyle(s.Of(
					s.Grow(1), s.MinWidth(0), s.Height(38), s.Padding(0),
					s.Background(s.Transparent), s.BorderWidth(0),
					s.Font(iui.FontSans), s.FontSize(13.5), s.LineHeight(1.3),
					s.TextColor(iui.BaseContent), s.CaretColor(iui.Primary),
					s.PlaceholderColor(iui.Dim.Alpha(0.8)),
				))
				in.OnTextKey(func(k ui.TextKey) bool {
					if k.Key == ui.KeyEscape && k.Mods == 0 {
						u.dir.search.Set("")
						return true
					}
					return false
				})
			})
		}
		opts.Trailing = func() {
			iui.PillHeaderAction(loc("close"), iui.GlyphIcon(icons.MaterialClose), func() {
				u.searchMode.Set(false)
				u.dir.search.Set("")
			})
		}
		iui.PillHeader(opts)
		return
	}
	opts.Title = loc("appNameSnya")
	opts.Trailing = func() {
		iui.PillHeaderAction(loc("actionSearch"), iui.GlyphIcon(icons.MaterialSearch), func() {
			u.searchMode.Set(true)
		})
		inboxCount := len(u.dir.inbox.Val.Get().Items)
		label := loc("inbox")
		if inboxCount > 0 {
			label = loc("inbox") + " (" + itoa(inboxCount) + ")"
		}
		iui.PillHeaderAction(label, iui.GlyphIcon(icons.MaterialInbox), func() {
			app.inboxOpen.Set(true)
		})
		newBtn := iui.PillHeaderAction(loc("newChat"), iui.GlyphIcon(icons.MaterialEditSquare), u.newChat)
		if u.chat.state.Get().Busy {
			newBtn.Disabled(true)
			newBtn.Style(s.Of(s.Disabled(s.Opacity(0.45))))
		}
	}
	iui.PillHeader(opts)
}

// openAgentMain goes to an agent's main conversation from anywhere: from
// another agent, from an empty draft, or back from one of its threads when
// the same agent's row is tapped again.
func (u *conversationUI) openAgentMain(agentID string) {
	if agentID == "" || u.chat.state.Peek().Busy {
		return
	}
	state := u.chat.state.Peek()
	u.mobileChat.Set(true)
	if state.AgentID == agentID && state.ConversationID != "" &&
		isMainOf(u.dir.convs.Val.Peek(), state.ConversationID, agentID) {
		return
	}
	if state.AgentID != agentID {
		u.chat.selectAgent(agentID)
	}
	u.chat.openMainConversation(agentID)
}

func (u *conversationUI) newChat() {
	if u.chat.state.Get().Busy {
		return
	}
	u.chat.newConversation()
	if u.chat.state.Peek().AgentID == "" {
		if agents := u.dir.agents.Val.Peek(); len(agents) > 0 {
			u.chat.selectAgent(agents[0].ID)
		}
	}
	u.mobileChat.Set(true)
}

func (u *conversationUI) activeAgentID() string {
	if id := u.chat.state.Get().AgentID; id != "" {
		return id
	}
	if agents := u.dir.agents.Val.Peek(); len(agents) > 0 {
		return agents[0].ID
	}
	return ""
}

func (u *conversationUI) activeAgent() *network.Agent {
	id := u.activeAgentID()
	for _, a := range u.dir.agents.Val.Get() {
		if a.ID == id {
			cp := a
			return &cp
		}
	}
	return nil
}

func (u *conversationUI) activeAgentName() string {
	if a := u.activeAgent(); a != nil {
		return mustAgentName(*a)
	}
	return loc("conversation")
}

func (u *conversationUI) activeAgentDescription() string {
	if a := u.activeAgent(); a != nil {
		if trimSpace(a.Description) != "" {
			return trimSpace(a.Description)
		}
	}
	return ""
}

func (a *App) authUser() *network.User {
	st := a.authSig.Peek()
	if st.Status == AuthSignedIn {
		u := st.User
		return &u
	}
	return nil
}

func (u *conversationUI) headerKey() string {
	st := u.chat.state.Get()
	prefs := u.app.prefs.Signal().Get()
	inbox := len(u.dir.inbox.Val.Get().Items)
	return u.activeAgentID() + "|" + u.activeAgentName() + "|" + strconv.FormatBool(st.Busy) + "|" + itoa(inbox) + "|" + prefs.Model + "|" + prefs.ReasoningToken + "|" + u.activeAgentDescription()
}

// thread renders the chat pane.
func (u *conversationUI) thread(narrow bool) {
	rootStyle := []s.Attr{s.Grow(1), s.MinWidth(0), s.Height(s.Fill), s.Background(snyaSurfaceLow)}
	if !narrow {
		// The reading pane rounds into the rail at its top-left corner; the
		// row behind it is the rail's tone so the notch reads as the rail
		// wrapping around the pane.
		rootStyle = append(rootStyle, s.Radius(snyaRadiusCard, 0, 0, 0), s.Overflow(s.Clip))
	}
	root := ui.Column().Style(s.Of(rootStyle...))
	root.Children(func() {
		ui.DynamicOn(u.headerKey, func(string) { u.header(narrow) })
		ui.Dynamic(func() {
			state := u.chat.state.Get()
			if state.Err != "" {
				errBar := ui.Row().Style(s.Of(
					s.Width(s.Fill), s.Margin(16, 16, 4, 16), s.Background(snyaErrorCont),
					s.Radius(16), s.Padding(0, 6, 0, 16), s.Direction(s.Horizontal), s.Align(s.Center), s.Gap(8),
				))
				errBar.Children(func() {
					iui.GlyphIcon(icons.MaterialError).Element(18).Style(s.TextColor(snyaOnErrorCont))
					ui.Text(state.Err).Style(s.Of(smallStyle(), s.TextColor(snyaOnErrorCont), s.Grow(1)))
					iui.IconButton(loc("close"), iui.GlyphIcon(icons.MaterialClose), iui.ButtonOptions{
						Kind: iui.KindQuiet, Size: iui.SizeXSmall, OnClick: func() { u.chat.dismissError() },
					})
				})
			}
		})
		u.messageList(narrow)
		ui.DynamicOn(u.pendingKey, func(string) { u.pendingPrompts() })
		u.composerView()
	})
}

func (u *conversationUI) header(narrow bool) {
	app := u.app
	agent := u.activeAgent()
	name := u.activeAgentName()
	subtitle := u.headerSubtitle(agent)
	opts := iui.PillHeaderOptions{
		Content: func() {
			agentID := ""
			if agent != nil {
				agentID = agent.ID
			}
			busy := u.chat.state.Get().Busy
			ui.Row().Style(s.Of(
				s.Direction(s.Horizontal), s.Height(s.Fill), s.MinWidth(0),
				s.Align(s.Center), s.Gap(8), s.Padding(0, 12),
			)).Children(func() {
				agentAvatar(agentID, 34, busy, true, false)
				ui.Column().Style(s.Of(s.Grow(1), s.MinWidth(0), s.Gap(0))).Children(func() {
					ui.Text(name).Style(s.Of(titleStyle(15), s.SingleLine(true)))
					if subtitle != "" {
						ui.Text(subtitle).Style(s.Of(smallStyle(), s.FontSize(11), s.SingleLine(true)))
					}
				})
			})
		},
	}
	if narrow {
		opts.Leading = func() {
			iui.PillNavButton(loc("back"), iui.GlyphIcon(icons.MaterialArrowBack), func() {
				u.mobileChat.Set(false)
			})
		}
		// On wide layouts these live in the sidebar; keep them in the trailing
		// capsule only when the sidebar is not showing.
		opts.Trailing = func() {
			iui.PillHeaderAction(loc("conversations"), iui.GlyphIcon(icons.MaterialChat), func() {
				u.dirSheet.Set(true)
			})
			inboxCount := len(u.dir.inbox.Val.Get().Items)
			label := loc("inbox")
			if inboxCount > 0 {
				label = loc("inbox") + " (" + itoa(inboxCount) + ")"
			}
			iui.PillHeaderAction(label, iui.GlyphIcon(icons.MaterialInbox), func() {
				app.inboxOpen.Set(true)
			})
			newBtn := iui.PillHeaderAction(loc("newChat"), iui.GlyphIcon(icons.MaterialEditSquare), u.newChat)
			if u.chat.state.Get().Busy {
				newBtn.Disabled(true)
				newBtn.Style(s.Of(s.Disabled(s.Opacity(0.45))))
			}
		}
	}
	iui.PillHeader(opts)
}

func narrowPadding(narrow bool, pad float32) float32 {
	if narrow {
		return 4
	}
	return pad
}

func (u *conversationUI) headerSubtitle(agent *network.Agent) string {
	state := u.chat.state.Get()
	if state.Busy {
		return loc("thinkingStatus")
	}
	prefs := u.app.prefs.Signal().Get()
	model := trimSpace(prefs.Model)
	reasoning := store.ReasoningFromToken(prefs.ReasoningToken)
	active := reasoning.Token == "low" || reasoning.Token == "medium" || reasoning.Token == "high"
	if active && model != "" {
		return reasoning.Label + " · " + model
	}
	if active {
		return locf("reasoningEffortShort", map[string]any{"level": reasoning.Label})
	}
	if model != "" {
		return model
	}
	if agent != nil && trimSpace(agent.Description) != "" {
		return trimSpace(agent.Description)
	}
	return u.activeAgentDescription()
}

func (u *conversationUI) messageList(narrow bool) {
	host := ui.Box().Style(s.Of(s.Width(s.Fill), s.Grow(1), s.MinHeight(0), s.Align(s.Center)))
	host.Children(func() {
		wrap := ui.Box().Style(s.Of(s.Width(s.Fill), s.Height(s.Fill), s.MaxWidth(760)))
		wrap.Children(func() {
			iui.ScrollView(iui.ScrollOptions{State: u.scroll, Extent: 18, Color: snyaSurfaceLow}, func() {
				ui.Dynamic(func() {
					state := u.chat.state.Get()
					if state.LoadingConversation {
						centeredSpinner("Loading conversation")
						return
					}
					if len(state.Bubbles) == 0 {
						if !state.Busy {
							u.welcomeState()
						}
						return
					}
					pad := float32(16)
					if narrow {
						pad = 14
					}
					col := ui.Column().Style(s.Of(s.Width(s.Fill), s.Padding(8, pad, 16, pad), s.Gap(10)))
					col.Children(func() {
						var lastTime *time.Time
						for _, b := range state.Bubbles {
							if b.Kind != bubbleThinking && b.Kind != bubbleTool && b.Time != nil {
								if lastTime == nil || b.Time.Sub(*lastTime) > 10*time.Minute || lastTime.Sub(*b.Time) > 10*time.Minute {
									timeDivider(*b.Time)
								}
								lastTime = b.Time
							}
							u.bubbleRow(b)
						}
						if state.Busy && len(state.Bubbles) > 0 && state.Bubbles[len(state.Bubbles)-1].Kind == bubbleUser {
							typingRow()
						}
					})
				})
			})
		})
	})
}

func typingRow() {
	row := ui.Row().Style(s.Of(s.Width(s.Fill), s.Direction(s.Horizontal), s.Align(s.Center), s.Gap(8), s.Padding(4, 0)))
	row.Children(func() {
		iui.TypingDots(iui.TypingDotsOptions{Label: loc("thinkingStatus")})
	})
}

func timeDivider(t time.Time) {
	label := relativeTime(t)
	if time.Since(t) > 12*time.Hour {
		label = t.Format("2006-01-02 15:04")
	}
	ui.Box().Style(s.Of(s.Width(s.Fill), s.Align(s.Center), s.Padding(8, 0, 8, 0))).Children(func() {
		ui.Text(label).Style(s.Of(smallStyle(), s.FontSize(11), s.Background(snyaSurfaceHigh), s.Padding(4, 10), s.Radius(10)))
	})
}

func (u *conversationUI) welcomeState() {
	agent := u.activeAgent()
	agentID, name, desc := "", u.activeAgentName(), ""
	if agent != nil {
		agentID = agent.ID
		desc = trimSpace(agent.Description)
	}
	box := ui.Box().Style(s.Of(s.Width(s.Fill), s.Padding(32), s.Align(s.Center), s.Justify(s.Center)))
	box.Children(func() {
		col := ui.Column().Style(s.Of(s.Width(s.Fill), s.MaxWidth(420), s.Align(s.Center), s.Gap(12)))
		col.Children(func() {
			agentAvatar(agentID, 76, false, false, false)
			ui.Text(name).Style(s.Of(titleStyle(22), s.TextAlign(s.Center)))
			if desc == "" {
				desc = locf("sendMessageToStart", map[string]any{"name": name})
			}
			ui.Text(desc).Style(s.Of(bodyStyle(), s.TextColor(snyaOnVariant), s.TextAlign(s.Center), s.LineHeight(1.5)))
		})
	})
}

func (u *conversationUI) pendingKey() string {
	state := u.chat.state.Get()
	var b strings.Builder
	b.WriteString(itoa(len(state.Pending)))
	if q := state.PendingQuestion; q != nil {
		b.WriteString("|q:" + q.RunID + ":" + q.JobID)
		for _, qq := range q.Questions {
			b.WriteString("," + qq.ID)
		}
	}
	if ap := state.PendingApproval; ap != nil {
		b.WriteString("|a:" + ap.Name + "|" + ap.ToolCallID + "|" + ap.RunID)
	}
	if pc := state.PendingContinue; pc != nil {
		b.WriteString("|c:" + pc.Message)
	}
	return b.String()
}

// pendingPrompts renders ask_user, approval and continue cards above the
// composer while the open run waits.
func (u *conversationUI) pendingPrompts() {
	chat := u.chat
	state := chat.state.Get()
	if q := state.PendingQuestion; q != nil {
		ui.Box().Style(s.Of(s.Width(s.Fill), s.Align(s.Center))).Children(func() {
			ui.Column().Style(s.Of(s.Width(s.Fill), s.MaxWidth(760), s.Padding(12, 16, 8, 16))).Children(func() {
				ui.Column().Style(s.Of(
					s.Width(s.Fill), s.Background(snyaSurfaceMid), s.Radius(16), s.Padding(10, 14), s.Gap(10),
				)).Children(func() {
					ui.Row().Style(s.Of(s.Width(s.Fill), s.Direction(s.Horizontal), s.Align(s.Center), s.Gap(8))).Children(func() {
						iui.GlyphIcon(icons.MaterialPsychology).Element(18).Style(s.TextColor(snyaPrimary))
						ui.Text(loc("agentAsking")).Style(s.Of(bodyStyle(), s.FontWeight(s.Semibold), s.Grow(1)))
					})
					askUserForm(u.c, q.Questions, func(answers []network.AskUserAnswer) error {
						chat.answerPendingQuestion(answers)
						return nil
					})
				})
			})
		})
	}
	if ap := state.PendingApproval; ap != nil && ap.Name != "" {
		ui.Box().Style(s.Of(s.Width(s.Fill), s.Align(s.Center))).Children(func() {
			ui.Column().Style(s.Of(s.Width(s.Fill), s.MaxWidth(760), s.Padding(8, 16, 0, 16))).Children(func() {
				ui.Column().Style(s.Of(
					s.Width(s.Fill), s.Background(snyaSurfaceMid), s.Radius(16), s.Padding(16), s.Gap(8),
				)).Children(func() {
					ui.Row().Style(s.Of(s.Width(s.Fill), s.Direction(s.Horizontal), s.Align(s.Center), s.Gap(8))).Children(func() {
						iui.GlyphIcon(icons.MaterialVerifiedUser).Element(18).Style(s.TextColor(snyaPrimary))
						ui.Text(loc("toolApprovalRequired")).Style(s.Of(bodyStyle(), s.FontWeight(s.Semibold), s.Grow(1)))
					})
					ui.Text(locf("toolLabel", map[string]any{"tool": ap.Name})).Style(s.Of(bodyStyle(), s.FontWeight(s.Semibold)))
					if ap.Reason != "" {
						ui.Text(ap.Reason).Style(smallStyle())
					}
					if len(ap.Args) > 0 {
						if argsJSON, err := json.MarshalIndent(ap.Args, "", "  "); err == nil {
							ui.Text(string(argsJSON)).Style(monoStyle(11))
						}
					}
					ui.Row().Style(s.Of(s.Width(s.Fill), s.Direction(s.Horizontal), s.Justify(s.End), s.Gap(8))).Children(func() {
						iui.ButtonQuiet(loc("deny"), iui.ButtonOptions{OnClick: func() { chat.decidePendingApproval(false) }})
						iui.ButtonPrimary(loc("approve"), iui.ButtonOptions{OnClick: func() { chat.decidePendingApproval(true) }})
					})
				})
			})
		})
	}
	if pc := state.PendingContinue; pc != nil {
		ui.Box().Style(s.Of(s.Width(s.Fill), s.Align(s.Center))).Children(func() {
			ui.Column().Style(s.Of(s.Width(s.Fill), s.MaxWidth(760), s.Padding(8, 16, 0, 16))).Children(func() {
				ui.Column().Style(s.Of(
					s.Width(s.Fill), s.Background(snyaSurfaceMid), s.Radius(16), s.Padding(16), s.Gap(8),
				)).Children(func() {
					ui.Row().Style(s.Of(s.Width(s.Fill), s.Direction(s.Horizontal), s.Align(s.Center), s.Gap(8))).Children(func() {
						iui.GlyphIcon(icons.MaterialStopCircle).Element(18).Style(s.TextColor(snyaPrimary))
						ui.Text(loc("runPaused")).Style(s.Of(bodyStyle(), s.FontWeight(s.Semibold), s.Grow(1)))
					})
					msg := trimSpace(pc.Message)
					if msg == "" {
						msg = loc("runPausedDescription")
					}
					ui.Text(msg).Style(smallStyle())
					ui.Row().Style(s.Of(s.Width(s.Fill), s.Direction(s.Horizontal), s.Justify(s.End))).Children(func() {
						iui.ButtonPrimary(loc("continueRun"), iui.ButtonOptions{OnClick: func() { chat.continuePendingRun() }})
					})
				})
			})
		})
	}
}
