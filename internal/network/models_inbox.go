package network

import (
	"encoding/json"
	"strings"
	"time"
)

type AskUserOption struct {
	Label       string
	Description string
}

type AskUserQuestion struct {
	ID            string
	Header        string
	Question      string
	Options       []AskUserOption
	MultiSelect   bool
	AllowFreeText bool
	DefaultValue  string
}

func ParseAskUserQuestion(m map[string]any) AskUserQuestion {
	q := AskUserQuestion{
		ID: str(m["id"]), Header: str(m["header"]), Question: str(m["question"]),
		MultiSelect: boolVal(m["multi_select"]), AllowFreeText: boolVal(m["allow_free_text"]),
		DefaultValue: str(m["default"]),
	}
	for _, item := range listVal(m["options"]) {
		if o := mapVal(item); o != nil {
			q.Options = append(q.Options, AskUserOption{Label: str(o["label"]), Description: str(o["description"])})
		}
	}
	if len(q.Options) == 0 {
		q.AllowFreeText = true
	}
	return q
}

// ParseAskUserQuestions reads a request's questions array, which may also be
// a JSON string.
func ParseAskUserQuestions(raw any) []AskUserQuestion {
	var m map[string]any
	if mm, ok := raw.(map[string]any); ok {
		m = mm
	} else if s, ok := raw.(string); ok && strings.TrimSpace(s) != "" {
		_ = json.Unmarshal([]byte(s), &m)
	}
	if m == nil {
		return nil
	}
	var out []AskUserQuestion
	for _, item := range listVal(m["questions"]) {
		if q := mapVal(item); q != nil {
			out = append(out, ParseAskUserQuestion(q))
		}
	}
	return out
}

type AskUserAnswer struct {
	ID       string
	Selected []string
	Text     string
}

func (a AskUserAnswer) ToMap() map[string]any {
	m := map[string]any{"id": a.ID}
	if len(a.Selected) > 0 {
		m["selected"] = a.Selected
	}
	if strings.TrimSpace(a.Text) != "" {
		m["text"] = strings.TrimSpace(a.Text)
	}
	return m
}

type InboxCounts struct {
	Questions     int
	Approvals     int
	Notifications int
}

func (c InboxCounts) Total() int { return c.Questions + c.Approvals + c.Notifications }

func ParseInboxCounts(raw any) InboxCounts {
	m := mapVal(raw)
	return InboxCounts{Questions: intField(m, "questions"), Approvals: intField(m, "approvals"), Notifications: intField(m, "notifications")}
}

type InboxAgentSummary struct {
	AgentID            string
	MainConversationID string
	PendingCount       int
	UnreadCount        int
}

type NotificationAction struct {
	ID     string
	Label  string
	Intent string
}

func ParseNotificationAction(m map[string]any) NotificationAction {
	return NotificationAction{ID: str(m["id"]), Label: str(m["label"]), Intent: str(m["intent"])}
}

type InboxItem struct {
	ID        string
	Kind      string
	Status    string
	AgentID   string
	ThreadID  string
	RunID     string
	JobID     string
	CreatedAt *time.Time
	Request   map[string]any
	Title     string
	Body      string
	Priority  string
	DeepLink  string
	Actions   []NotificationAction
	Read      bool
}

func (i InboxItem) IsQuestion() bool             { return i.Kind == "question" }
func (i InboxItem) IsApproval() bool             { return i.Kind == "approval" }
func (i InboxItem) IsNotification() bool         { return i.Kind == "notification" }
func (i InboxItem) Questions() []AskUserQuestion { return ParseAskUserQuestions(i.Request) }
func (i InboxItem) ApprovalData() map[string]any {
	if i.Request == nil {
		return map[string]any{}
	}
	if d := mapVal(i.Request["data"]); d != nil {
		return d
	}
	return map[string]any{}
}

func ParseInboxItem(m map[string]any) InboxItem {
	kind := str(m["kind"])
	if kind == "" {
		kind = "notification"
	}
	priority := str(m["priority"])
	if priority == "" {
		priority = "info"
	}
	it := InboxItem{
		ID: str(m["id"]), Kind: kind, Status: str(m["status"]), AgentID: str(m["agent_id"]),
		ThreadID: str(m["thread_id"]), RunID: str(m["run_id"]), JobID: str(m["job_id"]),
		CreatedAt: timePtr(m["created_at"]), Request: mapVal(m["request"]), Title: str(m["title"]),
		Body: str(m["body"]), Priority: priority, DeepLink: str(m["deep_link"]),
		Read: m["read_at"] != nil || str(m["status"]) == "read",
	}
	for _, item := range listVal(m["actions"]) {
		if a := mapVal(item); a != nil {
			it.Actions = append(it.Actions, ParseNotificationAction(a))
		}
	}
	return it
}

type AgentInbox struct {
	Counts             InboxCounts
	Agents             []InboxAgentSummary
	Items              []InboxItem
	MainConversationID string
}

func ParseAgentInbox(m map[string]any) AgentInbox {
	in := AgentInbox{Counts: ParseInboxCounts(m["counts"]), MainConversationID: str(m["main_conversation_id"])}
	for _, item := range listVal(m["agents"]) {
		if a := mapVal(item); a != nil {
			in.Agents = append(in.Agents, InboxAgentSummary{
				AgentID: str(a["agent_id"]), MainConversationID: str(a["main_conversation_id"]),
				PendingCount: intVal(a["pending_count"]), UnreadCount: intVal(a["unread_count"]),
			})
		}
	}
	for _, item := range listVal(m["items"]) {
		if it := mapVal(item); it != nil {
			in.Items = append(in.Items, ParseInboxItem(it))
		}
	}
	return in
}

type Notification struct {
	ID        string
	AgentID   string
	ThreadID  string
	RunID     string
	JobID     string
	Kind      string
	Title     string
	Body      string
	Priority  string
	DeepLink  string
	Actions   []NotificationAction
	Status    string
	ReadAt    *time.Time
	CreatedAt *time.Time
}

func (n Notification) IsRead() bool { return n.ReadAt != nil || n.Status == "read" }

func ParseNotification(m map[string]any) Notification {
	kind, status, priority := str(m["kind"]), str(m["status"]), str(m["priority"])
	if kind == "" {
		kind = "notification"
	}
	if status == "" {
		status = "sent"
	}
	if priority == "" {
		priority = "info"
	}
	n := Notification{
		ID: str(m["id"]), AgentID: str(m["agent_id"]), ThreadID: str(m["thread_id"]),
		RunID: str(m["run_id"]), JobID: str(m["job_id"]), Kind: kind, Title: str(m["title"]),
		Body: str(m["body"]), Priority: priority, DeepLink: str(m["deep_link"]), Status: status,
		ReadAt: timePtr(m["read_at"]), CreatedAt: timePtr(m["created_at"]),
	}
	for _, item := range listVal(m["actions"]) {
		if a := mapVal(item); a != nil {
			n.Actions = append(n.Actions, ParseNotificationAction(a))
		}
	}
	return n
}

type NotificationPreference struct {
	Enabled     bool
	MinPriority string
}

func ParseNotificationPreference(m map[string]any) NotificationPreference {
	p := NotificationPreference{Enabled: true, MinPriority: "info"}
	if raw, ok := m["enabled"].(bool); ok {
		p.Enabled = raw
	}
	if s := str(m["min_priority"]); s != "" {
		p.MinPriority = s
	}
	return p
}

// --- Context diagnostics and conversation operations ---

type ContextSectionBreakdown struct {
	Key    string
	Label  string
	Tokens int
	Bytes  int
}

type ContextToolBreakdown struct {
	Name       string
	Tokens     int
	Bytes      int
	ParamCount int
}

type ContextSkillBreakdown struct {
	Name        string
	Description string
	Source      string
	ToolCount   int
	Tokens      int
	Bytes       int
	Tools       []ContextToolBreakdown
}

type ContextHistoryRoleBreakdown struct {
	Count  int
	Tokens int
	Bytes  int
}

type ContextToolResultSummary struct {
	ToolName string
	Count    int
	Tokens   int
	Bytes    int
}

type ContextHistoryBreakdown struct {
	TotalMessages     int
	CompactedCount    int
	OmittedCount      int
	User              ContextHistoryRoleBreakdown
	Assistant         ContextHistoryRoleBreakdown
	ToolCalls         ContextHistoryRoleBreakdown
	ToolResults       ContextHistoryRoleBreakdown
	Reasoning         ContextHistoryRoleBreakdown
	System            ContextHistoryRoleBreakdown
	Attachments       ContextHistoryRoleBreakdown
	ToolResultsByName []ContextToolResultSummary
}

func parseRoleBreakdown(raw any) ContextHistoryRoleBreakdown {
	m := mapVal(raw)
	return ContextHistoryRoleBreakdown{Count: intField(m, "count"), Tokens: intField(m, "tokens"), Bytes: intField(m, "bytes")}
}

func ParseContextHistory(raw any) ContextHistoryBreakdown {
	m := mapVal(raw)
	h := ContextHistoryBreakdown{
		TotalMessages: intVal(m["total_messages"]), CompactedCount: intVal(m["compacted_count"]),
		OmittedCount: intVal(m["omitted_count"]), User: parseRoleBreakdown(m["user"]),
		Assistant: parseRoleBreakdown(m["assistant"]), ToolCalls: parseRoleBreakdown(m["tool_calls"]),
		ToolResults: parseRoleBreakdown(m["tool_results"]), Reasoning: parseRoleBreakdown(m["reasoning"]),
		System: parseRoleBreakdown(m["system"]), Attachments: parseRoleBreakdown(m["attachments"]),
	}
	for _, item := range listVal(m["tool_results_by_name"]) {
		if x := mapVal(item); x != nil {
			h.ToolResultsByName = append(h.ToolResultsByName, ContextToolResultSummary{
				ToolName: str(x["tool_name"]), Count: intVal(x["count"]), Tokens: intVal(x["tokens"]), Bytes: intVal(x["bytes"]),
			})
		}
	}
	return h
}

type ContextBreakdown struct {
	SystemPrompt      int
	Overlays          int
	Tools             int
	Summary           int
	Messages          int
	UserMessages      int
	AssistantMessages int
	ToolCalls         int
	ToolResults       int
	Reasoning         int
	SystemMessages    int
	Reserve           int
	TotalEstimated    int
	SystemSections    []ContextSectionBreakdown
	Skills            []ContextSkillBreakdown
	History           ContextHistoryBreakdown
}

func ParseContextBreakdown(raw any) ContextBreakdown {
	m := mapVal(raw)
	b := ContextBreakdown{
		SystemPrompt: intVal(m["system_prompt"]), Overlays: intVal(m["overlays"]), Tools: intVal(m["tools"]),
		Summary: intVal(m["summary"]), Messages: intVal(m["messages"]), UserMessages: intVal(m["user_messages"]),
		AssistantMessages: intVal(m["assistant_messages"]), ToolCalls: intVal(m["tool_calls"]),
		ToolResults: intVal(m["tool_results"]), Reasoning: intVal(m["reasoning"]), SystemMessages: intVal(m["system_messages"]),
		Reserve: intVal(m["reserve"]), TotalEstimated: intVal(m["total_estimated"]),
		History: ParseContextHistory(m["history"]),
	}
	for _, item := range listVal(m["system_sections"]) {
		if x := mapVal(item); x != nil {
			label := str(x["label"])
			if label == "" {
				label = str(x["key"])
			}
			b.SystemSections = append(b.SystemSections, ContextSectionBreakdown{Key: str(x["key"]), Label: label, Tokens: intVal(x["tokens"]), Bytes: intVal(x["bytes"])})
		}
	}
	for _, item := range listVal(m["skills"]) {
		if x := mapVal(item); x != nil {
			s := ContextSkillBreakdown{
				Name: str(x["name"]), Description: str(x["description"]), Source: str(x["source"]),
				ToolCount: intVal(x["tool_count"]), Tokens: intVal(x["tokens"]), Bytes: intVal(x["bytes"]),
			}
			for _, ti := range listVal(x["tools"]) {
				if t := mapVal(ti); t != nil {
					s.Tools = append(s.Tools, ContextToolBreakdown{Name: str(t["name"]), Tokens: intVal(t["tokens"]), Bytes: intVal(t["bytes"]), ParamCount: intVal(t["param_count"])})
				}
			}
			b.Skills = append(b.Skills, s)
		}
	}
	return b
}

type ConversationContext struct {
	ThreadID            string
	Model               string
	ContextWindowTokens int
	HistoryTokenBudget  int
	MaxHistoryMessages  int
	AvailableTokens     int
	EstimatedUsageRatio *float64
	LastRunPromptTokens int
	LastRunCachedTokens int
	LastRunAt           *time.Time
	Summary             string
	SummarySeq          int
	SummaryAt           *time.Time
	State               map[string]any
	Breakdown           ContextBreakdown
	PendingJobs         int
}

func ParseConversationContext(m map[string]any) ConversationContext {
	return ConversationContext{
		ThreadID: str(m["thread_id"]), Model: str(m["model"]), ContextWindowTokens: intVal(m["context_window_tokens"]),
		HistoryTokenBudget: intVal(m["history_token_budget"]), MaxHistoryMessages: intVal(m["max_history_messages"]),
		AvailableTokens: intVal(m["available_tokens"]), EstimatedUsageRatio: floatPtr(m["estimated_usage_ratio"]),
		LastRunPromptTokens: intVal(m["last_run_prompt_tokens"]), LastRunCachedTokens: intVal(m["last_run_cached_tokens"]),
		LastRunAt: timePtr(m["last_run_at"]), Summary: str(m["summary"]), SummarySeq: intVal(m["summary_seq"]),
		SummaryAt: timePtr(m["summary_at"]), State: mapVal(m["state"]), Breakdown: ParseContextBreakdown(m["breakdown"]),
		PendingJobs: intVal(m["pending_jobs"]),
	}
}

type ShakeConversationResult struct {
	ThreadID             string
	ShakenMessages       int
	ShakenToolResults    int
	ShakenAttachments    int
	ShakenReasoning      int
	TokensBefore         int
	TokensAfter          int
	EstimatedTokensSaved int
	Context              *ConversationContext
}

func ParseShakeResult(m map[string]any) ShakeConversationResult {
	r := ShakeConversationResult{
		ThreadID: str(m["thread_id"]), ShakenMessages: intVal(m["shaken_messages"]),
		ShakenToolResults: intVal(m["shaken_tool_results"]), ShakenAttachments: intVal(m["shaken_attachments"]),
		ShakenReasoning: intVal(m["shaken_reasoning"]), TokensBefore: intVal(m["tokens_before"]),
		TokensAfter: intVal(m["tokens_after"]), EstimatedTokensSaved: intVal(m["estimated_tokens_saved"]),
	}
	if c := mapVal(m["context"]); c != nil {
		ctx := ParseConversationContext(c)
		r.Context = &ctx
	}
	return r
}

type CompactConversationResult struct {
	CompactedMessages    int
	PreviousSummarySeq   int
	TokensBefore         int
	TokensAfter          int
	EstimatedTokensSaved int
	Context              *ConversationContext
}

func ParseCompactResult(m map[string]any) CompactConversationResult {
	r := CompactConversationResult{
		CompactedMessages: intVal(m["compacted_messages"]), PreviousSummarySeq: intVal(m["previous_summary_seq"]),
		TokensBefore: intVal(m["tokens_before"]), TokensAfter: intVal(m["tokens_after"]),
		EstimatedTokensSaved: intVal(m["estimated_tokens_saved"]),
	}
	if c := mapVal(m["context"]); c != nil {
		ctx := ParseConversationContext(c)
		r.Context = &ctx
	}
	return r
}

type ForkConversationResult struct {
	ID               string
	AgentID          string
	Title            string
	GroupID          string
	SourceThreadID   string
	CopiedMessages   int
	ForkedAtSequence int
	CopiedSummary    bool
}

func ParseForkResult(m map[string]any) ForkConversationResult {
	return ForkConversationResult{
		ID: str(m["id"]), AgentID: str(m["agent_id"]), Title: str(m["title"]), GroupID: str(m["group_id"]),
		SourceThreadID: str(m["source_thread_id"]), CopiedMessages: intVal(m["copied_messages"]),
		ForkedAtSequence: intVal(m["forked_at_sequence"]), CopiedSummary: boolVal(m["copied_summary"]),
	}
}

type SolarOAuthStatus struct {
	Connected     bool
	Scopes        []string
	ExpiresAt     *time.Time
	RevokedAt     *time.Time
	NeedsReauth   bool
	HasRefresh    bool
	Configured    bool
	UpdatedAt     *time.Time
	TermsAccepted bool
	TermsVersion  string
	TermsURL      string
}

func ParseSolarOAuthStatus(m map[string]any) SolarOAuthStatus {
	return SolarOAuthStatus{
		Connected: boolVal(m["connected"]), Scopes: stringList(m["scopes"]),
		ExpiresAt: timePtr(m["expires_at"]), RevokedAt: timePtr(m["revoked_at"]),
		NeedsReauth: boolVal(m["needs_reauth"]), HasRefresh: boolVal(m["has_refresh"]),
		Configured: boolVal(m["configured"]), UpdatedAt: timePtr(m["updated_at"]),
		TermsAccepted: boolVal(m["terms_accepted"]), TermsVersion: str(m["terms_version"]), TermsURL: str(m["terms_url"]),
	}
}

type SolarOAuthStart struct {
	AuthorizationURL string
	State            string
	Scopes           []string
	ExpiresAt        *time.Time
}

func ParseSolarOAuthStart(m map[string]any) SolarOAuthStart {
	return SolarOAuthStart{
		AuthorizationURL: str(m["authorization_url"]), State: str(m["state"]),
		Scopes: stringList(m["scopes"]), ExpiresAt: timePtr(m["expires_at"]),
	}
}

type ConnectorStatus struct {
	Provider          string
	Name              string
	Broker            string
	Configured        bool
	OAuthAvailable    bool
	Connected         bool
	Scopes            []string
	ExternalAccountID string
	Username          string
	ExpiresAt         *time.Time
	RevokedAt         *time.Time
	NeedsReauth       bool
	HasRefresh        bool
	UpdatedAt         *time.Time
}

func (c ConnectorStatus) DisplayName() string {
	if c.Name != "" {
		return c.Name
	}
	return c.Provider
}

func ParseConnectorStatus(m map[string]any) ConnectorStatus {
	return ConnectorStatus{
		Provider: str(m["provider"]), Name: str(m["name"]), Broker: str(m["broker"]),
		Configured: boolVal(m["configured"]), OAuthAvailable: boolVal(m["oauth_available"]),
		Connected: boolVal(m["connected"]), Scopes: stringList(m["scopes"]),
		ExternalAccountID: str(m["external_account_id"]), Username: str(m["username"]),
		ExpiresAt: timePtr(m["expires_at"]), RevokedAt: timePtr(m["revoked_at"]),
		NeedsReauth: boolVal(m["needs_reauth"]), HasRefresh: boolVal(m["has_refresh"]),
		UpdatedAt: timePtr(m["updated_at"]),
	}
}

type ConnectorOAuthStart struct {
	Provider         string
	Broker           string
	AuthorizationURL string
	State            string
	Scopes           []string
	ExpiresAt        *time.Time
}

type ToolApprovalPreference struct {
	AccountID  string
	Mode       string
	SkillModes map[string]string
	UpdatedAt  *time.Time
}

func ParseToolApprovalPreference(m map[string]any) ToolApprovalPreference {
	mode := str(m["mode"])
	if mode == "" {
		mode = "always_ask"
	}
	return ToolApprovalPreference{
		AccountID: str(m["account_id"]), Mode: mode, SkillModes: stringMap(m["skill_modes"]), UpdatedAt: timePtr(m["updated_at"]),
	}
}

type PersonalizationPreference struct {
	PersonalizationEnabled bool
	AllowPosts             bool
	AllowChats             bool
	AllowEmail             bool
}

func ParsePersonalizationPreference(m map[string]any) PersonalizationPreference {
	p := PersonalizationPreference{PersonalizationEnabled: true}
	if raw, ok := m["personalization_enabled"].(bool); ok {
		p.PersonalizationEnabled = raw
	}
	p.AllowPosts = boolVal(m["allow_posts"])
	p.AllowChats = boolVal(m["allow_chats"])
	p.AllowEmail = boolVal(m["allow_email"])
	return p
}

// DriveFile is one Solar Network drive file.
type DriveFile struct {
	ID       string
	Name     string
	MimeType string
	ByteSize *int
}

func (f DriveFile) IsImage() bool { return strings.HasPrefix(f.MimeType, "image/") }

func (f DriveFile) DisplayName() string {
	if strings.TrimSpace(f.Name) != "" {
		return strings.TrimSpace(f.Name)
	}
	return f.ID
}

func ParseDriveFile(raw any) *DriveFile {
	m := mapVal(raw)
	if m == nil {
		return nil
	}
	id := str(m["id"])
	if id == "" {
		return nil
	}
	f := &DriveFile{ID: id, Name: str(m["name"]), MimeType: str(m["mime_type"])}
	if obj := mapVal(m["object"]); obj != nil {
		f.ByteSize = intPtr(obj["size"])
	}
	return f
}
