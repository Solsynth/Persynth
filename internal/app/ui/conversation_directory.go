package ui

import (
	"context"
	"errors"
	"fmt"
	"math"
	"strings"
	"time"

	"snya/internal/network"

	"src.solsynth.dev/islandui/iuf/blueprints/iui"
	"src.solsynth.dev/islandui/iuf/i18n"
	"src.solsynth.dev/islandui/iuf/icons"
	s "src.solsynth.dev/islandui/iuf/style"
	"src.solsynth.dev/islandui/iuf/ui"
)

const archivedSectionKey = "__archived__"

type directoryCallbacks struct {
	activeAgent   func() string
	activeConv    func() string
	busy          func() bool
	onSelectAgent func(agentID string)
	onSelectConv  func(conv network.Conversation)
	onInbox       func()
	onSettings    func()
	onOpenConvID  func(id, agentID string)
}

type conversationDirectory struct {
	c   *ui.Context
	app *App
	cb  directoryCallbacks

	agents *asyncVal[[]network.Agent]
	convs  *asyncVal[[]network.Conversation]
	groups *asyncVal[[]network.ConversationGroup]
	inbox  *asyncVal[network.AgentInbox]

	search   *ui.Signal[string]
	selected *ui.Signal[[]string]
	expanded *ui.Signal[[]string]
	scroll   *ui.ScrollState

	pickOpen *ui.Signal[bool]
	pickIDs  []string
}

func newDirectory(c *ui.Context, app *App, cb directoryCallbacks) *conversationDirectory {
	d := &conversationDirectory{
		c: c, app: app, cb: cb,
		search:   ui.NewSignal(""),
		selected: ui.NewSignalFunc([]string(nil), sameStrings),
		expanded: ui.NewSignalFunc([]string(nil), sameStrings),
		scroll:   ui.NewScrollState(),
		pickOpen: ui.NewSignal(false),
	}
	d.agents = newSharedAsync(c, app, []string{"agents"}, app.client.ListAgents)
	d.convs = newSharedAsync(c, app, []string{"conversations"}, func(ctx context.Context) ([]network.Conversation, error) {
		return app.client.ListConversations(ctx, network.ConversationListOptions{Take: 100})
	})
	d.groups = newSharedAsync(c, app, []string{"conversation_groups"}, app.client.ListConversationGroups)
	d.inbox = newSharedAsync(c, app, []string{"inbox"}, func(ctx context.Context) (network.AgentInbox, error) {
		return app.client.ListAgentInbox(ctx, "")
	})
	return d
}

func sameStrings(a, b []string) bool {
	if len(a) != len(b) {
		return false
	}
	for i := range a {
		if a[i] != b[i] {
			return false
		}
	}
	return true
}

func (d *conversationDirectory) refresh() {
	d.app.invalidate("conversations")
	d.app.invalidate("conversation_groups")
}

func (d *conversationDirectory) toggleSelected(id string) {
	cur := d.selected.Peek()
	if containsString(cur, id) {
		d.selected.Set(removeString(cur, id))
		return
	}
	d.selected.Set(append(append([]string{}, cur...), id))
}

func (d *conversationDirectory) toggleExpanded(key string) {
	cur := d.expanded.Peek()
	if containsString(cur, key) {
		d.expanded.Set(removeString(cur, key))
	} else {
		d.expanded.Set(append(append([]string{}, cur...), key))
	}
}

// modals mounts the directory's shared sheets once, outside any view that
// may be instantiated more than once (sidebar and mobile sheet).
func (d *conversationDirectory) modals() {
	openModal(d.pickOpen, func(open *ui.Signal[bool]) {
		d.groupPickerSheet(open)
	})
}

func (d *conversationDirectory) view(compact bool, surface s.Color) ui.Element {
	root := ui.Column().Style(s.Of(s.Width(s.Fill), s.Grow(1), s.MinHeight(0)))
	root.Children(func() {
		// Search field at the top of the directory.
		ui.Box().Style(s.Of(s.Width(s.Fill), s.Padding(10, 10, 2, 10))).Children(func() {
			iui.SearchField(d.search, iui.SearchOptions{Placeholder: loc("actionSearch"), Label: loc("actionSearch"), Size: iui.FieldSmall})
		})

		ui.Dynamic(func() {
			d.body(compact, surface)
		})
	})
	return root
}

func (d *conversationDirectory) body(compact bool, surface s.Color) {
	agents := d.agents.Val.Get()
	convs := d.convs.Val.Get()
	groups := d.groups.Val.Get()
	inbox := d.inbox.Val.Get()
	query := strings.ToLower(trimSpace(d.search.Get()))
	selected := d.selected.Get()
	expanded := d.expanded.Get()
	selecting := len(selected) > 0
	activeAgent := d.cb.activeAgent()
	activeConv := d.cb.activeConv()
	busy := d.cb.busy()

	attentionAgents := map[string]bool{}
	attentionThreads := map[string]bool{}
	for _, it := range inbox.Items {
		if it.AgentID != "" {
			attentionAgents[it.AgentID] = true
		}
		if it.ThreadID != "" {
			attentionThreads[it.ThreadID] = true
		}
	}
	agentNames := map[string]string{}
	for _, a := range agents {
		agentNames[a.ID] = mustAgentName(a)
	}
	matches := func(s string) bool {
		return query == "" || strings.Contains(strings.ToLower(s), query)
	}
	matchesAgent := func(a network.Agent) bool {
		return matches(a.Name) || matches(a.Description)
	}
	matchesConv := func(c network.Conversation) bool {
		return matches(c.Title) || matches(agentNames[c.AgentID])
	}
	isSearching := query != ""

	// Selection strip.
	if selecting {
		strip := ui.Row().Style(s.Of(
			s.Width(s.Fill), s.Margin(10, 10, 4, 10), s.Background(snyaSurfaceHigh),
			s.Radius(16), s.Padding(4, 6), s.Direction(s.Horizontal), s.Align(s.Center), s.Gap(4),
		))
		strip.Children(func() {
			iui.IconButton(loc("exitSelection"), iui.GlyphIcon(icons.MaterialClose), iui.ButtonOptions{
				Kind: iui.KindQuiet, Size: iui.SizeSmall,
				OnClick: func() { d.selected.Set(nil) },
			})
			ui.Text(locf("selectedCount", map[string]any{"count": len(selected)})).Style(s.Of(bodyStyle(), s.FontWeight(s.Semibold), s.Grow(1), s.MinWidth(0)))
			iui.IconButton(loc("moveToGroupAction"), iui.GlyphIcon(icons.MaterialPlaylistAdd), iui.ButtonOptions{
				Kind: iui.KindQuiet, Size: iui.SizeSmall,
				OnClick: func() { d.openGroupPicker(append([]string(nil), selected...)) },
			})
			iui.IconButton(loc("delete"), iui.GlyphIcon(icons.MaterialDeleteOutline), iui.ButtonOptions{
				Kind: iui.KindQuiet, Size: iui.SizeSmall,
				OnClick: func() { d.confirmDelete(append([]string(nil), selected...)) },
			})
		})
	}

	// Scroll body with IUI's top and bottom edge fades, matching the surface
	// the directory is drawn on (rail, hub or modal sheet).
	scroll := iui.ScrollView(iui.ScrollOptions{State: d.scroll, Extent: 18, Color: surface}, func() {
		pad := float32(10)
		top := float32(0)
		if !compact {
			pad = 16
			top = 12
		}
		col := ui.Column().Style(s.Of(s.Width(s.Fill), s.Padding(top, pad, 24, pad), s.Gap(4)))
		col.Children(func() {
			// Agents.
			visibleAgents := make([]network.Agent, 0, len(agents))
			for _, a := range agents {
				if matchesAgent(a) {
					visibleAgents = append(visibleAgents, a)
				}
			}
			if len(visibleAgents) > 0 {
				if compact {
					col.Children(func() {
						ui.Text(loc("agents")).Style(s.Of(smallStyle(), s.FontWeight(s.Bold), s.LetterSpacing(0.4), s.Padding(4, 8, 2, 8)))
						for _, a := range visibleAgents {
							agent := a
							isSelected := agent.ID == activeAgent && (activeConv == "" || isMainOf(convs, activeConv, agent.ID))
							directoryAgentRow(agent, isSelected, busy && agent.ID == activeAgent, attentionAgents[agent.ID], func() {
								if busy {
									return
								}
								d.cb.onSelectAgent(agent.ID)
								d.selected.Set(nil)
							})
						}
					})
				} else {
					col.Children(func() {
						iui.HScroll(iui.HScrollOptions{Gap: 10, PaddingX: 2, PaddingY: 2, Content: func() {
							for _, a := range visibleAgents {
								agent := a
								tile := ui.ButtonBase().Label(mustAgentName(agent)).Style(s.Of(
									s.Width(76), s.Padding(6, 4), s.Radius(16),
									s.Direction(s.Vertical), s.Align(s.Center), s.Gap(6),
									s.Background(s.Transparent),
									s.Hover(s.Background(snyaSurfaceHigh)),
								))
								tile.OnClick(func() {
									if busy {
										return
									}
									d.cb.onSelectAgent(agent.ID)
									d.selected.Set(nil)
								})
								tile.Children(func() {
									agentAvatar(agent.ID, 44, busy && agent.ID == activeAgent, agent.ID == activeAgent, attentionAgents[agent.ID])
									ui.Text(mustAgentName(agent)).Style(s.Of(smallStyle(), s.SingleLine(true), s.TextColor(snyaOnSurface)))
								})
							}
						}})
					})
				}
			}

			// Conversations header.
			head := ui.Row().Style(s.Of(s.Width(s.Fill), s.Direction(s.Horizontal), s.Align(s.Center), s.Justify(s.SpaceBetween), s.Padding(4, 8, 0, 8)))
			head.Children(func() {
				ui.Text(loc("conversations")).Style(s.Of(smallStyle(), s.FontWeight(s.Bold), s.LetterSpacing(0.4)))
				if !selecting {
					iui.ButtonQuiet(loc("newGroup"), iui.ButtonOptions{
						Size: iui.SizeXSmall, OnClick: d.createGroup,
					})
				}
			})

			if errMsg := d.convs.Err.Get(); errMsg != "" && len(convs) == 0 {
				col.Children(func() {
					responseError(locf("failedToLoadConversations", map[string]any{"message": errMsg}), func() { d.refresh() })
				})
				return
			}
			if d.convs.Busy.Get() && len(convs) == 0 && len(groups) == 0 {
				col.Children(func() { centeredSpinner("Loading conversations") })
				return
			}

			groupNames := map[string]string{}
			for _, g := range groups {
				groupNames[g.ID] = g.Name
			}
			visibleConvs := make([]network.Conversation, 0, len(convs))
			for _, cv := range convs {
				if cv.IsMain() || !matchesConv(cv) {
					continue
				}
				visibleConvs = append(visibleConvs, cv)
			}
			grouped := map[string][]network.Conversation{}
			var ungrouped []network.Conversation
			for _, cv := range visibleConvs {
				if cv.GroupID != "" && groupNames[cv.GroupID] != "" {
					grouped[cv.GroupID] = append(grouped[cv.GroupID], cv)
				} else {
					ungrouped = append(ungrouped, cv)
				}
			}
			var activeGroups, archivedGroups []network.ConversationGroup
			for _, g := range groups {
				if g.Archived {
					archivedGroups = append(archivedGroups, g)
				} else {
					activeGroups = append(activeGroups, g)
				}
			}
			if len(visibleConvs) == 0 && (isSearching || len(groups) == 0) {
				col.Children(func() {
					emptyNote(loc("noConversationsYet"))
				})
				return
			}
			isExpanded := func(key string) bool { return isSearching || containsString(expanded, key) }
			convRow := func(cv network.Conversation, indent float32) {
				if indent > 0 {
					wrapped := ui.Box().Style(s.Of(s.PaddingStart(indent), s.Width(s.Fill)))
					wrapped.Children(func() {
						d.conversationRow(cv, compact, selecting, selected, activeConv, busy && cv.ID == activeConv, attentionThreads[cv.ID], agentNames[cv.AgentID])
					})
					return
				}
				d.conversationRow(cv, compact, selecting, selected, activeConv, busy && cv.ID == activeConv, attentionThreads[cv.ID], agentNames[cv.AgentID])
			}
			for _, g := range activeGroups {
				group := g
				threads := grouped[group.ID]
				if isSearching && len(threads) == 0 {
					continue
				}
				col.Children(func() { d.groupRow(group, isExpanded(group.ID), 0) })
				if isExpanded(group.ID) {
					for _, cv := range threads {
						convRow(cv, 14)
					}
				}
			}
			if len(activeGroups) == 0 {
				for _, cv := range ungrouped {
					convRow(cv, 0)
				}
			} else if len(ungrouped) > 0 {
				col.Children(func() {
					ui.Text(loc("ungrouped")).Style(s.Of(smallStyle(), s.FontWeight(s.Semibold), s.Padding(4, 8, 2, 8)))
					for _, cv := range ungrouped {
						convRow(cv, 0)
					}
				})
			}
			if len(archivedGroups) > 0 {
				hasMatch := !isSearching
				if isSearching {
					for _, g := range archivedGroups {
						if len(grouped[g.ID]) > 0 {
							hasMatch = true
							break
						}
					}
				}
				if hasMatch {
					col.Children(func() { d.archivedRow(len(archivedGroups), isExpanded(archivedSectionKey)) })
					if isExpanded(archivedSectionKey) {
						for _, g := range archivedGroups {
							group := g
							threads := grouped[group.ID]
							if isSearching && len(threads) == 0 {
								continue
							}
							col.Children(func() {
								ui.Box().Style(s.Of(s.PaddingStart(14), s.Width(s.Fill))).Children(func() {
									d.groupRow(group, isExpanded(group.ID), 0)
								})
							})
							if isExpanded(group.ID) {
								for _, cv := range threads {
									convRow(cv, 28)
								}
							}
						}
					}
				}
			}
		})
	})
	scroll.Style(s.Of(s.Width(s.Fill), s.Grow(1), s.MinHeight(0)))
}

func isMainOf(convs []network.Conversation, convID, agentID string) bool {
	for _, cv := range convs {
		if cv.ID == convID {
			return cv.IsMain() && cv.AgentID == agentID
		}
	}
	return false
}

func directoryAgentRow(agent network.Agent, selected, busy, attention bool, onTap func()) ui.Element {
	row := ui.ButtonBase().Label(mustAgentName(agent)).Style(s.Of(
		s.Width(s.Fill), s.MinWidth(0), s.Direction(s.Horizontal), s.Align(s.Center), s.Gap(10),
		s.Padding(8, 10), s.Radius(16), s.Background(s.Transparent),
		s.Hover(s.Background(snyaSurfaceHigh)),
		s.Dynamic(func() s.Attr {
			if selected {
				return s.Of(s.Background(snyaSecondaryCont.Alpha(0.7)))
			}
			return s.Of(s.Background(s.Transparent))
		}),
	))
	row.OnClick(onTap)
	row.Children(func() {
		agentAvatar(agent.ID, 36, busy, selected, attention)
		ui.Column().Style(s.Grow(1), s.MinWidth(0), s.Gap(1)).Children(func() {
			ui.Text(mustAgentName(agent)).Style(s.Of(bodyStyle(), s.FontWeight(s.Semibold), s.SingleLine(true)))
			sub := agent.Description
			if sub == "" {
				sub = agent.ResolvedDefaultModel()
			}
			if sub != "" {
				ui.Text(sub).Style(s.Of(smallStyle(), s.SingleLine(true)))
			}
		})
	})
	return row
}

func (d *conversationDirectory) conversationRow(
	cv network.Conversation, compact, selecting bool, selected []string,
	activeConv string, busy, attention bool, agentName string,
) ui.Element {
	inSelection := containsString(selected, cv.ID)
	active := compact && cv.ID == activeConv
	title := trimSpace(cv.Title)
	if title == "" {
		title = loc("untitled")
	}
	if agentName == "" {
		agentName = loc("conversation")
	}
	avatarSize := float32(36)
	if !compact {
		avatarSize = 44
	}
	row := ui.ButtonBase().Label(title).Style(s.Of(
		s.Width(s.Fill), s.MinWidth(0), s.Direction(s.Horizontal), s.Align(s.Center), s.Gap(10),
		s.Padding(8, 10), s.Radius(16),
		s.Dynamic(func() s.Attr {
			if inSelection {
				return s.Of(s.Background(snyaPrimaryCont.Alpha(0.55)))
			}
			if active {
				return s.Of(s.Background(snyaSecondaryCont.Alpha(0.65)))
			}
			return s.Of(s.Background(s.Transparent), s.Hover(s.Background(snyaSurfaceHigh)))
		}),
	))
	row.OnClick(func() {
		if selecting {
			d.toggleSelected(cv.ID)
			return
		}
		d.cb.onSelectConv(cv)
	})
	row.OnLongPress(func() {
		if !selecting {
			d.toggleSelected(cv.ID)
		}
	})
	row.ContextMenu(func(m *ui.Menu) {
		if selecting {
			return
		}
		m.Item(loc("fork")).OnClick(func() { d.forkRow(cv) })
		if cv.GroupID != "" {
			m.Item(loc("moveToGroupAction")).OnClick(func() { d.openGroupPicker([]string{cv.ID}) })
			m.Item(loc("removeFromGroup")).OnClick(func() {
				d.assignGroup([]string{cv.ID}, "", loc("removedFromGroup"))
			})
		} else {
			m.Item(loc("moveToGroupAction")).OnClick(func() { d.openGroupPicker([]string{cv.ID}) })
		}
		m.Separator()
		m.Item(loc("delete")).Danger().OnClick(func() { d.confirmDelete([]string{cv.ID}) })
	})
	row.Children(func() {
		if cv.IsMain() {
			iui.GlyphIcon(icons.MaterialHome).Element(14).Style(s.TextColor(snyaPrimary), s.NoShrink(true))
		}
		agentAvatar(cv.AgentID, avatarSize, busy, false, attention)
		ui.Column().Style(s.Grow(1), s.MinWidth(0), s.Gap(2)).Children(func() {
			ui.Row().Style(s.Of(s.Width(s.Fill), s.MinWidth(0), s.Direction(s.Horizontal), s.Align(s.Center), s.Gap(6))).Children(func() {
				ui.Text(title).Style(s.Of(bodyStyle(), s.FontWeight(s.Semibold), s.Grow(1), s.MinWidth(0), s.SingleLine(true)))
				if cv.LastMessageAt != nil {
					ui.Text(relativeTime(*cv.LastMessageAt)).Style(s.Of(smallStyle(), s.FontSize(11), s.NoShrink(true)))
				}
			})
			ui.Row().Style(s.Of(s.Width(s.Fill), s.MinWidth(0), s.Direction(s.Horizontal), s.Align(s.Center), s.Gap(6))).Children(func() {
				ui.Text(agentName).Style(s.Of(smallStyle(), s.Grow(1), s.MinWidth(0), s.SingleLine(true)))
				if attention {
					ui.Box().Style(s.Of(s.Width(8), s.Height(8), s.NoShrink(true), s.Radius(4), s.Background(snyaPrimary)))
				}
			})
		})
	})
	return row
}

func (d *conversationDirectory) groupRow(group network.ConversationGroup, expanded bool, indent float32) ui.Element {
	icon := icons.MaterialFolder
	if expanded {
		icon = icons.MaterialFolderOpen
	}
	subtitle := trimSpace(group.Description)
	if subtitle == "" {
		subtitle = locf("conversationCount", map[string]any{"count": group.ConversationCount})
	}
	row := ui.ButtonBase().Label(group.Name).Style(s.Of(
		s.Width(s.Fill), s.MinWidth(0), s.Direction(s.Horizontal), s.Align(s.Center), s.Gap(10),
		s.Padding(8, 10), s.Radius(16), s.Background(s.Transparent),
		s.Hover(s.Background(snyaSurfaceHigh)),
	))
	row.OnClick(func() { d.toggleExpanded(group.ID) })
	row.ContextMenu(func(m *ui.Menu) {
		m.Item(loc("renameGroup")).OnClick(func() { d.renameGroup(group) })
		if group.Archived {
			m.Item(loc("unarchiveGroup")).OnClick(func() { d.setGroupArchived(group, false) })
		} else {
			m.Item(loc("archiveGroup")).OnClick(func() { d.setGroupArchived(group, true) })
		}
		m.Separator()
		m.Item(loc("delete")).Danger().OnClick(func() { d.confirmDeleteGroup(group) })
	})
	row.Children(func() {
		iui.GlyphIcon(icon).Element(18).Style(s.TextColor(snyaOnVariant), s.NoShrink(true))
		ui.Column().Style(s.Grow(1), s.MinWidth(0), s.Gap(1)).Children(func() {
			ui.Text(group.Name).Style(s.Of(bodyStyle(), s.FontWeight(s.Semibold), s.SingleLine(true)))
			ui.Text(subtitle).Style(s.Of(smallStyle(), s.SingleLine(true)))
		})
		chevronIcon(expanded).Element(16).Style(s.Of(s.Width(16), s.Height(16), s.TextColor(snyaOnVariant), s.NoShrink(true)))
	})
	return row
}

func chevronIcon(expanded bool) iui.Icon {
	if expanded {
		return iui.GlyphIcon(icons.MaterialExpandLess)
	}
	return iui.GlyphIcon(icons.MaterialExpandMore)
}

func (d *conversationDirectory) archivedRow(count int, expanded bool) ui.Element {
	icon := icons.MaterialFolder
	if expanded {
		icon = icons.MaterialFolderOpen
	}
	row := ui.ButtonBase().Label(loc("archived")).Style(s.Of(
		s.Width(s.Fill), s.MinWidth(0), s.Direction(s.Horizontal), s.Align(s.Center), s.Gap(10),
		s.Padding(8, 10), s.Radius(16), s.Background(s.Transparent),
		s.Hover(s.Background(snyaSurfaceHigh)),
	))
	row.OnClick(func() { d.toggleExpanded(archivedSectionKey) })
	row.Children(func() {
		iui.GlyphIcon(icon).Element(18).Style(s.TextColor(snyaOnVariant), s.NoShrink(true))
		ui.Column().Style(s.Grow(1), s.MinWidth(0), s.Gap(1)).Children(func() {
			ui.Text(loc("archived")).Style(s.Of(bodyStyle(), s.FontWeight(s.Semibold), s.TextColor(snyaOnVariant), s.SingleLine(true)))
			ui.Text(locf("archivedGroupCount", map[string]any{"count": count})).Style(s.Of(smallStyle(), s.SingleLine(true)))
		})
		chevronIcon(expanded).Element(16).Style(s.Of(s.Width(16), s.Height(16), s.TextColor(snyaOnVariant), s.NoShrink(true)))
	})
	return row
}

// --- Actions ---

func (d *conversationDirectory) openGroupPicker(ids []string) {
	d.pickIDs = ids
	d.pickOpen.Set(true)
}

func (d *conversationDirectory) groupPickerSheet(open *ui.Signal[bool]) {
	groups := d.groups.Val.Peek()
	var active []network.ConversationGroup
	for _, g := range groups {
		if !g.Archived {
			active = append(active, g)
		}
	}
	ids := append([]string(nil), d.pickIDs...)
	iui.SheetScaffold(open, iui.SheetScaffoldOptions{Title: loc("moveToGroupAction"), HeightFactor: 0.62}, func() {
		col := ui.Column().Style(s.Of(s.Width(s.Fill), s.Padding(16, 16, 24, 16), s.Gap(4)))
		col.Children(func() {
			// The group rows run when chosen.
			for _, g := range active {
				group := g
				row := ui.ButtonBase().Label(group.Name).Style(s.Of(
					s.Width(s.Fill), s.Padding(10, 12), s.Radius(14),
					s.Direction(s.Horizontal), s.Align(s.Center), s.Gap(10),
					s.Background(s.Transparent), s.Hover(s.Background(snyaSurfaceHigh)),
				))
				row.OnClick(func() {
					open.Set(false)
					d.assignGroup(ids, group.ID, loc("movedToGroup"))
				})
				row.Children(func() {
					iui.GlyphIcon(icons.MaterialFolder).Element(18).Style(s.TextColor(snyaOnVariant))
					ui.Text(group.Name).Style(s.Of(bodyStyle(), s.FontWeight(s.Semibold)))
				})
			}
			if len(active) == 0 {
				emptyNote(loc("noGroupsYet"))
			}
			row := ui.ButtonBase().Label(loc("ungrouped")).Style(s.Of(
				s.Width(s.Fill), s.Padding(10, 12), s.Radius(14),
				s.Direction(s.Horizontal), s.Align(s.Center), s.Gap(10),
				s.Background(s.Transparent), s.Hover(s.Background(snyaSurfaceHigh)),
			))
			row.OnClick(func() {
				open.Set(false)
				d.assignGroup(ids, "", loc("removedFromGroup"))
			})
			row.Children(func() {
				iui.GlyphIcon(icons.MaterialFolderOpen).Element(18).Style(s.TextColor(snyaOnVariant))
				ui.Text(loc("ungrouped")).Style(s.Of(bodyStyle(), s.FontWeight(s.Semibold)))
			})
			iui.ButtonQuiet(loc("newGroup"), iui.ButtonOptions{OnClick: func() {
				open.Set(false)
				d.createGroup()
			}})
		})
	})
}

func (d *conversationDirectory) assignGroup(ids []string, groupID, success string) {
	if len(ids) == 0 {
		return
	}
	go func() {
		_, err := d.app.client.SetConversationGroup(context.Background(), ids, groupID)
		d.app.post(func() {
			if err != nil {
				d.app.notify(iui.ToneDanger, network.ErrorMessage(err))
				return
			}
			d.selected.Set(nil)
			d.refresh()
			d.app.notify(iui.ToneSuccess, loc(success))
		})
	}()
}

func (d *conversationDirectory) confirmDelete(ids []string) {
	if len(ids) == 0 {
		return
	}
	many := len(ids) > 1
	title := loc("deleteConversationConfirmation")
	if many {
		title = locf("deleteConversationsConfirmation", map[string]any{"count": len(ids)})
	}
	d.app.askConfirm(title, loc("deleteConversationsDescription"), loc("delete"), loc("cancel"), iui.ToneDanger, func() {
		go func() {
			var err error
			if many {
				_, err = d.app.client.DeleteConversations(context.Background(), ids)
			} else {
				err = d.app.client.DeleteConversation(context.Background(), ids[0])
			}
			d.app.post(func() {
				if err != nil {
					d.app.notify(iui.ToneDanger, network.ErrorMessage(err))
					return
				}
				for _, id := range ids {
					d.app.chat.conversationRemoved(id)
				}
				d.selected.Set(nil)
				d.refresh()
				d.app.invalidate("inbox")
				if many {
					d.app.notify(iui.ToneSuccess, locf("conversationsDeleted", map[string]any{"count": len(ids)}))
				} else {
					d.app.notify(iui.ToneSuccess, loc("conversationDeleted"))
				}
			})
		}()
	}, nil)
}

func (d *conversationDirectory) forkRow(cv network.Conversation) {
	go func() {
		res, err := d.app.client.ForkConversation(context.Background(), cv.ID, network.ForkOptions{})
		d.app.post(func() {
			if err != nil {
				d.app.notify(iui.ToneDanger, network.ErrorMessage(err))
				return
			}
			d.refresh()
			if res.ID != "" {
				if d.cb.onOpenConvID != nil {
					d.cb.onOpenConvID(res.ID, res.AgentID)
				} else {
					d.app.chat.openConversation(res.ID, res.AgentID)
				}
			}
			d.app.notify(iui.ToneSuccess, locf("conversationForked", map[string]any{"count": res.CopiedMessages}))
		})
	}()
}

func (d *conversationDirectory) promptGroupName(title, initial string, onName func(string, error)) {
	questions := []network.AskUserQuestion{{
		ID: "name", Question: loc("groupName"), AllowFreeText: true, DefaultValue: initial,
	}}
	d.app.askQuestions(title, questions, func(answers []network.AskUserAnswer) error {
		name := ""
		if len(answers) > 0 {
			name = trimSpace(answers[0].Text)
		}
		if name == "" {
			return errors.New(loc("groupNameRequired"))
		}
		onName(name, nil)
		return nil
	})
}

func (d *conversationDirectory) createGroup() {
	d.promptGroupName(loc("newGroup"), "", func(name string, _ error) {
		go func() {
			_, err := d.app.client.CreateConversationGroup(context.Background(), name, "")
			d.app.post(func() {
				if err != nil {
					d.app.notify(iui.ToneDanger, network.ErrorMessage(err))
					return
				}
				d.refresh()
				d.app.notify(iui.ToneSuccess, loc("groupCreated"))
			})
		}()
	})
}

func (d *conversationDirectory) renameGroup(group network.ConversationGroup) {
	d.promptGroupName(loc("renameGroup"), group.Name, func(name string, _ error) {
		go func() {
			n := name
			_, err := d.app.client.UpdateConversationGroup(context.Background(), group.ID, network.GroupUpdate{Name: &n})
			d.app.post(func() {
				if err != nil {
					d.app.notify(iui.ToneDanger, network.ErrorMessage(err))
					return
				}
				d.refresh()
				d.app.notify(iui.ToneSuccess, loc("groupRenamed"))
			})
		}()
	})
}

func (d *conversationDirectory) setGroupArchived(group network.ConversationGroup, archived bool) {
	go func() {
		a := archived
		_, err := d.app.client.UpdateConversationGroup(context.Background(), group.ID, network.GroupUpdate{Archived: &a})
		d.app.post(func() {
			if err != nil {
				d.app.notify(iui.ToneDanger, network.ErrorMessage(err))
				return
			}
			d.refresh()
			msg := loc("groupRestored")
			if archived {
				msg = loc("archivedMemoriesStayPinned")
			}
			d.app.notify(iui.ToneSuccess, msg)
		})
	}()
}

func (d *conversationDirectory) confirmDeleteGroup(group network.ConversationGroup) {
	d.app.askConfirm(
		locf("deleteGroupConfirmation", map[string]any{"name": group.Name}),
		loc("deleteGroupDescription"), loc("delete"), loc("cancel"), iui.ToneDanger,
		func() {
			go func() {
				err := d.app.client.DeleteConversationGroup(context.Background(), group.ID)
				d.app.post(func() {
					if err != nil {
						d.app.notify(iui.ToneDanger, network.ErrorMessage(err))
						return
					}
					d.refresh()
					d.app.notify(iui.ToneSuccess, loc("groupDeleted"))
				})
			}()
		}, nil)
}

func relativeTime(t time.Time) string {
	locale := currentLocale()
	now := time.Now()
	d := now.Sub(t)
	if d < 0 {
		d = 0
	}
	switch {
	case d < time.Minute:
		return i18n.FormatRelativeTime(locale, -math.Floor(d.Seconds()), i18n.RelativeSecond, i18n.RelativeTimeOptions{})
	case d < time.Hour:
		return i18n.FormatRelativeTime(locale, -math.Floor(d.Minutes()), i18n.RelativeMinute, i18n.RelativeTimeOptions{})
	case d < 24*time.Hour:
		return i18n.FormatRelativeTime(locale, -math.Floor(d.Hours()), i18n.RelativeHour, i18n.RelativeTimeOptions{})
	case d < 7*24*time.Hour:
		return i18n.FormatRelativeTime(locale, -math.Floor(d.Hours()/24), i18n.RelativeDay, i18n.RelativeTimeOptions{})
	default:
		return i18n.FormatDate(locale, t, i18n.DateOptions{Skeleton: "MMMd"})
	}
}

var _ = fmt.Sprint
