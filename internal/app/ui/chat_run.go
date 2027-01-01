package ui

import (
	"context"
	"encoding/json"
	"errors"
	"strconv"
	"strings"
	"time"

	"snya/internal/app/store"
	"snya/internal/network"
	"snya/internal/plugins"
)

const clientToolTimeout = 60 * time.Second

func openAITools(tools []plugins.Tool) []map[string]any {
	out := make([]map[string]any, 0, len(tools))
	for _, t := range tools {
		out = append(out, t.OpenAITool())
	}
	return out
}

// send submits one user turn and relays its run into the log.
func (c *chatController) send(text string) {
	content := trimSpace(text)
	cur := c.snap()
	if cur.Busy || (content == "" && len(cur.Pending) == 0) {
		return
	}
	if cur.AttachmentsUploading() || cur.AttachmentsFailed() {
		return
	}
	pending := append([]*chatAttachment(nil), cur.Pending...)
	c.turnSerial++
	turnID := c.turnSerial
	now := time.Now()
	userAtts := make([]*chatAttachment, 0, len(pending))
	for _, a := range pending {
		userAtts = append(userAtts, a.Clone())
	}
	c.update(func(s *chatState) {
		s.Busy = true
		s.Err = ""
		s.Bubbles = append(append([]*chatBubble(nil), s.Bubbles...), &chatBubble{
			Kind: bubbleUser, Text: content, Attachments: userAtts, TurnID: turnID, Time: &now,
		})
		s.Pending = nil
	})

	plan := c.app.pluginPlan()
	offeredTools := map[string]bool{}
	clientTools := openAITools(plan.Tools)
	for _, t := range plan.Tools {
		offeredTools[t.Name] = true
	}
	offeredOverrides := map[string]bool{}
	for _, ov := range plan.Overrides {
		offeredOverrides[ov] = true
	}
	reasoning := store.ReasoningFromToken(c.app.prefs.Peek().ReasoningToken)
	model := trimSpace(c.app.prefs.Peek().Model)
	go c.runTurn(content, pending, turnID, plan, clientTools, offeredTools, offeredOverrides, reasoning, model, cur.ConversationID, cur.AgentID)
}

func (c *chatController) runTurn(
	content string,
	pending []*chatAttachment,
	turnID int,
	plan plugins.Plan,
	clientTools []map[string]any,
	offeredTools map[string]bool,
	offeredOverrides map[string]bool,
	reasoning store.ReasoningSetting,
	model string,
	convID, agentID string,
) {
	ctx, cancel := context.WithCancel(context.Background())
	c.mu.Lock()
	c.cancel = cancel
	c.runID = ""
	c.mu.Unlock()

	if convID == "" {
		if agentID == "" {
			agents, err := c.app.client.ListAgents(ctx)
			if err != nil {
				c.post(func() { c.finishTurn(err, "", turnID, "", offeredTools, offeredOverrides) })
				return
			}
			if len(agents) == 0 {
				c.post(func() {
					c.finishTurn(errors.New("No agent available."), "", turnID, "", offeredTools, offeredOverrides)
				})
				return
			}
			agentID = agents[0].ID
		}
		newID, err := c.app.client.CreateConversation(ctx, agentID, "")
		if err != nil {
			c.post(func() { c.finishTurn(err, "", turnID, "", offeredTools, offeredOverrides) })
			return
		}
		convID = newID
		c.post(func() {
			c.update(func(s *chatState) {
				s.ConversationID = convID
				if s.AgentID == "" {
					s.AgentID = agentID
				}
			})
			c.app.invalidate("conversations")
		})
	}

	var inputParts []network.RunInputPart
	var attachmentIDs []string
	for _, a := range pending {
		if a.IsText {
			inputParts = append(inputParts, a.InputPart())
		} else if a.FileID != "" {
			attachmentIDs = append(attachmentIDs, a.FileID)
		}
	}
	req := network.RunRequest{
		ConversationID:   convID,
		Message:          content,
		AttachmentIDs:    attachmentIDs,
		InputParts:       inputParts,
		ClientTools:      clientTools,
		ClientSkills:     plan.Skills,
		Overrides:        plan.Overrides,
		Context:          plan.Context,
		ReasoningEffort:  reasoning.Effort,
		DisableReasoning: reasoning.DisableReasoning(),
		Model:            model,
	}
	err := c.app.client.RunConversation(ctx, req, func(ev network.RunEvent) {
		c.post(func() { c.handleEvent(ev, turnID, convID, offeredTools, offeredOverrides) })
	})
	c.post(func() { c.finishTurn(err, convID, turnID, "", offeredTools, offeredOverrides) })
}

func (c *chatController) finishTurn(err error, convID string, turnID int, _ string, _ map[string]bool, _ map[string]bool) {
	c.mu.Lock()
	c.cancel = nil
	c.runID = ""
	c.mu.Unlock()
	if c.disposed {
		return
	}
	if err != nil {
		c.fail(err)
	}
	c.finalizeTurn()
	c.update(func(s *chatState) {
		s.Busy = false
		s.PendingQuestion = nil
		s.PendingApproval = nil
		s.PendingContinue = nil
	})
	c.app.invalidate("conversations")
	if convID == "" {
		convID = c.snap().ConversationID
	}
	if convID != "" {
		go c.refreshUsage(convID)
	}
}

func (c *chatController) traceFold() (collapsed, touched bool) {
	bubbles := c.snap().Bubbles
	for i := len(bubbles) - 1; i >= 0; i-- {
		b := bubbles[i]
		if b.Kind == bubbleThinking || b.Kind == bubbleTool {
			return b.Collapsed, b.Touched
		}
	}
	return false, false
}

func (c *chatController) handleEvent(ev network.RunEvent, turnID int, convID string, offeredTools, offeredOverrides map[string]bool) {
	switch ev.Kind {
	case network.EventRunStarted:
		c.mu.Lock()
		c.runID = ev.RunID
		c.mu.Unlock()
	case network.EventAttemptStarted:
		// A retry restarts the model turn; the next deltas build a fresh row.
	case network.EventMessageDelta:
		c.appendAssistantDelta(ev.Delta, turnID)
	case network.EventReasoningDelta:
		c.appendReasoningDelta(ev.Delta)
	case network.EventToolCallStarted:
		c.ensureToolBubble(ev.ID, ev.Name, ev.Arguments)
	case network.EventToolCallClient:
		if ev.JobID != "" {
			c.jobCallIDs[ev.JobID] = ev.ID
		}
		c.ensureToolBubble(ev.ID, ev.Name, ev.Arguments)
		plan := c.app.pluginPlan()
		go c.runClientTool(ev, convID, plan, offeredTools, offeredOverrides)
	case network.EventToolCallCompleted:
		if ev.JobID != "" {
			delete(c.jobCallIDs, ev.JobID)
		}
		c.clearPendingInputForJob(ev.JobID)
		c.completeToolCall(ev.ID, ev.Name, ev.Arguments, ev.Result)
	case network.EventToolCallInterrupted:
		delete(c.jobCallIDs, ev.JobID)
		c.clearPendingInputForJob(ev.JobID)
		msg := ev.Error
		if msg == "" {
			msg = "tool interrupted"
		}
		c.completeToolCall(ev.ID, ev.Name, map[string]any{}, "Error: "+msg)
	case network.EventToolOutput:
		c.appendToolOutput(ev.JobID, ev.Delta)
	case network.EventToolApprovalRequired:
		c.jobCallIDs[ev.JobID] = ev.ID
		c.ensureToolBubble(ev.ID, ev.Name, ev.Arguments)
		runID := ev.RunID
		if runID == "" {
			runID = c.currentRunID()
		}
		c.update(func(s *chatState) {
			s.PendingApproval = &pendingApproval{
				RunID: runID, JobID: ev.JobID, ToolCallID: ev.ID, Name: ev.Name,
				Args: ev.Arguments, Reason: ev.Reason,
			}
		})
	case network.EventAwaitingInput:
		c.handleAwaitingInput(ev)
	case network.EventRunContinued:
		c.update(func(s *chatState) {
			if s.PendingContinue == nil || s.PendingContinue.RunID == ev.RunID {
				s.PendingContinue = nil
			}
		})
	case network.EventRunCompleted:
		c.completeTurn(ev.Content, turnID, ev.MessageID)
	case network.EventUsageReported:
		runID := ev.RunID
		if runID == "" {
			runID = c.currentRunID()
		}
		if ev.Usage != nil {
			c.applyUsage(*ev.Usage, turnID, runID)
		}
	case network.EventRunFailed:
		c.update(func(s *chatState) {
			s.Err = ev.Error
			s.PendingQuestion = nil
			s.PendingApproval = nil
			s.PendingContinue = nil
		})
	case network.EventRunCanceled:
		c.update(func(s *chatState) {
			s.PendingQuestion = nil
			s.PendingApproval = nil
			s.PendingContinue = nil
		})
	}
}

func (c *chatController) currentRunID() string {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.runID
}

func (c *chatController) handleAwaitingInput(ev network.RunEvent) {
	runID := ev.RunID
	if runID == "" {
		runID = c.currentRunID()
	}
	switch ev.KindName {
	case "continue_required":
		payload := ev.Request
		if payload == nil {
			payload = map[string]any{}
		}
		pc := &pendingContinue{
			RunID:              runID,
			Reason:             stringField(payload, "reason"),
			Message:            stringField(payload, "message"),
			TurnsUsed:          intFromField(payload, "turns_used"),
			MaxTurns:           intFromField(payload, "max_turns"),
			ElapsedSeconds:     intFromField(payload, "elapsed_seconds"),
			MaxDurationSeconds: intFromField(payload, "max_duration_seconds"),
		}
		c.update(func(s *chatState) {
			s.PendingContinue = pc
			s.PendingQuestion = nil
			s.PendingApproval = nil
		})
	case "question":
		questions := network.ParseAskUserQuestions(ev.Request)
		if len(questions) == 0 {
			return
		}
		pq := &pendingQuestion{RunID: runID, JobID: ev.JobID, Questions: questions}
		c.update(func(s *chatState) {
			s.PendingQuestion = pq
			s.PendingApproval = nil
			s.PendingContinue = nil
		})
	case "approval":
		cur := c.snap().PendingApproval
		if cur == nil || cur.JobID != ev.JobID {
			c.update(func(s *chatState) {
				s.PendingApproval = &pendingApproval{RunID: runID, JobID: ev.JobID}
				s.PendingQuestion = nil
				s.PendingContinue = nil
			})
		}
	}
}

func stringField(m map[string]any, key string) string {
	if m == nil {
		return ""
	}
	if s, ok := m[key].(string); ok {
		return s
	}
	if v, ok := m[key]; ok && v != nil {
		return trimSpace(toText(v))
	}
	return ""
}

func toText(v any) string {
	switch x := v.(type) {
	case string:
		return x
	case bool:
		if x {
			return "true"
		}
		return "false"
	case float64:
		return formatNumber(x)
	case int:
		return itoa(x)
	}
	b, _ := json.Marshal(v)
	return string(b)
}

func formatNumber(f float64) string {
	if f == float64(int64(f)) {
		return itoa(int(int64(f)))
	}
	return strings.TrimRight(strings.TrimRight(strconv.FormatFloat(f, 'f', 6, 64), "0"), ".")
}

func intFromField(m map[string]any, key string) int {
	if m == nil {
		return 0
	}
	switch x := m[key].(type) {
	case float64:
		return int(x)
	case int:
		return x
	case string:
		n := 0
		neg := false
		for i, r := range trimSpace(x) {
			if i == 0 && r == '-' {
				neg = true
				continue
			}
			if r < '0' || r > '9' {
				return 0
			}
			n = n*10 + int(r-'0')
		}
		if neg {
			n = -n
		}
		return n
	}
	return 0
}

func (c *chatController) appendToolOutput(jobID, delta string) {
	if jobID == "" || delta == "" {
		return
	}
	callID := c.jobCallIDs[jobID]
	if callID == "" {
		return
	}
	c.update(func(s *chatState) {
		for i := len(s.Bubbles) - 1; i >= 0; i-- {
			b := s.Bubbles[i]
			if b.ToolCallID == nil || *b.ToolCallID != callID {
				continue
			}
			combined := b.ToolResult + delta
			if len(combined) > 65536 {
				combined = combined[len(combined)-65536:]
			}
			cp := b.Clone()
			cp.ToolResult = combined
			cp.ToolRunning = true
			next := append([]*chatBubble(nil), s.Bubbles...)
			next[i] = cp
			s.Bubbles = next
			return
		}
	})
}

func (c *chatController) ensureToolBubble(id, name string, args map[string]any) {
	c.update(func(s *chatState) {
		for i := len(s.Bubbles) - 1; i >= 0; i-- {
			b := s.Bubbles[i]
			if b.ToolCallID == nil || *b.ToolCallID != id {
				continue
			}
			cp := b.Clone()
			if trimSpace(cp.Text) == "" {
				cp.Text = name
			}
			if len(args) > 0 {
				cp.ToolArgs = args
			}
			next := append([]*chatBubble(nil), s.Bubbles...)
			next[i] = cp
			s.Bubbles = next
			return
		}
		collapsed, touched := c.traceFold()
		idCopy := id
		s.Bubbles = append(append([]*chatBubble(nil), s.Bubbles...), &chatBubble{
			Kind: bubbleTool, Text: name, ToolCallID: &idCopy, ToolArgs: args,
			ToolRunning: true, Collapsed: collapsed, Touched: touched,
		})
	})
}

func (c *chatController) completeToolCall(id, name string, args map[string]any, result string) {
	c.update(func(s *chatState) {
		next := append([]*chatBubble(nil), s.Bubbles...)
		for i := len(next) - 1; i >= 0; i-- {
			b := next[i]
			if b.ToolCallID == nil || *b.ToolCallID != id {
				continue
			}
			cp := b.Clone()
			cp.ToolRunning = false
			cp.ToolResult = result
			if len(args) > 0 {
				cp.ToolArgs = args
			}
			if !cp.Touched {
				cp.Collapsed = true
			}
			next[i] = cp
			s.Bubbles = next
			return
		}
		collapsed, touched := c.traceFold()
		idCopy := id
		s.Bubbles = append(next, &chatBubble{
			Kind: bubbleTool, Text: name, ToolCallID: &idCopy, ToolArgs: args,
			ToolResult: result, Collapsed: collapsed, Touched: touched,
		})
	})
}

func (c *chatController) appendReasoningDelta(delta string) {
	if delta == "" {
		return
	}
	c.update(func(s *chatState) {
		next := append([]*chatBubble(nil), s.Bubbles...)
		if n := len(next); n > 0 {
			last := next[n-1]
			if last.Kind == bubbleThinking && last.Streaming {
				cp := last.Clone()
				cp.Text += delta
				next[n-1] = cp
				s.Bubbles = next
				return
			}
		}
		collapsed, touched := c.traceFold()
		s.Bubbles = append(next, &chatBubble{
			Kind: bubbleThinking, Text: delta, Streaming: true, Collapsed: collapsed, Touched: touched,
		})
	})
}

func (c *chatController) appendAssistantDelta(delta string, turnID int) {
	if delta == "" {
		return
	}
	c.foldThinking()
	c.update(func(s *chatState) {
		next := append([]*chatBubble(nil), s.Bubbles...)
		if n := len(next); n > 0 {
			last := next[n-1]
			if last.Kind == bubbleAssistant && last.TurnID == turnID {
				cp := last.Clone()
				cp.Text += delta
				next[n-1] = cp
				s.Bubbles = next
				return
			}
		}
		now := time.Now()
		s.Bubbles = append(next, &chatBubble{
			Kind: bubbleAssistant, Text: delta, Streaming: true, TurnID: turnID, Time: &now,
		})
	})
}

func (c *chatController) foldThinking() {
	c.update(func(s *chatState) {
		next := append([]*chatBubble(nil), s.Bubbles...)
		changed := false
		for i, b := range next {
			if b.Kind != bubbleThinking || !b.Streaming {
				continue
			}
			cp := b.Clone()
			cp.Streaming = false
			if !cp.Touched {
				cp.Collapsed = true
			}
			next[i] = cp
			changed = true
		}
		if changed {
			s.Bubbles = next
		}
	})
}

func (c *chatController) completeTurn(content string, turnID int, messageID string) {
	c.update(func(s *chatState) {
		next := append([]*chatBubble(nil), s.Bubbles...)
		start := len(next)
		for start > 0 && next[start-1].Kind == bubbleAssistant && next[start-1].TurnID == turnID {
			start--
		}
		var firstTime *time.Time
		if start < len(next) {
			firstTime = next[start].Time
		} else {
			now := time.Now()
			firstTime = &now
		}
		replacement := make([]*chatBubble, 0, 1)
		if trimmed := trimSpace(content); trimmed != "" {
			replacement = append(replacement, &chatBubble{
				Kind: bubbleAssistant, Text: trimmed, TurnID: turnID, MessageID: trimSpace(messageID), Time: firstTime,
			})
		}
		// The replacement covers the trailing streamed assistant rows only.
		out := append([]*chatBubble(nil), next[:start]...)
		out = append(out, replacement...)
		s.Bubbles = out
	})
	c.foldThinking()
}

func (c *chatController) applyUsage(usage network.RunUsage, turnID int, runID string) {
	c.update(func(s *chatState) {
		next := append([]*chatBubble(nil), s.Bubbles...)
		for i := len(next) - 1; i >= 0; i-- {
			b := next[i]
			if b.TurnID != turnID || b.Kind != bubbleAssistant {
				continue
			}
			cp := b.Clone()
			u := usage
			cp.Usage = &u
			if runID != "" {
				cp.RunID = runID
			}
			next[i] = cp
			s.Bubbles = next
			break
		}
	})
	if runID != "" {
		go c.fetchRunCost(c.snap().ConversationID, runID, turnID)
	}
	if convID := c.snap().ConversationID; convID != "" {
		go c.refreshUsage(convID)
	}
}

func (c *chatController) finalizeTurn() {
	c.update(func(s *chatState) {
		out := make([]*chatBubble, 0, len(s.Bubbles))
		for _, b := range s.Bubbles {
			cp := b.Clone()
			if cp.Streaming {
				cp.Streaming = false
				if !cp.Touched {
					cp.Collapsed = true
				}
			}
			if cp.Kind == bubbleTool && cp.ToolRunning {
				cp.ToolRunning = false
				if cp.ToolResult == "" {
					cp.ToolResult = toolResultInterrupted
				}
				if !cp.Touched {
					cp.Collapsed = true
				}
			}
			if cp.Kind == bubbleAssistant && trimSpace(cp.Text) == "" {
				continue
			}
			out = append(out, cp)
		}
		s.Bubbles = out
	})
}

// runClientTool executes one client-owned call on this device and resumes the
// run with its result.
func (c *chatController) runClientTool(ev network.RunEvent, convID string, plan plugins.Plan, offeredTools, offeredOverrides map[string]bool) {
	name := trimSpace(ev.Name)
	var tool *plugins.Tool
	if !strings.HasPrefix(name, plugins.CloudToolNamespace) {
		for i := range plan.Tools {
			if plan.Tools[i].Name == name {
				tool = &plan.Tools[i]
				break
			}
		}
	}
	result := ""
	if tool == nil {
		result = "Error: unknown tool \"" + name + "\""
	} else {
		ctx, cancel := context.WithTimeout(context.Background(), clientToolTimeout)
		doneCh := make(chan struct {
			text string
			err  error
		}, 1)
		go func() {
			text, err := tool.Execute(ctx, ev.Arguments)
			doneCh <- struct {
				text string
				err  error
			}{text, err}
		}()
		select {
		case out := <-doneCh:
			if out.err != nil {
				result = "Error: " + out.err.Error()
			} else {
				result = out.text
			}
		case <-ctx.Done():
			if ctx.Err() == context.DeadlineExceeded {
				result = "Error: tool \"" + name + "\" timed out after " + itoa(int(clientToolTimeout/time.Second)) + "s"
			} else {
				cancel()
				return
			}
		}
		cancel()
	}
	if ev.RunID == "" {
		return
	}
	c.post(func() {
		cur := c.snap()
		if !cur.Busy || c.disposed || (cur.ConversationID != "" && cur.ConversationID != convID) {
			return
		}
		nowPlan := c.app.pluginPlan()
		var additions []map[string]any
		for _, t := range nowPlan.Tools {
			if !offeredTools[t.Name] {
				offeredTools[t.Name] = true
				additions = append(additions, t.OpenAITool())
			}
		}
		var overrideAdds []string
		for _, ov := range nowPlan.Overrides {
			if !offeredOverrides[ov] {
				offeredOverrides[ov] = true
				overrideAdds = append(overrideAdds, ov)
			}
		}
		go func() {
			err := c.app.client.SubmitClientToolResult(context.Background(), convID, ev.RunID, ev.ID, result, additions, overrideAdds)
			if err != nil {
				c.post(func() { c.fail(err) })
			}
		}()
	})
}

// --- Slash-command operations ---

func (c *chatController) shakeConversation(done func(network.ShakeConversationResult), onErr func(error)) {
	convID := c.snap().ConversationID
	if convID == "" {
		if onErr != nil {
			onErr(errors.New("No active conversation to shake."))
		}
		return
	}
	go func() {
		res, err := c.app.client.ShakeConversation(context.Background(), convID, nil)
		c.post(func() {
			if err != nil {
				if onErr != nil {
					onErr(err)
				}
				return
			}
			if c.snap().ConversationID == convID {
				go c.refreshUsage(convID)
			}
			if done != nil {
				done(res)
			}
		})
	}()
}

func (c *chatController) compactConversation(instructions string, done func(network.CompactConversationResult), onErr func(error)) {
	convID := c.snap().ConversationID
	if convID == "" {
		if onErr != nil {
			onErr(errors.New("No active conversation to compact."))
		}
		return
	}
	go func() {
		res, err := c.app.client.CompactConversation(context.Background(), convID, nil, instructions)
		c.post(func() {
			if err != nil {
				if onErr != nil {
					onErr(err)
				}
				return
			}
			if c.snap().ConversationID == convID {
				go c.refreshUsage(convID)
			}
			if done != nil {
				done(res)
			}
		})
	}()
}

func (c *chatController) forkConversation(upToMessageID, title string, done func(network.ForkConversationResult), onErr func(error)) {
	convID := c.snap().ConversationID
	if convID == "" {
		if onErr != nil {
			onErr(errors.New("No active conversation to fork."))
		}
		return
	}
	go func() {
		res, err := c.app.client.ForkConversation(context.Background(), convID, network.ForkOptions{
			UpToMessageID: upToMessageID, Title: title,
		})
		c.post(func() {
			if err != nil {
				if onErr != nil {
					onErr(err)
				}
				return
			}
			c.app.invalidate("conversations")
			if res.ID != "" {
				c.openConversation(res.ID, res.AgentID)
			}
			if done != nil {
				done(res)
			}
		})
	}()
}

func (c *chatController) conversationContext(convID string) (network.ConversationContext, error) {
	return c.app.client.ConversationContext(context.Background(), convID)
}
