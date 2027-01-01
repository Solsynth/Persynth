package network

import (
	"encoding/json"
	"strings"
	"time"
)

// --- Auth ---

// User is the signed-in Solar Network account.
type User struct {
	Name       string
	Handle     string
	PictureID  string
	PictureURL string
}

func ParseUser(m map[string]any) User {
	u := User{Handle: str(m["name"])}
	name := str(m["nick"])
	if name == "" {
		name = "Solar Network user"
	}
	u.Name = name
	if p := mapVal(m["profile"]); p != nil {
		if pic := mapVal(p["picture"]); pic != nil {
			u.PictureID = str(pic["id"])
			u.PictureURL = str(pic["url"])
		}
	}
	return u
}

// DeviceAuthorization is a waiting RFC 8628 device-flow sign-in.
type DeviceAuthorization struct {
	UserCode                string
	VerificationURI         string
	VerificationURIComplete string
	ExpiresAt               time.Time
}

// --- Agents and conversations ---

type Agent struct {
	ID                      string
	Name                    string
	Description             string
	Model                   string
	DefaultModel            string
	Abilities               []string
	DefaultSkills           []string
	AlwaysSkills            []string
	DefaultKnowledgeBases   []string
	AlwaysKnowledgeBases    []string
	SystemPrompt            string
	Enabled                 bool
	Hidden                  bool
	OwnerAccountID          string
	Source                  string
	Temperature             *float64
	TopP                    *float64
	MaxCompletionTokens     *int
	ChatMaxCompletionTokens *int
	DisableThinking         *bool
}

func ParseAgent(m map[string]any) Agent {
	return Agent{
		ID:                      str(m["id"]),
		Name:                    str(m["name"]),
		Description:             str(m["description"]),
		Model:                   str(m["model"]),
		DefaultModel:            str(m["default_model"]),
		Abilities:               stringList(m["abilities"]),
		DefaultSkills:           stringList(m["default_skills"]),
		AlwaysSkills:            stringList(m["always_skills"]),
		DefaultKnowledgeBases:   stringList(m["default_knowledge_bases"]),
		AlwaysKnowledgeBases:    stringList(m["always_knowledge_bases"]),
		SystemPrompt:            rawStr(m["system_prompt"]),
		Enabled:                 boolVal(m["enabled"]),
		Hidden:                  boolVal(m["hidden"]),
		OwnerAccountID:          str(m["owner_account_id"]),
		Source:                  str(m["source"]),
		Temperature:             floatPtr(m["temperature"]),
		TopP:                    floatPtr(m["top_p"]),
		MaxCompletionTokens:     intPtr(m["max_completion_tokens"]),
		ChatMaxCompletionTokens: intPtr(m["chat_max_completion_tokens"]),
		DisableThinking:         boolPtr(m["disable_thinking"]),
	}
}

func (a Agent) IsUserOwned() bool {
	return a.Source == "user" || strings.TrimSpace(a.OwnerAccountID) != ""
}

func (a Agent) ResolvedDefaultModel() string {
	if s := strings.TrimSpace(a.DefaultModel); s != "" {
		return s
	}
	return strings.TrimSpace(a.Model)
}

// ClientSkill is a capability the client can load during a run.
type ClientSkill struct {
	Name        string `json:"name"`
	Description string `json:"description"`
}

type Conversation struct {
	ID            string
	AgentID       string
	Title         string
	LastMessageAt *time.Time
	GroupID       string
	Kind          string
	Model         string
}

func (c Conversation) IsMain() bool { return c.Kind == "main" }

func ParseConversation(m map[string]any) Conversation {
	kind := strings.ToLower(str(m["kind"]))
	if kind != "main" {
		kind = "thread"
	}
	return Conversation{
		ID:            str(m["id"]),
		AgentID:       str(m["agent_id"]),
		Title:         str(m["title"]),
		LastMessageAt: timePtr(m["last_message_at"]),
		GroupID:       str(m["group_id"]),
		Kind:          kind,
		Model:         str(m["model"]),
	}
}

type ConversationGroup struct {
	ID                string
	Name              string
	Description       string
	Archived          bool
	ConversationCount int
}

func ParseConversationGroup(m map[string]any) ConversationGroup {
	return ConversationGroup{
		ID:                str(m["id"]),
		Name:              str(m["name"]),
		Description:       str(m["description"]),
		Archived:          boolVal(m["archived"]),
		ConversationCount: intVal(m["conversation_count"]),
	}
}

type ToolCall struct {
	ID        string
	Name      string
	Arguments string
}

func ParseToolCalls(raw any) []ToolCall {
	var out []ToolCall
	for _, item := range listVal(raw) {
		m := mapVal(item)
		if m == nil {
			continue
		}
		fn := mapVal(m["function"])
		name, args := "", ""
		if fn != nil {
			name = str(fn["name"])
			args = rawStr(fn["arguments"])
		}
		out = append(out, ToolCall{ID: str(m["id"]), Name: name, Arguments: args})
	}
	return out
}

// RunInputPart is one part of a multimodal user message.
type RunInputPart struct {
	Type         string
	Text         string
	Name         string
	AttachmentID string
}

func TextPart(text, name string) RunInputPart {
	return RunInputPart{Type: "text", Text: text, Name: name}
}

func ImagePart(attachmentID string) RunInputPart {
	return RunInputPart{Type: "image", AttachmentID: attachmentID}
}

func ParseInputParts(raw any) []RunInputPart {
	var out []RunInputPart
	for _, item := range listVal(raw) {
		m := mapVal(item)
		if m == nil || str(m["type"]) == "" {
			continue
		}
		out = append(out, RunInputPart{
			Type:         str(m["type"]),
			Text:         str(m["text"]),
			Name:         str(m["name"]),
			AttachmentID: str(m["attachment_id"]),
		})
	}
	return out
}

func (p RunInputPart) ToMap() map[string]any {
	m := map[string]any{"type": p.Type}
	if p.Text != "" {
		m["text"] = p.Text
	}
	if p.Name != "" {
		m["name"] = p.Name
	}
	if p.AttachmentID != "" {
		m["attachment_id"] = p.AttachmentID
	}
	return m
}

type Message struct {
	ID               string
	Role             string
	Content          string
	Sequence         int
	RunID            string
	AttachmentIDs    []string
	InputParts       []RunInputPart
	ReasoningContent string
	ToolCalls        []ToolCall
	ToolCallID       string
	ToolName         string
	Usage            *RunUsage
	CreatedAt        *time.Time
}

func ParseMessage(m map[string]any) Message {
	meta := mapVal(m["metadata"])
	if meta == nil {
		meta = map[string]any{}
	}
	reasoning := str(meta["reasoning_content"])
	rawUsage := meta["usage"]
	usage := ParseRunUsage(rawUsage)
	if usage == nil {
		usage = ParseUsageFromMetadata(meta)
	}
	return Message{
		ID:               str(m["id"]),
		Role:             str(m["role"]),
		Content:          str(m["content"]),
		Sequence:         intVal(m["sequence"]),
		RunID:            str(m["run_id"]),
		AttachmentIDs:    stringList(meta["attachment_ids"]),
		InputParts:       ParseInputParts(meta["input_parts"]),
		ReasoningContent: reasoning,
		ToolCalls:        ParseToolCalls(meta["tool_calls"]),
		ToolCallID:       str(meta["tool_call_id"]),
		ToolName:         str(meta["tool_name"]),
		Usage:            usage,
		CreatedAt:        timePtr(m["created_at"]),
	}
}

// RunCost is the billed cost of one run.
type RunCost struct {
	RunID    string
	Amount   string
	Currency string
}

func (c RunCost) HasNonZeroAmount() bool {
	f, ok := floatVal(c.Amount)
	return ok && f > 0
}

func ParseRunCost(m map[string]any) RunCost {
	amount := str(m["original_amount"])
	if amount == "" {
		amount = str(m["amount"])
	}
	return RunCost{RunID: str(m["run_id"]), Amount: amount, Currency: str(m["currency"])}
}

// RunUsage is what one run spent.
type RunUsage struct {
	InputTokens         int
	CachedInputTokens   int
	CacheWriteTokens    int
	CacheHitPercent     *float64
	OutputTokens        int
	ReasoningTokens     int
	TotalTokens         int
	Rounds              int
	TTFTMs              *int
	DurationMs          *int
	ContextUsedTokens   *int
	ContextWindowTokens *int
	ContextUsedRatio    *float64
	CostAmount          string
	CostCurrency        string
}

func (u RunUsage) HasContextWindow() bool {
	return u.ContextWindowTokens != nil && *u.ContextWindowTokens > 0
}

func (u RunUsage) EffectiveCacheHitPercent() *float64 {
	if u.CacheHitPercent != nil {
		return u.CacheHitPercent
	}
	if u.InputTokens > 0 && u.CachedInputTokens > 0 {
		v := float64(u.CachedInputTokens) / float64(u.InputTokens) * 100
		return &v
	}
	return nil
}

func (u RunUsage) HasCost() bool {
	f, ok := floatVal(u.CostAmount)
	return ok && f > 0
}

func (u RunUsage) WithCost(amount, currency string) RunUsage {
	u.CostAmount = amount
	u.CostCurrency = currency
	return u
}

// ParseRunUsage reads a run's usage bag; nil means nothing was reported.
func ParseRunUsage(raw any) *RunUsage {
	m := mapVal(raw)
	if m == nil {
		return nil
	}
	input := intVal(m["input_tokens"])
	output := intVal(m["output_tokens"])
	total := intVal(m["total_tokens"])
	ttft := nonNegativeIntPtr(m["ttft_ms"])
	duration := positiveIntPtr(m["duration_ms"])
	if input == 0 && output == 0 && total == 0 && ttft == nil {
		return nil
	}
	ctx := mapVal(m["context"])
	if total == 0 {
		total = input + output
	}
	return &RunUsage{
		InputTokens:         input,
		CachedInputTokens:   intVal(m["cached_input_tokens"]),
		CacheWriteTokens:    intVal(m["cache_write_tokens"]),
		CacheHitPercent:     floatPtr(m["cache_hit_percent"]),
		OutputTokens:        output,
		ReasoningTokens:     intVal(m["reasoning_tokens"]),
		TotalTokens:         total,
		Rounds:              intVal(m["rounds"]),
		TTFTMs:              ttft,
		DurationMs:          duration,
		ContextUsedTokens:   positiveIntPtrAt(ctx, "used_tokens"),
		ContextWindowTokens: positiveIntPtrAt(ctx, "window_tokens"),
		ContextUsedRatio:    floatPtrAt(ctx, "used_ratio"),
	}
}

func positiveIntPtrAt(m map[string]any, key string) *int {
	if m == nil {
		return nil
	}
	return positiveIntPtr(m[key])
}

func floatPtrAt(m map[string]any, key string) *float64 {
	if m == nil {
		return nil
	}
	return floatPtr(m[key])
}

func nonNegativeIntPtr(v any) *int {
	if v == nil {
		return nil
	}
	n := intVal(v)
	if n < 0 {
		return nil
	}
	return &n
}

// ParseUsageFromMetadata reads per-turn usage persisted on assistant messages.
func ParseUsageFromMetadata(meta map[string]any) *RunUsage {
	rawUsage := mapVal(meta["usage"])
	merged := map[string]any{}
	for k, v := range rawUsage {
		merged[k] = v
	}
	ttft := nonNegativeIntPtr(meta["ttft_ms"])
	duration := positiveIntPtr(meta["duration_ms"])
	cachePct := floatPtr(meta["cache_hit_percent"])
	if len(rawUsage) == 0 && ttft == nil && duration == nil {
		return nil
	}
	if ttft != nil {
		merged["ttft_ms"] = float64(*ttft)
	}
	if duration != nil {
		merged["duration_ms"] = float64(*duration)
	}
	if cachePct != nil && merged["cache_hit_percent"] == nil {
		merged["cache_hit_percent"] = *cachePct
	}
	return ParseRunUsage(merged)
}

type ConversationUsage struct {
	Runs                  int
	InputTokens           int
	OutputTokens          int
	TotalTokens           int
	CachedInputTokens     int
	CacheWriteTokens      int
	CacheHitPercent       *float64
	ReasoningTokens       int
	PeakContextUsedTokens *int
	ContextWindowTokens   *int
}

func ParseConversationUsage(m map[string]any) ConversationUsage {
	return ConversationUsage{
		Runs:                  intVal(m["runs"]),
		InputTokens:           intVal(m["input_tokens"]),
		OutputTokens:          intVal(m["output_tokens"]),
		TotalTokens:           intVal(m["total_tokens"]),
		CachedInputTokens:     intVal(m["cached_input_tokens"]),
		CacheWriteTokens:      intVal(m["cache_write_tokens"]),
		CacheHitPercent:       floatPtr(m["cache_hit_percent"]),
		ReasoningTokens:       intVal(m["reasoning_tokens"]),
		PeakContextUsedTokens: positiveIntPtr(m["peak_context_used_tokens"]),
		ContextWindowTokens:   positiveIntPtr(m["context_window_tokens"]),
	}
}

// SubmittedRun is the accepted async run returned by POST .../runs.
type SubmittedRun struct {
	RunID    string
	ThreadID string
	AgentID  string
	Status   string
	Model    string
}

func ParseSubmittedRun(m map[string]any) SubmittedRun {
	run := mapVal(m["run"])
	thread := mapVal(m["thread"])
	if run == nil {
		run = m
	}
	status := str(run["status"])
	if status == "" {
		status = "queued"
	}
	return SubmittedRun{
		RunID:    str(run["id"]),
		ThreadID: str(thread["id"]),
		AgentID:  str(run["agent_id"]),
		Status:   status,
		Model:    str(run["model"]),
	}
}

type ConversationRun struct {
	ID          string
	ThreadID    string
	AgentID     string
	Status      string
	Model       string
	Error       string
	CreatedAt   *time.Time
	CompletedAt *time.Time
}

func (r ConversationRun) IsTerminal() bool {
	return r.Status == "completed" || r.Status == "failed" || r.Status == "canceled"
}

func ParseConversationRun(m map[string]any) ConversationRun {
	status := str(m["status"])
	if status == "" {
		status = "queued"
	}
	return ConversationRun{
		ID:          str(m["id"]),
		ThreadID:    str(m["thread_id"]),
		AgentID:     str(m["agent_id"]),
		Status:      status,
		Model:       str(m["model"]),
		Error:       str(m["error"]),
		CreatedAt:   timePtr(m["created_at"]),
		CompletedAt: timePtr(m["completed_at"]),
	}
}

// MarshalJSON helper for RunUsage not needed; stored by value.

type jsonRaw = json.RawMessage
