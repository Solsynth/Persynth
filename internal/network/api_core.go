package network

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strings"
	"time"
)

// --- Agents ---

func (c *Client) ListAgents(ctx context.Context) ([]Agent, error) {
	v, _, err := c.get(ctx, "/persona/agents", nil)
	if err != nil {
		return nil, err
	}
	var out []Agent
	for _, item := range asList(v) {
		if m := asMap(item); m != nil {
			out = append(out, ParseAgent(m))
		}
	}
	return out, nil
}

type AgentInput struct {
	ID                      string
	Name                    string
	Description             string
	SystemPrompt            string
	DefaultModel            *string
	Temperature             *float64
	TopP                    *float64
	MaxCompletionTokens     *int
	ChatMaxCompletionTokens *int
	DisableThinking         *bool
	Abilities               []string
	DefaultSkills           []string
	AlwaysSkills            []string
	DefaultKnowledgeBases   []string
	AlwaysKnowledgeBases    []string
	Enabled                 bool
}

func (in AgentInput) toMap() map[string]any {
	m := map[string]any{
		"name":                    in.Name,
		"description":             in.Description,
		"system_prompt":           in.SystemPrompt,
		"abilities":               nonNil(in.Abilities),
		"default_skills":          nonNil(in.DefaultSkills),
		"always_skills":           nonNil(in.AlwaysSkills),
		"default_knowledge_bases": nonNil(in.DefaultKnowledgeBases),
		"always_knowledge_bases":  nonNil(in.AlwaysKnowledgeBases),
		"enabled":                 in.Enabled,
	}
	if in.ID != "" {
		m["id"] = in.ID
	}
	if in.DefaultModel != nil {
		m["default_model"] = *in.DefaultModel
	}
	if in.Temperature != nil {
		m["temperature"] = *in.Temperature
	}
	if in.TopP != nil {
		m["top_p"] = *in.TopP
	}
	if in.MaxCompletionTokens != nil {
		m["max_completion_tokens"] = *in.MaxCompletionTokens
	}
	if in.ChatMaxCompletionTokens != nil {
		m["chat_max_completion_tokens"] = *in.ChatMaxCompletionTokens
	}
	if in.DisableThinking != nil {
		m["disable_thinking"] = *in.DisableThinking
	}
	return m
}

func nonNil(s []string) []string {
	if s == nil {
		return []string{}
	}
	return s
}

func (c *Client) CreateAgent(ctx context.Context, in AgentInput) (Agent, error) {
	v, err := c.post(ctx, "/persona/agents", in.toMap())
	if err != nil {
		return Agent{}, err
	}
	m := asMap(v)
	if m == nil {
		return Agent{}, errors.New("agent creation returned no agent")
	}
	return ParseAgent(m), nil
}

func (c *Client) UpdateAgent(ctx context.Context, id string, patch map[string]any) (Agent, error) {
	v, err := c.patch(ctx, "/persona/agents/"+pathEsc(id), patch)
	if err != nil {
		return Agent{}, err
	}
	m := asMap(v)
	if m == nil {
		return Agent{}, errors.New("agent update returned no agent")
	}
	return ParseAgent(m), nil
}

func (c *Client) DeleteAgent(ctx context.Context, id string) error {
	_, err := c.del(ctx, "/persona/agents/"+pathEsc(id), nil)
	return err
}

func (c *Client) TriggerAutonomousRun(ctx context.Context, agentID string, input map[string]any) (SubmittedRun, error) {
	body := map[string]any{}
	for k, v := range input {
		if s, ok := v.(string); ok && strings.TrimSpace(s) == "" {
			continue
		}
		body[k] = v
	}
	v, err := c.post(ctx, "/persona/agents/"+pathEsc(agentID)+"/autonomous-runs", body)
	if err != nil {
		return SubmittedRun{}, err
	}
	return ParseSubmittedRun(asMap(v)), nil
}

// --- Conversations ---

type ConversationListOptions struct {
	Take    int
	Offset  int
	AgentID string
	Kind    string
}

func (c *Client) ListConversations(ctx context.Context, opt ConversationListOptions) ([]Conversation, error) {
	if opt.Take <= 0 {
		opt.Take = 50
	}
	query := q(
		"take", fmt.Sprint(opt.Take),
		"offset", fmt.Sprint(opt.Offset),
		"agent_id", strings.TrimSpace(opt.AgentID),
		"kind", strings.TrimSpace(opt.Kind),
	)
	v, _, err := c.get(ctx, "/persona/conversations", query)
	if err != nil {
		return nil, err
	}
	var out []Conversation
	for _, item := range asList(v) {
		if m := asMap(item); m != nil {
			out = append(out, ParseConversation(m))
		}
	}
	return out, nil
}

func (c *Client) ResolveMainConversation(ctx context.Context, agentID string) (Conversation, error) {
	v, err := c.post(ctx, "/persona/conversations", map[string]any{
		"agent_id": agentID, "kind": "main", "title": "",
	})
	if err != nil {
		return Conversation{}, err
	}
	m := asMap(v)
	if m == nil {
		return Conversation{}, errors.New("main conversation returned no thread")
	}
	conv := ParseConversation(m)
	if conv.ID == "" {
		return Conversation{}, errors.New("main conversation returned no id")
	}
	return conv, nil
}

func (c *Client) ListMessages(ctx context.Context, conversationID string, take, offset int) ([]Message, error) {
	if take <= 0 {
		take = 200
	}
	v, _, err := c.get(ctx, "/persona/conversations/"+pathEsc(conversationID)+"/messages", q("take", fmt.Sprint(take), "offset", fmt.Sprint(offset)))
	if err != nil {
		return nil, err
	}
	var out []Message
	for _, item := range asList(v) {
		if m := asMap(item); m != nil {
			out = append(out, ParseMessage(m))
		}
	}
	return out, nil
}

func (c *Client) CreateConversation(ctx context.Context, agentID, title string) (string, error) {
	v, err := c.post(ctx, "/persona/conversations", map[string]any{"agent_id": agentID, "title": title})
	if err != nil {
		return "", err
	}
	id := str(asMap(v)["id"])
	if id == "" {
		return "", errors.New("conversation creation returned no id")
	}
	return id, nil
}

func (c *Client) DeleteConversation(ctx context.Context, id string) error {
	_, err := c.del(ctx, "/persona/conversations/"+pathEsc(id), nil)
	return err
}

func (c *Client) DeleteConversations(ctx context.Context, ids []string) (int, error) {
	v, err := c.post(ctx, "/persona/conversations/batch-delete", map[string]any{"ids": ids})
	if err != nil {
		return 0, err
	}
	return intVal(asMap(v)["deleted"]), nil
}

func (c *Client) SetConversationGroup(ctx context.Context, ids []string, groupID string) (int, error) {
	v, err := c.post(ctx, "/persona/conversations/group", map[string]any{"ids": ids, "group_id": groupID})
	if err != nil {
		return 0, err
	}
	return intVal(asMap(v)["updated"]), nil
}

func (c *Client) ListConversationGroups(ctx context.Context) ([]ConversationGroup, error) {
	v, _, err := c.get(ctx, "/persona/conversation-groups", nil)
	if err != nil {
		return nil, err
	}
	var out []ConversationGroup
	for _, item := range asList(v) {
		if m := asMap(item); m != nil {
			out = append(out, ParseConversationGroup(m))
		}
	}
	return out, nil
}

func (c *Client) CreateConversationGroup(ctx context.Context, name, description string) (ConversationGroup, error) {
	v, err := c.post(ctx, "/persona/conversation-groups", map[string]any{"name": name, "description": description})
	if err != nil {
		return ConversationGroup{}, err
	}
	m := asMap(v)
	if m == nil {
		return ConversationGroup{}, errors.New("group creation returned no group")
	}
	return ParseConversationGroup(m), nil
}

type GroupUpdate struct {
	Name        *string
	Description *string
	Archived    *bool
}

func (c *Client) UpdateConversationGroup(ctx context.Context, id string, u GroupUpdate) (ConversationGroup, error) {
	body := map[string]any{}
	if u.Name != nil {
		body["name"] = *u.Name
	}
	if u.Description != nil {
		body["description"] = *u.Description
	}
	if u.Archived != nil {
		body["archived"] = *u.Archived
	}
	v, err := c.patch(ctx, "/persona/conversation-groups/"+pathEsc(id), body)
	if err != nil {
		return ConversationGroup{}, err
	}
	m := asMap(v)
	if m == nil {
		return ConversationGroup{}, errors.New("group update returned no group")
	}
	return ParseConversationGroup(m), nil
}

func (c *Client) DeleteConversationGroup(ctx context.Context, id string) error {
	_, err := c.del(ctx, "/persona/conversation-groups/"+pathEsc(id), nil)
	return err
}

// --- Runs and streaming ---

// RunRequest is one user turn submitted to a conversation.
type RunRequest struct {
	ConversationID   string
	Message          string
	AttachmentIDs    []string
	InputParts       []RunInputPart
	ClientTools      []map[string]any
	ClientSkills     []ClientSkill
	Overrides        []string
	Context          []string
	ReasoningEffort  string
	DisableReasoning *bool
	Model            string
}

func (r RunRequest) body() map[string]any {
	body := map[string]any{"message": r.Message, "stream": false}
	if len(r.AttachmentIDs) > 0 {
		body["attachment_ids"] = r.AttachmentIDs
	}
	if len(r.InputParts) > 0 {
		parts := make([]map[string]any, 0, len(r.InputParts))
		for _, p := range r.InputParts {
			parts = append(parts, p.ToMap())
		}
		body["input_parts"] = parts
	}
	if len(r.ClientTools) > 0 {
		body["client_tools"] = r.ClientTools
	}
	if len(r.ClientSkills) > 0 {
		body["client_skills"] = r.ClientSkills
	}
	if len(r.Overrides) > 0 {
		body["overrides"] = r.Overrides
	}
	if len(r.Context) > 0 {
		body["context"] = r.Context
	}
	if m := strings.TrimSpace(r.Model); m != "" {
		body["model"] = m
	}
	if effort := strings.TrimSpace(r.ReasoningEffort); effort != "" {
		body["reasoning_effort"] = effort
	}
	if r.DisableReasoning != nil {
		body["disable_reasoning"] = *r.DisableReasoning
	}
	return body
}

// RunConversation starts a turn and relays its events to onEvent, tailing the
// durable run's SSE stream and reconnecting with the cursor after a drop.
func (c *Client) RunConversation(ctx context.Context, req RunRequest, onEvent func(RunEvent)) error {
	resp, err := c.rawRequest(ctx, http.MethodPost, "/persona/conversations/"+pathEsc(req.ConversationID)+"/runs", nil, req.body(), requestOptions{
		headers: map[string]string{"Accept": "text/event-stream, application/json"},
	})
	if err != nil {
		return err
	}
	ct := strings.ToLower(resp.Header.Get("Content-Type"))
	if strings.Contains(ct, "text/event-stream") {
		defer resp.Body.Close()
		return ParseRunEventRecords(resp.Body, func(rec RunEventRecord) error {
			if rec.Event != nil && onEvent != nil {
				onEvent(*rec.Event)
			}
			return nil
		})
	}
	data, err := io.ReadAll(resp.Body)
	resp.Body.Close()
	if err != nil {
		return err
	}
	m, err := parseJSONMap(data)
	if err != nil {
		return errors.New("invalid run response")
	}
	if m == nil {
		return errors.New("invalid run response")
	}
	submitted := ParseSubmittedRun(m)
	if submitted.RunID == "" {
		return errNoRunID
	}
	if onEvent != nil {
		onEvent(RunEvent{Kind: EventRunStarted, RunID: submitted.RunID})
	}
	return c.tailRun(ctx, req.ConversationID, submitted.RunID, 0, onEvent)
}

// WatchRunEvents tails a run's persisted events starting after cursor.
func (c *Client) WatchRunEvents(ctx context.Context, conversationID, runID string, after int, onEvent func(RunEvent)) error {
	return c.tailRun(ctx, conversationID, runID, after, onEvent)
}

func (c *Client) tailRun(ctx context.Context, conversationID, runID string, after int, onEvent func(RunEvent)) error {
	cursor := after
	attempts := 0
	for {
		if err := ctx.Err(); err != nil {
			return err
		}
		terminal, err := c.tailOnce(ctx, conversationID, runID, &cursor, onEvent)
		if err == nil && terminal {
			return nil
		}
		if err == nil {
			run, gerr := c.GetRun(ctx, conversationID, runID)
			if gerr == nil && run.IsTerminal() {
				return nil
			}
			if gerr != nil {
				err = gerr
			} else {
				err = errors.New("run event stream ended early")
			}
		}
		if ctx.Err() != nil {
			return ctx.Err()
		}
		var apiErr *APIError
		if errors.As(err, &apiErr) {
			if IsUnauthorized(err) || apiErr.Status == 404 || apiErr.Status == 410 {
				return err
			}
		}
		attempts++
		if attempts > 30 {
			return errors.New("lost the connection to the run event stream")
		}
		delay := time.Duration(250*min(max(attempts, 1), 4)) * time.Millisecond
		select {
		case <-ctx.Done():
			return ctx.Err()
		case <-time.After(delay):
		}
	}
}

func (c *Client) tailOnce(ctx context.Context, conversationID, runID string, cursor *int, onEvent func(RunEvent)) (bool, error) {
	query := url.Values{}
	if *cursor > 0 {
		query.Set("after", fmt.Sprint(*cursor))
	}
	headers := map[string]string{"Accept": "text/event-stream"}
	if *cursor > 0 {
		headers["Last-Event-ID"] = fmt.Sprint(*cursor)
	}
	resp, err := c.rawRequest(ctx, http.MethodGet,
		"/persona/conversations/"+pathEsc(conversationID)+"/runs/"+pathEsc(runID)+"/events",
		query, nil, requestOptions{headers: headers})
	if err != nil {
		return false, err
	}
	defer resp.Body.Close()
	terminal := false
	err = ParseRunEventRecords(resp.Body, func(rec RunEventRecord) error {
		if rec.ID > *cursor {
			*cursor = rec.ID
		}
		if rec.Event != nil && onEvent != nil {
			onEvent(*rec.Event)
		}
		if IsTerminalRunEvent(rec.Type) {
			terminal = true
		}
		return nil
	})
	if err != nil {
		return false, err
	}
	return terminal, nil
}

func (c *Client) GetRun(ctx context.Context, conversationID, runID string) (ConversationRun, error) {
	v, _, err := c.get(ctx, "/persona/conversations/"+pathEsc(conversationID)+"/runs/"+pathEsc(runID), nil)
	if err != nil {
		return ConversationRun{}, err
	}
	m := asMap(v)
	if m == nil {
		return ConversationRun{}, errors.New("invalid run response")
	}
	return ParseConversationRun(m), nil
}

func (c *Client) CancelRun(ctx context.Context, conversationID, runID string) error {
	_, err := c.post(ctx, "/persona/conversations/"+pathEsc(conversationID)+"/runs/"+pathEsc(runID)+"/cancel", nil)
	return err
}

func (c *Client) ContinueRun(ctx context.Context, conversationID, runID string) error {
	_, err := c.post(ctx, "/persona/conversations/"+pathEsc(conversationID)+"/runs/"+pathEsc(runID)+"/continue", nil)
	return err
}

func (c *Client) AnswerRunJob(ctx context.Context, conversationID, runID, jobID string, answers []AskUserAnswer) error {
	list := make([]map[string]any, 0, len(answers))
	for _, a := range answers {
		list = append(list, a.ToMap())
	}
	_, err := c.post(ctx, "/persona/conversations/"+pathEsc(conversationID)+"/runs/"+pathEsc(runID)+"/jobs/"+pathEsc(jobID)+"/answer", map[string]any{"answers": list})
	return err
}

func (c *Client) DecideRunJob(ctx context.Context, conversationID, runID, jobID string, approved bool, reason string) error {
	body := map[string]any{"approved": approved}
	if s := strings.TrimSpace(reason); s != "" {
		body["reason"] = s
	}
	_, err := c.post(ctx, "/persona/conversations/"+pathEsc(conversationID)+"/runs/"+pathEsc(runID)+"/jobs/"+pathEsc(jobID)+"/decision", body)
	return err
}

func (c *Client) SubmitClientToolResult(ctx context.Context, conversationID, runID, toolCallID, result string, clientTools []map[string]any, overrides []string) error {
	body := map[string]any{"tool_call_id": toolCallID, "result": result}
	if len(clientTools) > 0 {
		body["client_tools"] = clientTools
	}
	if len(overrides) > 0 {
		body["overrides"] = overrides
	}
	_, err := c.post(ctx, "/persona/conversations/"+pathEsc(conversationID)+"/runs/"+pathEsc(runID)+"/tool-results", body)
	return err
}

func (c *Client) ConversationUsage(ctx context.Context, conversationID string) (ConversationUsage, error) {
	v, _, err := c.get(ctx, "/persona/conversations/"+pathEsc(conversationID)+"/usage", nil)
	if err != nil {
		return ConversationUsage{}, err
	}
	return ParseConversationUsage(asMap(v)), nil
}

func (c *Client) ConversationContext(ctx context.Context, conversationID string) (ConversationContext, error) {
	v, _, err := c.get(ctx, "/persona/conversations/"+pathEsc(conversationID)+"/context", nil)
	if err != nil {
		return ConversationContext{}, err
	}
	m := asMap(v)
	if m == nil {
		return ConversationContext{}, errors.New("invalid context response")
	}
	return ParseConversationContext(m), nil
}

func (c *Client) CompactConversation(ctx context.Context, conversationID string, keepRecent *int, instructions string) (CompactConversationResult, error) {
	body := map[string]any{}
	if keepRecent != nil {
		body["keep_recent"] = *keepRecent
	}
	if s := strings.TrimSpace(instructions); s != "" {
		body["instructions"] = s
	}
	var data any = body
	if len(body) == 0 {
		data = nil
	}
	v, err := c.post(ctx, "/persona/conversations/"+pathEsc(conversationID)+"/compact", data)
	if err != nil {
		return CompactConversationResult{}, err
	}
	return ParseCompactResult(asMap(v)), nil
}

func (c *Client) ShakeConversation(ctx context.Context, conversationID string, body map[string]any) (ShakeConversationResult, error) {
	if len(body) == 0 {
		body = nil
	}
	v, err := c.post(ctx, "/persona/conversations/"+pathEsc(conversationID)+"/shake", body)
	if err != nil {
		return ShakeConversationResult{}, err
	}
	m := asMap(v)
	if m == nil {
		return ShakeConversationResult{}, errors.New("invalid shake response")
	}
	return ParseShakeResult(m), nil
}

type ForkOptions struct {
	UpToMessageID string
	UpToSequence  *int
	Title         string
	GroupID       *string
}

func (c *Client) ForkConversation(ctx context.Context, conversationID string, opt ForkOptions) (ForkConversationResult, error) {
	body := map[string]any{}
	if s := strings.TrimSpace(opt.UpToMessageID); s != "" {
		body["up_to_message_id"] = s
	}
	if opt.UpToSequence != nil {
		body["up_to_sequence"] = *opt.UpToSequence
	}
	if s := strings.TrimSpace(opt.Title); s != "" {
		body["title"] = s
	}
	if opt.GroupID != nil {
		body["group_id"] = *opt.GroupID
	}
	var data any = body
	if len(body) == 0 {
		data = nil
	}
	v, err := c.post(ctx, "/persona/conversations/"+pathEsc(conversationID)+"/fork", data)
	if err != nil {
		return ForkConversationResult{}, err
	}
	m := asMap(v)
	if m == nil {
		return ForkConversationResult{}, errors.New("invalid fork response")
	}
	return ParseForkResult(m), nil
}

func (c *Client) RunBillingCost(ctx context.Context, runID string) (*RunCost, error) {
	id := strings.TrimSpace(runID)
	if id == "" {
		return nil, nil
	}
	v, _, err := c.get(ctx, "/persona/billing/me/ledger", q("run_id", id, "take", "1"))
	if err != nil {
		return nil, err
	}
	list := asList(v)
	if len(list) == 0 {
		return nil, nil
	}
	m := asMap(list[0])
	if m == nil {
		return nil, nil
	}
	cost := ParseRunCost(m)
	return &cost, nil
}

func (c *Client) RecentRunBillingCosts(ctx context.Context, take int) (map[string]RunCost, error) {
	if take <= 0 {
		take = 50
	}
	v, _, err := c.get(ctx, "/persona/billing/me/ledger", q("take", fmt.Sprint(take)))
	if err != nil {
		return nil, err
	}
	out := map[string]RunCost{}
	for _, item := range asList(v) {
		if m := asMap(item); m != nil {
			cost := ParseRunCost(m)
			if cost.RunID != "" {
				if _, exists := out[cost.RunID]; !exists {
					out[cost.RunID] = cost
				}
			}
		}
	}
	return out, nil
}

// jsonNumber is used by API methods that pass arbitrary server JSON through.
type jsonNumber = json.Number
