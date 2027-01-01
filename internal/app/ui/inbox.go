package ui

import (
	"context"
	"net/url"
	"strings"
	"time"

	"snya/internal/network"

	"src.solsynth.dev/islandui/iuf/blueprints/iui"
	"src.solsynth.dev/islandui/iuf/icons"
	s "src.solsynth.dev/islandui/iuf/style"
	"src.solsynth.dev/islandui/iuf/ui"
)

func (a *App) inboxSheet(c *ui.Context, open *ui.Signal[bool]) {
	inbox := newSharedAsync(nil, a, []string{"inbox"}, func(ctx context.Context) (network.AgentInbox, error) {
		return a.client.ListAgentInbox(ctx, "")
	})
	busy := ui.NewSignal("")
	agents := newSharedAsync(nil, a, []string{"agents"}, a.client.ListAgents)

	runAction := func(itemID string, fn func() error, done func()) {
		if busy.Peek() != "" {
			return
		}
		busy.Set(itemID)
		go func() {
			err := fn()
			a.post(func() {
				busy.Set("")
				if err != nil {
					a.notify(iui.ToneDanger, network.ErrorMessage(err))
					return
				}
				a.invalidate("inbox")
				a.invalidate("conversations")
				if done != nil {
					done()
				}
			})
		}()
	}

	markRead := func(item network.InboxItem, openThread bool) {
		threadID := threadIDForItem(item)
		if !item.IsNotification() {
			if openThread && threadID != "" {
				open.Set(false)
				a.chat.openConversation(threadID, item.AgentID)
			}
			return
		}
		runAction(item.ID, func() error {
			_, err := a.client.MarkNotificationRead(context.Background(), item.ID)
			return err
		}, func() {
			if openThread && threadID != "" {
				open.Set(false)
				a.chat.openConversation(threadID, item.AgentID)
			}
		})
	}

	decide := func(item network.InboxItem, approved bool) {
		if item.ThreadID == "" || item.JobID == "" {
			return
		}
		runAction(item.ID, func() error {
			err := a.client.DecideRunJob(context.Background(), item.ThreadID, item.RunID, item.JobID, approved, "")
			if err == nil {
				a.post(func() { a.chat.clearPendingInputForJob(item.JobID) })
			}
			return err
		}, nil)
	}

	continueRun := func(item network.InboxItem) {
		if item.ThreadID == "" || item.RunID == "" {
			return
		}
		runAction(item.ID, func() error {
			if err := a.client.ContinueRun(context.Background(), item.ThreadID, item.RunID); err != nil {
				return err
			}
			if item.IsNotification() {
				_, _ = a.client.MarkNotificationRead(context.Background(), item.ID)
			}
			return nil
		}, nil)
	}

	answerQuestion := func(item network.InboxItem) {
		questions := item.Questions()
		if len(questions) == 0 {
			return
		}
		a.askQuestions(loc("answerQuestions"), questions, func(answers []network.AskUserAnswer) error {
			err := a.client.AnswerRunJob(context.Background(), item.ThreadID, item.RunID, item.JobID, answers)
			if err != nil {
				return err
			}
			a.post(func() {
				a.chat.clearPendingInputForJob(item.JobID)
				a.invalidate("inbox")
				a.invalidate("conversations")
			})
			return nil
		})
	}

	iui.SheetScaffold(open, iui.SheetScaffoldOptions{Title: loc("inbox"), HeightFactor: 0.82}, func() {
		ui.Dynamic(func() {
			col := ui.Column().Style(s.Of(s.Width(s.Fill), s.Height(s.Fill), s.Padding(10, 16, 16, 16), s.Gap(8)))
			col.Children(func() {
				if msg := inbox.Err.Get(); msg != "" {
					responseError(locf("failedToLoadInbox", map[string]any{"message": msg}), func() { inbox.reload() })
					return
				}
				if inbox.Busy.Get() && !inbox.Loaded.Get() {
					centeredSpinner("Loading inbox")
					return
				}
				data := inbox.Val.Get()
				counts := data.Counts
				head := ui.Row().Style(s.Of(s.Width(s.Fill), s.Direction(s.Horizontal), s.Align(s.Center), s.Gap(8)))
				head.Children(func() {
					if counts.Questions > 0 {
						iui.Chip(locf("questionsCount", map[string]any{"count": counts.Questions}))
					}
					if counts.Approvals > 0 {
						iui.Chip(locf("approvalsCount", map[string]any{"count": counts.Approvals}))
					}
					if counts.Notifications > 0 {
						iui.Chip(locf("notificationsCount", map[string]any{"count": counts.Notifications}))
					}
					ui.Box().Style(s.Of(s.Grow(1)))
					iui.IconButton(loc("refresh"), iui.GlyphIcon(icons.MaterialRefresh), iui.ButtonOptions{
						Kind: iui.KindQuiet, Size: iui.SizeSmall, OnClick: func() { inbox.reload() },
					})
				})
				if len(data.Items) == 0 {
					emptyNote(loc("inboxEmpty"))
					return
				}
				agentNames := map[string]string{}
				for _, ag := range agents.Val.Get() {
					agentNames[ag.ID] = mustAgentName(ag)
				}
				scroll := ui.ScrollView()
				scroll.Style(s.Of(s.Width(s.Fill), s.Grow(1), s.MinHeight(0)))
				scroll.Children(func() {
					list := ui.Column().Style(s.Of(s.Width(s.Fill), s.Gap(8)))
					list.Children(func() {
						for _, item := range data.Items {
							it := item
							a.inboxItemCard(it, agentNames[it.AgentID], busy.Get() == it.ID,
								func() { answerQuestion(it) },
								func() { decide(it, true) },
								func() { decide(it, false) },
								func() { markRead(it, false) },
								func() { markRead(it, true) },
								func(action network.NotificationAction) {
									switch action.Intent {
									case "approve_job":
										decide(it, true)
									case "deny_job":
										decide(it, false)
									case "continue_run":
										continueRun(it)
									case "open_thread", "answer_job":
										markRead(it, true)
									default:
										markRead(it, false)
									}
								},
							)
						}
					})
				})
			})
		})
	})
}

func (a *App) inboxItemCard(
	item network.InboxItem, agentName string, busy bool,
	onAnswer, onApprove, onDeny, onRead, onOpen func(),
	onAction func(network.NotificationAction),
) {
	card := ui.Column().Style(s.Of(
		s.Width(s.Fill), s.Background(snyaSurfaceLow), s.Radius(16), s.Padding(12, 14), s.Gap(6),
		s.Dynamic(func() s.Attr {
			if item.IsNotification() && !item.Read {
				return s.Of(s.Background(snyaPrimaryCont.Alpha(0.35)))
			}
			return s.Of(s.Background(snyaSurfaceLow))
		}),
	))
	card.Children(func() {
		head := ui.Row().Style(s.Of(s.Width(s.Fill), s.Direction(s.Horizontal), s.Align(s.Center), s.Gap(8)))
		head.Children(func() {
			kindKey := "notification"
			glyph := icons.MaterialNotifications
			if item.IsQuestion() {
				kindKey = "answer"
				glyph = icons.MaterialPsychology
			} else if item.IsApproval() {
				kindKey = "toolApprovalRequired"
				glyph = icons.MaterialShield
			}
			iui.GlyphIcon(glyph).Element(18).Style(s.TextColor(snyaPrimary))
			title := item.Title
			if title == "" {
				title = loc(kindKey)
			}
			ui.Text(title).Style(s.Of(bodyStyle(), s.FontWeight(s.Semibold), s.Grow(1), s.MinWidth(0)))
			if item.IsNotification() && !item.Read {
				ui.Box().Style(s.Of(s.Width(8), s.Height(8), s.Radius(4), s.Background(snyaPrimary)))
			}
		})
		meta := agentName
		if content := item.Body; content != "" {
			ui.Text(content).Style(s.Of(bodyStyle(), s.TextColor(snyaOnVariant)))
		}
		if item.Request != nil && item.IsQuestion() {
			if qs := item.Questions(); len(qs) > 0 {
				ui.Text(qs[0].Question).Style(s.Of(smallStyle(), s.FontWeight(s.Medium)))
			}
		}
		if item.IsApproval() {
			data := item.ApprovalData()
			if name, ok := data["name"].(string); ok && name != "" {
				ui.Text(locf("toolLabel", map[string]any{"tool": name})).Style(smallStyle())
			}
		}
		if item.CreatedAt != nil {
			meta += " · " + relativeTime(*item.CreatedAt)
		}
		ui.Text(meta).Style(s.Of(smallStyle(), s.FontSize(11)))
		actions := ui.Row().Style(s.Of(s.Width(s.Fill), s.Direction(s.Horizontal), s.Wrap(true), s.Gap(6), s.Justify(s.End)))
		actions.Children(func() {
			if item.IsQuestion() && item.ThreadID != "" && item.JobID != "" {
				iui.ButtonPrimary(loc("answer"), iui.ButtonOptions{Size: iui.SizeSmall, Disabled: busy, OnClick: onAnswer})
			}
			if item.IsApproval() && item.ThreadID != "" && item.JobID != "" {
				iui.ButtonQuiet(loc("deny"), iui.ButtonOptions{Size: iui.SizeSmall, Disabled: busy, OnClick: onDeny})
				iui.ButtonPrimary(loc("approve"), iui.ButtonOptions{Size: iui.SizeSmall, Disabled: busy, OnClick: onApprove})
			}
			if item.IsNotification() {
				if !item.Read {
					iui.ButtonQuiet(loc("markAsRead"), iui.ButtonOptions{Size: iui.SizeSmall, Disabled: busy, OnClick: onRead})
				}
				for _, action := range item.Actions {
					act := action
					iui.Button(loc(act.Label), iui.ButtonOptions{
						Kind: iui.KindNeutral, Size: iui.SizeSmall, Disabled: busy,
						OnClick: func() { onAction(act) },
					})
				}
				if threadIDForItem(item) != "" {
					iui.ButtonPrimary(loc("open"), iui.ButtonOptions{Size: iui.SizeSmall, Disabled: busy, OnClick: onOpen})
				}
			}
		})
	})
}

func threadIDForItem(item network.InboxItem) string {
	if item.ThreadID != "" {
		return item.ThreadID
	}
	if item.DeepLink == "" {
		return ""
	}
	u, err := url.Parse(item.DeepLink)
	if err != nil {
		return ""
	}
	var segments []string
	for _, seg := range strings.Split(strings.Trim(u.Path, "/"), "/") {
		if seg != "" {
			segments = append(segments, seg)
		}
	}
	if len(segments) >= 2 && segments[len(segments)-2] == "conversations" {
		return segments[len(segments)-1]
	}
	return ""
}

var _ = time.Second
