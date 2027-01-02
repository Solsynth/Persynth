package ui

import (
	"context"
	"fmt"
	"sync"
	"time"

	"snya/internal/network"

	"src.solsynth.dev/islandui/iuf/blueprints/iui"
	"src.solsynth.dev/islandui/iuf/ui"
)

// chatController owns one live conversation against Personality Core,
// including streaming turns, attachments, pending jobs and slash commands.
type chatController struct {
	app   *App
	c     *ui.Context
	state *ui.Signal[*chatState]

	mu               sync.Mutex
	cancel           context.CancelFunc
	runID            string
	jobCallIDs       map[string]string
	turnSerial       int
	attSerial        int
	resolvingMainFor string
	disposed         bool

	// uploads (main-thread only)
	uploadQueue    []int
	uploadCancel   map[int]context.CancelFunc
	uploadsRunning int
}

func newChatController(app *App) *chatController {
	return &chatController{
		app:          app,
		state:        ui.NewSignal(&chatState{}),
		jobCallIDs:   map[string]string{},
		uploadCancel: map[int]context.CancelFunc{},
	}
}

func (c *chatController) attach(ctx *ui.Context) {
	c.c = ctx
	c.disposed = false
}

func (c *chatController) detach() {
	c.disposed = true
	c.stop()
	c.abortAllUploads()
}

func (c *chatController) post(fn func()) {
	if c.app != nil {
		c.app.post(fn)
	} else {
		fn()
	}
}

func (c *chatController) snap() *chatState { return c.state.Peek() }

// update applies fn to a copy of the state. Call on the main thread.
func (c *chatController) update(fn func(*chatState)) {
	next := c.state.Peek().Clone()
	fn(next)
	c.state.Set(next)
}

func (c *chatController) fail(err error) {
	if err == nil || isAbortErr(err) {
		return
	}
	if network.IsUnauthorized(err) {
		c.update(func(s *chatState) { s.Unauthorized = true; s.Err = "" })
		return
	}
	if meta, ok := network.AIAuthorizationMeta(err); ok {
		req := aiAuthRequest{
			Reason:       strOf(meta["reason"]),
			TermsURL:     strOf(meta["terms_url"]),
			TermsVersion: strOf(meta["terms_version"]),
			Message:      network.ErrorMessage(err),
		}
		if req.TermsURL == "" {
			req.TermsURL = network.DefaultAITermsURL
		}
		c.app.promptAIAuthorization(req)
	}
	c.update(func(s *chatState) { s.Err = network.ErrorMessage(err) })
}

func strOf(v any) string {
	if s, ok := v.(string); ok {
		return s
	}
	if v == nil {
		return ""
	}
	return fmt.Sprint(v)
}

func isAbortErr(err error) bool {
	if err == nil {
		return false
	}
	return err == context.Canceled || err.Error() == "context canceled"
}

// --- Thread selection ---

func (c *chatController) selectAgent(agentID string) {
	if c.snap().Busy || agentID == c.snap().AgentID {
		return
	}
	c.forgetLoadedPlugins()
	c.jobCallIDs = map[string]string{}
	c.update(func(s *chatState) {
		s.AgentID = agentID
		s.ConversationID = ""
		s.LoadingConversation = false
		s.Bubbles = nil
		s.Usage = nil
		s.PendingQuestion = nil
		s.PendingApproval = nil
		s.PendingContinue = nil
	})
}

func (c *chatController) newConversation() {
	if c.snap().Busy {
		return
	}
	c.resetConversation()
}

func (c *chatController) conversationRemoved(id string) {
	if c.snap().ConversationID != id {
		return
	}
	c.resetConversation()
}

func (c *chatController) resetConversation() {
	c.forgetLoadedPlugins()
	c.jobCallIDs = map[string]string{}
	c.update(func(s *chatState) {
		s.ThreadSeq++
		s.ConversationID = ""
		s.LoadingConversation = false
		s.Bubbles = nil
		s.Err = ""
		s.Usage = nil
		s.PendingQuestion = nil
		s.PendingApproval = nil
		s.PendingContinue = nil
	})
}

func (c *chatController) forgetLoadedPlugins() {
	if c.app != nil {
		c.app.activePlugs.Set(map[string]bool{})
	}
}

// resetSession drops everything tied to the account (sign-in/sign-out).
func (c *chatController) resetSession() {
	c.stop()
	c.forgetLoadedPlugins()
	c.jobCallIDs = map[string]string{}
	c.mu.Lock()
	c.runID = ""
	c.resolvingMainFor = ""
	c.mu.Unlock()
	c.update(func(s *chatState) {
		s.ThreadSeq++
		s.Bubbles = nil
		s.Pending = nil
		s.ConversationID = ""
		s.AgentID = ""
		s.Busy = false
		s.LoadingConversation = false
		s.Err = ""
		s.Unauthorized = false
		s.Usage = nil
		s.PendingQuestion = nil
		s.PendingApproval = nil
		s.PendingContinue = nil
	})
}

func (c *chatController) dismissError() {
	c.update(func(s *chatState) { s.Err = "" })
}

func (c *chatController) clearUnauthorized() {
	c.update(func(s *chatState) { s.Unauthorized = false })
}

// --- Conversations ---

func (c *chatController) openConversation(conversationID, agentID string) {
	c.openConversationThread(conversationID, agentID, true)
}

// openConversationThread loads a conversation into the chat pane. newThread
// bumps ThreadSeq for the opening transition; a main-thread resolve that
// already started one passes false.
func (c *chatController) openConversationThread(conversationID, agentID string, newThread bool) {
	if c.snap().Busy {
		return
	}
	c.forgetLoadedPlugins()
	var seq int
	c.update(func(s *chatState) {
		if newThread {
			s.ThreadSeq++
		}
		seq = s.ThreadSeq
		s.LoadingConversation = true
		s.Usage = nil
		s.Err = ""
	})
	go func() {
		msgs, err := c.app.client.ListMessages(context.Background(), conversationID, 200, 0)
		c.post(func() {
			if c.snap().ThreadSeq != seq {
				return
			}
			if err != nil {
				c.update(func(s *chatState) { s.LoadingConversation = false })
				c.fail(err)
				return
			}
			c.jobCallIDs = map[string]string{}
			var bubbles []*chatBubble
			for _, msg := range msgs {
				bubbles = append(bubbles, bubblesFromMessage(msg)...)
			}
			c.update(func(s *chatState) {
				s.ConversationID = conversationID
				if agentID != "" {
					s.AgentID = agentID
				}
				s.LoadingConversation = false
				s.Bubbles = bubbles
				s.Err = ""
				s.Unauthorized = false
				s.PendingQuestion = nil
				s.PendingApproval = nil
				s.PendingContinue = nil
			})
			go c.refreshUsage(conversationID)
			c.hydrateConversationCosts(conversationID)
		})
	}()
}

func (c *chatController) ensureMainConversation(agentID string) {
	if agentID == "" || c.snap().Busy || c.snap().ConversationID != "" {
		return
	}
	c.openMainConversation(agentID)
}

func (c *chatController) openMainConversation(agentID string) {
	if agentID == "" || c.snap().Busy {
		return
	}
	c.mu.Lock()
	if c.resolvingMainFor == agentID {
		c.mu.Unlock()
		return
	}
	c.resolvingMainFor = agentID
	c.mu.Unlock()
	startConversationID := c.snap().ConversationID
	c.forgetLoadedPlugins()
	var seq int
	c.update(func(s *chatState) {
		s.ThreadSeq++
		seq = s.ThreadSeq
		s.AgentID = agentID
		s.LoadingConversation = true
		s.Usage = nil
		s.Err = ""
	})
	go func() {
		conv, err := c.app.client.ResolveMainConversation(context.Background(), agentID)
		c.post(func() {
			c.mu.Lock()
			if c.resolvingMainFor == agentID {
				c.resolvingMainFor = ""
			}
			c.mu.Unlock()
			if c.snap().ThreadSeq != seq {
				return
			}
			if err != nil {
				c.update(func(s *chatState) { s.LoadingConversation = false })
				c.fail(err)
				return
			}
			cur := c.snap().ConversationID
			if cur != startConversationID && cur != "" {
				c.update(func(s *chatState) { s.LoadingConversation = false })
				return
			}
			c.app.invalidate("conversations")
			c.openConversationThread(conv.ID, agentID, false)
		})
	}()
}

// --- Attachments ---

func (c *chatController) queueImages(images []pickedImage) {
	if len(images) == 0 {
		return
	}
	var queued []int
	c.update(func(s *chatState) {
		next := append([]*chatAttachment(nil), s.Pending...)
		for _, img := range images {
			if img.Path == "" {
				continue
			}
			dup := false
			for _, a := range next {
				if a.LocalPath == img.Path {
					dup = true
					break
				}
			}
			if dup {
				continue
			}
			c.attSerial++
			att := &chatAttachment{
				ID: c.attSerial, Name: img.Name, LocalPath: img.Path,
				ByteSize: img.ByteSize, ContentType: img.ContentType, Upload: uploadUploading,
			}
			next = append(next, att)
			queued = append(queued, att.ID)
		}
		s.Pending = next
	})
	if len(queued) == 0 {
		return
	}
	c.uploadQueue = append(c.uploadQueue, queued...)
	c.pumpUploads()
}

func (c *chatController) linkCloudFile(fileID, name string) {
	fileID = trimSpace(fileID)
	if fileID == "" {
		return
	}
	c.update(func(s *chatState) {
		for _, a := range s.Pending {
			if a.FileID == fileID {
				return
			}
		}
		c.attSerial++
		s.Pending = append(append([]*chatAttachment(nil), s.Pending...), &chatAttachment{
			ID: c.attSerial, FileID: fileID, Name: name, Upload: uploadReady,
		})
	})
}

func (c *chatController) attachText(text, name string) {
	if trimSpace(text) == "" {
		return
	}
	if name == "" {
		name = pastedTextFileName(time.Now())
	}
	c.update(func(s *chatState) {
		c.attSerial++
		s.Pending = append(append([]*chatAttachment(nil), s.Pending...), &chatAttachment{
			ID: c.attSerial, Text: text, Name: name, IsText: true, Upload: uploadReady,
		})
	})
}

func (c *chatController) updatePendingText(index int, text string) {
	if index < 0 || index >= len(c.snap().Pending) {
		return
	}
	if !c.snap().Pending[index].IsText {
		return
	}
	if trimSpace(text) == "" {
		c.removePendingAttachment(index)
		return
	}
	c.update(func(s *chatState) {
		next := append([]*chatAttachment(nil), s.Pending...)
		cp := next[index].Clone()
		cp.Text = text
		next[index] = cp
		s.Pending = next
	})
}

func (c *chatController) removePendingAttachment(index int) {
	if index < 0 || index >= len(c.snap().Pending) {
		return
	}
	att := c.snap().Pending[index]
	if att.IsUploading() {
		c.abortUpload(att.ID)
	}
	c.update(func(s *chatState) {
		next := append([]*chatAttachment(nil), s.Pending...)
		next = append(next[:index], next[index+1:]...)
		s.Pending = next
	})
}

func (c *chatController) retryAttachment(index int) {
	if index < 0 || index >= len(c.snap().Pending) {
		return
	}
	att := c.snap().Pending[index]
	if !att.HasFailed() || att.LocalPath == "" {
		return
	}
	c.update(func(s *chatState) {
		next := append([]*chatAttachment(nil), s.Pending...)
		cp := next[index].Clone()
		cp.Upload = uploadUploading
		cp.Err = ""
		cp.HasProgress = false
		next[index] = cp
		s.Pending = next
	})
	c.uploadQueue = append(c.uploadQueue, att.ID)
	c.pumpUploads()
}

func (c *chatController) attachmentByID(id int) *chatAttachment {
	for _, a := range c.snap().Pending {
		if a.ID == id {
			return a
		}
	}
	return nil
}

func (c *chatController) updateAttachment(id int, fn func(*chatAttachment)) {
	c.update(func(s *chatState) {
		next := append([]*chatAttachment(nil), s.Pending...)
		for i, a := range next {
			if a.ID == id {
				cp := a.Clone()
				fn(cp)
				next[i] = cp
				s.Pending = next
				return
			}
		}
	})
}

func (c *chatController) pumpUploads() {
	const pool = 3
	for c.uploadsRunning < pool && len(c.uploadQueue) > 0 {
		id := c.uploadQueue[0]
		c.uploadQueue = c.uploadQueue[1:]
		att := c.attachmentByID(id)
		if att == nil || !att.IsUploading() {
			continue
		}
		c.uploadsRunning++
		ctx, cancel := context.WithCancel(context.Background())
		c.uploadCancel[id] = cancel
		path := att.LocalPath
		contentType := att.ContentType
		go func() {
			fileID, err := c.app.client.UploadAttachment(ctx, path, contentType, func(sent, total int64) {
				if total <= 0 {
					return
				}
				ratio := float64(sent) / float64(total)
				if ratio < 0 {
					ratio = 0
				}
				if ratio > 1 {
					ratio = 1
				}
				c.post(func() {
					cur := c.attachmentByID(id)
					if cur == nil || !cur.IsUploading() {
						return
					}
					if cur.HasProgress && ratio < 1 && ratio-cur.Progress < 0.01 {
						return
					}
					c.updateAttachment(id, func(a *chatAttachment) {
						a.Progress = ratio
						a.HasProgress = true
					})
				})
			})
			c.post(func() {
				c.uploadsRunning--
				delete(c.uploadCancel, id)
				cur := c.attachmentByID(id)
				if cur != nil && cur.IsUploading() {
					if err != nil {
						if !isAbortErr(err) {
							c.updateAttachment(id, func(a *chatAttachment) {
								a.Upload = uploadFailed
								a.Err = network.ErrorMessage(err)
								a.HasProgress = false
							})
						}
					} else {
						c.updateAttachment(id, func(a *chatAttachment) {
							a.FileID = fileID
							a.Upload = uploadReady
							a.Err = ""
							a.HasProgress = false
						})
					}
				}
				c.pumpUploads()
			})
		}()
	}
}

func (c *chatController) abortUpload(id int) {
	// Drop it from the waiting queue.
	if len(c.uploadQueue) > 0 {
		out := make([]int, 0, len(c.uploadQueue))
		for _, qid := range c.uploadQueue {
			if qid != id {
				out = append(out, qid)
			}
		}
		c.uploadQueue = out
	}
	if cancel, ok := c.uploadCancel[id]; ok {
		cancel()
		delete(c.uploadCancel, id)
	}
}

func (c *chatController) abortAllUploads() {
	c.uploadQueue = nil
	for id, cancel := range c.uploadCancel {
		cancel()
		delete(c.uploadCancel, id)
	}
}

// --- Pending jobs ---

func (c *chatController) answerPendingQuestion(answers []network.AskUserAnswer) {
	cur := c.snap()
	pending := cur.PendingQuestion
	if pending == nil || cur.ConversationID == "" || len(answers) == 0 {
		return
	}
	convID := cur.ConversationID
	go func() {
		err := c.app.client.AnswerRunJob(context.Background(), convID, pending.RunID, pending.JobID, answers)
		c.post(func() {
			if err != nil {
				c.fail(err)
				return
			}
			if p := c.snap().PendingQuestion; p != nil && p.JobID == pending.JobID {
				c.update(func(s *chatState) { s.PendingQuestion = nil })
			}
			c.app.invalidate("inbox")
		})
	}()
}

func (c *chatController) decidePendingApproval(approved bool) {
	cur := c.snap()
	pending := cur.PendingApproval
	if pending == nil || cur.ConversationID == "" {
		return
	}
	convID := cur.ConversationID
	go func() {
		err := c.app.client.DecideRunJob(context.Background(), convID, pending.RunID, pending.JobID, approved, "")
		c.post(func() {
			if err != nil {
				c.fail(err)
				return
			}
			if p := c.snap().PendingApproval; p != nil && p.JobID == pending.JobID {
				c.update(func(s *chatState) { s.PendingApproval = nil })
			}
			c.app.invalidate("inbox")
		})
	}()
}

func (c *chatController) continuePendingRun() {
	cur := c.snap()
	pending := cur.PendingContinue
	if pending == nil || cur.ConversationID == "" {
		return
	}
	convID := cur.ConversationID
	go func() {
		err := c.app.client.ContinueRun(context.Background(), convID, pending.RunID)
		c.post(func() {
			if err != nil {
				c.fail(err)
				return
			}
			if p := c.snap().PendingContinue; p != nil && p.RunID == pending.RunID {
				c.update(func(s *chatState) { s.PendingContinue = nil })
			}
		})
	}()
}

// clearPendingInputForJob clears on-screen prompts answered elsewhere.
func (c *chatController) clearPendingInputForJob(jobID string) {
	if jobID == "" {
		return
	}
	c.update(func(s *chatState) {
		if q := s.PendingQuestion; q != nil && q.JobID == jobID {
			s.PendingQuestion = nil
		}
		if a := s.PendingApproval; a != nil && a.JobID == jobID {
			s.PendingApproval = nil
		}
	})
}

// --- Traces ---

func (c *chatController) toggleTrace(b *chatBubble) {
	if b.Kind != bubbleThinking && b.Kind != bubbleTool {
		return
	}
	c.update(func(s *chatState) {
		for i, cur := range s.Bubbles {
			if cur == b {
				cp := cur.Clone()
				cp.Collapsed = !cp.Collapsed
				cp.Touched = true
				s.Bubbles = append([]*chatBubble(nil), s.Bubbles...)
				s.Bubbles[i] = cp
				return
			}
		}
	})
}

// stop aborts the running turn and requests durable cancellation.
func (c *chatController) stop() {
	cur := c.snap()
	c.mu.Lock()
	cancel := c.cancel
	runID := c.runID
	c.cancel = nil
	c.mu.Unlock()
	if cancel != nil {
		cancel()
	}
	if cur.ConversationID != "" && runID != "" {
		convID := cur.ConversationID
		go func() { _ = c.app.client.CancelRun(context.Background(), convID, runID) }()
	}
	c.jobCallIDs = map[string]string{}
	c.update(func(s *chatState) {
		s.PendingQuestion = nil
		s.PendingApproval = nil
	})
}

// --- Usage and costs ---

func (c *chatController) refreshUsage(conversationID string) {
	if conversationID == "" {
		c.post(func() { c.update(func(s *chatState) { s.Usage = nil }) })
		return
	}
	usage, err := c.app.client.ConversationUsage(context.Background(), conversationID)
	c.post(func() {
		if err != nil || c.snap().ConversationID != conversationID {
			return
		}
		c.update(func(s *chatState) { u := usage; s.Usage = &u })
	})
}

// hydrateConversationCosts fills in billed costs for history bubbles that
// carry usage but not the amount. Call on the main thread; the fetch runs off
// it and the result is applied back through post.
func (c *chatController) hydrateConversationCosts(conversationID string) {
	need := false
	for _, b := range c.snap().Bubbles {
		if b.Kind == bubbleAssistant && b.RunID != "" && b.Usage != nil && !b.Usage.HasCost() {
			need = true
			break
		}
	}
	if !need {
		return
	}
	go func() {
		costs, err := c.app.client.RecentRunBillingCosts(context.Background(), 50)
		if err != nil || len(costs) == 0 {
			return
		}
		c.post(func() {
			if c.snap().ConversationID != conversationID {
				return
			}
			c.update(func(s *chatState) {
				next := append([]*chatBubble(nil), s.Bubbles...)
				changed := false
				for i, b := range next {
					if b.Kind != bubbleAssistant || b.RunID == "" || b.Usage == nil {
						continue
					}
					cost, ok := costs[b.RunID]
					if !ok || cost.Currency == "" {
						continue
					}
					u := *b.Usage
					u = u.WithCost(cost.Amount, cost.Currency)
					cp := b.Clone()
					cp.Usage = &u
					next[i] = cp
					changed = true
				}
				if changed {
					s.Bubbles = next
				}
			})
		})
	}()
}

func (c *chatController) fetchRunCost(convID, runID string, turnID int) {
	if convID == "" || runID == "" {
		return
	}
	go func() {
		var cost *network.RunCost
		for attempt := 0; attempt < 2; attempt++ {
			if attempt > 0 {
				time.Sleep(600 * time.Millisecond)
			}
			found, err := c.app.client.RunBillingCost(context.Background(), runID)
			if err != nil {
				return
			}
			if found != nil && found.Currency != "" {
				cost = found
				if found.HasNonZeroAmount() {
					break
				}
			}
		}
		if cost == nil {
			return
		}
		c.post(func() {
			if c.snap().ConversationID != convID {
				return
			}
			c.update(func(s *chatState) {
				next := append([]*chatBubble(nil), s.Bubbles...)
				for i := len(next) - 1; i >= 0; i-- {
					b := next[i]
					if b.Kind != bubbleAssistant {
						continue
					}
					if b.RunID == runID || b.TurnID == turnID {
						if b.Usage == nil {
							return
						}
						u := b.Usage.WithCost(cost.Amount, cost.Currency)
						cp := b.Clone()
						cp.Usage = &u
						next[i] = cp
						s.Bubbles = next
						return
					}
				}
			})
		})
	}()
}

var _ = iui.ToneNeutral
