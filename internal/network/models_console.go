package network

import "time"

// --- Billing, catalog and credentials ---

type RunUsageLimit struct {
	Used string
	Max  *string
}

func ParseRunUsageLimit(m map[string]any) RunUsageLimit {
	u := RunUsageLimit{Used: str(m["used"])}
	if u.Used == "" {
		u.Used = "0"
	}
	if raw, ok := m["max"]; ok && raw != nil {
		if s := str(raw); s != "" {
			u.Max = &s
		}
	}
	return u
}

type BillingUsage struct {
	HourlyUsage map[string]RunUsageLimit
	DailyUsage  map[string]RunUsageLimit
}

func ParseBillingUsage(m map[string]any) BillingUsage {
	parseMap := func(v any) map[string]RunUsageLimit {
		out := map[string]RunUsageLimit{}
		for k, item := range mapVal(v) {
			if mm := mapVal(item); mm != nil {
				out[k] = ParseRunUsageLimit(mm)
			}
		}
		return out
	}
	return BillingUsage{HourlyUsage: parseMap(m["hourly_usage"]), DailyUsage: parseMap(m["daily_usage"])}
}

type Billing struct {
	SpendingQuota string
	Blacklisted   bool
	Usage         BillingUsage
}

func ParseBilling(m map[string]any) Billing {
	return Billing{
		SpendingQuota: str(m["spending_quota"]),
		Blacklisted:   boolVal(m["blacklisted"]),
		Usage:         ParseBillingUsage(mapVal(m["usage"])),
	}
}

type ModelPricing struct {
	Currency string
	Input    string
	Output   string
}

type ModelInfo struct {
	ID                  string
	Provider            string
	Name                string
	Type                string
	Modalities          []string
	ContextWindow       *int
	MaxCompletionTokens *int
	Pricing             *ModelPricing
}

func ParseModelInfo(m map[string]any) ModelInfo {
	mi := ModelInfo{
		ID:                  str(m["id"]),
		Provider:            str(m["provider"]),
		Name:                str(m["name"]),
		Type:                str(m["type"]),
		Modalities:          stringList(m["modalities"]),
		ContextWindow:       positiveIntPtr(m["context_window"]),
		MaxCompletionTokens: positiveIntPtr(m["max_completion_tokens"]),
	}
	if p := mapVal(m["pricing"]); p != nil {
		mi.Pricing = &ModelPricing{Currency: str(p["currency"]), Input: str(p["input"]), Output: str(p["output"])}
	}
	return mi
}

type ModelCatalogPage struct {
	Items []ModelInfo
	Total int
}

func (p ModelCatalogPage) HasMore() bool { return len(p.Items) < p.Total }

type Credential struct {
	ID            string
	Name          string
	TokenPrefix   string
	AgentIDs      []string
	Providers     []string
	Models        []string
	UsageLimit    string
	UsageUsed     string
	UsageCurrency string
	Enabled       bool
	CreatedAt     *time.Time
	UpdatedAt     *time.Time
}

func ParseCredential(m map[string]any) Credential {
	limit := str(m["usage_limit"])
	if limit == "" {
		limit = "0"
	}
	used := str(m["usage_used"])
	if used == "" {
		used = "0"
	}
	currency := str(m["usage_currency"])
	if currency == "" {
		currency = "USD"
	}
	c := Credential{
		ID:            str(m["id"]),
		Name:          str(m["name"]),
		TokenPrefix:   str(m["token_prefix"]),
		AgentIDs:      stringList(m["agent_ids"]),
		Providers:     stringList(m["providers"]),
		Models:        stringList(m["models"]),
		UsageLimit:    limit,
		UsageUsed:     used,
		UsageCurrency: currency,
		Enabled:       true,
		CreatedAt:     timePtr(m["created_at"]),
		UpdatedAt:     timePtr(m["updated_at"]),
	}
	if raw, ok := m["enabled"].(bool); ok {
		c.Enabled = raw
	}
	return c
}

type CredentialCreated struct {
	Credential Credential
	Token      string
}

func ParseCredentialCreated(m map[string]any) CredentialCreated {
	return CredentialCreated{Credential: ParseCredential(mapVal(m["credential"])), Token: str(m["token"])}
}

// LedgerEntry is one charge in the account's billing ledger.
type LedgerEntry struct {
	ID             string
	Action         string
	Surface        string
	Model          string
	Currency       string
	ThreadID       string
	AgentID        string
	ClientIP       string
	DeviceID       string
	InputTokens    int
	OutputTokens   int
	OriginalAmount string
	CreatedAt      *time.Time
}

func ParseLedgerEntry(m map[string]any) LedgerEntry {
	amt := str(m["original_amount"])
	if amt == "" {
		amt = "0"
	}
	return LedgerEntry{
		ID:             str(m["id"]),
		Action:         str(m["action"]),
		Surface:        str(m["surface"]),
		Model:          str(m["model"]),
		Currency:       str(m["currency"]),
		ThreadID:       str(m["thread_id"]),
		AgentID:        str(m["agent_id"]),
		ClientIP:       str(m["client_ip"]),
		DeviceID:       str(m["device_id"]),
		InputTokens:    intVal(m["input_tokens"]),
		OutputTokens:   intVal(m["output_tokens"]),
		OriginalAmount: amt,
		CreatedAt:      timePtr(m["created_at"]),
	}
}

type LedgerBucket struct {
	Key          string
	Currency     string
	Entries      int
	InputTokens  int
	OutputTokens int
	Amount       string
}

func ParseLedgerBucket(m map[string]any) LedgerBucket {
	amt := str(m["amount"])
	if amt == "" {
		amt = "0"
	}
	return LedgerBucket{
		Key:          str(m["key"]),
		Currency:     str(m["currency"]),
		Entries:      intVal(m["entries"]),
		InputTokens:  intVal(m["input_tokens"]),
		OutputTokens: intVal(m["output_tokens"]),
		Amount:       amt,
	}
}

func ParseLedgerBuckets(raw any) []LedgerBucket {
	var out []LedgerBucket
	for _, item := range listVal(raw) {
		if m := mapVal(item); m != nil {
			out = append(out, ParseLedgerBucket(m))
		}
	}
	return out
}

type LedgerSummary struct {
	Entries      int
	ByAction     []LedgerBucket
	BySurface    []LedgerBucket
	ByModel      []LedgerBucket
	ByCurrency   []LedgerBucket
	ByClientIP   []LedgerBucket
	ByDeviceID   []LedgerBucket
	ByCredential []LedgerBucket
	ByDay        []LedgerBucket
}

func ParseLedgerSummary(m map[string]any) LedgerSummary {
	return LedgerSummary{
		Entries:      intVal(m["entries"]),
		ByAction:     ParseLedgerBuckets(m["by_action"]),
		BySurface:    ParseLedgerBuckets(m["by_surface"]),
		ByModel:      ParseLedgerBuckets(m["by_model"]),
		ByCurrency:   ParseLedgerBuckets(m["by_currency"]),
		ByClientIP:   ParseLedgerBuckets(m["by_client_ip"]),
		ByDeviceID:   ParseLedgerBuckets(m["by_device_id"]),
		ByCredential: ParseLedgerBuckets(m["by_credential"]),
		ByDay:        ParseLedgerBuckets(m["by_day"]),
	}
}

type WebSearchEngine struct {
	ID      string
	Price   string
	Metered bool
	Free    bool
}

type WebSearchCatalog struct {
	Currency string
	Engines  []WebSearchEngine
}

func ParseWebSearchCatalog(m map[string]any) WebSearchCatalog {
	c := WebSearchCatalog{Currency: str(m["currency"])}
	for _, item := range listVal(m["engines"]) {
		if e := mapVal(item); e != nil {
			c.Engines = append(c.Engines, WebSearchEngine{
				ID: str(e["id"]), Price: str(e["price"]), Metered: boolVal(e["metered"]), Free: boolVal(e["free"]),
			})
		}
	}
	return c
}

type WebSearchPreference struct {
	Engine   string
	Currency string
}

func ParseWebSearchPreference(m map[string]any) WebSearchPreference {
	return WebSearchPreference{Engine: str(m["engine"]), Currency: str(m["currency"])}
}

type WebSearchChoice struct {
	Catalog    WebSearchCatalog
	Preference WebSearchPreference
}

type LedgerQuery struct {
	Days  int
	Key   string
	Value string
}

func (q LedgerQuery) Params() map[string]string {
	days := q.Days
	if days <= 0 {
		days = 7
	}
	now := time.Now().UTC()
	p := map[string]string{
		"take": "50",
		"from": now.Add(-time.Duration(days) * 24 * time.Hour).Format(time.RFC3339),
	}
	switch q.Key {
	case "action":
		p["action"] = q.Value
	case "surface":
		p["surface"] = q.Value
	case "device":
		p["device_id"] = q.Value
	case "ip":
		p["client_ip"] = q.Value
	case "credential":
		p["credential_id"] = q.Value
	}
	return p
}

// --- Providers and BYOK ---

type ProviderModel struct {
	Name                string
	Type                string
	Modalities          []string
	MaxCompletionTokens int
	ContextWindow       int
	Temperature         *float64
	TopP                *float64
}

type AIProvider struct {
	ID                    string
	OwnerAccountID        string
	Source                string
	Type                  string
	BaseURL               string
	SupportsVision        *bool
	Timeout               string
	MaxCompletionTokens   int
	ContextWindow         int
	DecisionsPath         string
	DiscoverContextWindow bool
	Temperature           *float64
	TopP                  *float64
	Models                []ProviderModel
	WorkspaceIDs          []string
	Enabled               bool
	HasAPIKey             bool
	APIKeyPrefix          string
	CreatedAt             *time.Time
	UpdatedAt             *time.Time
}

func (p AIProvider) IsUserOwned() bool { return p.Source == "user" }

func ParseAIProvider(m map[string]any) AIProvider {
	p := AIProvider{
		ID:                    str(m["id"]),
		OwnerAccountID:        str(m["owner_account_id"]),
		Source:                str(m["source"]),
		Type:                  str(m["type"]),
		BaseURL:               str(m["base_url"]),
		SupportsVision:        boolPtr(m["supports_vision"]),
		Timeout:               str(m["timeout"]),
		MaxCompletionTokens:   intVal(m["max_completion_tokens"]),
		ContextWindow:         intVal(m["context_window"]),
		DecisionsPath:         str(m["decisions_path"]),
		DiscoverContextWindow: boolVal(m["discover_context_window"]),
		Temperature:           floatPtr(m["temperature"]),
		TopP:                  floatPtr(m["top_p"]),
		WorkspaceIDs:          stringList(m["workspace_ids"]),
		Enabled:               true,
		HasAPIKey:             boolVal(m["has_api_key"]),
		APIKeyPrefix:          str(m["api_key_prefix"]),
		CreatedAt:             timePtr(m["created_at"]),
		UpdatedAt:             timePtr(m["updated_at"]),
	}
	if raw, ok := m["enabled"].(bool); ok {
		p.Enabled = raw
	}
	for _, item := range listVal(m["models"]) {
		if mm := mapVal(item); mm != nil {
			p.Models = append(p.Models, ProviderModel{
				Name:                str(mm["name"]),
				Type:                str(mm["type"]),
				Modalities:          stringList(mm["modalities"]),
				MaxCompletionTokens: intVal(mm["max_completion_tokens"]),
				ContextWindow:       intVal(mm["context_window"]),
				Temperature:         floatPtr(mm["temperature"]),
				TopP:                floatPtr(mm["top_p"]),
			})
		}
	}
	return p
}

type ByokPreset struct {
	ID      string
	Label   string
	Aliases []string
	Type    string
	BaseURL string
	Models  []string
}

func ParseByokPreset(m map[string]any) ByokPreset {
	id := str(m["id"])
	label := str(m["label"])
	if label == "" {
		label = id
	}
	return ByokPreset{ID: id, Label: label, Aliases: stringList(m["aliases"]), Type: str(m["type"]), BaseURL: str(m["base_url"]), Models: stringList(m["models"])}
}

type ByokCredential struct {
	ID           string
	Provider     string
	Name         string
	APIKeyPrefix string
	Enabled      bool
	CreatedAt    *time.Time
	UpdatedAt    *time.Time
}

func ParseByokCredential(m map[string]any) ByokCredential {
	return ByokCredential{
		ID: str(m["id"]), Provider: str(m["provider"]), Name: str(m["name"]), APIKeyPrefix: str(m["api_key_prefix"]),
		Enabled: true, CreatedAt: timePtr(m["created_at"]), UpdatedAt: timePtr(m["updated_at"]),
	}
}

// --- Local agent setup ---

type LocalAgentTarget struct {
	Target         string
	DisplayName    string
	Mode           string
	SupportsPlugin bool
	ConfigPathHint string
	ConfigContent  string
	PluginPathHint string
	PluginContent  string
	Env            map[string]string
	VerifyCommand  string
	SetupSteps     []string
}

func ParseLocalAgentTarget(m map[string]any) LocalAgentTarget {
	t := LocalAgentTarget{
		Target:         str(m["target"]),
		DisplayName:    str(m["display_name"]),
		Mode:           str(m["mode"]),
		SupportsPlugin: boolVal(m["supports_plugin"]),
		ConfigPathHint: str(m["config_path_hint"]),
		ConfigContent:  rawStr(m["config_content"]),
		PluginPathHint: str(m["plugin_path_hint"]),
		PluginContent:  rawStr(m["plugin_content"]),
		Env:            stringMap(m["env"]),
		VerifyCommand:  str(m["verify_command"]),
		SetupSteps:     stringList(m["setup_steps"]),
	}
	if t.DisplayName == "" {
		t.DisplayName = t.Target
	}
	return t
}

type LocalAgentSetupGuide struct {
	BaseURL            string
	ChatCompletionsURL string
	DefaultModel       string
	AvailableModels    []string
	Targets            []LocalAgentTarget
}

func ParseLocalAgentSetupGuide(m map[string]any) LocalAgentSetupGuide {
	g := LocalAgentSetupGuide{
		BaseURL:            str(m["base_url"]),
		ChatCompletionsURL: str(m["chat_completions_url"]),
		DefaultModel:       str(m["default_model"]),
		AvailableModels:    stringList(m["available_models"]),
	}
	for _, item := range listVal(m["targets"]) {
		if t := mapVal(item); t != nil {
			g.Targets = append(g.Targets, ParseLocalAgentTarget(t))
		}
	}
	return g
}

type LocalAgentSetupResult struct {
	Token              string
	BaseURL            string
	ChatCompletionsURL string
	DefaultModel       string
	Setup              *LocalAgentTarget
}

func ParseLocalAgentSetupResult(m map[string]any) LocalAgentSetupResult {
	r := LocalAgentSetupResult{
		Token:              str(m["token"]),
		BaseURL:            str(m["base_url"]),
		ChatCompletionsURL: str(m["chat_completions_url"]),
		DefaultModel:       str(m["default_model"]),
	}
	if s := mapVal(m["setup"]); s != nil {
		t := ParseLocalAgentTarget(s)
		r.Setup = &t
	}
	return r
}

// --- Billing timeseries ---

type BillingTimeseriesQuery struct {
	Days        int
	Granularity string
	Key         string
	Value       string
}

func (q BillingTimeseriesQuery) Params() map[string]string {
	days := q.Days
	if days <= 0 {
		days = 7
	}
	g := q.Granularity
	if g == "" {
		g = "day"
	}
	now := time.Now().UTC()
	p := map[string]string{
		"from":        now.Add(-time.Duration(days) * 24 * time.Hour).Format(time.RFC3339),
		"to":          now.Format(time.RFC3339),
		"granularity": g,
	}
	switch q.Key {
	case "action":
		p["action"] = q.Value
	case "surface":
		p["surface"] = q.Value
	case "device":
		p["device_id"] = q.Value
	case "ip":
		p["client_ip"] = q.Value
	case "credential":
		p["credential_id"] = q.Value
	}
	return p
}

type BillingTimeseriesBucket struct {
	Key          string
	Currency     string
	Entries      int
	InputTokens  int
	OutputTokens int
	Amount       string
}

type BillingTimeseriesTotal struct {
	Currency     string
	Entries      int
	InputTokens  int
	OutputTokens int
	Amount       string
}

type BillingTimeseries struct {
	Granularity string
	From        *time.Time
	To          *time.Time
	Buckets     []BillingTimeseriesBucket
	Totals      []BillingTimeseriesTotal
}

func ParseBillingTimeseries(m map[string]any) BillingTimeseries {
	t := BillingTimeseries{
		Granularity: str(m["granularity"]),
		From:        timePtr(m["from"]),
		To:          timePtr(m["to"]),
	}
	if t.Granularity == "" {
		t.Granularity = "day"
	}
	for _, item := range listVal(m["buckets"]) {
		if b := mapVal(item); b != nil {
			t.Buckets = append(t.Buckets, BillingTimeseriesBucket{
				Key: str(b["key"]), Currency: str(b["currency"]), Entries: intVal(b["entries"]),
				InputTokens: intVal(b["input_tokens"]), OutputTokens: intVal(b["output_tokens"]), Amount: amountOrZero(b["amount"]),
			})
		}
	}
	for _, item := range listVal(m["totals"]) {
		if b := mapVal(item); b != nil {
			t.Totals = append(t.Totals, BillingTimeseriesTotal{
				Currency: str(b["currency"]), Entries: intVal(b["entries"]),
				InputTokens: intVal(b["input_tokens"]), OutputTokens: intVal(b["output_tokens"]), Amount: amountOrZero(b["amount"]),
			})
		}
	}
	return t
}

func amountOrZero(v any) string {
	if s := str(v); s != "" {
		return s
	}
	return "0"
}

// --- Agent memories ---

type AgentMemory struct {
	ID             string
	AccountID      string
	AgentID        string
	Scope          string
	Category       string
	Key            string
	Content        string
	Confidence     float64
	Confirmed      bool
	Pinned         bool
	Status         string
	GroupID        string
	LastObservedAt *time.Time
	CreatedAt      *time.Time
	UpdatedAt      *time.Time
}

func ParseAgentMemory(m map[string]any) AgentMemory {
	scope := str(m["scope"])
	if scope == "" {
		scope = "user"
	}
	conf, _ := floatVal(m["confidence"])
	return AgentMemory{
		ID: str(m["id"]), AccountID: str(m["account_id"]), AgentID: str(m["agent_id"]), Scope: scope,
		Category: str(m["category"]), Key: str(m["key"]), Content: str(m["content"]), Confidence: conf,
		Confirmed: boolVal(m["confirmed"]), Pinned: boolVal(m["pinned"]), Status: str(m["status"]),
		GroupID: str(m["group_id"]), LastObservedAt: timePtr(m["last_observed_at"]),
		CreatedAt: timePtr(m["created_at"]), UpdatedAt: timePtr(m["updated_at"]),
	}
}
